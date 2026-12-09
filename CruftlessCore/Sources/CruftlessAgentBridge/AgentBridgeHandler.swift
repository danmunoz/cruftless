import CruftlessAgentProtocol
import CruftlessAgentServer
import CruftlessCore
import Foundation
import Synchronization

/// Answers socket requests from the app's live state on the main actor, staging and reading but never executing.
public final class AgentBridgeHandler: AgentRequestHandling {
    public struct Timing: Sendable {
        /// How often a wait re-reads the request or scan state.
        public var pollInterval: Duration
        /// The length of one second of a requested `--wait`, shortened in tests.
        public var waitUnit: Duration
        /// How long `scan --refresh` waits for a scan before answering `queued`.
        public var scanWaitLimit: Duration
        /// The longest `--wait` or `--wait-for-slot` honoured, in requested seconds, so one waiting client cannot hold the server.
        public var maxWaitSeconds: Int

        public static let defaultMaxWaitSeconds = 300
        public static let defaultScanWaitLimit: Duration = .seconds(120)

        public init(
            pollInterval: Duration = .milliseconds(200),
            waitUnit: Duration = .seconds(1),
            scanWaitLimit: Duration = defaultScanWaitLimit,
            maxWaitSeconds: Int = defaultMaxWaitSeconds
        ) {
            self.pollInterval = pollInterval
            self.waitUnit = waitUnit
            self.scanWaitLimit = scanWaitLimit
            self.maxWaitSeconds = maxWaitSeconds
        }
    }

    static let unknownRequestMessage =
        "Cruftless has no request with that id. It keeps a result for an hour, until two newer requests replace it, "
            + "and forgets every request when it quits."
    static let quittingMessage = "Cruftless quit before the request was resolved. Open requests do not survive a restart."
    static let unsupportedMessage = "The running Cruftless is older than this command and does not support that request. Restart Cruftless."

    private let host: MainActorHost
    private let appVersion: String?
    private let timing: Timing
    private let isShutDown = Mutex(false)
    let slotLine = AgentSlotLine()

    @MainActor
    public init(host: any AgentRequestHost, appVersion: String?, timing: Timing = Timing()) {
        self.host = MainActorHost(host)
        self.appVersion = appVersion
        self.timing = timing
    }

    /// Runs `body` on the main actor with the host, the only way this handler reaches the app.
    private func onHost<T: Sendable>(_ body: @escaping @MainActor @Sendable (any AgentRequestHost) -> T) async -> T {
        let box = host
        return await MainActor.run { body(box.host) }
    }

    /// Ends every open wait as lost and answers later requests as unavailable, leaving staged requests alone.
    public func shutDown() {
        isShutDown.withLock { $0 = true }
    }

    private var isShuttingDown: Bool {
        isShutDown.withLock { $0 }
    }

    public func handle(_ request: AgentRequest, context: AgentPeerContext, emit: AgentResponseEmitter) async -> AgentResponse {
        guard !isShuttingDown else { return Self.quitting }
        switch request {
        case .status:
            return await status()
        case let .scan(refresh):
            return await scan(refresh: refresh)
        case let .list(location, selector, limit):
            return await list(location: location, selector: selector, limit: limit)
        case let .stage(stageRequest):
            return await stage(stageRequest, context: context, emit: emit)
        case let .requestStatus(id, wait):
            return await requestStatus(id: id, wait: wait, emit: emit)
        case let .cancel(id):
            return await cancel(id: id)
        case .unknown:
            return .error(.protocolFailure(Self.unsupportedMessage))
        }
    }

    // MARK: Reads

    private func status() async -> AgentResponse {
        let appVersion = appVersion
        return await onHost { host in
            let snapshot = host.agentSnapshot
            return .status(AgentStatusInfo(
                appVersion: appVersion,
                lastScanAt: snapshot.inventory.map { AgentTimestamp.string($0.scannedAt) },
                scanning: host.agentScanConditions.activeScanScope != nil,
                cleanupInFlight: snapshot.isDeleting,
                requestInFlight: host.currentAgentRequest?.state.isOpen == true
            ))
        }
    }

