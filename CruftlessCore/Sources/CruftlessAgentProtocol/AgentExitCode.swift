/// Process exit codes of the command-line client.
public enum AgentExitCode: Int32, Sendable, Hashable, CaseIterable {
    case success = 0
    case internalError = 1
    case usage = 2
    case refused = 3
    case declined = 4
    case expiredOrCancelled = 5
    case appUnavailable = 6
    case notAsRequested = 7
    case pending = 8
    case busy = 9
    case executing = 10
}
