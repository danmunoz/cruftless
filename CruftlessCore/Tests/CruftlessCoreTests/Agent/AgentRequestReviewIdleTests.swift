import CruftlessCore
import Foundation
import Testing

@Suite("An unattended review gives the slot back")
struct AgentRequestReviewIdleTests {
    private static let start = Date(timeIntervalSinceReferenceDate: 7_000_000)
    private static let ttl: TimeInterval = 900
    private static let idle: TimeInterval = 900

    private let summary = AgentRequestSummary(
        id: UUID(),
        locationId: "derivedData",
        itemIDs: ["derivedData-/a"],
        itemCount: 1,
        freeableBytes: 1000
    )

    private func at(_ seconds: TimeInterval) -> Date {
        Self.start.addingTimeInterval(seconds)
    }

    /// A request opened at the start, with the popover shown.
    private func reviewing() -> AgentRequestSlot {
        var slot = AgentRequestSlot(timeToLive: Self.ttl, retention: 3600, reviewIdleLimit: Self.idle)
        _ = slot.stage(summary, at: Self.start)
        _ = slot.popoverVisibilityChanged(isShown: true, at: Self.start)
        _ = slot.send(.open, to: summary.id, at: Self.start)
        return slot
    }

    @Test("Closing the popover while reviewing starts the timer; opening it again cancels it")
    func timerFollowsPopover() {
        var slot = reviewing()
        #expect(slot.reviewIdleDeadline == nil)
        #expect(slot.popoverVisibilityChanged(isShown: false, at: at(60)) == [.scheduleReviewIdle(fireAt: at(960))])
        #expect(slot.reviewIdleDeadline == at(960))
        #expect(slot.popoverVisibilityChanged(isShown: true, at: at(120)) == [.cancelReviewIdle])
        #expect(slot.reviewIdleDeadline == nil)
        #expect(slot.current(at: at(5000))?.state == .reviewing)
    }

    @Test("After the limit with the popover closed, the request is staged again with a fresh time to live and its screens close")
    func idleRestages() {
        var slot = reviewing()
        _ = slot.popoverVisibilityChanged(isShown: false, at: at(60))
        #expect(slot.reviewIdleTimerFired(at: at(959)) == [.scheduleReviewIdle(fireAt: at(960))])
        #expect(slot.reviewIdleTimerFired(at: at(960)) == [
            .scheduleExpiry(fireAt: at(960 + Self.ttl)),
            .closeIdleReview(requestID: summary.id)
        ])
        #expect(slot.current(at: at(960))?.state == .staged)
        #expect(slot.reviewIdleDeadline == nil)
        #expect(slot.current(at: at(960 + Self.ttl))?.state == .expired)
    }

    @Test("The limit applies lazily on any read, even with no timer, and a lapsed retry expires the request too")
    func lazy() {
        var slot = reviewing()
        _ = slot.popoverVisibilityChanged(isShown: false, at: at(60))
        #expect(slot.current(at: at(961))?.state == .staged)
        #expect(slot.hasOpenRequest(at: at(961)))
        #expect(!slot.hasOpenRequest(at: at(960 + Self.ttl)))
        #expect(slot.refresh(at: at(960 + Self.ttl)) == [
            .scheduleExpiry(fireAt: at(960 + Self.ttl)),
            .closeIdleReview(requestID: summary.id),
            .resolved
        ])
    }

    @Test("A request opened while the popover is already closed counts from the moment it opened")
    func openedWhileHidden() {
        var slot = AgentRequestSlot(timeToLive: Self.ttl, retention: 3600, reviewIdleLimit: Self.idle)
        _ = slot.stage(summary, at: Self.start)
        _ = slot.popoverVisibilityChanged(isShown: false, at: Self.start)
        let answer = slot.send(.open, to: summary.id, at: at(100))
        #expect(answer?.effects == [.cancelExpiry, .scheduleReviewIdle(fireAt: at(1000))])
    }

    @Test("A running cleanup is never staged again, however long the popover stays closed")
    func neverWhileExecuting() {
        var slot = reviewing()
        _ = slot.popoverVisibilityChanged(isShown: false, at: at(60))
        let answer = slot.send(.executionStarted, to: summary.id, at: at(70))
        #expect(answer?.effects == [.cancelReviewIdle])
        #expect(slot.reviewIdleDeadline == nil)
        #expect(slot.current(at: at(100_000))?.state == .executing)
    }

    @Test("Leaving the screens before the limit stops the timer")
    func reviewClosedStopsTimer() {
        var slot = reviewing()
        _ = slot.popoverVisibilityChanged(isShown: false, at: at(60))
        let answer = slot.send(.reviewClosed, to: summary.id, at: at(70))
        #expect(answer?.effects == [.scheduleExpiry(fireAt: at(70 + Self.ttl)), .cancelReviewIdle])
    }
}