    private func scanRows(queued: Bool) async -> AgentResponse {
        await onHost { host in
            let snapshot = host.agentSnapshot
            if snapshot.isSetupPending { return .error(AgentRefusalMapping.agentError(for: .setupPending)) }
            return .scan(AgentScanResult(
                scannedAt: snapshot.inventory.map { AgentTimestamp.string($0.scannedAt) },
                queued: queued,
                locations: AgentInventoryMapping.locationRows(in: snapshot)
            ))
        }
    }

    private func list(location: String, selector: AgentSelector?, limit: Int?) async -> AgentResponse {
        if selector == .unknown { return .error(.protocolFailure(Self.unsupportedMessage)) }
        return await onHost { host in
            do throws(DeletionPlanningError) {
                let snapshot = host.agentSnapshot
                if snapshot.isSetupPending { throw .setupPending }
                return try .list(AgentInventoryMapping.list(location: location, selector: selector, limit: limit, in: snapshot))
            } catch {
                return .error(AgentRefusalMapping.agentError(for: error))
            }
        }
    }

    // MARK: Scan

    private func scan(refresh: Bool) async -> AgentResponse {
        guard refresh else { return await scanRows(queued: false) }
        let (decision, completedBefore) = await onHost { host in
            let before = host.agentScanConditions.lastFullScanCompletedAt
            return (host.requestAgentScan(), before)
        }
        switch decision {
        case let .refuse(error):
            return .error(AgentRefusalMapping.agentError(for: error))
        case .answerFromCache:
            return await scanRows(queued: false)
        case .deferredForLowPowerMode:
            return await scanRows(queued: true)
        case .startInitialScan, .startAgentScan, .awaitRunningScan:
            let finished = await waitForFullScan(completedBefore: completedBefore)
            if isShuttingDown { return Self.quitting }
            return await scanRows(queued: !finished)
        }
    }

    /// True once a full scan completes after `completedBefore` or none is left in flight, and false at the limit.
    private func waitForFullScan(completedBefore: Date?) async -> Bool {
        let clock = ContinuousClock()
        let deadline = clock.now.advanced(by: timing.scanWaitLimit)
        while !isShuttingDown {
            let settled = await onHost { host in
                let conditions = host.agentScanConditions
                if let completed = conditions.lastFullScanCompletedAt, completed != completedBefore { return true }
                return ![conditions.activeScanScope, conditions.pendingScanScope].contains(.everything)
            }
            if settled { return true }
            let remaining = clock.now.duration(to: deadline)
            guard remaining > .zero else { return false }
            do {
                try await clock.sleep(for: min(timing.pollInterval, remaining))
            } catch {
                return false
            }
        }
        return false
    }

    // MARK: Requests

    private func stage(_ request: AgentStageRequest, context: AgentPeerContext, emit: AgentResponseEmitter) async -> AgentResponse {
        guard let scope = AgentRequestMapping.scope(for: request.target) else {
            return .error(.protocolFailure(Self.unsupportedMessage))
        }
        let requester = await AgentRequesterLabel(context.peerLabel().description)
        let staging = AgentStagingRequest(locationId: request.location, scope: scope)
        let slotSeconds = min(max(0, request.waitForSlotSeconds), timing.maxWaitSeconds)
        let result = slotSeconds > 0
            ? await stageInTurn(staging, requester: requester, seconds: slotSeconds)
            : await stageNow(staging, requester: requester)
        switch result {
        case nil:
            return Self.quitting
        case let .failure(error):
            return .error(AgentRefusalMapping.agentError(for: error))
        case let .success(summary):
            let staged = AgentRequestMapping.snapshot(staged: summary)
            emit(.request(staged))
            return await awaitResolution(of: summary.id, from: staged, waitSeconds: request.waitSeconds, emit: emit)
        }
    }

    /// Stages at once, unless requests waiting for the slot are ahead, which answers busy rather than jumping the line.
    private func stageNow(
        _ staging: AgentStagingRequest,
        requester: AgentRequesterLabel
    ) async -> Result<AgentRequestSummary, DeletionPlanningError>? {
        let waiting = slotLine.count
        if waiting > 0 { return .failure(.agentRequestOpen(.queued(ahead: waiting))) }
        return await onHost { $0.stageAgentRequest(staging, requester: requester) }
    }

