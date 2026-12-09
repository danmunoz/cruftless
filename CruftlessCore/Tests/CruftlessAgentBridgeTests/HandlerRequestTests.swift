@testable import CruftlessAgentBridge
import CruftlessAgentClient
import CruftlessAgentProtocol
import CruftlessAgentServer
import CruftlessCore
import Foundation
import Testing

@MainActor
@Suite("Bridge handler requests")
struct HandlerRequestTests {
    private let host = FakeHost()
    private let emitted = EmittedLines()
    private static let request = AgentCommand.request(location: "derivedData", target: .all, wait: 0)

    private func handle(
        _ request: AgentRequest,
        handler: AgentBridgeHandler? = nil,
        context: AgentPeerContext = BridgeHarness.context()
    ) async -> AgentResponse {
        await (handler ?? BridgeHarness.handler(host)).handle(request, context: context, emit: emitted.emitter)
    }

    private func exit(_ response: AgentResponse, _ command: AgentCommand = request) -> AgentExitCode {
        AgentExitMapping.exitCode(for: response, command: command)
    }

    // MARK: Staging

    @Test("A staged request with no wait answers pending, exit 8, with the resolved ids")
    func stagedPending() async throws {
        let response = await handle(BridgeHarness.stage(.items([BridgeSnapshot.small.id, BridgeSnapshot.orphan.id])))

        let snapshot = try #require(response.snapshotValue)
        #expect(snapshot.state == .staged)
        #expect(snapshot.requestID == host.currentID?.uuidString)
        #expect(snapshot.resolvedItemIDs == [BridgeSnapshot.small.id, BridgeSnapshot.orphan.id].sorted())
        #expect(exit(response) == .pending)
        #expect(host.staged.first?.request.scope == .items([BridgeSnapshot.small.id, BridgeSnapshot.orphan.id]))
    }

    @Test("Wire targets map to Core scopes", arguments: [
        (AgentStageTarget.all, AgentStagingRequest.Scope.all),
        (.selector(.orphaned), .selector(.orphaned)),
        (.selector(.unavailable), .selector(.unavailable)),
        (.items(["a", "b", "a"]), .items(["a", "b"]))
    ])
    func scopes(_ target: AgentStageTarget, _ scope: AgentStagingRequest.Scope) {
        #expect(AgentRequestMapping.scope(for: target) == scope)
    }

    @Test("An unknown target or selector is a protocol error and stages nothing")
    func unknownTarget() async {
        for target in [AgentStageTarget.unknown, .selector(.unknown)] {
            let response = await handle(BridgeHarness.stage(target))
            #expect(response.errorValue?.kind == .protocolError)
        }
        #expect(host.staged.isEmpty)
    }

