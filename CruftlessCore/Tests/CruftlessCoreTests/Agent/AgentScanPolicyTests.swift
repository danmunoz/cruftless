import CruftlessCore
import Foundation
import Testing

@Suite("Agent scan refresh policy")
struct AgentScanPolicyTests {
    private static let now = Date(timeIntervalSinceReferenceDate: 2_000_000)
    private static let recent = now.addingTimeInterval(-59)
    private static let stale = now.addingTimeInterval(-60)

    private func decide(_ change: (inout AgentScanConditions) -> Void = { _ in }) -> AgentScanDecision {
        var conditions = AgentScanConditions()
        change(&conditions)
        return AgentScanPolicy.decide(conditions, at: Self.now)
    }

    @Test("Setup, an uninstall and a running cleanup refuse, in that order")
    func refusals() {
        #expect(decide {
            $0.isSetupPending = true
            $0.isUninstallInProgress = true
            $0.isDeleting = true
        } == .refuse(.setupPending))
        #expect(decide {
            $0.isUninstallInProgress = true
            $0.isDeleting = true
        } == .refuse(.uninstallInProgress))
        #expect(decide { $0.isDeleting = true } == .refuse(.deletionInProgress))
    }

    @Test("Before the session's first scan, the first scan starts through its own entrance")
    func firstScan() {
        #expect(decide {
            $0.hasStartedInitialScan = false
            $0.lastFullScanCompletedAt = Self.recent
        } == .startInitialScan)
    }

    @Test("Low Power Mode follows the shipped rule, and each rule decides as named")
    func lowPowerMode() {
        var conditions = AgentScanConditions()
        conditions.hasStartedInitialScan = false
        conditions.isLowPowerMode = true
        let shipped: AgentScanDecision = .startInitialScan
        #expect(AgentScanPolicy.decide(conditions, at: Self.now) == shipped)
        #expect(AgentScanPolicy.decide(conditions, at: Self.now, lowPowerRule: .scanAnyway) == .startInitialScan)
        #expect(AgentScanPolicy.decide(conditions, at: Self.now, lowPowerRule: .deferScan) == .deferredForLowPowerMode)
        conditions.isLowPowerMode = false
        #expect(AgentScanPolicy.decide(conditions, at: Self.now, lowPowerRule: .deferScan) == .startInitialScan)
    }

    @Test("A full scan under a minute old answers from the cache")
    func freshCache() {
        #expect(decide { $0.lastFullScanCompletedAt = Self.recent } == .answerFromCache(scannedAt: Self.recent))
    }

    @Test("An older full scan, or none, starts a user scan")
    func staleCache() {
        #expect(decide { $0.lastFullScanCompletedAt = Self.stale } == .startAgentScan)
        #expect(decide { $0.lastFullScanCompletedAt = nil } == .startAgentScan)
    }

    @Test("A running or queued full scan is awaited, never queued behind; a partial one is not")
    func fullScanInFlight() {
        #expect(decide { $0.activeScanScope = .everything } == .awaitRunningScan)
        #expect(decide { $0.pendingScanScope = .everything } == .awaitRunningScan)
        #expect(decide {
            $0.activeScanScope = .everything
            $0.lastFullScanCompletedAt = Self.recent
        } == .answerFromCache(scannedAt: Self.recent))
        #expect(decide { $0.activeScanScope = .locations(["derivedData"]) } == .startAgentScan)
    }

    @Test("An open flow or request answers from a fresh cache and otherwise refuses as busy")
    func humanBusy() {
        let flow = decide { $0.hasOpenCleanupFlow = true }
        #expect(flow == .refuse(.cleanupFlowOpen))
        #expect(decide { $0.openAgentRequestWait = .running } == .refuse(.agentRequestOpen(.running)))
        if case let .refuse(error) = flow { #expect(error.isBusy) }
        #expect(decide {
            $0.hasOpenCleanupFlow = true
            $0.lastFullScanCompletedAt = Self.recent
        } == .answerFromCache(scannedAt: Self.recent))
        #expect(decide {
            $0.hasOpenCleanupFlow = true
            $0.activeScanScope = .everything
        } == .awaitRunningScan)
    }

    @Test("The freshness window is injectable and defaults to 60 seconds")
    func freshnessWindow() {
        let scannedAt = Self.now.addingTimeInterval(-90)
        var conditions = AgentScanConditions()
        conditions.lastFullScanCompletedAt = scannedAt
        #expect(AgentScanPolicy.defaultFreshness == 60)
        #expect(AgentScanPolicy.decide(conditions, at: Self.now, freshness: 120) == .answerFromCache(scannedAt: scannedAt))
        #expect(AgentScanPolicy.decide(conditions, at: Self.now, freshness: 30) == .startAgentScan)
    }
}

@Suite("Full scan record")
struct FullScanRecordTests {
    private static let first = Date(timeIntervalSinceReferenceDate: 4_000_000)

    @Test("Only a full scan under its starting catalog moves the record; partial and event rescans never do")
    func partialRescansDoNotCount() {
        var record = FullScanRecord()
        #expect(record.completedAt == nil)
        record.recordCompletion(of: .everything, generationMatches: true, at: Self.first)
        #expect(record.completedAt == Self.first)

        record.recordCompletion(of: .locations(["derivedData"]), generationMatches: true, at: Self.first.addingTimeInterval(30))
        record.recordCompletion(of: .everything, generationMatches: false, at: Self.first.addingTimeInterval(40))
        #expect(record.completedAt == Self.first)

        record.reset()
        #expect(record.completedAt == nil)
    }
}
