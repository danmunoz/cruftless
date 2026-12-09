import CruftlessCore
import Foundation
import Testing

@Suite("Agent request slot")
struct AgentRequestSlotTests {
    private static let start = Date(timeIntervalSinceReferenceDate: 3_000_000)

    private func summary(_ seed: UInt8 = 1) -> AgentRequestSummary {
        AgentRequestSummary(
            id: UUID(uuid: (seed, 0, 0, 0, 0, 0, 0, 0, 0, 0, 0, 0, 0, 0, 0, 0)),
            locationId: "derivedData",
            itemIDs: ["derivedData-/a"],
            itemCount: 1,
            freeableBytes: 1000
        )
    }

    private func slot() -> AgentRequestSlot {
        AgentRequestSlot(timeToLive: 60, retention: 600)
    }

    @Test("Staging fills an empty slot and asks for the expiry timer")
    func stagesIntoEmptySlot() {
        var slot = slot()
        let answer = slot.stage(summary(), at: Self.start)
        #expect(answer.result == .success(summary()))
        #expect(answer.effects == [.cancelExpiry, .scheduleExpiry(fireAt: Self.start.addingTimeInterval(60))])
        #expect(slot.hasOpenRequest(at: Self.start))
        #expect(slot.status(of: summary().id, at: Self.start)?.state == .staged)
        #expect(slot.status(of: summary(2).id, at: Self.start) == nil)
    }

    @Test("An open request refuses another; a resolved one is replaced by the next")
    func replacement() {
        var slot = slot()
        _ = slot.stage(summary(), at: Self.start)
        #expect(slot.stage(summary(2), at: Self.start).result == .failure(.agentRequestOpen(.expiresInMinutes(1))))

        _ = slot.send(.cancel, to: summary().id, at: Self.start)
        #expect(!slot.hasOpenRequest(at: Self.start))
        #expect(slot.stage(summary(2), at: Self.start).result == .success(summary(2)))
        #expect(slot.status(of: summary().id, at: Self.start) == nil)
        #expect(slot.status(of: summary(2).id, at: Self.start)?.state == .staged)
    }

    @Test("A replaced result stays readable by id for its retention, never through status")
    func displacedResult() {
        var slot = slot()
        _ = slot.stage(summary(), at: Self.start)
        _ = slot.send(.open, to: summary().id, at: Self.start)
        _ = slot.send(.decline, to: summary().id, at: Self.start)
        #expect(slot.displacedStatus(of: summary().id, at: Self.start) == nil)

        _ = slot.stage(summary(2), at: Self.start.addingTimeInterval(10))

        #expect(slot.status(of: summary().id, at: Self.start.addingTimeInterval(10)) == nil)
        #expect(slot.displacedStatus(of: summary().id, at: Self.start.addingTimeInterval(10))?.state == .declined)
        #expect(slot.displacedStatus(of: summary(2).id, at: Self.start.addingTimeInterval(10)) == nil)
        #expect(slot.displacedStatus(of: summary().id, at: Self.start.addingTimeInterval(601)) == nil)
    }

    @Test("Expiry applies on every read, without the timer")
    func lazyExpiry() {
        var slot = slot()
        _ = slot.stage(summary(), at: Self.start)
        let due = Self.start.addingTimeInterval(60)
        #expect(!slot.hasOpenRequest(at: due))
        #expect(slot.status(of: summary().id, at: due)?.state == .expired)
        #expect(slot.needsRefresh(at: due))
        #expect(slot.refresh(at: due) == [.resolved])
        #expect(!slot.needsRefresh(at: due))
        #expect(slot.stage(summary(2), at: due).result == .success(summary(2)))
    }

    @Test("An event after a due expiry finds the request expired and reports the expiry's effects")
    func sendAfterExpiry() {
        var slot = slot()
        _ = slot.stage(summary(), at: Self.start)
        let answer = slot.send(.open, to: summary().id, at: Self.start.addingTimeInterval(61))
        #expect(answer?.result == .failure(.alreadyResolved))
        #expect(answer?.effects == [.resolved])
    }

    @Test("A timer that fires early reschedules for the remainder; on time it expires the request")
    func timer() {
        var slot = slot()
        _ = slot.stage(summary(), at: Self.start)
        let expiry = Self.start.addingTimeInterval(60)
        #expect(slot.expiryTimerFired(at: Self.start.addingTimeInterval(59)) == [.scheduleExpiry(fireAt: expiry)])
        #expect(slot.hasOpenRequest(at: Self.start.addingTimeInterval(59)))
        #expect(slot.expiryTimerFired(at: expiry) == [.resolved])
        #expect(slot.status(of: summary().id, at: expiry)?.state == .expired)
    }

    @Test("A timer for a request under review does nothing")
    func timerWhileReviewing() {
        var slot = slot()
        _ = slot.stage(summary(), at: Self.start)
        #expect(slot.send(.open, to: summary().id, at: Self.start)?.effects == [.cancelExpiry])
        #expect(slot.expiryTimerFired(at: Self.start.addingTimeInterval(120)).isEmpty)
        #expect(slot.hasOpenRequest(at: Self.start.addingTimeInterval(120)))
    }

    @Test("A result is kept for its retention window, then cleared")
    func retention() {
        var slot = slot()
        _ = slot.stage(summary(), at: Self.start)
        let cancelled = slot.send(.cancel, to: summary().id, at: Self.start)
        #expect(cancelled?.result == .success(AgentRequestStatus(summary: summary(), state: .cancelled)))
        #expect(slot.status(of: summary().id, at: Self.start.addingTimeInterval(599))?.state == .cancelled)
        let lapsed = Self.start.addingTimeInterval(600)
        #expect(slot.status(of: summary().id, at: lapsed) == nil)
        #expect(slot.needsRefresh(at: lapsed))
        #expect(slot.refresh(at: lapsed).isEmpty)
        #expect(!slot.needsRefresh(at: lapsed))
        #expect(slot.send(.cancel, to: summary().id, at: lapsed) == nil)
    }

    @Test("Refused events report their refusal and change nothing")
    func refusals() {
        var slot = slot()
        _ = slot.stage(summary(), at: Self.start)
        _ = slot.send(.open, to: summary().id, at: Self.start)
        _ = slot.send(.executionStarted, to: summary().id, at: Self.start)
        #expect(slot.send(.cancel, to: summary().id, at: Self.start)?.result == .failure(.cleanupRunning))
        #expect(slot.status(of: summary().id, at: Self.start)?.state == .executing)
        #expect(slot.send(.cancel, to: summary(2).id, at: Self.start) == nil)
    }
}
