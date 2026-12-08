@testable import CruftlessCore
import Foundation
import Testing

@Suite("Per-item freeable estimates")
struct FreeableEstimateTests {
    private static let gigabyte: Int64 = 1_000_000_000

    private static func child(
        _ name: String,
        allocated: Int64,
        freeable: Int64?,
        workspace: DerivedDataWorkspace? = nil
    ) -> ChildEntry {
        ChildEntry(
            id: "loc-\(name)", name: name, url: URL(fileURLWithPath: "/tmp/estimate/\(name)"), reclaimableBytes: allocated,
            staleness: StalenessInfo(lastUsedDate: nil), tier: .regen, consequence: "", workspace: workspace,
            freeableBytes: freeable
        )
    }

    private static func size(_ allocated: Int64, _ freeable: Int64? = nil) -> ItemSize {
        ItemSize(allocatedBytes: allocated, freeableBytes: freeable ?? allocated)
    }

    private static func target(_ id: String, allocated: Int64) -> DeletionTarget {
        .simulatorDelete(udid: id, name: id, isBooted: false, consequence: "", reclaimableBytes: allocated)
    }

    @Test("Without a clone table the combined line is the row minus its items, shown only when it is worth a line")
    func sharedLineThreshold() {
        let items = [Self.size(8 * Self.gigabyte, Self.gigabyte), Self.size(2 * Self.gigabyte)]

        let shared = DetailSizeBreakdown(items: items, locationFreeableBytes: 6 * Self.gigabyte)
        #expect(shared.itemsBytes == 3 * Self.gigabyte)
        #expect(shared.sharedOrUnlistedBytes == 3 * Self.gigabyte)
        #expect(shared.showsSharedOrUnlistedLine)
        #expect(!shared.showsSharedLine)

        let rounding = DetailSizeBreakdown(items: items, locationFreeableBytes: 3 * Self.gigabyte + 999_999)
        #expect(!rounding.showsSharedOrUnlistedLine)
        #expect(rounding.sharedOrUnlistedBytes == 0)

        let restored = DetailSizeBreakdown(items: items, locationFreeableBytes: nil)
        #expect(restored.totalBytes == 3 * Self.gigabyte)
        #expect(!restored.showsSharedOrUnlistedLine)
    }

    @Test("Items freeing more than the row never show a negative shared line")
    func sharedLineNeverNegative() {
        let breakdown = DetailSizeBreakdown(items: [Self.size(5 * Self.gigabyte)], locationFreeableBytes: 4 * Self.gigabyte)
        #expect(breakdown.sharedBetweenItemsBytes == 0)
        #expect(!breakdown.showsSharedLine)
    }

    @Test("The allocated caption needs over 1 GB and over 10% held by clones")
    func allocatedCaptionThreshold() {
        #expect(AllocatedSizeCaption.text(for: ItemSize(allocatedBytes: 23 * Self.gigabyte, freeableBytes: 2 * Self.gigabyte)) != nil)
        // Over 10% but under 1 GB.
        #expect(AllocatedSizeCaption.text(for: ItemSize(allocatedBytes: 2 * Self.gigabyte, freeableBytes: 1_200_000_000)) == nil)
        // Over 1 GB but under 10%.
        #expect(AllocatedSizeCaption.text(for: ItemSize(allocatedBytes: 50 * Self.gigabyte, freeableBytes: 46 * Self.gigabyte)) == nil)
        #expect(AllocatedSizeCaption.text(for: Self.size(30 * Self.gigabyte)) == nil)
        let text = AllocatedSizeCaption.text(for: ItemSize(allocatedBytes: 12 * Self.gigabyte, freeableBytes: 3 * Self.gigabyte))
        #expect(text?.contains("shared with clones") == true)
    }

    @Test("Planning items carries each one's freeable size; a whole-location clear keeps the location figure")
    func plannersCarryFreeable() throws {
        let base = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString, isDirectory: true)
        defer { TestFileSystem.removeDirectoryRecursively(at: base) }
        let root = URL(fileURLWithPath: ProtectedPaths.normalize(base), isDirectory: true)
        let location = CloneFixture.location(id: "estimatePlanners", root: root)
        let children = try ["One", "Two"].map { name in
            let url = root.appendingPathComponent(name, isDirectory: true)
            try FileManager.default.createDirectory(at: url, withIntermediateDirectories: true)
            try Data(repeating: 0x41, count: 4096).write(to: url.appendingPathComponent("blob"))
            return ChildEntry(
                id: "\(location.id)-\(name)", name: name, url: url, reclaimableBytes: 10_000,
                staleness: StalenessInfo(lastUsedDate: nil), tier: .regen, consequence: "", freeableBytes: 1_000
            )
        }

        let batch = try DeletionPlanner.children(children, in: location, context: PlanningContext())
        #expect(batch.items.map(\.reclaimableBytes) == [10_000, 10_000])
        #expect(batch.items.map { batch.expectedFreedBytes(for: $0) } == [1_000, 1_000])
        #expect(batch.expectedFreedBytes == 2_000)

        let single = try DeletionPlanner.child(children[0], in: location, context: PlanningContext())
        #expect(single.expectedFreedBytes == 1_000)
        #expect(single.totalReclaimableBytes == 10_000)

