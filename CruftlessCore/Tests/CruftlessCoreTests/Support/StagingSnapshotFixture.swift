import CruftlessCore
import Foundation

/// App state for agent staging tests; `ready` builds one where only the gate under test fails.
struct StagingSnapshotFixture: AgentStagingSnapshot {
    var isSetupPending = false
    var isUninstallInProgress = false
    var isDeleting = false
    var openAgentRequestWait: AgentRequestWait?
    var hasOpenCleanupFlow = false
    var activeLocations: [TrackedLocation] = LocationCatalog.all
    var inventory: Inventory?
    var measured: Set<String> = []
    var scanFailures: [String: String] = [:]
    var pendingScans: Set<String> = []
    var listings: [String: DrillDownContent] = [:]
    var sharing: [String: CloneSharing] = [:]
    var protectedPathPolicy: ProtectedPaths = .default

    static let capacity = VolumeCapacity(totalBytes: 100, freeBytes: 50, purgeableBytes: 0, usedBytes: 50)

    static let accessNeed = LocationAccessNeed(
        blocked: [BlockedAccess(
            path: "/Users/someone/Documents/DerivedData",
            area: .documents,
            state: .notAsked,
            reason: "Derived Data location"
        )],
        measuredRootCount: 1
    )

    /// A sized row for `location`, measured with `bytes` allocated.
    static func entry(
        _ location: TrackedLocation,
        bytes: Int64 = 5000,
        accessNeed: LocationAccessNeed? = nil
    ) -> InventoryEntry {
        .sized(
            location: location,
            reclaimableBytes: bytes,
            staleness: StalenessInfo(lastUsedDate: nil),
            roots: [],
            accessNeed: accessNeed
        )
    }

    /// `location` measured this session with `listing`, and nothing else holding a request back.
    static func ready(
        _ location: TrackedLocation,
        listing: DrillDownContent?,
        entry: InventoryEntry? = nil
    ) -> StagingSnapshotFixture {
        var snapshot = StagingSnapshotFixture()
        snapshot.inventory = Inventory(entries: [entry ?? Self.entry(location)], capacity: capacity)
        snapshot.measured = [location.id]
        snapshot.listings[location.id] = listing
        return snapshot
    }

    /// The policy's refusal of `request` against this snapshot, or nil when it stages.
    func refusal(for request: AgentStagingRequest) -> DeletionPlanningError? {
        do {
            _ = try AgentStagingPolicy.evaluate(request, in: self)
            return nil
        } catch {
            return error
        }
    }

    func isMeasuredThisSession(_ locationId: String) -> Bool {
        measured.contains(locationId)
    }

    func scanFailure(forLocation locationId: String) -> String? {
        scanFailures[locationId]
    }

    func isScanPending(forLocation locationId: String) -> Bool {
        pendingScans.contains(locationId)
    }

    func listing(forLocation locationId: String) -> DrillDownContent? {
        listings[locationId]
    }

    func listingCloneSharing(forLocation locationId: String) -> CloneSharing? {
        sharing[locationId]
    }
}
