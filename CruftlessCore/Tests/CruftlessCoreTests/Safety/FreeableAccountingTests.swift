@testable import CruftlessCore
import CruftlessFixtures
import Darwin
import Foundation
import Testing

@Suite("Freeable sizes in plans and results")
struct FreeableAccountingTests {
    private struct Fixture {
        let base: URL
        let root: URL
        let entry: InventoryEntry
        let allocated: Int64
    }

    /// A location whose one root is mostly clones of files elsewhere: little of it is freeable.
    private func makeFixture(freeable: Int64 = 0) throws -> Fixture {
        let base = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString, isDirectory: true)
        let root = base.appendingPathComponent("DerivedData", isDirectory: true)
        try FileManager.default.createDirectory(at: root, withIntermediateDirectories: true)
        for index in 0 ..< 8 {
            try Data(repeating: 0x41, count: 100_000).write(to: root.appendingPathComponent("payload\(index).bin"))
        }
        let allocated = DirectoryWalker.walk(url: root, inodeSet: InodeSet()).allocatedBytes
        let location = TrackedLocation(
            id: "freeableFixture",
            title: "Freeable fixture",
            icon: .symbol("folder"),
            tier: .regen,
            hasDrillDown: false,
            stalenessSource: .topLevelMtime,
            resolveRoots: { [root] }
        )
        let entry = InventoryEntry.sized(
            location: location,
            reclaimableBytes: allocated,
            staleness: StalenessInfo(lastUsedDate: nil),
            roots: [RootSize(url: root, allocatedBytes: allocated, freeableBytes: freeable)],
            freeableBytes: freeable
        )
        return Fixture(base: base, root: root, entry: entry, allocated: allocated)
    }

    @Test("A whole-location plan keeps allocated bytes on its targets and shows freeable in Review")
    func wholeLocationKeepsAllocatedTargets() throws {
        let fixture = try makeFixture(freeable: 100_000)
        defer { TestFileSystem.removeDirectoryRecursively(at: fixture.base) }

        let plan = try DeletionPlanner.wholeLocation(fixture.entry, context: PlanningContext())
        let target = try #require(plan.items.first)

        #expect(target.reclaimableBytes == fixture.allocated)
        #expect(plan.totalReclaimableBytes == fixture.allocated)
        #expect(plan.expectedFreedBytes == 100_000)
        #expect(plan.expectedFreedBytes(for: target) == 100_000)
    }

    @Test("A row with nothing freeable still holds data and keeps Clear All")
    func zeroFreeableRowKeepsClearAll() throws {
        let fixture = try makeFixture(freeable: 0)
        defer { TestFileSystem.removeDirectoryRecursively(at: fixture.base) }
        let inventory = Inventory(entries: [fixture.entry], capacity: PreviewFixtures.sampleCapacity)

        #expect(fixture.entry.freeableBytes == 0)
        #expect(fixture.entry.canClearWholeLocation)
        #expect(inventory.sizedRows.map(\.id) == [fixture.entry.id])
        #expect(inventory.zeroOrUnavailableRows.isEmpty)
        #expect(try !DeletionPlanner.wholeLocation(fixture.entry, context: PlanningContext()).isEmpty)
    }

    @Test("A partial failure compares allocated planned bytes with allocated survivors, whatever the freeable estimate")
    func partialFailureStaysAllocated() async throws {
        let fixture = try makeFixture(freeable: 0)
        let locked = fixture.root.appendingPathComponent("payload7.bin").path(percentEncoded: false)
        defer { TestFileSystem.removeDirectoryRecursively(at: fixture.base) }
        defer { _ = chflags(locked, 0) }

        let plan = try DeletionPlanner.wholeLocation(fixture.entry, context: PlanningContext())
        #expect(chflags(locked, UInt32(UF_IMMUTABLE)) == 0)

        let result = await DeletionExecutor(simulatorExecutor: MockSimulatorExecutor()).execute(plan)
        let outcome = try #require(result.items.first)
        let remaining = DirectoryWalker.walk(url: fixture.root, inodeSet: InodeSet()).allocatedBytes

        #expect(remaining > 0)
        #expect(outcome.status.isPartialFailure)
        #expect(outcome.freedBytes == fixture.allocated - remaining)
    }

    @Test("Result leads with the measured change in free space, capped at what the plan held")
    func headlineUsesMeasuredDelta() {
        let result = Self.result(itemBytes: 23_000_000_000, count: 12)

        let measured = FreedSpaceReport(
            result: result, freeBytesBefore: 10_000_000_000, freeBytesAfter: 50_000_000_000, isMeasurable: true
        )
        #expect(measured.bytes == 40_000_000_000)
        #expect(measured.source == .measured)

        let noisy = FreedSpaceReport(
            result: Self.result(itemBytes: 4_000_000_000, count: 1),
            freeBytesBefore: 10_000_000_000, freeBytesAfter: 30_000_000_000, isMeasurable: true
        )
        #expect(noisy.bytes == 4_000_000_000)

        let shrank = FreedSpaceReport(
            result: result, freeBytesBefore: 10_000_000_000, freeBytesAfter: 9_000_000_000, isMeasurable: true
        )
        #expect(shrank.bytes == 0)
        #expect(shrank.source == .measured)
    }

    @Test("Result falls back to the plan's estimate when free space cannot see the plan")
    func headlineFallsBackToEstimate() {
        let result = Self.result(itemBytes: 2_300_000_000, count: 1)

        let otherVolume = FreedSpaceReport(
            result: result, freeBytesBefore: 10_000_000_000, freeBytesAfter: 10_000_000_000, isMeasurable: false
        )
        #expect(otherVolume.bytes == 2_300_000_000)
        #expect(otherVolume.source == .estimated)

        let unread = FreedSpaceReport(result: result, freeBytesBefore: 0, freeBytesAfter: 0, isMeasurable: true)
        #expect(unread.source == .estimated)

        let missing = FreedSpaceReport(result: result, freeBytesBefore: nil, freeBytesAfter: nil, isMeasurable: true)
        #expect(missing.source == .estimated)
    }

    @Test("Targets in the startup container are measurable; another mount is not")
    func measurabilityFollowsTheVolume() throws {
        let fixture = try makeFixture()
        defer { TestFileSystem.removeDirectoryRecursively(at: fixture.base) }

        #expect(try FreedSpaceReport.isMeasurable(DeletionPlanner.wholeLocation(fixture.entry, context: PlanningContext())))
        #expect(FreedSpaceReport.sharesStartupContainer(fixture.root))
        #expect(FreedSpaceReport.sharesStartupContainer(URL(fileURLWithPath: "/System/Volumes/Data/private")))
        #expect(!FreedSpaceReport.sharesStartupContainer(URL(fileURLWithPath: "/dev/null")))
    }

    private static func result(itemBytes: Int64, count: Int) -> DeletionResult {
        DeletionResult(items: (1 ... count).map { index in
            ItemOutcome(
                target: .simulatorDelete(
                    udid: "D-\(index)", name: "Device \(index)", isBooted: false, consequence: "", reclaimableBytes: itemBytes
                ),
                status: .succeeded,
                freedBytes: itemBytes
            )
        })
    }
}
