import Foundation

/// How a Detail screen's per-item sizes add up to the freeable size its row shows.
///
/// Space that clones share between items belongs to none of them alone, so it is listed once as its own line.
public struct DetailSizeBreakdown: Sendable, Equatable {
    /// Below this, the shared line is noise next to rounding and is not shown.
    public static let minimumSharedLineBytes: Int64 = 1_000_000

    /// The figure the screen leads with: the row's freeable size, or the items' sum when there is no row to match.
    public let totalBytes: Int64
    public let itemsBytes: Int64
    /// Freeable only by deleting every item that shares it.
    public let sharedBetweenItemsBytes: Int64

    /// - Parameter locationFreeableBytes: The row's freeable size; nil when the row is restored or missing.
    public init(items: [ItemSize], locationFreeableBytes: Int64?) {
        let itemsBytes = items.reduce(Int64(0)) { $0 + $1.freeableBytes }
        self.itemsBytes = itemsBytes
        totalBytes = max(0, locationFreeableBytes ?? itemsBytes)
        let shared = totalBytes - itemsBytes
        sharedBetweenItemsBytes = shared >= Self.minimumSharedLineBytes ? shared : 0
    }

    public var showsSharedLine: Bool {
        sharedBetweenItemsBytes > 0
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
