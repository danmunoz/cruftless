import CruftlessCore
import Foundation

/// App state the bridge reads rows, listings and gates from.
struct BridgeSnapshot: AgentStagingSnapshot {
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
    var protectedPathPolicy: ProtectedPaths = .default

    static let derivedData = LocationCatalog.derivedData
    static let capacity = VolumeCapacity(totalBytes: 100, freeBytes: 50, purgeableBytes: 0, usedBytes: 50)
    static let scannedAt = Date(timeIntervalSince1970: 1_800_000_000)

    static var derivedDataRoot: URL {
        URL(fileURLWithPath: NSHomeDirectory(), isDirectory: true)
            .appendingPathComponent("Library/Developer/Xcode/DerivedData", isDirectory: true)
    }

    static func child(
        _ name: String,
        bytes: Int64,
        tier: Tier? = nil,
        workspace: DerivedDataWorkspace? = nil
    ) -> ChildEntry {
        let url = derivedDataRoot.appendingPathComponent(name, isDirectory: true)
        return ChildEntry(
            id: "\(derivedData.id)-\(ProtectedPaths.normalize(url))",
            name: name,
            url: url,
            reclaimableBytes: bytes,
            staleness: StalenessInfo(lastUsedDate: nil),
            tier: tier ?? derivedData.tier,
            consequence: "",
            workspace: workspace
        )
    }

    static let small = child("Small-aaa", bytes: 1000, workspace: .live("/Projects/Small.xcodeproj"))
    static let large = child("Large-bbb", bytes: 9000, workspace: .live("/Projects/Large.xcodeproj"))
    static let orphan = child("Gone-ccc", bytes: 5000, workspace: .orphaned("/gone/Gone.xcodeproj"))
    static let flagged = child("Flagged-ddd", bytes: 7000, tier: .irreversible)

    /// Derived Data measured this session with four listed folders.
    static func ready() -> BridgeSnapshot {
        var snapshot = BridgeSnapshot()
        let entry = InventoryEntry.sized(
            location: derivedData,
            reclaimableBytes: 22000,
            staleness: StalenessInfo(lastUsedDate: nil),
            roots: []
        )
        snapshot.inventory = Inventory(entries: [entry], capacity: capacity, scannedAt: scannedAt)
        snapshot.measured = [derivedData.id]
        snapshot.listings[derivedData.id] = .children([small, large, orphan, flagged])
        return snapshot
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

    func listingCloneSharing(forLocation _: String) -> CloneSharing? {
        nil
    }
}