    /// Waits in arrival order while the app is busy and then stages, answering the last busy refusal at the deadline and nil on quit.
    private func stageInTurn(
        _ staging: AgentStagingRequest,
        requester: AgentRequesterLabel,
        seconds: Int
    ) async -> Result<AgentRequestSummary, DeletionPlanningError>? {
        let ticket = slotLine.join()
        defer { slotLine.leave(ticket) }
        let clock = ContinuousClock()
        let deadline = clock.now.advanced(by: timing.waitUnit * seconds)
        var refusal = DeletionPlanningError.agentRequestOpen(.queued(ahead: 0))
        while !isShuttingDown {
            let ahead = slotLine.ahead(of: ticket)
            if ahead == 0 {
                let result = await onHost { $0.stageAgentRequest(staging, requester: requester) }
                guard case let .failure(error) = result, AgentRefusalMapping.isRetryLater(error) else { return result }
                refusal = error
            } else {
                refusal = .agentRequestOpen(.queued(ahead: ahead))
            }
            let remaining = clock.now.duration(to: deadline)
            guard remaining > .zero else { return .failure(refusal) }
            do {
                try await clock.sleep(for: min(timing.pollInterval, remaining))
            } catch {
                return .failure(refusal)
            }
        }
        return nil
    }

    private func requestStatus(id: String, wait: Int?, emit: AgentResponseEmitter) async -> AgentResponse {
        guard let uuid = UUID(uuidString: id), let status = await onHost({ $0.agentRequestStatus(uuid) }) else {
            return .error(.unknownRequest(Self.unknownRequestMessage))
        }
        let snapshot = AgentRequestMapping.snapshot(status)
        guard let wait, wait > 0, snapshot.state.isOpen else { return .request(snapshot) }
        return await awaitResolution(of: uuid, from: snapshot, waitSeconds: wait, emit: emit)
    }

    private func cancel(id: String) async -> AgentResponse {
        guard let uuid = UUID(uuidString: id), let result = await onHost({ $0.cancelAgentRequest(uuid) }) else {
            return .error(.unknownRequest(Self.unknownRequestMessage))
        }
        switch result {
        case let .success(status):
            return .request(AgentRequestMapping.snapshot(status))
        case let .failure(refusal):
            if refusal == .alreadyResolved, let status = await onHost({ $0.agentRequestStatus(uuid) }), status.state == .cancelled {
                return .request(AgentRequestMapping.snapshot(status))
            }
            return .error(.refused(AgentRefusalMapping.refusal(for: refusal)))
        }
    }

    /// Polls the request until it resolves or the wait ends, and cancellation ends only the wait, never the request.
    private func awaitResolution(
        of id: UUID,
        from initial: AgentRequestSnapshot,
        waitSeconds: Int,
        emit: AgentResponseEmitter
    ) async -> AgentResponse {
        let clock = ContinuousClock()
        let deadline = clock.now.advanced(by: timing.waitUnit * min(max(0, waitSeconds), timing.maxWaitSeconds))
        var latest = initial
        while latest.state.isOpen {
            if isShuttingDown { return Self.quitting }
            let remaining = clock.now.duration(to: deadline)
            guard remaining > .zero else { break }
            do {
                try await clock.sleep(for: min(timing.pollInterval, remaining))
            } catch {
                break
            }
            guard let status = await onHost({ $0.agentRequestResult(id) }) else { break }
            let next = AgentRequestMapping.snapshot(status)
            if next != latest, next.state.isOpen { emit(.request(next)) }
            latest = next
        }
        return .request(latest)
    }

    private static var quitting: AgentResponse {
        .error(.unavailable(.connectionClosed, quittingMessage))
    }
}

/// Keeps the host on the main actor so the handler can be shared with the server's queue.
@MainActor
private final class MainActorHost {
    let host: any AgentRequestHost

    init(_ host: any AgentRequestHost) {
        self.host = host
    }
}
