@testable import CruftlessCore
import Foundation
import Testing

@Suite("Exact freeable for a selection")
struct ExactSelectionFreeableTests {
    /// `A`, `B` and `C` hold the three clones of one file, `A` and `B` the two clones of another, and every item one file of its own.
    struct Families {
        let fixture: CloneFixture
        let root: URL
        let unique: [String: Int64]
        let threeWay: Int64
        let twoWay: Int64

        func freeable(_ names: String...) -> Int64 {
            names.reduce(0) { $0 + (unique[$1] ?? 0) }
        }
    }

    static func makeFamilies() throws -> Families {
        let fixture = try CloneFixture()
        let root = try fixture.folder("Location")
        var unique: [String: Int64] = [:]
        for name in ["A", "B", "C", "D"] {
            unique[name] = try CloneFixture.allocatedSize(of: fixture.payload("Location/\(name)/own.bin"))
        }
        let threeWay = try fixture.payload("Location/A/three.bin")
        try fixture.clone(threeWay, to: "Location/B/three.bin")
        try fixture.clone(threeWay, to: "Location/C/three.bin")
        let twoWay = try fixture.payload("Location/A/two.bin")
        try fixture.clone(twoWay, to: "Location/B/two.bin")
        return try Families(
            fixture: fixture,
            root: root,
            unique: unique,
            threeWay: CloneFixture.allocatedSize(of: threeWay),
            twoWay: CloneFixture.allocatedSize(of: twoWay)
        )
    }

    struct Scanned {
        var entry: InventoryEntry?
        var children: [ChildEntry] = []
        var sharing: CloneSharing?

        func items(_ names: String...) -> [CloneSharing.Item] {
            CloneSharing.items(children.filter { names.contains($0.name) }.map { ($0.url, $0.freeableBytes) })
        }

        func children(_ names: String...) -> [ChildEntry] {
            children.filter { names.contains($0.name) }
        }
    }

    static func collect(_ stream: AsyncStream<ScanEvent>) async -> Scanned {
        var scanned = Scanned()
        for await event in stream {
            switch event {
            case let .locationScanned(entry): scanned.entry = entry
            case let .locationContents(_, contents): scanned.children = contents.children ?? []
            case let .locationCloneSharing(_, sharing): scanned.sharing = sharing
            default: break
            }
        }
        return scanned
    }

    @Test("A selection of mutually cloned items counts every family it holds whole")
    func mutuallyClonedSubsetIsExact() async throws {
        let families = try Self.makeFamilies()
        defer { families.fixture.remove() }
        let location = CloneFixture.location(id: "exactSubset", root: families.root)

        let scanned = await Self.collect(ScanEngine().scan(catalog: [location]))
        let sharing = try #require(scanned.sharing)
        let row = try #require(scanned.entry)

        let three = sharing.freeableBytes(of: scanned.items("A", "B", "C"))
        #expect(three.isExact)
        #expect(three.bytes == families.freeable("A", "B", "C") + families.threeWay + families.twoWay)
        #expect(sharing.freeableBytes(of: scanned.items("A", "B", "C", "D")).bytes == row.freeableBytes)
    }

    @Test("A selection that leaves one family member out counts none of that family's shared bytes")
    func missingMemberCountsNothingShared() async throws {
        let families = try Self.makeFamilies()
        defer { families.fixture.remove() }
        let location = CloneFixture.location(id: "exactMissing", root: families.root)

        let scanned = await Self.collect(ScanEngine().scan(catalog: [location]))
        let sharing = try #require(scanned.sharing)

        let pair = sharing.freeableBytes(of: scanned.items("A", "B"))
        #expect(pair.isExact)
        #expect(pair.bytes == families.freeable("A", "B") + families.twoWay)

        let apart = sharing.freeableBytes(of: scanned.items("A", "C"))
        #expect(apart.isExact)
        #expect(apart.bytes == families.freeable("A", "C"))
    }

    @Test("A rescan's table replaces the full scan's, so family sizes from the two never mix")
    func rescanReplacesTable() async throws {
        let families = try Self.makeFamilies()
        defer { families.fixture.remove() }
        let location = CloneFixture.location(id: "exactRescan", root: families.root)
        let engine = ScanEngine()

        let first = await Self.collect(engine.scan(catalog: [location]))
        let before = try #require(first.sharing).freeableBytes(of: first.items("A", "B"))
        #expect(before.bytes == families.freeable("A", "B") + families.twoWay)

        TestFileSystem.removeFile(at: families.root.appendingPathComponent("C/three.bin"))
        let second = await Self.collect(engine.rescan(locationIds: [location.id], catalog: [location]))
        let after = try #require(second.sharing).freeableBytes(of: second.items("A", "B"))

        #expect(after.isExact)
        #expect(after.bytes == families.freeable("A", "B") + families.twoWay + families.threeWay)
    }

