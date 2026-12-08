@testable import CruftlessCore
import Foundation
import Testing

@Suite("Freeable sizes from walks outside the scan")
struct OwnWalkFreeableTests {
    @Test("Simulator bloat cloned from outside the device frees nothing, though it holds its blocks")
    func bloatCloneOfOutsideFile() throws {
        let fixture = try CloneFixture()
        defer { fixture.remove() }
        let udid = UUID().uuidString
        let deviceDirectory = try fixture.folder(udid)
        let source = try fixture.payload("outside.bin")
        try fixture.clone(source, to: "\(udid)/data/tmp/clone.bin")
        try fixture.payload("\(udid)/data/Library/Caches/own.bin")
        let single = try CloneFixture.allocatedSize(of: source)
        let device = SimDevice(
            udid: udid, name: "iPhone", runtime: "", state: .shutdown, lastUsedAt: nil, deviceDirectory: deviceDirectory
        )

        let bloat = Dictionary(uniqueKeysWithValues: KnownBloat.scanBloat(for: device, inodeSet: InodeSet()).map { ($0.relativePath, $0) })
        #expect(bloat["tmp"]?.allocatedBytes == single)
        #expect(bloat["tmp"]?.freeableBytes == 0)
        #expect(bloat["Library/Caches"]?.freeableBytes == single)

        let plan = try KnownBloat.createBloatDeletionPlan(for: device)
        #expect(plan.totalReclaimableBytes == single * 2)
        #expect(plan.expectedFreedBytes == single)
        #expect(plan.confirmLabel == "Clear \(ByteFormatter.format(single))")
    }

    @Test("An app footprint folder measures its allocated and freeable bytes in one walk")
    func footprintMeasuredSize() throws {
        let fixture = try CloneFixture()
        defer { fixture.remove() }
        let folder = try fixture.folder("Footprint")
        let source = try fixture.payload("outside.bin")
        try fixture.clone(source, to: "Footprint/clone.bin")
        try fixture.payload("Footprint/own.bin")
        let single = try CloneFixture.allocatedSize(of: source)

        #expect(AppFootprintPlanning.measuredSize(folder) == ItemSize(allocatedBytes: single * 2, freeableBytes: single))
    }

    @Test("Android's unclassified row is what the roots hold beyond the listed rows, freeable included")
    func androidRemainder() {
        let root = URL(fileURLWithPath: "/tmp/avd")
        let rows = [
            ChildEntry(
                id: "androidAVDs-a", name: "a", url: root.appendingPathComponent("a.avd"), reclaimableBytes: 6_000,
                staleness: StalenessInfo(lastUsedDate: nil), tier: .info, consequence: "", freeableBytes: 1_000
            )
        ]

        let rest = DrillDownProvider.remainder(
            of: [RootSize(url: root, allocatedBytes: 10_000, freeableBytes: 4_000)], after: rows
        )
        #expect(rest == ItemSize(allocatedBytes: 4_000, freeableBytes: 3_000))

        let overlapping = DrillDownProvider.remainder(
            of: [RootSize(url: root, allocatedBytes: 10_000, freeableBytes: 500)], after: rows
        )
        #expect(overlapping == ItemSize(allocatedBytes: 4_000, freeableBytes: 0))

        let entries = DrillDownProvider.androidAVDs(
            in: [], rootSizes: [RootSize(url: root, allocatedBytes: 10_000, freeableBytes: 4_000)]
        )
        #expect(entries.map(\.size) == [ItemSize(allocatedBytes: 10_000, freeableBytes: 4_000)])
    }
}
