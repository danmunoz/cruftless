import Foundation

/// A named rule that picks selectable rows out of a listing.
public enum CleanupSelector: String, Sendable, Hashable, CaseIterable {
    /// Derived Data folders whose project is confirmed missing.
    case orphaned
    /// Simulator devices whose runtime is confirmed missing, which the planner deletes; an XCTest device only while shut down.
    case unavailable
}

public extension CleanupEligibility {
    /// The shape a cleanup request for one location can take.
    enum RequestForm: String, Sendable, Hashable, CaseIterable {
        /// Named items from the location's listing.
        case items
        /// The whole location, as one reviewed clear.
        case all
    }

    /// Which request forms a location accepts, with the refusal for each form it does not.
    struct Requestability: Sendable, Equatable {
        public let itemsRefusal: DeletionPlanningError?
        public let allRefusal: DeletionPlanningError?

        init(itemsRefusal: DeletionPlanningError?, allRefusal: DeletionPlanningError?) {
            self.itemsRefusal = itemsRefusal
            self.allRefusal = allRefusal
        }

        init(refusingBoth refusal: DeletionPlanningError) {
            self.init(itemsRefusal: refusal, allRefusal: refusal)
        }

        public var allowsItems: Bool {
            itemsRefusal == nil
        }

        public var allowsAll: Bool {
            allRefusal == nil
        }

        public func refusal(for form: RequestForm) -> DeletionPlanningError? {
            switch form {
            case .items: itemsRefusal
            case .all: allRefusal
            }
        }
    }

    /// Items follow `supportsBatchSelection` and `all` follows `supportsWholeLocationClear`; a flagged location accepts neither.
    static func requestability(of location: TrackedLocation) -> Requestability {
        let title = location.title
        switch location.itemRemoval {
        case .none:
            break
        case .gradleCacheRiskReview, .androidVirtualDevice, .androidSDKPackage, .androidStudioCaches, .gradleDownloads,
             .projectBuildOutput:
            return Requestability(refusingBoth: .separateCleanupRoute(title: title))
        }
        switch location.mutationPolicy {
        case .readOnly:
            return Requestability(refusingBoth: .readOnlyLocation(title: title))
        case .pathDeletion:
            if let refusal = tierRefusal(for: location) { return Requestability(refusingBoth: refusal) }
            return Requestability(
                itemsRefusal: location.hasDrillDown ? nil : .wholeLocationOnly(title: title),
                allRefusal: nil
            )
        case .simctl:
            if let refusal = tierRefusal(for: location) { return Requestability(refusingBoth: refusal) }
            return Requestability(
                itemsRefusal: location.hasDrillDown ? nil : .simulatorLocation(title: title),
                allRefusal: .simulatorLocation(title: title)
            )
        }
    }

    /// The selectable rows `selector` matches, in listing order; a flagged, unselectable or duplicated row never matches.
    static func resolve(_ selector: CleanupSelector, rows: [Row]) -> [Row] {
        let counts = Dictionary(rows.map { ($0.id, 1) }, uniquingKeysWith: +)
        return rows.filter { row in
            guard row.item.isSelectable, counts[row.id] == 1 else { return false }
            switch (selector, row.action) {
            case let (.orphaned, .child(child)):
                return child.isOrphanedProject && !child.isFlagged
            case let (.unavailable, .device(device)):
                return device.runtimeAvailability.isConfirmedMissing
                    && (device.deviceSet.kind != .xctest || device.state.isShutdown)
            default:
                return false
            }
        }
    }

    /// The rows named by `requested`, in listing order, or a refusal naming the first id in sorted order that does not resolve.
    static func exactMatch(
        requested: Set<String>,
        rows: [Row],
        in location: TrackedLocation
    ) throws(DeletionPlanningError) -> [Row] {
        guard !requested.isEmpty else { throw .nothingToPlan(title: location.title) }
        let grouped = Dictionary(grouping: rows, by: \.id)
        for id in requested.sorted() {
            guard let matches = grouped[id], let row = matches.first else {
                throw .unknownItem(id: id, locationTitle: location.title)
            }
            guard matches.count == 1 else { throw .duplicateItem(id: id, name: row.name) }
            guard row.item.isSelectable else {
                throw .itemNotSelectable(
                    id: id,
                    name: row.name,
                    reason: row.item.disabledReason ?? "It is not eligible for cleanup."
                )
            }
        }
        return rows.filter { requested.contains($0.id) }
    }

    /// The refusal a deletable-looking policy still owes its tier: reveal-only, root-owned or flagged.
    private static func tierRefusal(for location: TrackedLocation) -> DeletionPlanningError? {
        if !location.tier.isDeletable { return .notDeletable(title: location.title) }
        if location.tier.isFlagged { return .flaggedLocation(title: location.title) }
        return nil
    }
}
