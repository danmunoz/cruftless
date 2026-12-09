import CruftlessCore
import Foundation
import Testing

@Suite("Agent request review flows through the slot")
struct AgentRequestReviewFlowTests {
    private static let start = Date(timeIntervalSinceReferenceDate: 5_000_000)

    private let summary = AgentRequestSummary(
        id: UUID(),
        locationId: "derivedData",
        itemIDs: ["derivedData-/a"],
        itemCount: 1,
        freeableBytes: 1000
    )

    private func reviewing() -> AgentRequestSlot {
        var slot = AgentRequestSlot(timeToLive: 60, retention: 600)
        _ = slot.stage(summary, at: Self.start)
        _ = slot.send(.open, to: summary.id, at: Self.start)
        return slot
    }

    @Test("Leaving the screens stages the request again and schedules a fresh time to live from the moment it closed")
    func reviewClosedRestages() {
        var slot = reviewing()
        let closedAt = Self.start.addingTimeInterval(300)
        let answer = slot.send(.reviewClosed, to: summary.id, at: closedAt)
        #expect(answer?.effects == [.scheduleExpiry(fireAt: closedAt.addingTimeInterval(60))])
        #expect(slot.current(at: closedAt)?.state == .staged)
        #expect(slot.hasOpenRequest(at: closedAt.addingTimeInterval(59)))
        #expect(slot.current(at: closedAt.addingTimeInterval(60))?.state == .expired)
    }

    @Test("Cancel under review withdraws the review and resolves the request")
    func cancelWithdrawsReview() {
        var slot = reviewing()
        let answer = slot.send(.cancel, to: summary.id, at: Self.start)
        #expect(answer?.effects == [.invalidateReview, .resolved])
        #expect(slot.current(at: Self.start)?.state == .cancelled)
        #expect(AgentApplyPolicy.confirmRefusal(state: slot.current(at: Self.start)?.state) == AgentApplyPolicy.withdrawnNotice)
    }

    @Test("An execution that never started finishes the request with every item not attempted, kept for retention")
    func executingNotAttempted() {
        var slot = reviewing()
        _ = slot.send(.executionStarted, to: summary.id, at: Self.start)
        let outcome = AgentOutcomeMapper.map(
            requestedIDs: summary.itemIDs,
            confirmedIDs: Set(summary.itemIDs ?? []),
            plannedTargets: [],
            execution: .notAttempted(reason: "Platform selection changed."),
            freeSpace: nil
        )
        let answer = slot.send(.executionFinished(outcome), to: summary.id, at: Self.start)
        #expect(answer?.effects == [.resolved])
        let status = slot.current(at: Self.start.addingTimeInterval(599))
        #expect(status?.state == .finished(outcome))
        #expect(outcome.items == [.init(id: "derivedData-/a", status: .notAttempted(reason: "Platform selection changed."))])
        #expect(slot.current(at: Self.start.addingTimeInterval(600)) == nil)
    }

    @Test("The current request is the retained one, open or resolved, and nothing once the slot is empty")
    func current() {
        var slot = AgentRequestSlot(timeToLive: 60, retention: 600)
        #expect(slot.current(at: Self.start) == nil)
        _ = slot.stage(summary, at: Self.start)
        #expect(slot.current(at: Self.start) == AgentRequestStatus(summary: summary, state: .staged))
    }
}
