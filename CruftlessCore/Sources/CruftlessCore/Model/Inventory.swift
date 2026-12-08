import Foundation

/// The consolidated disk inventory produced by a scan.
public struct Inventory: Sendable, Hashable {
    public let entries: [InventoryEntry]
    public let capacity: VolumeCapacity
    public let scannedAt: Date
    /// Freeable bytes in recognized Gradle cache children that need per-attempt risk acceptance.
    public let optInReclaimableBytes: Int64

    public var storedBytes: Int64 {
        entries.reduce(0) { $0 + $1.reclaimableBytes }
    }

    /// The header total: freeable bytes of every cleanup target plus the explicitly reviewed Gradle cache subset.
    public var cleanableBytes: Int64 {
        freeableBytes + optInReclaimableBytes
    }

    /// Allocated bytes across the `regen`, `judgment` and `irreversible` entries.
    public var reclaimableBytes: Int64 {
        entries.reduce(0) { $0 + $1.eligibleCleanupBytes }
    }

    /// Clone-aware bytes those entries would free, location by location.
    public var freeableBytes: Int64 {
        entries.reduce(0) { $0 + $1.eligibleFreeableBytes }
    }

    public init(
        entries: [InventoryEntry],
        capacity: VolumeCapacity,
        scannedAt: Date = Date(),
        optInReclaimableBytes: Int64 = 0
    ) {
        self.entries = Self.displaySorted(entries)
        self.capacity = capacity
        self.scannedAt = scannedAt
        self.optInReclaimableBytes = max(0, optInReclaimableBytes)
    }

    /// Sorts by the freeable size a row shows, then allocated bytes, catalog order, title, and ID.
    static func displaySorted(_ entries: [InventoryEntry]) -> [InventoryEntry] {
        let catalogOrder = Dictionary(
            uniqueKeysWithValues: LocationCatalog.all.enumerated().map { ($0.element.id, $0.offset) }
        )
        return entries.sorted { lhs, rhs in
            if lhs.freeableBytes != rhs.freeableBytes {
                return lhs.freeableBytes > rhs.freeableBytes
            }
            if lhs.reclaimableBytes != rhs.reclaimableBytes {
                return lhs.reclaimableBytes > rhs.reclaimableBytes
            }
            let leftOrder = catalogOrder[lhs.location.id] ?? Int.max
            let rightOrder = catalogOrder[rhs.location.id] ?? Int.max
            if leftOrder != rightOrder { return leftOrder < rightOrder }
            if lhs.location.title != rhs.location.title {
                return lhs.location.title < rhs.location.title
            }
            return lhs.location.id < rhs.location.id
        }
    }

    /// Rows that hold data: sized entries above 0 B allocated, in display order, even when little of it is freeable.
    public var sizedRows: [InventoryEntry] {
        entries.filter { entry in
            if case .sized = entry { return entry.reclaimableBytes > 0 }
            return false
        }
    }

    /// Rows with nothing on disk, in display order: entries measured at 0 B allocated, then unavailable entries.
    public var zeroOrUnavailableRows: [InventoryEntry] {
        let zeros = entries.filter { entry in
            if case .sized = entry { return entry.reclaimableBytes == 0 }
            return false
        }
        return zeros + entries.filter(\.isUnavailable)
    }
}
