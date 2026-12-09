import Foundation

/// What a reviewed cleanup plans: chosen rows of one listing, or a whole location.
public enum CleanupPlanTarget: Sendable, Hashable {
    /// Selected rows of `location`'s listing, planned through the call each row's action names.
    case rows([CleanupEligibility.Row], location: TrackedLocation)
    /// The whole location; `children` is its listing, which only a custom root plans from.
    case wholeLocation(InventoryEntry, children: [ChildEntry])

    /// The location the target plans in.
    public var location: TrackedLocation {
        switch self {
        case let .rows(_, location): location
        case let .wholeLocation(entry, _): entry.location
        }
    }

    /// Refuses a plan that is empty or does not cover every requested row.
    public func verify(_ plan: DeletionPlan) throws(DeletionPlanningError) {
        guard !plan.isEmpty else { throw .nothingToPlan(title: location.title) }
        if case let .rows(rows, _) = self, !Self.covers(plan, rows: rows) {
            throw .selectionNotVerified
        }
    }

    /// True when the plan holds one target per row.
    public static func covers(_ plan: DeletionPlan, rows: [CleanupEligibility.Row]) -> Bool {
        plan.count == rows.count
    }
}

public extension DeletionPlanner {
    /// Plans `target` with the planner call its rows or location call for.
    static func plan(for target: CleanupPlanTarget, context: PlanningContext) throws -> DeletionPlan {
        switch target {
        case let .rows(rows, location):
            try cleanupRows(rows, in: location, context: context)
        case let .wholeLocation(entry, children):
            try wholeLocation(entry, context: context.withChildren { _ in children })
        }
    }

    /// Whether a whole-location clear of `entry` plans from its listing instead of its roots.
    static func wholeLocationUsesListing(_ entry: InventoryEntry) -> Bool {
        entry.roots.contains { entry.location.isCustomRoot($0.url) }
    }

    /// Plans selected listing rows: devices and runtimes through `simctl` plans, children through `children(_:in:context:)`.
    static func cleanupRows(
        _ rows: [CleanupEligibility.Row],
        in location: TrackedLocation,
        context: PlanningContext
    ) throws -> DeletionPlan {
        guard !rows.isEmpty else { throw DeletionPlanningError.nothingToPlan(title: location.title) }
        switch location.id {
        case LocationCatalog.simulatorDevices.id, LocationCatalog.xctestDevices.id:
            let devices = try rows.map { row -> (device: SimDevice, size: ItemSize) in
                guard case let .device(device) = row.action else {
                    throw DeletionPlanningError.notDeletable(title: row.name)
                }
                return (device, row.item.size)
            }
            return try simulatorDevices(devices, context: context)
        case LocationCatalog.simulatorRuntimes.id:
            let runtimes = try rows.map { row -> SimRuntime in
                guard case let .runtime(runtime) = row.action else {
                    throw DeletionPlanningError.notDeletable(title: row.name)
                }
                return runtime
            }
            return try simulatorRuntimes(runtimes, context: context)
        default:
            let entries = try rows.map { row -> ChildEntry in
                guard case let .child(child) = row.action else {
                    throw DeletionPlanningError.notDeletable(title: row.name)
                }
                return child
            }
            return try Self.children(entries, in: location, context: context)
        }
    }
}
