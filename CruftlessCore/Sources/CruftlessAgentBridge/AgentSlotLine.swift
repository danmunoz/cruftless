import Foundation
import Synchronization

/// Requests waiting for the app to take them, in arrival order; only the first may try to stage.
final class AgentSlotLine: Sendable {
    private let tickets = Mutex<[UUID]>([])

    /// Joins the end of the line and returns the ticket that leaves it.
    func join() -> UUID {
        let ticket = UUID()
        tickets.withLock { $0.append(ticket) }
        return ticket
    }

    func leave(_ ticket: UUID) {
        tickets.withLock { $0.removeAll { $0 == ticket } }
    }

    /// How many tickets joined before `ticket` and are still waiting.
    func ahead(of ticket: UUID) -> Int {
        tickets.withLock { $0.firstIndex(of: ticket) ?? 0 }
    }

    /// How many requests are waiting.
    var count: Int {
        tickets.withLock { $0.count }
    }

    var isEmpty: Bool {
        tickets.withLock { $0.isEmpty }
    }
}
