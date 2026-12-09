import CruftlessAgentProtocol

public enum AgentExitMapping {
    public static func exitCode(for error: AgentError) -> AgentExitCode {
        switch error.kind {
        case .busy: .busy
        case .refused: .refused
        case .unknownRequest: .expiredOrCancelled
        case .appUnavailable: .appUnavailable
        case .protocolError, .unknown: .internalError
        }
    }

    public static func exitCode(for response: AgentResponse, command: AgentCommand) -> AgentExitCode {
        switch response {
        case .status, .list:
            .success
        case let .scan(result):
            result.queued ? .pending : .success
        case let .request(snapshot):
            exitCode(for: snapshot, command: command)
        case let .error(error):
            exitCode(for: error)
        case .unknown:
            .internalError
        }
    }

    public static func exitCode(for snapshot: AgentRequestSnapshot, command: AgentCommand) -> AgentExitCode {
        switch snapshot.state {
        case .staged, .reviewing:
            return .pending
        case .executing:
            return .executing
        case .finished:
            if snapshot.outcomes.isEmpty { return .internalError }
            return snapshot.outcomes.allSatisfy { $0.status == .succeeded } ? .success : .notAsRequested
        case .declined:
            return .declined
        case .expired:
            return .expiredOrCancelled
        case .cancelled:
            if case .cancel = command { return .success }
            return .expiredOrCancelled
        case .refused:
            return .refused
        case .unknown:
            return .internalError
        }
    }
}
