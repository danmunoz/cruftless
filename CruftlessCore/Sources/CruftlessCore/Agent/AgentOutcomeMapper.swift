import Foundation

/// Maps a reviewed request's execution to one entry per requested id, or per planned target for a whole-location request.
public enum AgentOutcomeMapper {
    /// The reason given for a confirmed item the executor's outcomes do not account for.
    public static let unmatchedReason = "Cruftless could not match this item to the cleanup's results. Check it in Cruftless."

    /// - Parameters:
    ///   - requestedIDs: The request's item ids in request order, or nil for a whole-location request.
    ///   - confirmedIDs: The selection the user confirmed in Review; ignored for a whole-location request.
    ///   - plannedTargets: The reviewed plan's targets, which a whole-location request reports when nothing ran.
    ///   - execution: What the executor returned, or why it never ran.
    ///   - freeSpace: The free-space reading Result shows.
    public static func map(
        requestedIDs: [String]?,
        confirmedIDs: Set<String>,
        plannedTargets: [DeletionTarget],
        execution: AgentRequestResult,
        freeSpace: AgentFreeSpaceChange?
    ) -> AgentRequestOutcome {
        let freeSpace: AgentFreeSpaceChange? = if case .ran = execution { freeSpace } else { nil }
        guard let requestedIDs else {
            return AgentRequestOutcome(items: wholeLocationItems(plannedTargets, execution: execution), freeSpace: freeSpace)
        }
        let confirmed = Set(confirmedIDs.map(matchKey))
        let requested = Set(requestedIDs.map(matchKey))
        let outcomes: [String: ItemOutcome] = if case let .ran(result) = execution {
            Dictionary(
                result.items.compactMap { outcome in outcome.target.selectionItemID.map { (matchKey($0), outcome) } },
                uniquingKeysWith: { first, _ in first }
            )
        } else {
            [:]
        }
        let items = requestedIDs.map { id -> AgentRequestOutcome.Item in
            let key = matchKey(id)
            guard confirmed.contains(key) else { return .init(id: id, status: .removedByUser) }
            switch execution {
            case let .notAttempted(reason):
                return .init(id: id, status: .notAttempted(reason: reason))
            case .ran:
                guard let outcome = outcomes[key] else { return .init(id: id, status: .failed(reason: unmatchedReason)) }
                return item(id: id, name: nil, outcome: outcome)
            }
        }
        let added = confirmed.subtracting(requested)
        let addedBytes = added.reduce(Int64(0)) { sum, key in sum + (outcomes[key].map(freedBytes) ?? 0) }
        return AgentRequestOutcome(
            items: items,
            userAdded: added.isEmpty ? .none : .init(count: added.count, freedBytes: addedBytes),
            freeSpace: freeSpace
        )
    }

    /// The id a selection row and a planned target agree on: a simulator's UDID compares as a canonical UUID.
    public static func matchKey(_ itemID: String) -> String {
        for kind in [SimulatorDeviceSetKind.ordinary, .xctest] {
            let prefix = kind.rawValue + ":"
            guard itemID.hasPrefix(prefix), let udid = UUID(uuidString: String(itemID.dropFirst(prefix.count))) else { continue }
            return prefix + udid.uuidString
        }
        return itemID
    }

    private static func wholeLocationItems(
        _ plannedTargets: [DeletionTarget],
        execution: AgentRequestResult
    ) -> [AgentRequestOutcome.Item] {
        switch execution {
        case let .ran(result):
            result.items.map { item(id: $0.target.id, name: $0.target.name, outcome: $0) }
        case let .notAttempted(reason):
            plannedTargets.map { .init(id: $0.id, name: $0.name, status: .notAttempted(reason: reason)) }
        }
    }

    private static func item(id: String, name: String?, outcome: ItemOutcome) -> AgentRequestOutcome.Item {
        let status: AgentItemStatus = switch outcome.status {
        case .succeeded: .succeeded
        case let .failed(reason): .failed(reason: reason)
        case let .partiallyFailed(reason): .partiallyFailed(reason: reason, freedBytes: outcome.freedBytes)
        case let .notAttempted(reason): .notAttempted(reason: reason.copy)
        }
        return .init(id: id, name: name, status: status, freedBytes: freedBytes(outcome))
    }

    private static func freedBytes(_ outcome: ItemOutcome) -> Int64 {
        outcome.status.isSuccess || outcome.status.isPartialFailure ? outcome.freedBytes : 0
    }
}

public extension DeletionTarget {
    /// The `CleanupSelectionItem.id` of the listing row this target is planned from, or nil for a target no row plans.
    var selectionItemID: String? {
        switch self {
        case let .path(id, _, _, _, _, _, _, _):
            id
        case let .simulatorErase(udid, _, _, _, _), let .simulatorDelete(udid, _, _, _, _):
            "\(SimulatorDeviceSetKind.ordinary.rawValue):\(udid)"
        case let .xctestSimulatorDelete(deviceSet, udid, _, _, _, _, _, _):
            "\(deviceSet.id):\(udid)"
        case let .runtimeDelete(_, _, _, _, installation):
            installation.map { "\($0.identifier)#\($0.build)" }
        case .androidAVDDelete, .androidSDKPackageDelete:
            nil
        }
    }
}
