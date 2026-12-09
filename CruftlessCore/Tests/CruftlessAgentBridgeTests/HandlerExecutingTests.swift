@testable import CruftlessAgentBridge
import CruftlessAgentClient
import CruftlessAgentProtocol
import CruftlessAgentServer
import CruftlessCore
import Foundation
import Testing

@MainActor
@Suite("Bridge handler while executing")
struct HandlerExecutingTests {
    private let host = FakeHost()
    private let emitted = EmittedLines()

    private func handle(_ request: AgentRequest) async -> AgentResponse {
        await BridgeHarness.handler(host).handle(request, context: BridgeHarness.context(), emit: emitted.emitter)
    }

    private func exit(_ response: AgentResponse, _ command: AgentCommand) -> AgentExitCode {
        AgentExitMapping.exitCode(for: response, command: command)
    }

    @Test("A status wait that runs out while deleting answers exit 10 and streams no unchanged state")
    func statusWaitWhileExecuting() async throws {
        _ = await handle(BridgeHarness.stage(.items([BridgeSnapshot.small.id])))
        let id = try #require(host.currentID)
        host.send(.open, to: id)
        host.send(.executionStarted, to: id)
        let linesBefore = emitted.all.count
        let status = AgentCommand.requestStatus(id: id.uuidString, wait: 2)

        let polled = await handle(.requestStatus(id: id.uuidString, wait: 2))

        #expect(polled.snapshotValue?.state == .executing)
        #expect(exit(polled, status) == .executing)
        #expect(emitted.all.count == linesBefore)

        host.send(
            .executionFinished(AgentRequestOutcome(items: [.init(id: BridgeSnapshot.small.id, status: .succeeded, freedBytes: 1000)])),
            to: id
        )
        let finished = await handle(.requestStatus(id: id.uuidString, wait: 2))
        #expect(exit(finished, status) == .success)
    }
}
