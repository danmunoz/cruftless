import Foundation

/// Decides whether a command-line cleanup request may be staged, applying every gate in a fixed order.
///
/// Permanent refusals (unknown or inactive location, a form the location never takes) come before any that clear on retry.
public enum AgentStagingPolicy {
    /// The resolved request, or the first gate's refusal.
    public static func evaluate(
        _ request: AgentStagingRequest,
        in snapshot: some AgentStagingSnapshot
    ) throws(DeletionPlanningError) -> AgentStagedCleanup {
        try requireIdle(snapshot)
        let location = try activeLocation(request.locationId, in: snapshot)
        if let refusal = CleanupEligibility.requestability(of: location).refusal(for: request.form) {
            throw refusal
        }
        let entry = try measuredEntry(for: location, in: snapshot)
        let listing = try currentListing(for: location, in: snapshot)
        return try resolve(request.scope, location: location, entry: entry, listing: listing, in: snapshot)
    }

    /// Setup, uninstall, a running cleanup, an open request, then an open flow.
    private static func requireIdle(_ snapshot: some AgentStagingSnapshot) throws(DeletionPlanningError) {
        if snapshot.isSetupPending { throw .setupPending }
        if snapshot.isUninstallInProgress { throw .uninstallInProgress }
        if snapshot.isDeleting { throw .deletionInProgress }
        if let wait = snapshot.openAgentRequestWait { throw .agentRequestOpen(wait) }
        if snapshot.hasOpenCleanupFlow { throw .cleanupFlowOpen }
    }

    /// The tracked location `id` names, refused when it is unknown or its platform is turned off.
    public static func activeLocation(
        _ id: String,
        in snapshot: some AgentStagingSnapshot
    ) throws(DeletionPlanningError) -> TrackedLocation {
        guard let location = LocationCatalog.all.first(where: { $0.id == id }) else {
            throw .unknownLocation(id: id)
        }
        guard snapshot.activeLocations.contains(where: { $0.id == id }) else {
            throw .locationNotActive(title: location.title)
        }
        return location
    }

    /// A row this session measured, with no access need, read failure or pending scan.
    static func measuredEntry(
        for location: TrackedLocation,
        in snapshot: some AgentStagingSnapshot
    ) throws(DeletionPlanningError) -> InventoryEntry {
        let title = location.title
        guard let entry = snapshot.inventory?.entries.first(where: { $0.id == location.id }) else {
            throw .notScanned(title: title)
        }
        guard snapshot.isMeasuredThisSession(location.id) else {
            if snapshot.isScanPending(forLocation: location.id) { throw .scanPending(title: title) }
            throw .measuredLastSession(title: title)
        }
        if let need = entry.accessNeed { throw .needsAccess(title: title, need: need) }
        if case let .unavailable(_, reason) = entry { throw .unavailable(title: title, reason: reason) }
        if let reason = snapshot.scanFailure(forLocation: location.id) { throw .unavailable(title: title, reason: reason) }
        if snapshot.isScanPending(forLocation: location.id) { throw .scanPending(title: title) }
        return entry
    }

    /// The scan's listing for a location that has one, or nil for a location without a drill-down.
    ///
    /// A listing still missing while a scan covers the location is `scanPending`, which a requester retries.
    public static func currentListing(
        for location: TrackedLocation,
        in snapshot: some AgentStagingSnapshot
    ) throws(DeletionPlanningError) -> DrillDownContent? {
        guard location.hasDrillDown else { return nil }
        guard let listing = snapshot.listing(forLocation: location.id) else {
            if snapshot.isScanPending(forLocation: location.id) { throw .scanPending(title: location.title) }
            throw .noListing(title: location.title)
        }
        if let reason = listing.failureReason { throw .unavailable(title: location.title, reason: reason) }
        return listing
    }

    private static func resolve(
        _ scope: AgentStagingRequest.Scope,
        location: TrackedLocation,
        entry: InventoryEntry,
        listing: DrillDownContent?,
        in snapshot: some AgentStagingSnapshot
    ) throws(DeletionPlanningError) -> AgentStagedCleanup {
        if case .all = scope {
            guard entry.canClearWholeLocation else { throw .nothingToPlan(title: location.title) }
            let children = DeletionPlanner.wholeLocationUsesListing(entry) ? listing?.children ?? [] : []
            return AgentStagedCleanup(
                location: location,
                planTarget: .wholeLocation(entry, children: children),
                freeableBytes: entry.eligibleFreeableBytes
            )
        }
        guard let listing else { throw .noListing(title: location.title) }
        let rows = CleanupEligibility.rows(for: location, contents: listing, protectedPaths: snapshot.protectedPathPolicy)
        let matched: [CleanupEligibility.Row]
        switch scope {
        case let .items(ids):
            matched = try CleanupEligibility.exactMatch(requested: ids, rows: rows, in: location)
        case let .selector(selector):
            matched = CleanupEligibility.resolve(selector, rows: rows)
            guard !matched.isEmpty else { throw .nothingToPlan(title: location.title) }
        case .all:
            throw .nothingToPlan(title: location.title)
        }
        let resolution = CleanupSelection(selectedIDs: Set(matched.map(\.id)))
            .resolution(in: rows.map(\.item), sharing: snapshot.listingCloneSharing(forLocation: location.id))
        return AgentStagedCleanup(
            location: location,
            planTarget: .rows(matched, location: location),
            freeableBytes: resolution.freeableBytes
        )
    }
}
