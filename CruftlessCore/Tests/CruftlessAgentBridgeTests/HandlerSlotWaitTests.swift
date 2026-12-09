@testable import CruftlessAgentBridge
import CruftlessAgentClient
import CruftlessAgentProtocol
import CruftlessAgentServer
import CruftlessCore
import Foundation
import Testing

@MainActor
@Suite("Bridge handler slot wait")
struct HandlerSlotWaitTests {
    private let host = FakeHost()
    private let emitted = EmittedLines()
    private static let command = AgentCommand.request(location: "derivedData", target: .all, wait: 0, waitForSlot: 50)

    private func context(_ tool: String) -> AgentPeerContext {
        BridgeHarness.context(tool: tool, app: nil)
    }

    /// Stages the request that holds the slot and returns its id.
    private func stageFirst(_ handler: AgentBridgeHandler) async throws -> UUID {
        _ = await handler.handle(BridgeHarness.stage(.all), context: context("first"), emit: emitted.emitter)
        return try #require(host.currentID)
    }

    /// Sends a request from `tool` that waits up to `waitForSlot` units for the slot.
    private func send(_ handler: AgentBridgeHandler, _ tool: String, waitForSlot: Int = 50) -> Task<AgentResponse, Never> {
        let request = BridgeHarness.stage(.all, waitForSlot: waitForSlot)
        let context = context(tool)
        let emitter = emitted.emitter
        return Task { await handler.handle(request, context: context, emit: emitter) }
    }

    private func waitUntil(_ condition: () -> Bool) async {
        for _ in 0 ..< 400 where !condition() {
            try? await Task.sleep(for: .milliseconds(5))
        }
        #expect(condition())
    }

    private func requester(of status: AgentRequestStatus?) -> String? {
        status?.summary.requester.text
    }

    @Test("A request that waits for the slot stages once the open request resolves")
    func stagesOnceTheSlotFrees() async throws {
        let handler = BridgeHarness.handler(host)
        let first = try await stageFirst(handler)
        let waiting = send(handler, "second")
        await waitUntil { handler.slotLine.count == 1 && host.staged.count >= 2 }

        host.send(.cancel, to: first)
        let snapshot = try #require(await waiting.value.snapshotValue)

        #expect(snapshot.state == .staged)
        #expect(snapshot.requestID == host.currentID?.uuidString)
        #expect(requester(of: host.currentAgentRequest) == "second")
        #expect(handler.slotLine.isEmpty)
    }

    @Test("Waiting requests take the slot in arrival order")
    func arrivalOrder() async throws {
        let handler = BridgeHarness.handler(host)
        let first = try await stageFirst(handler)
        let second = send(handler, "second")
        await waitUntil { handler.slotLine.count == 1 }
        let third = send(handler, "third")
        await waitUntil { handler.slotLine.count == 2 }

        host.send(.cancel, to: first)
        #expect(await second.value.snapshotValue?.state == .staged)
        #expect(requester(of: host.currentAgentRequest) == "second")
        #expect(handler.slotLine.count == 1)

        try host.send(.cancel, to: #require(host.currentID))
        #expect(await third.value.snapshotValue?.state == .staged)
        #expect(requester(of: host.currentAgentRequest) == "third")
    }

    @Test("At the deadline the request is busy, exit 9, with the open request's copy, and stages nothing")
    func deadline() async throws {
        let handler = BridgeHarness.handler(host)
        let first = try await stageFirst(handler)

        let response = await handler.handle(BridgeHarness.stage(.all, waitForSlot: 2), context: context("late"), emit: emitted.emitter)

        #expect(response.errorValue?.kind == .busy)
        #expect(response.errorValue?.message == AgentRequestWait.expiresInMinutes(15).copy)
        #expect(AgentExitMapping.exitCode(for: response, command: Self.command) == .busy)
        #expect(host.currentID == first)
        #expect(handler.slotLine.isEmpty)
    }

    @Test("A request without a slot wait cannot jump the line: busy, with how many wait ahead")
    func noJumping() async throws {
        let handler = BridgeHarness.handler(host)
        _ = try await stageFirst(handler)
        let waiting = send(handler, "second")
        await waitUntil { handler.slotLine.count == 1 }
        let stagedBefore = host.staged.count

        let jumper = await handler.handle(BridgeHarness.stage(.all), context: context("jumper"), emit: emitted.emitter)

        #expect(jumper.errorValue?.kind == .busy)
        #expect(jumper.errorValue?.message == AgentRequestWait.queued(ahead: 1).copy)
        #expect(host.staged.count <= stagedBefore + 1)
        #expect(!host.staged.contains { $0.requester.text == "jumper" })
        waiting.cancel()
        _ = await waiting.value
        #expect(handler.slotLine.isEmpty)
    }

    @Test("A refusal that will not clear answers at once, exit 3")
    func permanentRefusal() async {
        let handler = BridgeHarness.handler(host)
        host.stageRefusal = .unknownLocation(id: "nowhere")
        let clock = ContinuousClock()
        let start = clock.now

        let response = await handler.handle(BridgeHarness.stage(.all, waitForSlot: 50), context: context("agent"), emit: emitted.emitter)

        #expect(response.errorValue?.kind == .refused)
        #expect(start.duration(to: clock.now) < .seconds(1))
        #expect(host.staged.count == 1)
        #expect(handler.slotLine.isEmpty)
    }

    @Test("Any refusal that clears on its own is waited out, such as a scan measuring the location")
    func waitsOutAScan() async {
        let handler = BridgeHarness.handler(host)
        host.stageRefusal = .scanPending(title: "Derived Data")
        let waiting = send(handler, "agent")
        await waitUntil { host.staged.count >= 2 }

        host.stageRefusal = nil

        #expect(await waiting.value.snapshotValue?.state == .staged)
    }

    @Test("A waiting client that disconnects leaves the line, so the next one takes the slot")
    func disconnectLeavesTheLine() async throws {
        let handler = BridgeHarness.handler(host)
        let first = try await stageFirst(handler)
        let second = send(handler, "second")
        await waitUntil { handler.slotLine.count == 1 }
        let third = send(handler, "third")
        await waitUntil { handler.slotLine.count == 2 }

        second.cancel()
        #expect(await second.value.errorValue?.kind == .busy)
        await waitUntil { handler.slotLine.count == 1 }
        host.send(.cancel, to: first)

        #expect(await third.value.snapshotValue?.state == .staged)
        #expect(requester(of: host.currentAgentRequest) == "third")
    }

    @Test("Quitting ends the wait as app unavailable")
    func quitting() async throws {
        let handler = BridgeHarness.handler(host)
        _ = try await stageFirst(handler)
        let waiting = send(handler, "second")
        await waitUntil { handler.slotLine.count == 1 }

        handler.shutDown()

        #expect(await waiting.value.errorValue?.kind == .appUnavailable)
    }
}
