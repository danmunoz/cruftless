import Foundation

/// What one listed item holds on disk and what deleting that item alone would free.
public struct ItemSize: Sendable, Hashable, ExpressibleByIntegerLiteral {
    public let allocatedBytes: Int64
    /// Allocated bytes minus blocks shared with APFS clones outside the item; never above `allocatedBytes`.
    public let freeableBytes: Int64

    public init(allocatedBytes: Int64, freeableBytes: Int64? = nil) {
        self.allocatedBytes = max(0, allocatedBytes)
        self.freeableBytes = min(max(0, freeableBytes ?? allocatedBytes), self.allocatedBytes)
    }

    public init(_ result: SizeResult) {
        self.init(allocatedBytes: result.allocatedBytes, freeableBytes: result.exclusiveBytes)
    }

    /// A size with nothing shared, so allocated and freeable agree.
    public init(integerLiteral value: Int64) {
        self.init(allocatedBytes: value)
    }

    public static let zero = ItemSize(allocatedBytes: 0)

    /// Allocated bytes the item shares with clones, which deleting it alone leaves on disk.
    public var sharedBytes: Int64 {
        allocatedBytes - freeableBytes
    }

    public static func + (lhs: ItemSize, rhs: ItemSize) -> ItemSize {
        ItemSize(
            allocatedBytes: lhs.allocatedBytes + rhs.allocatedBytes,
            freeableBytes: lhs.freeableBytes + rhs.freeableBytes
        )
    }
}
