import CruftlessCore
import Foundation
import Testing

@Suite("Opening a staged agent request")
struct AgentApplyPolicyTests {
    private typealias Fixture = StagingSnapshotFixture
    private typealias State = AgentRequestStateMachine.State

    private static let derivedData = LocationCatalog.derivedData
    private static let kept = EligibilityFixture.child("Kept-abc", workspace: .live("/Projects/Kept.xcodeproj"))
    private static let orphan = EligibilityFixture.child("Gone-def", workspace: .orphaned("/gone/Gone.xcodeproj"))
    private static let flagged = EligibilityFixture.child("Flagged-ghi", tier: .irreversible)
    private static let listing = DrillDownContent.children([kept, orphan, flagged])
    private static let rows = CleanupEligibility.rows(for: derivedData, contents: listing, protectedPaths: .default)

    private func status(_ itemIDs: [String]?, state: State = .staged) -> AgentRequestStatus {
        let summary = AgentRequestSummary(
            id: UUID(),
            locationId: Self.derivedData.id,
            itemIDs: itemIDs,
            itemCount: itemIDs?.count ?? 1,
            freeableBytes: 1000
        )
        return AgentRequestStatus(summary: summary, state: state)
    }

    private func session(isReady: Bool = true, isRefreshing: Bool = false) -> AgentApplySession {
        AgentApplySession(isReady: isReady, isRefreshing: isRefreshing, rows: Self.rows)
    }

    private func decide(
        _ status: AgentRequestStatus?,
        _ snapshot: Fixture = .ready(derivedData, listing: listing),
        session: AgentApplySession? = nil
    ) -> AgentApplyDecision {
        AgentApplyPolicy.decide(status, in: snapshot, session: session)
    }

    // MARK: - Request state

    @Test("A request that is gone or resolved shows a notice and resolves nothing")
    func closedRequests() {
        let withdrawn = AgentApplyDecision.closed(notice: AgentApplyPolicy.withdrawnNotice)
        let finished = AgentApplyDecision.closed(notice: AgentRequestRefusal.alreadyResolved.localizedDescription)
        #expect(decide(nil) == withdrawn)
        #expect(decide(status([Self.kept.id], state: .expired)) == withdrawn)
        #expect(decide(status([Self.kept.id], state: .cancelled)) == withdrawn)
        #expect(decide(status([Self.kept.id], state: .refused(.deletionInProgress))) == withdrawn)
        #expect(decide(status([Self.kept.id], state: .declined)) == finished)
        #expect(decide(status([Self.kept.id], state: .finished(AgentRequestOutcome(items: [])))) == finished)
    }

    @Test("Opening a request that is already open or running does nothing")
    func alreadyOpen() {
        #expect(decide(status([Self.kept.id], state: .reviewing), session: session()) == .alreadyOpen)
        #expect(decide(status([Self.kept.id], state: .executing), session: session()) == .alreadyOpen)
    }

    // MARK: - Live gates

