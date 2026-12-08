import CruftlessCore
import Foundation
import Testing

@Suite("The agent request strip and badge")
struct AgentRequestStripTests {
    private typealias State = AgentRequestStateMachine.State
    private typealias Policy = AgentRequestStripPolicy

    private static let requester = AgentRequesterLabel("claude via Claude Code")
    private static let stagedAt = Date(timeIntervalSince1970: 1_000_000)
    private static let gb48 = ByteFormatter.format(4_800_000_000)

    private static func summary(itemIDs: [String]? = ["a", "b", "c"]) -> AgentRequestSummary {
        AgentRequestSummary(
            id: UUID(),
            locationId: LocationCatalog.derivedData.id,
            itemIDs: itemIDs,
            itemCount: itemIDs?.count ?? 4,
            freeableBytes: 4_800_000_000,
            requester: requester,
            requestedAt: stagedAt
        )
    }

    private func input(_ state: State, summary: AgentRequestSummary = summary()) -> Policy.Input {
        Policy.Input(status: AgentRequestStatus(summary: summary, state: state))
    }

    private static let stagedStrip = AgentRequestStripSummary(
        requester: requester,
        locationTitle: LocationCatalog.derivedData.title,
        itemCount: 3,
        freeableBytes: 4_800_000_000
    )

    // MARK: - State selection

    @Test("No retained request shows no strip")
    func emptySlot() {
        #expect(Policy.state(for: Policy.Input(status: nil)) == nil)
    }

    @Test("A staged request offers Open, or waits once the user clicked during a scan")
    func staged() {
        #expect(Policy.state(for: input(.staged)) == .staged(Self.stagedStrip))
        var waiting = input(.staged)
        waiting.isWaitingOnScan = true
        #expect(Policy.state(for: waiting) == .waitingOnScan(Self.stagedStrip))
    }

    @Test("The staged strip reads its figures from the live rows when they are there")
    func liveFigures() {
        var live = input(.staged)
        live.live = AgentRequestLiveFigures(itemCount: 2, freeableBytes: 1_000)
        guard case let .staged(summary) = Policy.state(for: live) else {
            Issue.record("Expected a staged strip")
            return
        }
        #expect(summary.itemCount == 2)
        #expect(summary.freeableBytes == 1_000)
    }

    @Test("Live figures count the requested items still listed, and a whole-location request reads its row")
    func liveFiguresFromSnapshot() {
        let one = EligibilityFixture.child("One-abc", bytes: 300)
        let two = EligibilityFixture.child("Two-def", bytes: 700)
        let snapshot = StagingSnapshotFixture.ready(LocationCatalog.derivedData, listing: .children([one, two]))
        let items = AgentRequestLiveFigures.read(Self.summary(itemIDs: [one.id, "gone"]), in: snapshot)
        #expect(items?.itemCount == 1)
        #expect(items?.freeableBytes == 300)
        #expect(AgentRequestLiveFigures.read(Self.summary(itemIDs: ["gone"]), in: snapshot) == nil)
        let whole = AgentRequestLiveFigures.read(Self.summary(itemIDs: nil), in: snapshot)
        #expect(whole?.itemCount == 4)
        #expect(whole?.freeableBytes == snapshot.inventory?.entries.first?.eligibleFreeableBytes)
    }

    @Test("A request under review names its requester and age; a running one says it is deleting")
    func openStates() {
        #expect(Policy.state(for: input(.reviewing)) == .underReview(requester: Self.requester, requestedAt: Self.stagedAt))
        #expect(Policy.state(for: input(.executing)) == .executing(requester: Self.requester))
    }

    @Test("A refused click shows its reason first, whatever state the request is in")
    func blocked() {
        let reason = "Finish the open cleanup first."
        let states: [State] = [.staged, .reviewing, .executing, .declined, .cancelled, .expired,
                               .finished(AgentRequestOutcome(items: [])), .refused(.deletionInProgress)]
        for state in states {
            var blocked = input(state)
            blocked.blockedReason = reason
            blocked.acknowledgedRequestID = blocked.status?.summary.id
            #expect(Policy.state(for: blocked) == .notice(id: blocked.status?.summary.id, .blocked(reason: reason)))
        }
        var gone = Policy.Input(status: nil)
        gone.blockedReason = reason
        #expect(Policy.state(for: gone) == .notice(id: nil, .blocked(reason: reason)))
    }

