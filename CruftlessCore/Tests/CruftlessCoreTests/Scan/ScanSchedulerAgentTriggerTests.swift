import CruftlessCore
import Foundation
import Testing

@Suite("ScanScheduler agent trigger")
struct ScanSchedulerAgentTriggerTests {
    private static let catalog: Set<String> = ["derivedData", "archives", "simulatorDevices"]
    private static let now = Date(timeIntervalSinceReferenceDate: 1_000_000)
    private static let running = ScanConditions(hasStartedInitialScan: true, isDeleting: false)
    private static let agentEverything = ScanRequest(scope: .everything, trigger: .agent)

    @Test("An agent scan never drives the busy indicator; only a user scan does")
    func showsProgress() {
        #expect(ScanTrigger.user.showsProgress)
        #expect(!ScanTrigger.agent.showsProgress)
        #expect(!ScanTrigger.background.showsProgress)
    }

    @Test("An agent request before the first scan starts, like a user request")
    func agentBeforeInitialScanStarts() {
        var scheduler = ScanScheduler()
        let launching = ScanConditions(hasStartedInitialScan: false, isDeleting: false)

        let admission = scheduler.request(Self.agentEverything, at: Self.now, catalog: Self.catalog, conditions: launching)

        #expect(admission == .start(Self.agentEverything))
        #expect(scheduler.active?.trigger == .agent)
    }

    @Test("An agent request is not throttled after a walk of the same locations")
    func agentIsNotThrottled() {
        var scheduler = ScanScheduler()
        _ = scheduler.request(Self.agentEverything, at: Self.now, catalog: Self.catalog, conditions: Self.running)
        scheduler.complete(walked: Self.catalog, at: Self.now)

        #expect(scheduler.request(Self.agentEverything, at: Self.now, catalog: Self.catalog, conditions: Self.running)
            == .start(Self.agentEverything))
    }

    @Test("Merged triggers keep user over agent over background", arguments: [
        (ScanTrigger.user, ScanTrigger.agent, ScanTrigger.user),
        (.agent, .background, .agent),
        (.background, .agent, .agent),
        (.background, .background, .background),
        (.agent, .user, .user)
    ])
    func mergePrecedence(_ first: ScanTrigger, _ second: ScanTrigger, _ merged: ScanTrigger) {
        #expect(first.merged(with: second) == merged)
    }

    @Test("An agent request behind a background scan marks it agent; a user one then marks it user")
    func runningScanUpgrades() {
        var scheduler = ScanScheduler()
        let background = ScanRequest(scope: .locations(["archives"]), trigger: .background)
        _ = scheduler.request(background, at: Self.now, catalog: Self.catalog, conditions: Self.running)

        #expect(scheduler.request(Self.agentEverything, at: Self.now, catalog: Self.catalog, conditions: Self.running)
            == .queued(Self.agentEverything))
        #expect(scheduler.active?.trigger == .agent)
        #expect(scheduler.pending == Self.agentEverything)

        _ = scheduler.request(
            ScanRequest(scope: .everything, trigger: .user),
            at: Self.now,
            catalog: Self.catalog,
            conditions: Self.running
        )
        #expect(scheduler.active?.trigger == .user)
        #expect(scheduler.pending?.trigger == .user)
    }

    @Test("A user scan running is never downgraded by an agent request")
    func userIsNotDowngraded() {
        var scheduler = ScanScheduler()
        _ = scheduler.request(
            ScanRequest(scope: .everything, trigger: .user),
            at: Self.now,
            catalog: Self.catalog,
            conditions: Self.running
        )
        _ = scheduler.request(Self.agentEverything, at: Self.now, catalog: Self.catalog, conditions: Self.running)
        #expect(scheduler.active?.trigger == .user)
    }
}