@Suite("Busy refusal copy for a second requester")
struct AgentRequestWaitCopyTests {
    private static let start = Date(timeIntervalSinceReferenceDate: 8_000_000)

    private func summary() -> AgentRequestSummary {
        AgentRequestSummary(id: UUID(), locationId: "derivedData", itemIDs: nil, itemCount: 1, freeableBytes: 1)
    }

    @Test("A staged request says when it expires, in minutes rounded up")
    func staged() {
        var slot = AgentRequestSlot(timeToLive: 900)
        _ = slot.stage(summary(), at: Self.start)
        #expect(slot.openRequestWait(at: Self.start.addingTimeInterval(1)) == .expiresInMinutes(15))
        #expect(slot.openRequestWait(at: Self.start.addingTimeInterval(841)) == .expiresInMinutes(1))
        let refusal = slot.stage(summary(), at: Self.start.addingTimeInterval(300)).result
        #expect(refusal == .failure(.agentRequestOpen(.expiresInMinutes(10))))
        #expect(DeletionPlanningError.agentRequestOpen(.expiresInMinutes(10)).localizedDescription
            == "Another cleanup request is waiting in Cruftless. It expires in about 10 minutes.")
    }

    @Test("A request under review reads as reviewed now with the popover open, and as expiring when it is closed")
    func reviewing() {
        var slot = AgentRequestSlot(timeToLive: 900, reviewIdleLimit: 900)
        let request = summary()
        _ = slot.stage(request, at: Self.start)
        _ = slot.popoverVisibilityChanged(isShown: true, at: Self.start)
        _ = slot.send(.open, to: request.id, at: Self.start)
        #expect(slot.openRequestWait(at: Self.start) == .reviewingNow)
        _ = slot.popoverVisibilityChanged(isShown: false, at: Self.start.addingTimeInterval(60))
        #expect(slot.openRequestWait(at: Self.start.addingTimeInterval(120)) == .expiresInMinutes(14))
        _ = slot.send(.executionStarted, to: request.id, at: Self.start.addingTimeInterval(130))
        #expect(slot.openRequestWait(at: Self.start.addingTimeInterval(130)) == .running)
    }

    @Test("The copy is singular for one minute and never names a requester or uses an em dash")
    func copy() {
        let waits: [AgentRequestWait] = [
            .expiresInMinutes(1), .expiresInMinutes(7), .reviewingNow, .running, .queued(ahead: 1), .queued(ahead: 3)
        ]
        let texts = waits.map(\.copy)
        #expect(texts[0] == "Another cleanup request is waiting in Cruftless. It expires in about 1 minute.")
        #expect(texts[2] == "Another cleanup request is being reviewed in Cruftless now. Try again once it is resolved.")
        #expect(texts[4] == "Another cleanup request is waiting for Cruftless ahead of this one. Try again later.")
        #expect(texts[5] == "3 other cleanup requests are waiting for Cruftless ahead of this one. Try again later.")
        for text in texts {
            #expect(!text.contains("\u{2014}"))
            #expect(!text.contains(" via "))
        }
        #expect(AgentRequestWait.expiring(in: 0) == .expiresInMinutes(1))
        #expect(AgentRequestWait.expiring(in: 60.5) == .expiresInMinutes(2))
    }

    @Test("A resolved or empty slot lets the next request in")
    func noneOpen() {
        var slot = AgentRequestSlot()
        #expect(slot.openRequestWait(at: Self.start) == nil)
        let request = summary()
        _ = slot.stage(request, at: Self.start)
        _ = slot.send(.cancel, to: request.id, at: Self.start)
        #expect(slot.openRequestWait(at: Self.start) == nil)
    }
}
