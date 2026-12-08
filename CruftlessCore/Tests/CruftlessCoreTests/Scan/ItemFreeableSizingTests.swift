@testable import CruftlessCore
import Foundation
import Testing

@Suite("Per-item freeable sizes")
struct ItemFreeableSizingTests {
    /// `First` and `Second` share one clone family, `Third` holds a file nothing shares.
    private struct SharedFamily {
        let fixture: CloneFixture
        let root: URL
        let single: Int64
        let plain: Int64
    }

    private func makeSharedFamily() throws -> SharedFamily {
        let fixture = try CloneFixture()
        let root = try fixture.folder("Location")
        let original = try fixture.payload("Location/First/original.bin")
        try fixture.clone(original, to: "Location/Second/clone.bin")
        let plain = try fixture.payload("Location/Third/plain.bin")
        return try SharedFamily(
            fixture: fixture,
            root: root,
            single: CloneFixture.allocatedSize(of: original),
            plain: CloneFixture.allocatedSize(of: plain)
        )
    }

    private struct Scanned {
        let engine = ScanEngine()
        var entry: InventoryEntry?
        var children: [ChildEntry] = []
    }

    private func scan(_ location: TrackedLocation) async -> Scanned {
        var scanned = Scanned()
        for await event in await scanned.engine.scan(catalog: [location]) {
            switch event {
            case let .locationScanned(entry): scanned.entry = entry
            case let .locationContents(_, contents): scanned.children = contents.children ?? []
            default: break
            }
        }
        return scanned
    }

    @Test("Detail rows carry what each item frees alone, from the scan's own walk")
    func scannedRowsCarryFreeable() async throws {
        let family = try makeSharedFamily()
        defer { family.fixture.remove() }
        let location = CloneFixture.location(id: "itemFreeable", root: family.root)

        let scanned = await scan(location)
        let (entry, children, engine) = (scanned.entry, scanned.children, scanned.engine)
        let byName = Dictionary(uniqueKeysWithValues: children.map { ($0.name, $0) })

        #expect(byName["First"]?.reclaimableBytes == family.single)
        #expect(byName["First"]?.freeableBytes == 0)
        #expect(byName["Second"]?.reclaimableBytes == family.single)
        #expect(byName["Second"]?.freeableBytes == 0)
        #expect(byName["Third"]?.freeableBytes == family.plain)
        #expect(entry?.freeableBytes == family.single + family.plain)

        let cached = await engine.childSizes(for: location.id)
        #expect(cached["Second"] == ItemSize(allocatedBytes: family.single, freeableBytes: 0))
        #expect(cached["Third"] == ItemSize(allocatedBytes: family.plain, freeableBytes: family.plain))
    }

    @Test("A Detail screen without a clone table adds up to its row through one combined line")
    func detailReconcilesWithRow() async throws {
        let family = try makeSharedFamily()
        defer { family.fixture.remove() }
        let location = CloneFixture.location(id: "itemReconcile", root: family.root)

        let scanned = await scan(location)
        let children = scanned.children
        let row = try #require(scanned.entry)
        let breakdown = DetailSizeBreakdown(items: children.map(\.size), locationFreeableBytes: row.freeableBytes)

        #expect(breakdown.totalBytes == row.freeableBytes)
        #expect(breakdown.sharedOrUnlistedBytes == family.single)
        #expect(!breakdown.showsSharedLine)
        #expect(breakdown.itemsBytes + breakdown.sharedOrUnlistedBytes == row.freeableBytes)
        #expect(children.reduce(0) { $0 + $1.reclaimableBytes } == row.reclaimableBytes)
    }

    @Test("A drill-down that walks for itself sizes each item's freeable too")
    func fallbackWalkCarriesFreeable() throws {
        let fixture = try CloneFixture()
        defer { fixture.remove() }
        let root = try fixture.folder("Location")
        let outside = try fixture.payload("outside.bin")
        try fixture.clone(outside, to: "Location/Cloned/copy.bin")
        let inner = try fixture.payload("Location/Pair/original.bin")
        try fixture.clone(inner, to: "Location/Pair/copy.bin")
        let single = try CloneFixture.allocatedSize(of: inner)

        let children = DrillDownProvider.loadChildren(for: CloneFixture.location(id: "itemFallback", root: root))
        let byName = Dictionary(uniqueKeysWithValues: children.map { ($0.name, $0) })

        #expect(byName["Cloned"]?.reclaimableBytes == single)
        #expect(byName["Cloned"]?.freeableBytes == 0)
        #expect(byName["Pair"]?.reclaimableBytes == single * 2)
        #expect(byName["Pair"]?.freeableBytes == single)
    }

    @Test("Device listings keep each device's allocated and freeable bytes apart")
    func deviceSizesKeepBoth() {
        let byRoot = [
            "/Devices": [
                "/Devices/A": SizeResult(allocatedBytes: 23_000, exclusiveBytes: 2_000, newestMtime: nil),
                "/Devices/B": SizeResult(allocatedBytes: 5_000, newestMtime: nil),
                "/Devices/A/data": SizeResult(allocatedBytes: 1, newestMtime: nil)
            ]
        ]

        let sizes = ScanEngine.immediateChildItemSizes(in: byRoot)

        #expect(sizes == [
            "A": ItemSize(allocatedBytes: 23_000, freeableBytes: 2_000),
            "B": ItemSize(allocatedBytes: 5_000)
        ])
    }

    @Test("An item's freeable size never exceeds what it holds")
    func freeableIsClamped() {
        let child = ChildEntry(
            id: "x", name: "x", url: URL(fileURLWithPath: "/tmp/x"), reclaimableBytes: 100,
            staleness: StalenessInfo(lastUsedDate: nil), tier: .regen, consequence: "", freeableBytes: 500
        )
        #expect(child.freeableBytes == 100)
        #expect(ItemSize(allocatedBytes: 100, freeableBytes: -5).freeableBytes == 0)
        #expect(ItemSize(integerLiteral: 42) == ItemSize(allocatedBytes: 42, freeableBytes: 42))
    }
}
