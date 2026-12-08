@testable import CruftlessCore
import Foundation
import Testing

@Suite("Path deletes inside a simulator settle window")
struct PathDeleteSettleTests {
    private static let baseline: Int64 = 100_000_000_000
    private static let deviceExclusive: Int64 = 1_000_000

    private static func device(_ index: Int) -> DeletionTarget {
        .simulatorDelete(
            udid: "DEVICE-\(index)", name: "Test device \(index)", isBooted: false, consequence: "", reclaimableBytes: 23_000_000
        )
    }

    @Test("Space a path delete frees between two simulator deletes is not counted as simulator space arriving")
    func pathDeleteDoesNotInflateArrival() async throws {
        let fixture = try CloneFixture()
        defer { fixture.remove() }
        let root = try fixture.folder("Location")
        try fixture.payload("Location/Folder/blob.bin", size: 4 * CloneFixture.payloadSize)
        let location = CloneFixture.location(id: "settlePath", root: root)
        let child = try #require(DrillDownProvider.loadChildren(for: location).first)
        let pathPlan = try DeletionPlanner.children([child], in: location, context: PlanningContext())
        let path = try #require(pathPlan.items.first)
        let pathBytes = path.reclaimableBytes
        #expect(pathBytes > 2 * Self.deviceExclusive)

        let first = Self.device(1)
        let last = Self.device(2)
        let plan = DeletionPlan.plannedBatch([first, path, last])
        let expectation = SpaceSettleExpectation(
            exclusiveBytesByTargetID: [first.id: Self.deviceExclusive, last.id: Self.deviceExclusive]
        )
        let held = 10
        // Baseline, then around the path delete, then the path's space alone for a while before the devices' arrives.
        let capacity = ScriptedCapacity(
            [Self.baseline, Self.baseline, Self.baseline + pathBytes]
                + Array(repeating: Self.baseline + pathBytes, count: held)
                + [Self.baseline + pathBytes + 2 * Self.deviceExclusive]
        )
        let executor = DeletionExecutor.testExecutor(
            simulatorExecutor: MockSimulatorExecutor(),
            capacitySampler: { capacity.next() }
        )

        let result = await executor.execute(plan, settleExpectation: expectation)

        #expect(result.allSucceeded)
        #expect(!FileManager.default.fileExists(atPath: child.url.path))
        #expect(result.spaceSettle == .settled)
        // Counting the path's space would have settled on the first quiet window, long before the devices' space came back.
        #expect(capacity.samplesTaken == 3 + held + 1)
    }

    @Test("The baseline absorbs a path delete's space, never more than the path held")
    func absorbIsCapped() {
        var settle = PlanSettle(lastIndex: 2, baselineFreeBytes: 1_000)
        #expect(settle.isOpen)

        settle.absorbPathDelete(freeBefore: 1_000, freeAfter: 9_000, held: 3_000)
        #expect(settle.baselineFreeBytes == 4_000)

        settle.absorbPathDelete(freeBefore: 9_000, freeAfter: 8_000, held: 3_000)
        #expect(settle.baselineFreeBytes == 4_000)

        settle.hasRun = true
        #expect(!settle.isOpen)
        #expect(!PlanSettle(lastIndex: 0).isOpen)
    }
}
