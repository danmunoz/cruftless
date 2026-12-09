import Foundation

/// The app state a command-line cleanup request is staged against.
public protocol AgentStagingSnapshot {
    /// True while the first-run welcome is unfinished.
    var isSetupPending: Bool { get }
    var isUninstallInProgress: Bool { get }
    var isDeleting: Bool { get }
    /// When the earlier request that is staged, under review or running lets another in, or nil when none is open.
    var openAgentRequestWait: AgentRequestWait? { get }
    /// True while a selection or Review is open in the popover or kept for when it reopens.
    var hasOpenCleanupFlow: Bool { get }
    /// The locations the platform selection turns on.
    var activeLocations: [TrackedLocation] { get }
    var inventory: Inventory? { get }
    /// Whether a scan in this session measured the location, as opposed to its row being restored.
    func isMeasuredThisSession(_ locationId: String) -> Bool
    func scanFailure(forLocation locationId: String) -> String?
    /// Whether a running or queued scan covers the location.
    func isScanPending(forLocation locationId: String) -> Bool
    func listing(forLocation locationId: String) -> DrillDownContent?
    func listingCloneSharing(forLocation locationId: String) -> CloneSharing?
    var protectedPathPolicy: ProtectedPaths { get }
}

/// A cleanup an agent asks for: a tracked location and what in it to clear.
public struct AgentStagingRequest: Sendable, Hashable {
    public enum Scope: Sendable, Hashable {
        /// Items named by their listing ids, matched exactly.
        case items(Set<String>)
        /// The selectable items a named rule picks.
        case selector(CleanupSelector)
        /// The whole location.
        case all
    }

    public let locationId: String
    public let scope: Scope

    public init(locationId: String, scope: Scope) {
        self.locationId = locationId
        self.scope = scope
    }

    public var form: CleanupEligibility.RequestForm {
        if case .all = scope { return .all }
        return .items
    }
}

/// A request that passed every staging gate, resolved against the live listing.
public struct AgentStagedCleanup: Sendable, Hashable {
    public let location: TrackedLocation
    /// What a dry run plans, and what Review plans again when the user opens the request.
    public let planTarget: CleanupPlanTarget
    /// What the request frees, from the live rows.
    public let freeableBytes: Int64

    public init(location: TrackedLocation, planTarget: CleanupPlanTarget, freeableBytes: Int64) {
        self.location = location
        self.planTarget = planTarget
        self.freeableBytes = freeableBytes
    }

    /// The resolved item ids in listing order, or nil for a whole-location request.
    public var itemIDs: [String]? {
        guard case let .rows(rows, _) = planTarget else { return nil }
        return rows.map(\.id)
    }
}
