@testable import CruftlessCore
import Foundation
import Testing

@Suite("Exact selection figures in planning and selection")
struct ExactSelectionPlanningTests {
    private static let gigabyte: Int64 = 1_000_000_000

    @Test("A selection plan carries the exact figure and drops the estimate basis")
    func plannerUsesExactFigure() async throws {
        let families = try ExactSelectionFreeableTests.makeFamilies()
        defer { families.fixture.remove() }
        let location = CloneFixture.location(id: "exactPlan", root: families.root)
        let scanned = await ExactSelectionFreeableTests.collect(ScanEngine().scan(catalog: [location]))
        let sharing = try #require(scanned.sharing)

        let plan = try DeletionPlanner.children(
            scanned.children("A", "B", "C"),
            in: location,
            context: PlanningContext(cloneSharing: [location.id: sharing])
        )

        #expect(plan.freeableBasis == .exact)
        #expect(plan.expectedFreedBytes == families.freeable("A", "B", "C") + families.threeWay + families.twoWay)
        #expect(plan.items.allSatisfy { $0.reclaimableBytes > 0 })
    }

    @Test("Without a table, or with a capped one, a selection plan is an item sum and says which")
    func plannerFallsBack() async throws {
        let families = try ExactSelectionFreeableTests.makeFamilies()
        defer { families.fixture.remove() }
        let location = CloneFixture.location(id: "exactPlanFallback", root: families.root)
        let scanned = await ExactSelectionFreeableTests.collect(ScanEngine().scan(catalog: [location]))
        let children = scanned.children("A", "B", "C")

        let unknown = try DeletionPlanner.children(children, in: location, context: PlanningContext())
        #expect(unknown.freeableBasis == .itemSum)
        #expect(unknown.expectedFreedBytes == families.freeable("A", "B", "C"))

        let cappedContext = PlanningContext(cloneSharing: [location.id: .capped])
        let capped = try DeletionPlanner.children(children, in: location, context: cappedContext)
        #expect(capped.freeableBasis == .cappedItemSum)
        #expect(capped.expectedFreedBytes == families.freeable("A", "B", "C"))
        // The set of things deleted never depends on the table.
        #expect(capped.items == unknown.items)
    }

    @Test("A single item knows exactly what it frees")
    func singleItemIsExact() {
        let target = DeletionTarget.simulatorDelete(
            udid: "ONE",
            name: "One",
            isBooted: false,
            consequence: "",
            reclaimableBytes: 9 * Self.gigabyte
        )
        let plan = DeletionPlan.plannedSingle(target, freeableBytes: Self.gigabyte)
        #expect(plan.isFreeableExact)
        #expect(plan.expectedFreedBytes == Self.gigabyte)
    }

    @Test("A selection's footer total is exact with a matching table and an estimate otherwise")
    func selectionResolution() {
        let items = ["/x/A", "/x/B", "/x/C"].map {
            CleanupSelectionItem(
                id: $0,
                reclaimableBytes: 10 * Self.gigabyte,
                freeableBytes: Self.gigabyte,
                isSelectable: true,
                sharingKey: $0
            )
        }
        let sharing = CloneSharing(
            families: [(items: ["/x/A", "/x/B"], sharedBytes: 5 * Self.gigabyte)],
            freeableBytesByItem: Dictionary(uniqueKeysWithValues: items.map { ($0.sharingKey ?? "", Self.gigabyte) })
        )
        let both = CleanupSelection(selectedIDs: ["/x/A", "/x/B"])
        let exact = both.resolution(in: items, sharing: sharing)
        #expect(exact.freeable.isExact)
        #expect(exact.freeableBytes == 7 * Self.gigabyte)

        let estimate = both.resolution(in: items)
        #expect(!estimate.freeable.isExact)
        #expect(estimate.freeableBytes == 2 * Self.gigabyte)

        let capped = both.resolution(in: items, sharing: .capped)
        #expect(capped.freeable.isCapped)

        #expect(CleanupSelection(selectedIDs: ["/x/A"]).resolution(in: items).freeable.isExact)
    }
}