    @Test("A running cleanup or a flow opened since staging shows why and leaves the request staged")
    func busy() {
        var snapshot = Fixture.ready(Self.derivedData, listing: Self.listing)
        snapshot.openAgentRequestWait = .reviewingNow
        #expect(decide(status([Self.kept.id]), snapshot, session: session()) == .openSelection(
            location: Self.derivedData,
            rows: [Self.rows[0]]
        ))
        snapshot.isDeleting = true
        #expect(decide(status([Self.kept.id]), snapshot, session: session())
            == .closed(notice: DeletionPlanningError.deletionInProgress.localizedDescription))
        #expect(decide(status(nil), snapshot) == .closed(notice: DeletionPlanningError.deletionInProgress.localizedDescription))
        snapshot.isDeleting = false
        snapshot.hasOpenCleanupFlow = true
        #expect(decide(status([Self.kept.id]), snapshot, session: session())
            == .closed(notice: DeletionPlanningError.cleanupFlowOpen.localizedDescription))
    }

    @Test("A location the platform selection turned off since staging is refused")
    func inactiveLocation() {
        var snapshot = Fixture.ready(Self.derivedData, listing: Self.listing)
        snapshot.activeLocations = []
        #expect(decide(status([Self.kept.id]), snapshot, session: session()) == .refuse(.locationNotActive(
            title: Self.derivedData.title
        )))
    }

    @Test("A pending scan or a refreshing session defers the request, with a notice naming the location")
    func defersOnPendingScan() {
        let deferred = AgentApplyDecision.deferUntilRefreshed(
            notice: "Cruftless is measuring Derived Data. This request opens when that scan finishes."
        )
        var snapshot = Fixture.ready(Self.derivedData, listing: Self.listing)
        #expect(decide(status([Self.kept.id]), snapshot, session: session(isReady: false, isRefreshing: true)) == deferred)
        snapshot.pendingScans = [Self.derivedData.id]
        #expect(decide(status([Self.kept.id]), snapshot, session: session()) == deferred)
        #expect(decide(status(nil), snapshot) == deferred)
    }

    @Test("A row that is no longer measured, or a session that is not ready, is refused")
    func notReady() {
        var snapshot = Fixture.ready(Self.derivedData, listing: Self.listing)
        #expect(decide(status([Self.kept.id]), snapshot, session: session(isReady: false))
            == .refuse(.noListing(title: Self.derivedData.title)))
        #expect(decide(status([Self.kept.id]), snapshot, session: nil) == .refuse(.noListing(title: Self.derivedData.title)))
        snapshot.measured = []
        #expect(decide(status([Self.kept.id]), snapshot, session: session())
            == .refuse(.measuredLastSession(title: Self.derivedData.title)))
    }

    // MARK: - Exact match

    @Test("Items open Select Items with exactly the matched rows, in listing order")
    func exactMatchOpens() {
        let decision = decide(status([Self.orphan.id, Self.kept.id]), session: session())
        #expect(decision == .openSelection(location: Self.derivedData, rows: [Self.rows[0], Self.rows[1]]))
    }

    @Test("Any requested id that no longer resolves exactly refuses the whole request")
    func exactMatchRefuses() {
        #expect(decide(status([Self.kept.id, "derivedData-/gone"]), session: session())
            == .refuse(.unknownItem(id: "derivedData-/gone", locationTitle: Self.derivedData.title)))
        guard case let .refuse(error) = decide(status([Self.flagged.id]), session: session()) else {
            Issue.record("a flagged item opened")
            return
        }
        guard case .itemNotSelectable = error else {
            Issue.record("unexpected refusal \(error)")
            return
        }
    }

    @Test("A whole-location request opens Review on the live row")
    func wholeLocation() {
        let snapshot = Fixture.ready(Self.derivedData, listing: Self.listing)
        let entry = Fixture.entry(Self.derivedData)
        #expect(decide(status(nil), snapshot) == .openWholeLocation(.wholeLocation(entry, children: [])))
    }

    // MARK: - Delete click

    @Test("Delete runs only while the request is under review; otherwise the click gets the withdrawn notice")
    func confirmGate() {
        #expect(AgentApplyPolicy.confirmRefusal(state: .reviewing) == nil)
        #expect(AgentApplyPolicy.confirmRefusal(state: .cancelled) == "This request was withdrawn.")
        #expect(AgentApplyPolicy.confirmRefusal(state: nil) == AgentApplyPolicy.withdrawnNotice)
        #expect(AgentApplyPolicy.confirmRefusal(state: .staged) == AgentApplyPolicy.withdrawnNotice)
        #expect(AgentApplyPolicy.confirmRefusal(state: .refused(.cleanupFlowOpen)) == AgentApplyPolicy.withdrawnNotice)
        #expect(AgentApplyPolicy.confirmRefusal(state: .declined) == AgentRequestRefusal.alreadyResolved.localizedDescription)
        #expect(AgentApplyPolicy.confirmRefusal(state: .executing) == AgentRequestRefusal.cleanupRunning.localizedDescription)
    }
}
