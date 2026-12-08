import Foundation
import Synchronization

/// What a set of items frees together, and whether clones shared among them were counted.
public struct FreeableTotal: Sendable, Hashable {
    public let bytes: Int64
    /// True when clones shared among the items were counted once; false for a sum of each item's own figure.
    public let isExact: Bool
    /// True when the sum stands in because the location shares too many clones between items to keep a table.
    public let isCapped: Bool

    public init(bytes: Int64, isExact: Bool, isCapped: Bool = false) {
        self.bytes = max(0, bytes)
        self.isExact = isExact
        self.isCapped = isCapped && !isExact
    }

    /// Each item's own freeable size added up, which is exact only for a single item.
    public static func sum(_ freeableBytes: [Int64]) -> FreeableTotal {
        FreeableTotal(bytes: freeableBytes.reduce(0) { $0 + max(0, $1) }, isExact: freeableBytes.count <= 1)
    }
}

/// Clone families split across a location's items, from one scan, so any selection of those items sizes exactly.
///
/// Only families the location holds every member of are kept, and each item keeps only the ones it does not complete alone.
public struct CloneSharing: Sendable {
    /// One item's input to a selection: its scan key and the freeable size the screen shows for it.
    public struct Item: Sendable, Hashable {
        public let key: String
        public let freeableBytes: Int64

        public init(key: String, freeableBytes: Int64) {
            self.key = key
            self.freeableBytes = freeableBytes
        }

        public init(url: URL, freeableBytes: Int64) {
            self.init(key: CloneSharing.key(for: url), freeableBytes: freeableBytes)
        }
    }

    struct Family: Sendable {
        let memberCount: UInt32
        var sharedBytes: Int64
    }

    struct Membership: Sendable {
        let family: UInt32
        let found: UInt32
    }

    /// Above this many item memberships the table is dropped and selections fall back to the estimate.
    public static let maximumMemberships = 2_000_000

    /// True when the location shares too many clones between items to keep the table.
    public let isCapped: Bool
    let families: ContiguousArray<Family>
    let membershipsByItem: [String: ContiguousArray<Membership>]
    /// Every recorded item's own freeable size, which ties a selection to the scan this table came from.
    let freeableBytesByItem: [String: Int64]
    private let memo = Memo()

    init(
        families: ContiguousArray<Family>,
        membershipsByItem: [String: ContiguousArray<Membership>],
        freeableBytesByItem: [String: Int64]
    ) {
        isCapped = false
        self.families = families
        self.membershipsByItem = membershipsByItem
        self.freeableBytesByItem = freeableBytesByItem
    }

    private init(capped _: Void) {
        isCapped = true
        families = []
        membershipsByItem = [:]
        freeableBytesByItem = [:]
    }

    /// A location whose table was too large to keep.
    public static let capped = CloneSharing(capped: ())

    /// A table with no sharing between items, so every selection is the sum of its items.
    public static func unshared(freeableBytesByItem: [String: Int64]) -> CloneSharing {
        CloneSharing(families: [], membershipsByItem: [:], freeableBytesByItem: freeableBytesByItem)
    }

    /// A table from families named by the items holding them, one file per item; for fixtures and previews.
    public init(families named: [(items: [String], sharedBytes: Int64)], freeableBytesByItem: [String: Int64]) {
        var families = ContiguousArray<Family>()
        var memberships: [String: ContiguousArray<Membership>] = [:]
        for (index, family) in named.enumerated() {
            families.append(Family(memberCount: UInt32(family.items.count), sharedBytes: family.sharedBytes))
            for item in family.items {
                memberships[item, default: []].append(Membership(family: UInt32(index), found: 1))
            }
        }
        self.init(families: families, membershipsByItem: memberships, freeableBytesByItem: freeableBytesByItem)
    }

    /// The key a scan records an item under.
    public static func key(for url: URL) -> String {
        ProtectedPaths.normalize(url)
    }

    /// Items for many URLs, resolving each parent folder once since siblings share it.
    public static func items(_ entries: [(url: URL, freeableBytes: Int64)]) -> [Item] {
        var parents: [URL: String] = [:]
        return entries.map { entry in
            let parentURL = entry.url.deletingLastPathComponent()
            let parent = parents[parentURL] ?? key(for: parentURL)
            parents[parentURL] = parent
            let name = entry.url.lastPathComponent
            return Item(key: DirectoryEntryReader.childPath(parent, name), freeableBytes: entry.freeableBytes)
        }
    }

    /// Item memberships kept, across every item.
    public var membershipCount: Int {
        membershipsByItem.values.reduce(0) { $0 + $1.count }
    }

    public var familyCount: Int {
        families.count
    }

    /// Exact when every item is one this scan recorded with the same size; otherwise the items' sum.
    public func freeableBytes(of items: [Item]) -> FreeableTotal {
        if let known = memo.total(for: items) { return known }
        let total = computeFreeableBytes(of: items)
        memo.store(total, for: items)
        return total
    }

    private func computeFreeableBytes(of items: [Item]) -> FreeableTotal {
        let sum = FreeableTotal.sum(items.map(\.freeableBytes))
        guard items.count > 1 else { return sum }
        let estimate = FreeableTotal(bytes: sum.bytes, isExact: false, isCapped: isCapped)
        guard !isCapped, Set(items.map(\.key)).count == items.count else { return estimate }
        guard items.allSatisfy({ freeableBytesByItem[$0.key] == $0.freeableBytes }) else { return estimate }

        var found = [UInt32](repeating: 0, count: families.count)
        var touched: [Int] = []
        for item in items {
            for membership in membershipsByItem[item.key] ?? [] {
                let index = Int(membership.family)
                if found[index] == 0 { touched.append(index) }
                found[index] += membership.found
            }
        }
        let shared = touched.reduce(Int64(0)) { total, index in
            found[index] >= families[index].memberCount ? total + families[index].sharedBytes : total
        }
        return FreeableTotal(bytes: sum.bytes + shared, isExact: true)
    }
}

/// The last few totals asked of one table, since screens ask again on every render.
private final class Memo: Sendable {
    private static let capacity = 4
    private let entries = Mutex<[(items: [CloneSharing.Item], total: FreeableTotal)]>([])

    func total(for items: [CloneSharing.Item]) -> FreeableTotal? {
        entries.withLock { entries in entries.first { $0.items == items }?.total }
    }

    func store(_ total: FreeableTotal, for items: [CloneSharing.Item]) {
        entries.withLock { entries in
            entries.insert((items, total), at: 0)
            if entries.count > Self.capacity { entries.removeLast() }
        }
    }
}
