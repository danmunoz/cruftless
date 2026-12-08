import Foundation

/// How a Detail screen's per-item sizes add up to the freeable size its row shows.
///
/// Space clones share between listed items belongs to none of them alone, and space the row holds outside every
/// listed item (loose files, items the screen does not list) belongs to no row either; each is listed once.
public struct DetailSizeBreakdown: Sendable, Equatable {
    /// Below this, a line is noise next to rounding and is not shown.
    public static let minimumSharedLineBytes: Int64 = 1_000_000

    /// The figure the screen leads with: the row's freeable size, or the items' figure when there is no row to match.
    public let totalBytes: Int64
    public let itemsBytes: Int64
    /// Freeable only by deleting every item that shares it.
    public let sharedBetweenItemsBytes: Int64
    /// In the row but in no listed item.
    public let unlistedBytes: Int64
    /// Both of the above together, when the location has no clone table to tell them apart.
    public let sharedOrUnlistedBytes: Int64

    /// - Parameters:
    ///   - locationFreeableBytes: The row's freeable size; nil when the row is restored or missing.
    ///   - listedFreeable: What deleting every listed item together frees; split only when exact.
    public init(items: [ItemSize], locationFreeableBytes: Int64?, listedFreeable: FreeableTotal? = nil) {
        let itemsBytes = items.reduce(Int64(0)) { $0 + $1.freeableBytes }
        self.itemsBytes = itemsBytes
        let listed = listedFreeable.flatMap { $0.isExact ? max($0.bytes, itemsBytes) : nil }
        let total = max(0, locationFreeableBytes ?? listed ?? itemsBytes)
        totalBytes = total
        if let listed {
            sharedBetweenItemsBytes = Self.shown(min(listed, total) - itemsBytes)
            unlistedBytes = Self.shown(total - listed)
            sharedOrUnlistedBytes = 0
        } else {
            sharedBetweenItemsBytes = 0
            unlistedBytes = 0
            sharedOrUnlistedBytes = Self.shown(total - itemsBytes)
        }
    }

    private static func shown(_ bytes: Int64) -> Int64 {
        bytes >= minimumSharedLineBytes ? bytes : 0
    }

    public var showsSharedLine: Bool {
        sharedBetweenItemsBytes > 0
    }

    public var showsUnlistedLine: Bool {
        unlistedBytes > 0
    }

    public var showsSharedOrUnlistedLine: Bool {
        sharedOrUnlistedBytes > 0
    }
}

/// The caption that names an item's allocated size, shown only where it differs meaningfully from what the item frees.
public enum AllocatedSizeCaption {
    /// The shared part must exceed both this and a tenth of the allocated size.
    public static let minimumSharedBytes: Int64 = 1_000_000_000

    /// "23 GB on disk · 21 GB shared with clones", or nil when the gap is small.
    public static func text(for size: ItemSize) -> String? {
        let shared = size.sharedBytes
        guard shared > minimumSharedBytes, shared * 10 > size.allocatedBytes else { return nil }
        return "\(ByteFormatter.format(size.allocatedBytes)) on disk · \(ByteFormatter.format(shared)) shared with clones"
    }
}