    @Test("The requester label comes from the peer, sanitised by Core")
    func labelFromPeer() async throws {
        _ = await handle(BridgeHarness.stage(.all), context: BridgeHarness.context(tool: "claude", app: "Claude Code"))
        #expect(try #require(host.staged.first).requester == AgentRequesterLabel("claude via Claude Code"))

        try host.send(.cancel, to: #require(host.currentID))
        let hostile = BridgeHarness.context(tool: "evil\u{1B}[31m;rm -rf ~", app: nil)
        _ = await handle(BridgeHarness.stage(.all), context: hostile)
        let label = try #require(host.staged.last).requester.text
        #expect(label == "evil31mrm -rf")
        #expect(label.unicodeScalars.allSatisfy { $0.isASCII && $0.value >= 0x20 })
    }

    @Test("A peer with no usable name stages as Core's unknown requester")
    func labelFallback() async throws {
        _ = await handle(BridgeHarness.stage(.all), context: BridgeHarness.context(tool: nil, app: nil))
        #expect(try #require(host.staged.first).requester == .unknown)
    }

    @Test("A staging refusal is exit 3 with Core's copy and nothing staged")
    func refused() async {
        host.stageRefusal = .unknownItem(id: "derivedData-/gone", locationTitle: "Derived Data")
        let response = await handle(BridgeHarness.stage(.items(["derivedData-/gone"])))
        #expect(exit(response) == .refused)
        #expect(response.errorValue?.refusal?.itemId == "derivedData-/gone")
        #expect(host.currentAgentRequest == nil)
    }

    @Test("A second request while one is open is busy, exit 9")
    func busy() async {
        _ = await handle(BridgeHarness.stage(.all))
        let response = await handle(BridgeHarness.stage(.selector(.orphaned)))
        #expect(exit(response) == .busy)
        #expect(response.errorValue?.message.hasPrefix("Another cleanup request is waiting") == true)
    }

    @Test("Setup pending is app unavailable, exit 6")
    func setupPending() async {
        host.stageRefusal = .setupPending
        #expect(await exit(handle(BridgeHarness.stage(.all))) == .appUnavailable)
    }

    // MARK: Waiting

    @Test("A wait that runs out while staged answers pending, exit 8")
    func waitTimesOut() async throws {
        let started = ContinuousClock.now
        let response = await handle(BridgeHarness.stage(.all, wait: 2))
        #expect(ContinuousClock.now - started >= .milliseconds(80))
        #expect(try #require(response.snapshotValue).state == .staged)
        #expect(exit(response) == .pending)
        #expect(emitted.all.compactMap(\.snapshotValue?.state) == [.staged])
    }

    @Test("A wait follows the request through review to its result, streaming each open state")
    func waitResolves() async throws {
        let task = Task { await handle(BridgeHarness.stage(.items([BridgeSnapshot.small.id]), wait: 100)) }
        let id = try await eventuallyStaged()
        try await eventuallyEmitted(.staged)
        host.send(.open, to: id)
        try await eventuallyEmitted(.reviewing)
        host.send(.executionStarted, to: id)
        try await eventuallyEmitted(.executing)
        host.send(
            .executionFinished(AgentRequestOutcome(items: [.init(id: BridgeSnapshot.small.id, status: .succeeded, freedBytes: 1000)])),
            to: id
        )

        let response = await task.value

        let snapshot = try #require(response.snapshotValue)
        #expect(snapshot.state == .finished)
        #expect(exit(response) == .success)
        #expect(emitted.all.compactMap(\.snapshotValue?.state) == [.staged, .reviewing, .executing])
    }

    @Test("A disconnect cancels only the wait; the request stays staged")
    func cancellationKeepsRequest() async throws {
        let task = Task { await handle(BridgeHarness.stage(.all, wait: 1000)) }
        let id = try await eventuallyStaged()
        task.cancel()
        let response = await task.value

        #expect(try #require(response.snapshotValue).state == .staged)
        #expect(host.agentRequestStatus(id)?.state == .staged)
    }

    @Test("request-status --wait answers a decline as exit 4")
    func statusWaitDeclined() async throws {
        _ = await handle(BridgeHarness.stage(.all))
        let id = try #require(host.currentID)
        host.send(.open, to: id)
        let command = AgentCommand.requestStatus(id: id.uuidString, wait: 100)
        let task = Task { await handle(.requestStatus(id: id.uuidString, wait: 100)) }
        try await Task.sleep(for: .milliseconds(20))
        host.send(.decline, to: id)

        #expect(await exit(task.value, command) == .declined)
    }

    @Test("request-status without a wait answers the current state at once")
    func statusNow() async throws {
        _ = await handle(BridgeHarness.stage(.all))
        let id = try #require(host.currentID).uuidString
        let response = await handle(.requestStatus(id: id, wait: nil))
        #expect(response.snapshotValue?.state == .staged)
    }

    @Test("request-status of an unknown or malformed id is exit 5")
    func statusUnknown() async {
        for id in [UUID().uuidString, "not-a-uuid"] {
            let response = await handle(.requestStatus(id: id, wait: 5))
            #expect(exit(response, .requestStatus(id: id, wait: 5)) == .expiredOrCancelled)
        }
    }

    @Test("A wait is capped at 300 s server-side, and a longer one answers pending, exit 8")
    func waitIsClamped() async throws {
        #expect(AgentBridgeHandler.Timing().maxWaitSeconds == 300)
        #expect(AgentBridgeHandler.Timing().scanWaitLimit == .seconds(120))
        let handler = BridgeHarness.handler(
            host,
            timing: .init(pollInterval: .milliseconds(5), waitUnit: .milliseconds(20), maxWaitSeconds: 3)
        )
        let started = ContinuousClock.now

        let staged = await handle(BridgeHarness.stage(.all, wait: 3600), handler: handler)
        let id = try #require(host.currentID).uuidString
        let polled = await handle(.requestStatus(id: id, wait: 3600), handler: handler)

        #expect(ContinuousClock.now - started < .seconds(2))
        #expect(exit(staged) == .pending)
        #expect(exit(polled, .requestStatus(id: id, wait: 3600)) == .pending)
    }

    @Test("A request replaced between polls answers its retained final state, not an unknown id")
    func replacedBetweenPolls() async throws {
        let task = Task { await handle(BridgeHarness.stage(.all, wait: 100)) }
        let id = try await eventuallyStaged()
        try await eventuallyEmitted(.staged)
        host.send(.open, to: id)
        host.send(.decline, to: id)
        _ = host.stageAgentRequest(AgentStagingRequest(locationId: "derivedData", scope: .all), requester: .unknown)
        #expect(host.agentRequestStatus(id) == nil)

        #expect(await exit(task.value) == .declined)
    }

    @Test("With no result left for the id, a wait answers the last state it observed")
    func noResultLeft() async throws {
        let task = Task { await handle(BridgeHarness.stage(.all, wait: 100)) }
        _ = try await eventuallyStaged()
        try await eventuallyEmitted(.staged)
        host.forgetsResults = true

        let response = await task.value

        #expect(response.snapshotValue?.state == .staged)
        #expect(exit(response) == .pending)
    }

    // MARK: Cancel

    @Test("cancel of a declined or finished request is refused with Core's copy, exit 3", arguments: [false, true])
    func cancelResolved(finished: Bool) async throws {
        _ = await handle(BridgeHarness.stage(.items([BridgeSnapshot.small.id])))
        let id = try #require(host.currentID)
        host.send(.open, to: id)
        if finished {
            host.send(.executionStarted, to: id)
            host.send(.executionFinished(AgentRequestOutcome(items: [.init(id: BridgeSnapshot.small.id, status: .succeeded)])), to: id)
        } else {
            host.send(.decline, to: id)
        }

        let response = await handle(.cancel(id: id.uuidString))

        #expect(response.errorValue?.refusal?.code == "alreadyResolved")
        #expect(response.errorValue?.message == AgentRequestRefusal.alreadyResolved.errorDescription)
        #expect(exit(response, .cancel(id: id.uuidString)) == .refused)
        #expect(host.agentRequestStatus(id)?.state != .cancelled)
    }

    @Test("cancel withdraws a staged request, exit 0, and repeating it is still 0")
    func cancelStaged() async throws {
        _ = await handle(BridgeHarness.stage(.all))
        let id = try #require(host.currentID).uuidString
        let command = AgentCommand.cancel(id: id)

        let first = await handle(.cancel(id: id))
        let second = await handle(.cancel(id: id))

        #expect(first.snapshotValue?.state == .cancelled)
        #expect(exit(first, command) == .success)
        #expect(exit(second, command) == .success)
    }

    @Test("cancel while the cleanup runs is refused with Core's copy, exit 3")
    func cancelRunning() async throws {
        _ = await handle(BridgeHarness.stage(.all))
        let id = try #require(host.currentID)
        host.send(.open, to: id)
        host.send(.executionStarted, to: id)

        let response = await handle(.cancel(id: id.uuidString))

        #expect(response.errorValue?.refusal?.code == "cleanupRunning")
        #expect(exit(response, .cancel(id: id.uuidString)) == .refused)
        #expect(host.agentRequestStatus(id)?.state == .executing)
    }

    @Test("cancel of an unknown id is exit 5")
    func cancelUnknown() async {
        let id = UUID().uuidString
        #expect(await exit(handle(.cancel(id: id)), .cancel(id: id)) == .expiredOrCancelled)
    }

    // MARK: Shutdown

    @Test("After shutdown, open waits end as lost and new requests are unavailable")
    func shutdown() async throws {
        let handler = BridgeHarness.handler(host)
        let task = Task { await handle(BridgeHarness.stage(.all, wait: 1000), handler: handler) }
        let id = try await eventuallyStaged()
        handler.shutDown()

        #expect(await exit(task.value) == .appUnavailable)
        #expect(await exit(handle(.status, handler: handler)) == .appUnavailable)
        #expect(host.agentRequestStatus(id)?.state == .staged)
    }

    private func eventuallyStaged() async throws -> UUID {
        for _ in 0 ..< 600 {
            if let id = host.currentID { return id }
            try await Task.sleep(for: .milliseconds(5))
        }
        return try #require(host.currentID)
    }

    private func eventuallyEmitted(_ state: AgentRequestState) async throws {
        for _ in 0 ..< 600 {
            if emitted.all.contains(where: { $0.snapshotValue?.state == state }) { return }
            try await Task.sleep(for: .milliseconds(5))
        }
        Issue.record("no \(state) line was emitted")
    }
}
