import CruftlessCore
import Foundation
import Testing

@Suite("Agent staging gate order")
struct AgentStagingGateOrderTests {
    private typealias Fixture = StagingSnapshotFixture

    @Test("Gates apply in a fixed order: each refusal surfaces only once every earlier gate passes")
    func gateOrder() {
        let devices = LocationCatalog.simulatorDevices
        let title = devices.title
        let missing = EligibilityFixture.device("B0000000-0000-0000-0000-000000000001", availability: .missing)
        let working = EligibilityFixture.device("B0000000-0000-0000-0000-000000000002")
        let blocked = Fixture.entry(devices, accessNeed: Fixture.accessNeed)

        var snapshot = Fixture()
        snapshot.isSetupPending = true
        snapshot.isUninstallInProgress = true
        snapshot.isDeleting = true
        snapshot.openAgentRequestWait = .reviewingNow
        snapshot.hasOpenCleanupFlow = true
        snapshot.activeLocations = []
        snapshot.scanFailures[devices.id] = "Unreadable."
        snapshot.pendingScans = [devices.id]
        var request = AgentStagingRequest(locationId: "nowhere", scope: .all)

        typealias Step = (fix: (inout Fixture, inout AgentStagingRequest) -> Void, next: DeletionPlanningError?)
        let steps: [Step] = [
            ({ snapshot, _ in snapshot.isSetupPending = false }, .uninstallInProgress),
            ({ snapshot, _ in snapshot.isUninstallInProgress = false }, .deletionInProgress),
            ({ snapshot, _ in snapshot.isDeleting = false }, .agentRequestOpen(.reviewingNow)),
            ({ snapshot, _ in snapshot.openAgentRequestWait = nil }, .cleanupFlowOpen),
            ({ snapshot, _ in snapshot.hasOpenCleanupFlow = false }, .unknownLocation(id: "nowhere")),
            ({ _, request in request = AgentStagingRequest(locationId: devices.id, scope: .all) },
             .locationNotActive(title: title)),
            ({ snapshot, _ in snapshot.activeLocations = LocationCatalog.all }, .simulatorLocation(title: title)),
            ({ _, request in request = AgentStagingRequest(locationId: devices.id, scope: .selector(.unavailable)) },
             .notScanned(title: title)),
            ({ snapshot, _ in snapshot.inventory = Inventory(entries: [blocked], capacity: Fixture.capacity) },
             .measuredLastSession(title: title)),
            ({ snapshot, _ in snapshot.measured = [devices.id] }, .needsAccess(title: title, need: Fixture.accessNeed)),
            ({ snapshot, _ in
                snapshot.inventory = Inventory(
                    entries: [.unavailable(location: devices, reason: "simctl is missing.")],
                    capacity: Fixture.capacity
                )
            }, .unavailable(title: title, reason: "simctl is missing.")),
            ({ snapshot, _ in snapshot.inventory = Inventory(entries: [Fixture.entry(devices)], capacity: Fixture.capacity) },
             .unavailable(title: title, reason: "Unreadable.")),
            ({ snapshot, _ in snapshot.scanFailures = [:] }, .scanPending(title: title)),
            ({ snapshot, _ in snapshot.pendingScans = [] }, .noListing(title: title)),
            ({ snapshot, _ in snapshot.listings[devices.id] = .unavailable("Listing failed.") },
             .unavailable(title: title, reason: "Listing failed.")),
            ({ snapshot, _ in snapshot.listings[devices.id] = .devices([working], sizes: [:]) }, .nothingToPlan(title: title)),
            ({ snapshot, _ in snapshot.listings[devices.id] = .devices([missing, working], sizes: [:]) }, nil)
        ]

        #expect(snapshot.refusal(for: request) == .setupPending)
        for (index, step) in steps.enumerated() {
            step.fix(&snapshot, &request)
            #expect(snapshot.refusal(for: request) == step.next, "step \(index)")
        }
    }
}
