import CruftlessAgentProtocol
import CruftlessCore
import Foundation

/// Maps staged requests, their states and their outcomes to the wire.
public enum AgentRequestMapping {
    /// The Core scope a wire target names, or nil for a form this version does not know.
    public static func scope(for target: AgentStageTarget) -> AgentStagingRequest.Scope? {
        switch target {
        case let .items(ids): .items(Set(ids))
        case let .selector(selector): CleanupSelector(rawValue: selector.rawValue).map { .selector($0) }
        case .all: .all
        case .unknown: nil
        }
    }

    /// A just-staged request, with the ids its selector or item list resolved to.
    public static func snapshot(staged summary: AgentRequestSummary) -> AgentRequestSnapshot {
        AgentRequestSnapshot(requestID: summary.id.uuidString, state: .staged, resolvedItemIDs: summary.itemIDs)
    }

    /// The wire snapshot of a retained request: its state, the refusal that ended it, or its outcome.
    public static func snapshot(_ status: AgentRequestStatus) -> AgentRequestSnapshot {
        let id = status.summary.id.uuidString
        let resolved = status.summary.itemIDs
        switch status.state {
        case .staged:
            return AgentRequestSnapshot(requestID: id, state: .staged, resolvedItemIDs: resolved)
        case .reviewing:
            return AgentRequestSnapshot(requestID: id, state: .reviewing, resolvedItemIDs: resolved)
        case .executing:
            return AgentRequestSnapshot(requestID: id, state: .executing, resolvedItemIDs: resolved)
        case let .finished(outcome):
            return finished(outcome, id: id, resolved: resolved)
        case .declined:
            return AgentRequestSnapshot(requestID: id, state: .declined, resolvedItemIDs: resolved)
        case .expired:
            return AgentRequestSnapshot(requestID: id, state: .expired, resolvedItemIDs: resolved)
        case .cancelled:
            return AgentRequestSnapshot(requestID: id, state: .cancelled, resolvedItemIDs: resolved)
        case let .refused(error):
            return AgentRequestSnapshot(
                requestID: id,
                state: .refused,
                refusal: AgentRefusalMapping.refusal(for: error),
                resolvedItemIDs: resolved
            )
        }
    }

    /// A finished request: one outcome per requested item, user-added items as a count and bytes only.
    static func finished(_ outcome: AgentRequestOutcome, id: String, resolved: [String]?) -> AgentRequestSnapshot {
        let freeSpace = outcome.freeSpace.flatMap { $0.coversPlan ? $0.after - $0.before : nil }
        return AgentRequestSnapshot(
            requestID: id,
            state: .finished,
            resolvedItemIDs: resolved,
            outcomes: outcome.items.map(itemOutcome),
            userAddedCount: outcome.userAdded.count,
            userAddedBytes: outcome.userAdded.freedBytes,
            freedBytes: outcome.totalFreedBytes,
            freeSpaceDeltaBytes: freeSpace
        )
    }

    static func itemOutcome(_ item: AgentRequestOutcome.Item) -> AgentItemOutcome {
        switch item.status {
        case .succeeded:
            AgentItemOutcome(itemID: item.id, status: .succeeded, freedBytes: item.freedBytes)
        case let .failed(reason):
            AgentItemOutcome(itemID: item.id, status: .failed, reason: reason, freedBytes: item.freedBytes)
        case let .partiallyFailed(reason, _):
            AgentItemOutcome(itemID: item.id, status: .partiallyFailed, reason: reason, freedBytes: item.freedBytes)
        case let .notAttempted(reason):
            AgentItemOutcome(itemID: item.id, status: .notAttempted, reason: reason, freedBytes: 0)
        case .removedByUser:
            AgentItemOutcome(itemID: item.id, status: .removedByUser, freedBytes: 0)
        }
    }
}