    @Test("A table over the cap is dropped and selections fall back to the estimate, saying why")
    func cappedTableFallsBack() throws {
        let families = try Self.makeFamilies()
        defer { families.fixture.remove() }
        let breakdown = DirectoryWalker.walkWithChildren(
            url: families.root,
            inodeSet: InodeSet(),
            recordingDepth: 1,
            keepingCloneFamilies: true
        )
        let accumulator = try #require(breakdown.accumulator)
        let sharing = CloneSharing.build(
            openFamiliesByPath: breakdown.openCloneFamilies,
            sizes: breakdown.sizes,
            roots: [(ProtectedPaths.normalize(families.root), breakdown.total)],
            location: accumulator,
            maximumMemberships: 1
        )
        let items = CloneSharing.items(["A", "B"].map { (families.root.appendingPathComponent($0), families.unique[$0] ?? 0) })

        #expect(sharing.isCapped)
        let total = sharing.freeableBytes(of: items)
        #expect(!total.isExact)
        #expect(total.isCapped)
        #expect(total.bytes == families.freeable("A", "B"))
    }

    @Test("Detail splits shared clone space from space no listed item holds, and still sums to the row")
    func detailSplitsSharedFromUnlisted() async throws {
        let families = try Self.makeFamilies()
        defer { families.fixture.remove() }
        let location = CloneFixture.location(id: "exactSplit", root: families.root)

        let scanned = await Self.collect(ScanEngine().scan(catalog: [location]))
        let sharing = try #require(scanned.sharing)
        let row = try #require(scanned.entry)
        // `D` stands in for an item the screen does not list.
        let listed = scanned.children("A", "B", "C")
        let breakdown = DetailSizeBreakdown(
            items: listed.map(\.size),
            locationFreeableBytes: row.freeableBytes,
            listedFreeable: sharing.freeableBytes(of: scanned.items("A", "B", "C"))
        )

        #expect(breakdown.sharedBetweenItemsBytes == families.threeWay + families.twoWay)
        #expect(breakdown.unlistedBytes == families.freeable("D"))
        #expect(breakdown.sharedOrUnlistedBytes == 0)
        #expect(breakdown.itemsBytes + breakdown.sharedBetweenItemsBytes + breakdown.unlistedBytes == row.freeableBytes)
    }

    @Test("Items whose sizes did not come from the table's scan get the estimate")
    func foreignSizesFallBack() async throws {
        let families = try Self.makeFamilies()
        defer { families.fixture.remove() }
        let location = CloneFixture.location(id: "exactForeign", root: families.root)

        let scanned = await Self.collect(ScanEngine().scan(catalog: [location]))
        let sharing = try #require(scanned.sharing)
        let stale = scanned.items("A", "B").map { CloneSharing.Item(key: $0.key, freeableBytes: $0.freeableBytes + 4096) }

        #expect(!sharing.freeableBytes(of: stale).isExact)
    }

    @Test("Roots listed as items complete the families split between them")
    func rootsAsItems() throws {
        let fixture = try CloneFixture()
        defer { fixture.remove() }
        let original = try fixture.payload("First/build/out.bin")
        try fixture.clone(original, to: "Second/build/out.bin")
        let roots = [fixture.base.appendingPathComponent("First/build"), fixture.base.appendingPathComponent("Second/build")]
        let location = TrackedLocation(
            id: "exactRoots",
            title: "exactRoots",
            icon: .symbol("folder"),
            tier: .regen,
            hasDrillDown: true,
            stalenessSource: .topLevelMtime,
            resolveRoots: { roots }
        )

        let walk = ScanEngine.walkRoots(location, roots, inodeSet: InodeSet())
        let sharing = try #require(walk.cloneSharing)
        let items = CloneSharing.items(zip(roots, walk.rootSizes).map { ($0, $1.freeableBytes) })

        let total = sharing.freeableBytes(of: items)
        #expect(total.isExact)
        #expect(total.bytes == walk.totalFreeable)
        #expect(try total.bytes == CloneFixture.allocatedSize(of: original))
    }
}
