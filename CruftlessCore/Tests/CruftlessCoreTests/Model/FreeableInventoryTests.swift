import CruftlessCore
import Foundation
import Testing

@Suite("Freeable sizes in the inventory")
struct FreeableInventoryTests {
    private let capacity = VolumeCapacity(totalBytes: 1_000_000, freeBytes: 400_000, purgeableBytes: 0, usedBytes: 600_000)

    private func sized(
        _ location: TrackedLocation,
        allocated: Int64,
        freeable: Int64?,
        eligible: Int64? = nil
    ) -> InventoryEntry {
        .sized(
            location: location,
            reclaimableBytes: allocated,
            staleness: StalenessInfo(lastUsedDate: nil),
            roots: [RootSize(url: URL(fileURLWithPath: "/tmp/\(location.id)"), allocatedBytes: allocated, freeableBytes: freeable)],
            eligibleCleanupBytes: eligible,
            freeableBytes: freeable
        )
    }

    @Test("Rows sort by what clearing them frees, not by what they hold")
    func sortsByFreeable() {
        let clones = sized(LocationCatalog.xctestDevices, allocated: 300_000, freeable: 40000)
        let plain = sized(LocationCatalog.archives, allocated: 50000, freeable: 50000)
        let empty = sized(LocationCatalog.derivedData, allocated: 120_000, freeable: 0)

        let ordered = Inventory(entries: [clones, empty, plain], capacity: capacity).entries.map(\.id)

        #expect(ordered == [LocationCatalog.archives.id, LocationCatalog.xctestDevices.id, LocationCatalog.derivedData.id])
    }

    @Test("The header sums freeable bytes of what can be cleaned")
    func headerSumsFreeable() {
        let inventory = Inventory(
            entries: [
                sized(LocationCatalog.derivedData, allocated: 300_000, freeable: 40000),
                sized(LocationCatalog.previewsCache, allocated: 10000, freeable: nil)
            ],
            capacity: capacity
        )

        #expect(inventory.reclaimableBytes == 310_000)
        #expect(inventory.cleanableBytes == 50000)
    }

    @Test("An eligible subset counts only the freeable bytes it cannot leave behind")
    func eligibleSubsetIsAFloor() {
        let partly = sized(LocationCatalog.xctestDevices, allocated: 276_000, freeable: 40000, eligible: 253_000)
        let none = sized(LocationCatalog.xctestDevices, allocated: 276_000, freeable: 40000, eligible: 23000)
        let all = sized(LocationCatalog.xctestDevices, allocated: 276_000, freeable: 40000, eligible: 276_000)

        #expect(partly.eligibleFreeableBytes == 17000)
        #expect(none.eligibleFreeableBytes == 0)
        #expect(all.eligibleFreeableBytes == 40000)
    }

    @Test("A freeable size is never above the allocated one, and unknown means allocated")
    func freeableIsBounded() {
        #expect(sized(LocationCatalog.derivedData, allocated: 100, freeable: 500).freeableBytes == 100)
        #expect(sized(LocationCatalog.derivedData, allocated: 100, freeable: nil).freeableBytes == 100)
        #expect(RootSize(url: URL(fileURLWithPath: "/tmp/x"), allocatedBytes: 100, freeableBytes: -5).freeableBytes == 0)
    }

    @Test("A running scan's total counts freeable bytes")
    func scanProgressCountsFreeable() {
        var progress = ScanProgress()
        progress.plan([LocationCatalog.derivedData])
        progress.record(sized(LocationCatalog.derivedData, allocated: 300_000, freeable: 40000))

        #expect(progress.cleanableBytes == 40000)
    }

    @Test("A snapshot keeps freeable sizes for the row and each root")
    func snapshotRoundTripsFreeable() throws {
        let original = Inventory(
            entries: [sized(LocationCatalog.derivedData, allocated: 300_000, freeable: 40000)],
            capacity: capacity,
            scannedAt: Date(timeIntervalSince1970: 1_000_000)
        )
        let encoder = JSONEncoder()
        encoder.dateEncodingStrategy = .iso8601
        let decoder = JSONDecoder()
        decoder.dateDecodingStrategy = .iso8601

        let data = try encoder.encode(InventorySnapshot(original))
        let snapshot = try decoder.decode(InventorySnapshot.self, from: data)
        let entry = try #require(snapshot.inventory(capacity: capacity)?.entries.first)

        #expect(snapshot.version == 6)
        #expect(entry.reclaimableBytes == 300_000)
        #expect(entry.freeableBytes == 40000)
        #expect(entry.roots.map(\.freeableBytes) == [40000])
    }

    @Test("A version five snapshot restores with its allocated sizes as the freeable ones")
    func versionFiveRestoresAllocated() throws {
        let json = """
        {
          "version": 5,
          "scannedAt": "2026-01-01T00:00:00Z",
          "sizesAreUpperBound": true,
          "optInReclaimableBytes": 0,
          "rows": [
            {"locationId": "derivedData", "kind": {"sized": {"bytes": 300000, "eligibleCleanupBytes": 300000}},
             "lastUsedDate": null, "roots": [{"path": "/tmp/derived", "allocatedBytes": 300000}]}
          ]
        }
        """
        let decoder = JSONDecoder()
        decoder.dateDecodingStrategy = .iso8601

        let restored = try #require(try decoder.decode(InventorySnapshot.self, from: Data(json.utf8)).inventory(capacity: capacity))
        let entry = try #require(restored.entries.first)

        #expect(entry.reclaimableBytes == 300_000)
        #expect(entry.freeableBytes == 300_000)
        #expect(entry.roots.map(\.freeableBytes) == [300_000])
        #expect(restored.cleanableBytes == 300_000)
    }
}
