import CruftlessAgentProtocol
import CruftlessCore
import Foundation

/// Reads `scan` rows and `list` items out of the app's live state.
public enum AgentInventoryMapping {
    /// One row per active location the inventory holds, in catalog order.
    public static func locationRows(in snapshot: some AgentStagingSnapshot) -> [AgentLocationRow] {
        guard let inventory = snapshot.inventory else { return [] }
        let entries = Dictionary(inventory.entries.map { ($0.id, $0) }, uniquingKeysWith: { first, _ in first })
        return snapshot.activeLocations.compactMap { location in
            entries[location.id].map { locationRow($0, location: location, in: snapshot) }
        }
    }

    static func locationRow(
        _ entry: InventoryEntry,
        location: TrackedLocation,
        in snapshot: some AgentStagingSnapshot
    ) -> AgentLocationRow {
        let requestability = CleanupEligibility.requestability(of: location)
        let notRequestableReason = requestability.allowsItems || requestability.allowsAll
            ? nil
            : requestability.itemsRefusal.map(AgentRefusalMapping.message(for:))
        let unavailable: String? = if case let .unavailable(_, reason) = entry {
            reason
        } else {
            snapshot.scanFailure(forLocation: location.id)
        }
        return AgentLocationRow(
            id: location.id,
            title: location.title,
            platform: location.platform.rawValue,
            tier: tier(location.tier),
            freeableBytes: entry.freeableBytes,
            measured: snapshot.isMeasuredThisSession(location.id),
            needsAccess: entry.accessNeed?.message,
            unavailable: unavailable,
            itemCount: location.hasDrillDown ? snapshot.listing(forLocation: location.id).flatMap(itemCount) : nil,
            allowsItems: requestability.allowsItems,
            allowsAll: requestability.allowsAll,
            notRequestableReason: notRequestableReason
        )
    }

    /// The location's items sorted by freeable bytes, largest first, or the Core refusal that stands in for a listing.
    public static func list(
        location locationId: String,
        selector: AgentSelector?,
        limit: Int?,
        in snapshot: some AgentStagingSnapshot
    ) throws(DeletionPlanningError) -> AgentListResult {
        let location = try AgentStagingPolicy.activeLocation(locationId, in: snapshot)
        guard location.hasDrillDown else { throw .wholeLocationOnly(title: location.title) }
        guard let listing = try AgentStagingPolicy.currentListing(for: location, in: snapshot) else {
            throw .noListing(title: location.title)
        }
        var rows = CleanupEligibility.rows(for: location, contents: listing, protectedPaths: snapshot.protectedPathPolicy)
        if let selector, let rule = CleanupSelector(rawValue: selector.rawValue) {
            rows = CleanupEligibility.resolve(rule, rows: rows)
        }
        let sorted = rows.enumerated().sorted { lhs, rhs in
            lhs.element.item.freeableBytes == rhs.element.item.freeableBytes
                ? lhs.offset < rhs.offset
                : lhs.element.item.freeableBytes > rhs.element.item.freeableBytes
        }.map(\.element)
        let shown = limit.map { Array(sorted.prefix(max(0, $0))) } ?? sorted
        return AgentListResult(
            location: location.id,
            items: shown.map { itemRow($0, location: location) },
            total: sorted.count,
            truncated: shown.count < sorted.count
        )
    }

    static func itemRow(_ row: CleanupEligibility.Row, location: TrackedLocation) -> AgentItemRow {
        var itemTier = location.tier
        var lastUsed: Date?
        var consequence: String?
        switch row.action {
        case let .child(child):
            itemTier = child.tier
            lastUsed = child.staleness.lastUsedDate
            consequence = child.consequence.isEmpty ? nil : child.consequence
        case let .device(device):
            lastUsed = device.lastUsedAt
        case .runtime:
            break
        }
        return AgentItemRow(
            id: row.id,
            name: row.name,
            freeableBytes: row.item.freeableBytes,
            tier: tier(itemTier),
            staleness: lastUsed.map(AgentTimestamp.string),
            consequence: consequence,
            action: action(row.verb),
            selectable: row.item.isSelectable,
            disabledReason: row.item.disabledReason
        )
    }

    static func tier(_ tier: Tier) -> AgentTier {
        switch tier {
        case .regen: .regen
        case .judgment: .judgment
        case .irreversible: .irreversible
        case .reveal: .reveal
        case .info: .info
        }
    }

    static func action(_ verb: CleanupEligibility.Verb) -> AgentItemAction {
        switch verb {
        case .delete: .delete
        case .erase: .erase
        }
    }

    private static func itemCount(_ listing: DrillDownContent) -> Int? {
        listing.children?.count ?? listing.devices?.devices.count ?? listing.runtimes?.count
    }
}

/// Dates on the wire, as ISO 8601 in UTC.
public enum AgentTimestamp {
    public static func string(_ date: Date) -> String {
        date.formatted(.iso8601)
    }
}
