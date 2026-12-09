import CruftlessAgentClient
import CruftlessAgentProtocol
import Testing

private struct ExitCase {
    let state: AgentRequestState
    let outcomes: [AgentItemOutcome]
    let expected: AgentExitCode

    init(_ state: AgentRequestState, _ outcomes: [AgentItemOutcome], _ expected: AgentExitCode) {
        self.state = state
        self.outcomes = outcomes
        self.expected = expected
    }
}

@Suite("Exit Mapping Tests")
struct ExitMappingTests {
    private func snapshot(_ state: AgentRequestState, outcomes: [AgentItemOutcome] = []) -> AgentRequestSnapshot {
        AgentRequestSnapshot(requestID: "r", state: state, outcomes: outcomes)
    }

    private let request = AgentCommand.request(location: "l", target: .all, wait: 60)

    @Test("Request states")
    func requestStates() {
        let succeeded = [AgentItemOutcome(itemID: "a", status: .succeeded)]
        let table: [ExitCase] = [
            ExitCase(.staged, [], .pending), ExitCase(.reviewing, [], .pending), ExitCase(.executing, [], .executing),
            ExitCase(.finished, succeeded, .success), ExitCase(.finished, [], .internalError),
            ExitCase(.declined, [], .declined), ExitCase(.expired, [], .expiredOrCancelled),
            ExitCase(.cancelled, [], .expiredOrCancelled), ExitCase(.refused, [], .refused), ExitCase(.unknown, [], .internalError)
        ]
        for entry in table {
            let code = AgentExitMapping.exitCode(for: .request(snapshot(entry.state, outcomes: entry.outcomes)), command: request)
            #expect(code == entry.expected, "\(entry.state)")
        }
    }

    @Test("Finished with any unsuccessful outcome is seven")
    func finishedWithAnyUnsuccessfulOutcomeIsSeven() {
        for status in [AgentOutcomeStatus.failed, .partiallyFailed, .notAttempted, .removedByUser, .unknown] {
            let outcomes = [AgentItemOutcome(itemID: "a", status: .succeeded), AgentItemOutcome(itemID: "b", status: status)]
            let code = AgentExitMapping.exitCode(for: .request(snapshot(.finished, outcomes: outcomes)), command: request)
            #expect(code == .notAsRequested, "\(status)")
        }
    }

    @Test("Cancel succeeds with exit zero")
    func cancelSucceedsWithExitZero() {
        let code = AgentExitMapping.exitCode(for: .request(snapshot(.cancelled)), command: .cancel(id: "r"))
        #expect(code == .success)
    }

    @Test("Reads and errors")
    func readsAndErrors() {
        #expect(AgentExitMapping.exitCode(for: .status(AgentStatusInfo()), command: .status) == .success)
        #expect(AgentExitMapping.exitCode(
            for: .list(AgentListResult(location: "l", items: [], total: 0, truncated: false)),
            command: .status
        ) == .success)
        #expect(AgentExitMapping.exitCode(for: .scan(AgentScanResult(locations: [])), command: .scan(refresh: false)) == .success)
        #expect(AgentExitMapping
            .exitCode(for: .scan(AgentScanResult(queued: true, locations: [])), command: .scan(refresh: true)) == .pending)
        #expect(AgentExitMapping.exitCode(for: .unknown("x"), command: .status) == .internalError)
        #expect(AgentExitMapping.exitCode(for: .error(.busy("b")), command: request) == .busy)
        #expect(AgentExitMapping.exitCode(for: .error(.protocolFailure("p")), command: request) == .internalError)
        #expect(AgentExitMapping.exitCode(for: .error(.refused(AgentRefusal(code: "c", message: "m"))), command: request) == .refused)
        #expect(AgentExitMapping
            .exitCode(for: .error(.unknownRequest("gone")), command: .requestStatus(id: "r", wait: nil)) == .expiredOrCancelled)
        #expect(AgentExitMapping.exitCode(for: AgentError(kind: .unknown, message: "?")) == .internalError)
        for reason in AgentUnavailableReason.allCases {
            #expect(AgentExitMapping.exitCode(for: .unavailable(reason, "m")) == .appUnavailable)
        }
    }
}
