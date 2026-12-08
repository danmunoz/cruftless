@testable import CruftlessCore
import Foundation
import Testing

@Suite("The settle wait and an exact selection figure")
struct ExactSelectionSettleTests {
    private static let gigabyte: Int64 = 1_000_000_000

    private static func devices(_ count: Int) -> [DeletionTarget] {
        (1 ... count).map {
            .simulatorDelete(udid: "D\($0)", name: "Test \($0)", isBooted: false, consequence: "", reclaimableBytes: 23 * gigabyte)
        }
    }

    @Test("The settle wait expects the exact figure once every device in it succeeded")
    func settleUsesExactFigure() {
        let targets = Self.devices(3)
        let expectation = SpaceSettleExpectation(
            exclusiveBytesByTargetID: Dictionary(uniqueKeysWithValues: targets.map { ($0.id, Self.gigabyte / 10) }),
            exactSelection: .init(targetIDs: Set(targets.map(\.id)), freeableBytes: 20 * Self.gigabyte)
        )

        #expect(expectation.expectedBytes(for: targets) == 20 * Self.gigabyte)
        #expect(expectation.expectedBytes(for: Array(targets.prefix(2))) == 2 * Self.gigabyte / 10)
    }

    @Test("The engine hands an exact device plan's figure to the settle wait")
    func engineForwardsExactFigure() async {
        let targets = Self.devices(2)
        let plan = DeletionPlan.plannedBatch(
            targets,
            affectedLocationIds: [LocationCatalog.xctestDevices.id],
            estimatedFreeableBytes: 30 * Self.gigabyte,
            freeableBasis: .exact,
            freeableBytesByTargetID: Dictionary(uniqueKeysWithValues: targets.map { ($0.id, Self.gigabyte) })
        )

        let expectation = await ScanEngine().spaceSettleExpectation(for: plan)

        #expect(expectation.exactSelection == .init(targetIDs: Set(targets.map(\.id)), freeableBytes: 30 * Self.gigabyte))
        #expect(expectation.expectedBytes(for: targets) == 30 * Self.gigabyte)
    }
}