        let whole = DeletionPlan.plannedBatch(batch.items, estimatedFreeableBytes: 5_000)
        #expect(whole.expectedFreedBytes == 5_000)
    }

    @Test("A plan's freeable figures never exceed what its targets hold, and unknown ids are dropped")
    func planClampsFreeable() {
        let device = Self.target("A", allocated: 100)
        let plan = DeletionPlan.plannedBatch(
            [device], estimatedFreeableBytes: 900, freeableBytesByTargetID: [device.id: 500, "elsewhere": 7]
        )
        #expect(plan.freeableBytesByTargetID == [device.id: 100])
        #expect(plan.estimatedFreeableBytes == 100)
    }

    @Test("Without a scan of the location, the settle wait expects the plan's own per-device figures")
    func settleExpectationFallsBackToPlan() async {
        let first = Self.target("A", allocated: 23 * Self.gigabyte)
        let second = Self.target("B", allocated: 23 * Self.gigabyte)
        let plan = DeletionPlan.plannedBatch(
            [first, second],
            affectedLocationIds: ["nowhere"],
            freeableBytesByTargetID: [first.id: 2 * Self.gigabyte, second.id: 3 * Self.gigabyte]
        )

        let expectation = await ScanEngine().spaceSettleExpectation(for: plan)

        #expect(expectation.expectedBytes(for: [first, second]) == 5 * Self.gigabyte)
        #expect(await ScanEngine().spaceSettleExpectation(for: .plannedBatch([])) == .unmeasured)
    }

    @Test("Result estimates what came off: per-item freeable, or the plan's figure when all of it did")
    func resultEstimates() {
        let first = Self.target("A", allocated: 10_000)
        let second = Self.target("B", allocated: 10_000)
        let succeeded = ItemOutcome(target: first, status: .succeeded, freedBytes: 10_000).estimating(1_000)
        let failed = ItemOutcome(target: second, status: .failed(reason: "x"), freedBytes: 0).estimating(1_000)

        #expect(succeeded.estimatedFreeableBytes == 1_000)
        #expect(failed.estimatedFreeableBytes == 0)
        #expect(ItemOutcome(target: first, status: .succeeded, freedBytes: 10_000).estimating(nil).estimatedFreeableBytes == 10_000)

        let partial = DeletionResult(items: [succeeded, failed], planFreeableBytes: 6_000)
        #expect(partial.estimatedFreeableBytes == 1_000)
        #expect(partial.totalFreedBytes == 10_000)

        let whole = DeletionResult(items: [succeeded, succeeded], planFreeableBytes: 6_000)
        #expect(whole.estimatedFreeableBytes == 6_000)

        let estimated = FreedSpaceReport(result: partial, freeBytesBefore: nil, freeBytesAfter: nil, isMeasurable: false)
        #expect(estimated == FreedSpaceReport(result: partial, freeBytesBefore: 1, freeBytesAfter: 1, isMeasurable: false))
        #expect(estimated.bytes == 1_000)
        #expect(estimated.source == .estimated)

        let measured = FreedSpaceReport(result: partial, freeBytesBefore: 1, freeBytesAfter: 50_001, isMeasurable: true)
        #expect(measured.bytes == 10_000)
        #expect(measured.source == .measured)
    }

    @Test("Selections and the orphaned-projects suggestion add up freeable sizes")
    func selectionsSumFreeable() {
        let items = [
            CleanupSelectionItem(id: "a", reclaimableBytes: 10_000, freeableBytes: 1_000, isSelectable: true),
            CleanupSelectionItem(id: "b", reclaimableBytes: 5_000, isSelectable: true)
        ]
        var selection = CleanupSelection()
        selection.selectEligible(in: items)
        #expect(selection.resolution(in: items).freeableBytes == 6_000)

        let missing = "/tmp/estimate/gone.xcodeproj"
        let orphaned = [
            Self.child("A", allocated: 8_000, freeable: 500, workspace: .orphaned(missing)),
            Self.child("B", allocated: 2_000, freeable: nil, workspace: .orphaned(missing))
        ]
        let suggestion = OrphanedProjectsSuggestion(children: orphaned, protectedPaths: .default)
        #expect(suggestion?.reclaimableBytes == 2_500)
    }

    @Test("Gradle's opt-in total adds what each eligible cache entry frees on its own")
    func gradleOptInUsesFreeable() throws {
        let base = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString, isDirectory: true)
        defer { TestFileSystem.removeDirectoryRecursively(at: base) }
        let caches = URL(fileURLWithPath: ProtectedPaths.normalize(base), isDirectory: true)
        let entry = caches.appendingPathComponent("modules-2", isDirectory: true)
        try FileManager.default.createDirectory(at: entry, withIntermediateDirectories: true)
        let child = ChildEntry(
            id: "\(LocationCatalog.gradleCaches.id)-\(ProtectedPaths.normalize(entry))", name: "modules-2", url: entry,
            reclaimableBytes: 9_000, staleness: StalenessInfo(lastUsedDate: nil), tier: .regen, consequence: "",
            freeableBytes: 4_000
        )

        #expect(GradleCacheEntryPolicy.isEligible(child, cacheRoots: [caches]))
        #expect(GradleCacheEntryPolicy.cleanableBytes(in: [child], cacheRoots: [caches]) == 4_000)
    }
}
