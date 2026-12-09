import CruftlessAgentProtocol

public enum AgentCommand: Sendable, Hashable {
    case status
    case scan(refresh: Bool)
    case list(location: String, selector: AgentSelector?, limit: Int?)
    case request(location: String, target: AgentStageTarget, wait: Int, waitForSlot: Int = 0)
    case requestStatus(id: String, wait: Int?)
    case cancel(id: String)
    case skill

    /// Commands that start the app when it is not running.
    public var launchesApp: Bool {
        switch self {
        case .scan, .list, .request: true
        case .status, .requestStatus, .cancel, .skill: false
        }
    }

    /// The wire request, or nil for commands answered locally.
    public var wireRequest: AgentRequest? {
        switch self {
        case .status:
            .status
        case let .scan(refresh):
            .scan(refresh: refresh)
        case let .list(location, selector, limit):
            .list(location: location, selector: selector, limit: limit)
        case let .request(location, target, wait, waitForSlot):
            .stage(AgentStageRequest(location: location, target: target, waitSeconds: wait, waitForSlotSeconds: waitForSlot))
        case let .requestStatus(id, wait):
            .requestStatus(id: id, wait: wait)
        case let .cancel(id):
            .cancel(id: id)
        case .skill:
            nil
        }
    }

    /// Seconds the client waits for the final response line.
    public var responseTimeout: Int {
        switch self {
        case let .request(_, _, wait, waitForSlot): waitForSlot + wait + 15
        case let .requestStatus(_, wait): (wait ?? 0) + 15
        case let .scan(refresh): refresh ? 130 : 30
        default: 30
        }
    }
}
