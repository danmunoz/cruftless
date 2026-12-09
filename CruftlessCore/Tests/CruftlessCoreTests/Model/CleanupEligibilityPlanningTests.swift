import CruftlessCore
import Foundation
import Testing

@Suite("Cleanup eligibility verbs against the planner")
struct CleanupEligibilityPlanningTests {
    private func plannedVerb(_ plan: DeletionPlan) -> CleanupEligibility.Verb? {
        switch plan.items.first {
        case .simulatorErase: .erase
        case .simulatorDelete, .xctestSimulatorDelete: .delete
        default: nil
        }
    }

    @Test("Every selectable simulator row plans the target its verb names")
    func deviceVerbMatchesPlannedTarget() throws {
        let generation = UUID()
        let devices = [
            EligibilityFixture.device("F0000000-0000-0000-0000-000000000001", toolchainGeneration: generation),
            EligibilityFixture.device("F0000000-0000-0000-0000-000000000002", state: .booted,
                                      toolchainGeneration: generation),
            EligibilityFixture.device("F0000000-0000-0000-0000-000000000003", availability: .missing,
                                      toolchainGeneration: generation),
            EligibilityFixture.device("F0000000-0000-0000-0000-000000000004", availability: .missing, state: .booted,
                                      toolchainGeneration: generation),
            EligibilityFixture.device("F0000000-0000-0000-0000-000000000005",
                                      availability: .installedUnavailable("Needs a newer Xcode."),
                                      toolchainGeneration: generation),
            EligibilityFixture.device("F0000000-0000-0000-0000-000000000006", availability: .unknown("No answer."),
                                      toolchainGeneration: generation)
        ]
        let rows = CleanupEligibility.rows(
            for: LocationCatalog.simulatorDevices,
            contents: .devices(devices, sizes: [:]),
            protectedPaths: .default
        )
        let selectable = rows.filter(\.item.isSelectable)
        #expect(selectable.count == 5)

        for row in selectable {
            guard case let .device(device) = row.action else {
                Issue.record("\(row.id) is not a device row")
                continue
            }
            let plan = try DeletionPlanner.simulatorDevices([(device, row.item.size)], context: PlanningContext())
            #expect(plannedVerb(plan) == row.verb, "\(row.id)")
            #expect(device.isUnavailable == (row.verb == .delete), "\(row.id)")
        }
    }
}
