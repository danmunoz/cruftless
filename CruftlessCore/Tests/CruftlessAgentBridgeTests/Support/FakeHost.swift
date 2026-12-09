import CruftlessAgentBridge
import CruftlessAgentProtocol
import CruftlessAgentServer
import CruftlessCore
import Foundation
import Synchronization

/// A host backed by Core's real request slot, with staging gates replaced by a scripted refusal.
@MainActor
final class FakeHost: AgentRequestHost {
    var snapshot = BridgeSnapshot.ready()
    var agentScanConditions = AgentScanConditions()
    var scanDecision: AgentScanDecision = .answerFromCache(scannedAt: BridgeSnapshot.scannedAt)
    /// Runs when a scan is requested, standing in for the scan the app would start.
    var onScanRequested: (@MainActor (FakeHost) -> Void)?
    var stageRefusal: DeletionPlanningError?
    /// Answers no result for any id, as a host would once retention ended.
    var forgetsResults = false
    private(set) var staged: [(request: AgentStagingRequest, requester: AgentRequesterLabel)] = []
    private(set) var scanRequests = 0
    private var slot = AgentRequestSlot()
    var now = Date()

    var agentSnapshot: any AgentStagingSnapshot {
        snapshot
    }

    func requestAgentScan() -> AgentScanDecision {
        scanRequests += 1
        onScanRequested?(self)
        return scanDecision
    }

    func stageAgentRequest(
        _ request: AgentStagingRequest,
        requester: AgentRequesterLabel
    ) -> Result<AgentRequestSummary, DeletionPlanningError> {
        staged.append((request, requester))
        if let stageRefusal { return .failure(stageRefusal) }
        let itemIDs: [String]? = switch request.scope {
        case let .items(ids): ids.sorted()
        case .selector: [BridgeSnapshot.orphan.id]
        case .all: nil
        }
        let summary = AgentRequestSummary(
            id: UUID(),
            locationId: request.locationId,
            itemIDs: itemIDs,
            itemCount: itemIDs?.count ?? 3,
            freeableBytes: 1000,
            requester: requester,
            requestedAt: now
        )
        return slot.stage(summary, at: now).result
    }

    func agentRequestStatus(_ id: UUID) -> AgentRequestStatus? {
        slot.status(of: id, at: now)
    }

    func agentRequestResult(_ id: UUID) -> AgentRequestStatus? {
        if forgetsResults { return nil }
        return slot.status(of: id, at: now) ?? slot.displacedStatus(of: id, at: now)
    }

    func cancelAgentRequest(_ id: UUID) -> Result<AgentRequestStatus, AgentRequestRefusal>? {
        slot.send(.cancel, to: id, at: now)?.result
    }

    var currentAgentRequest: AgentRequestStatus? {
        slot.current(at: now)
    }

    /// Drives the request the way the popover and executor would.
    func send(_ event: AgentRequestStateMachine.Event, to id: UUID) {
        _ = slot.send(event, to: id, at: now)
    }

    /// The id of the request in the slot, which the tests drive.
    var currentID: UUID? {
        slot.current(at: now)?.summary.id
    }
}

/// Builds handler inputs the way the socket server would.
enum BridgeHarness {
    static let fastTiming = AgentBridgeHandler.Timing(
        pollInterval: .milliseconds(5),
        waitUnit: .milliseconds(40),
        scanWaitLimit: .milliseconds(200)
    )

    static func context(tool: String? = "codex", app: String? = "Terminal") -> AgentPeerContext {
        AgentPeerContext(uid: getuid(), pid: nil) { AgentPeerLabel(tool: tool, app: app) }
    }

    @MainActor
    static func handler(_ host: FakeHost, timing: AgentBridgeHandler.Timing = fastTiming) -> AgentBridgeHandler {
        AgentBridgeHandler(host: host, appVersion: "9.9", timing: timing)
    }

    static func stage(
        _ target: AgentStageTarget,
        location: String = BridgeSnapshot.derivedData.id,
        wait: Int = 0,
        waitForSlot: Int = 0
    ) -> AgentRequest {
        .stage(AgentStageRequest(location: location, target: target, waitSeconds: wait, waitForSlotSeconds: waitForSlot))
    }
}

/// Collects the non-final lines a handler emits.
final class EmittedLines: Sendable {
    private let lines = Mutex<[AgentResponse]>([])

    var emitter: AgentResponseEmitter {
        AgentResponseEmitter { [self] response in lines.withLock { $0.append(response) } }
    }

    var all: [AgentResponse] {
        lines.withLock { $0 }
    }
}

/// A one-way flag a test task sets when it finishes.
final class Flag: Sendable {
    private let value = Mutex(false)

    var isSet: Bool {
        value.withLock { $0 }
    }

    func set() {
        value.withLock { $0 = true }
    }
}

extension AgentResponse {
    var snapshotValue: AgentRequestSnapshot? {
        if case let .request(snapshot) = self { return snapshot }
        return nil
    }

    var errorValue: AgentError? {
        if case let .error(error) = self { return error }
        return nil
    }
}