    @Test("Withdrawn, expired and refused requests show a notice once")
    func notices() {
        let summary = Self.summary()
        let withdrawn = input(.cancelled, summary: summary)
        #expect(Policy.state(for: withdrawn) == .notice(id: summary.id, .withdrawn(Self.requester)))
        #expect(Policy.state(for: input(.expired, summary: summary)) == .notice(id: summary.id, .expired(Self.requester)))
        let refused = Policy.state(for: input(.refused(.noListing(title: "Derived Data")), summary: summary))
        #expect(refused == .notice(
            id: summary.id,
            .couldNotApply(Self.requester, reason: DeletionPlanningError.noListing(title: "Derived Data").localizedDescription)
        ))
        var acknowledged = withdrawn
        acknowledged.acknowledgedRequestID = summary.id
        #expect(Policy.state(for: acknowledged) == nil)
    }

    @Test("Finished and declined requests leave the strip empty")
    func quietEnds() {
        #expect(Policy.state(for: input(.declined)) == nil)
        #expect(Policy.state(for: input(.finished(AgentRequestOutcome(items: [])))) == nil)
    }

    // MARK: - Badge

    @Test("Only a staged or running request badges the glyph")
    func badge() {
        #expect(AgentRequestBadge(nil) == .none)
        #expect(AgentRequestBadge(.staged) == .staged)
        #expect(AgentRequestBadge(.reviewing) == .none)
        #expect(AgentRequestBadge(.executing) == .deleting)
        #expect(AgentRequestBadge(.declined) == .none)
        #expect(AgentRequestBadge(.expired) == .none)
        #expect(AgentRequestBadge(.cancelled) == .none)
        #expect(AgentRequestBadge(.refused(.deletionInProgress)) == .none)
        #expect(AgentRequestBadge.staged.accessibilityLabel == "Cruftless, 1 cleanup request")
        #expect(AgentRequestBadge.deleting.accessibilityLabel == "Cruftless, deleting")
    }

    // MARK: - Copy

    @Test("Strip lines put the requester first so it truncates before the size")
    func stripCopy() {
        let now = Self.stagedAt.addingTimeInterval(150)
        let staged = AgentRequestNoticeCopy.line(for: .staged(Self.stagedStrip), now: now)
        #expect(staged.leading == "claude via Claude Code")
        #expect(staged.trailing == "· 3 items · \(Self.gb48)")
        #expect(staged.accessibilityLabel
            == "Cleanup request: claude via Claude Code asks to clear 3 items in Derived Data, \(Self.gb48).")
        let waiting = AgentRequestNoticeCopy.line(for: .waitingOnScan(Self.stagedStrip), now: now)
        #expect(waiting.trailing == "· Opens when the scan finishes")
        let review = AgentRequestNoticeCopy.line(for: .underReview(requester: Self.requester, requestedAt: Self.stagedAt), now: now)
        #expect(review.leading == "Requested by claude via Claude Code")
        #expect(review.trailing == "· 2 min ago")
        let running = AgentRequestNoticeCopy.line(for: .executing(requester: Self.requester), now: now)
        #expect(running.leading == "Deleting for claude via Claude Code")
    }

    @Test("Notices name the requester inside fixed copy")
    func noticeCopy() {
        #expect(AgentRequestNotice.withdrawn(Self.requester).copy == "Request from claude via Claude Code was withdrawn.")
        #expect(AgentRequestNotice.expired(.unknown).copy == "Request from a command-line tool expired.")
        #expect(AgentRequestNotice.couldNotApply(Self.requester, reason: "It changed.").copy
            == "Couldn't open the request from claude via Claude Code. It changed.")
    }

    @Test("Ages read in minutes, then hours")
    func ages() {
        #expect(AgentRequestNoticeCopy.relativeAge(since: Self.stagedAt, now: Self.stagedAt.addingTimeInterval(20)) == "just now")
        #expect(AgentRequestNoticeCopy.relativeAge(since: Self.stagedAt, now: Self.stagedAt.addingTimeInterval(61)) == "1 min ago")
        #expect(AgentRequestNoticeCopy.relativeAge(since: Self.stagedAt, now: Self.stagedAt.addingTimeInterval(7300)) == "2 hr ago")
    }

    @Test("The Result report counts requested items and gives added items as a count and bytes")
    func reportCopy() {
        let outcome = AgentRequestOutcome(
            items: [
                .init(id: "a", status: .succeeded, freedBytes: 10),
                .init(id: "b", status: .succeeded, freedBytes: 10),
                .init(id: "c", status: .removedByUser)
            ],
            userAdded: .init(count: 2, freedBytes: 1_200_000_000)
        )
        #expect(AgentRequestNoticeCopy.report(to: Self.requester, outcome)
            == "Reported to claude via Claude Code: 2 of 3 requested items deleted. You left out 1. "
            + "You added 2 items, \(ByteFormatter.format(1_200_000_000)).")
        let clean = AgentRequestOutcome(items: [.init(id: "a", status: .succeeded)])
        #expect(AgentRequestNoticeCopy.report(to: Self.requester, clean)
            == "Reported to claude via Claude Code: 1 of 1 requested item deleted.")
    }

    // MARK: - Requester label

    @Test("A requester label keeps ASCII letters, digits, spaces and -_(), a capped length and a fallback")
    func requesterLabel() {
        #expect(AgentRequesterLabel("codex via Terminal").text == "codex via Terminal")
        #expect(AgentRequesterLabel("claude-code_2 (beta)").text == "claude-code_2 (beta)")
        #expect(AgentRequesterLabel("evil\u{202E}name\n<script>").text == "evilnamescript")
        #expect(AgentRequesterLabel("abc\u{200F}def\u{200E}").text == "abcdef")
        #expect(AgentRequesterLabel("cafe\u{0301} a\u{0300}gent").text == "cafe agent")
        #expect(AgentRequesterLabel("Claude.app via ...").text == "Claudeapp via")
        #expect(AgentRequesterLabel("Café").text == "Caf")
        #expect(AgentRequesterLabel("  spaced   out\tnow ").text == "spaced outnow")
        #expect(AgentRequesterLabel(String(repeating: "x", count: 90)).text.count == AgentRequesterLabel.maximumLength)
        #expect(AgentRequesterLabel(nil) == .unknown)
        #expect(AgentRequesterLabel("\u{0}\u{1}...") == .unknown)
    }

    // MARK: - Presentation

    private typealias Presentation = AgentRequestStripPresentation

    @Test("Content swaps in place, while height changes wait for the push and the pointer")
    func presentationDecisions() {
        let line = AgentRequestStripState.executing(requester: Self.requester)
        let other = AgentRequestStripState.underReview(requester: Self.requester, requestedAt: nil)
        let notice = AgentRequestStripState.notice(id: nil, .blocked(reason: "No."))
        let idle = Presentation.Context()
        let hovering = Presentation.Context(isPointerInside: true)
        #expect(Presentation.decide(shown: line, next: line, in: hovering) == .keep)
        #expect(Presentation.decide(shown: line, next: other, in: hovering) == .apply)
        #expect(Presentation.decide(shown: nil, next: line, in: idle) == .applyAnimated)
        #expect(Presentation.decide(shown: nil, next: line, in: hovering) == .hold)
        #expect(Presentation.decide(shown: line, next: notice, in: hovering) == .hold)
        #expect(Presentation.decide(shown: line, next: nil, in: Presentation.Context(isNavigating: true)) == .hold)
        let navigated = Presentation.Context(isPointerInside: true, isUserTransition: true)
        #expect(Presentation.decide(shown: line, next: nil, in: navigated) == .applyAnimated)
    }

    @Test("VoiceOver hears a newly staged request and each new notice once")
    func announcements() {
        let staged = AgentRequestStripState.staged(Self.stagedStrip)
        let moreItems = AgentRequestStripState.staged(AgentRequestStripSummary(
            requester: Self.requester, locationTitle: "Derived Data", itemCount: 4, freeableBytes: 1
        ))
        let notice = AgentRequestStripState.notice(id: nil, .blocked(reason: "No."))
        #expect(Presentation.announces(from: nil, to: staged))
        #expect(!Presentation.announces(from: staged, to: moreItems))
        #expect(Presentation.announces(from: staged, to: notice))
        #expect(!Presentation.announces(from: notice, to: notice))
        #expect(!Presentation.announces(from: staged, to: .executing(requester: Self.requester)))
        #expect(!Presentation.announces(from: notice, to: nil))
    }
}
