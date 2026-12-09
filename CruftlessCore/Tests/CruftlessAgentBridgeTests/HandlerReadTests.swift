@testable import CruftlessAgentBridge
import CruftlessAgentClient
import CruftlessAgentProtocol
import CruftlessAgentServer
import CruftlessCore
import Foundation
import Testing

@MainActor
@Suite("Bridge handler reads")
struct HandlerReadTests {
    private let host = FakeHost()
    private let emitted = EmittedLines()

    private func handle(_ request: AgentRequest) async -> AgentResponse {
        await BridgeHarness.handler(host).handle(request, context: BridgeHarness.context(), emit: emitted.emitter)
    }

    @Test("status reports the app version, last scan, scan and cleanup state, and that a request is open without its id")
    func status() async throws {
        host.agentScanConditions.activeScanScope = .everything
        host.snapshot.isDeleting = true
        _ = await handle(BridgeHarness.stage(.items([BridgeSnapshot.small.id])))
        let openID = try #require(host.currentID)

        let response = await handle(.status)
        let json = try #require(String(bytes: JSONEncoder().encode(response), encoding: .utf8))
        #expect(!json.contains(openID.uuidString))

        #expect(response == .status(AgentStatusInfo(
            appVersion: "9.9",
            lastScanAt: AgentTimestamp.string(BridgeSnapshot.scannedAt),
            scanning: true,
            cleanupInFlight: true,
            requestInFlight: true
        )))
        #expect(AgentExitMapping.exitCode(for: response, command: .status) == .success)
    }

    @Test("status before any scan has no last scan and no open request")
    func statusEmpty() async {
        host.snapshot = BridgeSnapshot()
        let response = await handle(.status)
        #expect(response == .status(AgentStatusInfo(appVersion: "9.9")))
    }

    @Test("scan without refresh answers the live rows and never asks for a scan")
    func scanRows() async throws {
        let response = await handle(.scan(refresh: false))

        guard case let .scan(result) = response else { Issue.record("expected scan, got \(response)")
            return
        }
        #expect(host.scanRequests == 0)
        #expect(!result.queued)
        #expect(result.scannedAt == AgentTimestamp.string(BridgeSnapshot.scannedAt))
        let row = try #require(result.locations.first { $0.id == BridgeSnapshot.derivedData.id })
        #expect(result.locations.count == 1)
        #expect(row.measured)
        #expect(row.itemCount == 4)
        #expect(row.freeableBytes == 22000)
        #expect(row.tier == .regen)
        #expect(row.platform == "apple")
        #expect(row.allowsItems && row.allowsAll)
        #expect(row.notRequestableReason == nil)
    }

    @Test("A restored row reads as not measured")
    func restoredRow() async throws {
        host.snapshot.measured = []
        guard case let .scan(result) = await handle(.scan(refresh: false)) else { Issue.record("expected scan")
            return
        }
        #expect(try #require(result.locations.first).measured == false)
    }

    @Test("Plain scan and list are refused while setup is pending, exit 6")
    func setupPendingReads() async {
        host.snapshot.isSetupPending = true
        let scan = await handle(.scan(refresh: false))
        let list = await handle(.list(location: BridgeSnapshot.derivedData.id, selector: nil, limit: nil))
        #expect(AgentExitMapping.exitCode(for: scan, command: .scan(refresh: false)) == .appUnavailable)
        #expect(AgentExitMapping.exitCode(for: list, command: .status) == .appUnavailable)
        #expect(scan.errorValue?.reason == .setupNotFinished)
    }

    @Test("scan --refresh answers a fresh cache without walking")
    func scanFromCache() async {
        let response = await handle(.scan(refresh: true))
        #expect(host.scanRequests == 1)
        #expect(AgentExitMapping.exitCode(for: response, command: .scan(refresh: true)) == .success)
    }

    @Test("scan --refresh refused as busy exits 9 with Core's copy")
    func scanBusy() async {
        host.scanDecision = .refuse(.cleanupFlowOpen)
        let response = await handle(.scan(refresh: true))
        #expect(response.errorValue?.message == DeletionPlanningError.cleanupFlowOpen.errorDescription)
        #expect(AgentExitMapping.exitCode(for: response, command: .scan(refresh: true)) == .busy)
    }

    @Test("scan --refresh waits for the full scan it started and answers only after it completes")
    func scanWaitsForCompletion() async throws {
        host.scanDecision = .startAgentScan
        host.onScanRequested = { host in host.agentScanConditions.activeScanScope = .everything }
        let answered = Flag()
        let handler = BridgeHarness.handler(host, timing: .init(pollInterval: .milliseconds(5), scanWaitLimit: .seconds(5)))
        let task = Task {
            let response = await handler.handle(.scan(refresh: true), context: BridgeHarness.context(), emit: emitted.emitter)
            answered.set()
            return response
        }
        for _ in 0 ..< 400 where host.scanRequests == 0 {
            try await Task.sleep(for: .milliseconds(5))
        }
        try await Task.sleep(for: .milliseconds(50))
        #expect(!answered.isSet)
        host.agentScanConditions.activeScanScope = nil
        host.agentScanConditions.lastFullScanCompletedAt = Date()

        let response = await task.value

        guard case let .scan(result) = response else { Issue.record("expected scan, got \(response)")
            return
        }
        #expect(!result.queued)
    }

    @Test("scan --refresh still running at the limit answers queued, exit 8")
    func scanQueued() async {
        host.scanDecision = .awaitRunningScan
        host.agentScanConditions.pendingScanScope = .everything
        let response = await handle(.scan(refresh: true))
        #expect(AgentExitMapping.exitCode(for: response, command: .scan(refresh: true)) == .pending)
    }

    @Test("scan --refresh held back by Low Power Mode answers queued")
    func scanDeferred() async {
        host.scanDecision = .deferredForLowPowerMode
        let response = await handle(.scan(refresh: true))
        guard case let .scan(result) = response else { Issue.record("expected scan")
            return
        }
        #expect(result.queued)
    }

    @Test("list sorts by freeable bytes, largest first, and marks unselectable items")
    func listSorted() async {
        let response = await handle(.list(location: BridgeSnapshot.derivedData.id, selector: nil, limit: nil))
        guard case let .list(result) = response else { Issue.record("expected list, got \(response)")
            return
        }
        #expect(result.items.map(\.id) == [
            BridgeSnapshot.large.id, BridgeSnapshot.flagged.id, BridgeSnapshot.orphan.id, BridgeSnapshot.small.id
        ])
        #expect(result.total == 4)
        #expect(!result.truncated)
        let flagged = result.items[1]
        #expect(!flagged.selectable)
        #expect(flagged.disabledReason != nil)
        #expect(flagged.tier == .irreversible)
        #expect(result.items.allSatisfy { $0.action == .delete })
    }

    @Test("list --limit truncates and reports the total")
    func listLimit() async {
        let response = await handle(.list(location: BridgeSnapshot.derivedData.id, selector: nil, limit: 2))
        guard case let .list(result) = response else { Issue.record("expected list")
            return
        }
        #expect(result.items.count == 2)
        #expect(result.total == 4)
        #expect(result.truncated)
    }

    @Test("list --select orphaned keeps only orphaned, selectable folders")
    func listSelector() async {
        let response = await handle(.list(location: BridgeSnapshot.derivedData.id, selector: .orphaned, limit: nil))
        guard case let .list(result) = response else { Issue.record("expected list")
            return
        }
        #expect(result.items.map(\.id) == [BridgeSnapshot.orphan.id])
    }

    @Test("list of an unknown location is refused, exit 3")
    func listUnknown() async {
        let response = await handle(.list(location: "nowhere", selector: nil, limit: nil))
        #expect(response.errorValue?.refusal?.code == "unknownLocation")
        #expect(AgentExitMapping.exitCode(for: response, command: .status) == .refused)
    }

    @Test("list of a location with no listing yet is refused")
    func listNoListing() async {
        host.snapshot.listings = [:]
        let response = await handle(.list(location: BridgeSnapshot.derivedData.id, selector: nil, limit: nil))
        #expect(response.errorValue?.refusal?.code == "noListing")
        #expect(AgentExitMapping.exitCode(for: response, command: .status) == .refused)
    }

    @Test("list with no listing yet while a scan covers the location is retry-later, exit 9")
    func listWhileScanPending() async {
        host.snapshot.listings = [:]
        host.snapshot.pendingScans = [BridgeSnapshot.derivedData.id]
        let response = await handle(.list(location: BridgeSnapshot.derivedData.id, selector: nil, limit: nil))
        #expect(response.errorValue?.refusal?.code == "scanPending")
        #expect(AgentExitMapping.exitCode(for: response, command: .status) == .busy)
    }

    @Test("request-status of a request a later one replaced answers its retained final state", arguments: [nil, 5])
    func statusOfReplaced(wait: Int?) async throws {
        _ = await handle(BridgeHarness.stage(.all))
        let id = try #require(host.currentID)
        host.send(.open, to: id)
        host.send(.decline, to: id)
        _ = host.stageAgentRequest(AgentStagingRequest(locationId: "derivedData", scope: .all), requester: .unknown)
        #expect(host.agentRequestStatus(id) == nil)

        let command = AgentCommand.requestStatus(id: id.uuidString, wait: wait)
        let response = await handle(.requestStatus(id: id.uuidString, wait: wait))

        #expect(response.snapshotValue?.requestID == id.uuidString)
        #expect(AgentExitMapping.exitCode(for: response, command: command) == .declined)
    }

    @Test("An unknown command answers a protocol error")
    func unknownCommand() async {
        let response = await handle(.unknown("future"))
        #expect(response.errorValue?.kind == .protocolError)
    }
}
