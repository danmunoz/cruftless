import Foundation

/// What a staged request tells its requester; it holds ids only, never a plan.
public struct AgentRequestSummary: Sendable, Equatable {
    public let id: UUID
    public let locationId: String
    /// The resolved item ids in listing order, or nil for a whole-location request.
    public let itemIDs: [String]?
    public let itemCount: Int
    /// What the request frees, from the live rows at staging.
    public let freeableBytes: Int64

    public init(id: UUID, locationId: String, itemIDs: [String]?, itemCount: Int, freeableBytes: Int64) {
        self.id = id
        self.locationId = locationId
        self.itemIDs = itemIDs
        self.itemCount = itemCount
        self.freeableBytes = freeableBytes
    }
}

/// A retained request and the state it is in.
public struct AgentRequestStatus: Sendable, Equatable {
    public let summary: AgentRequestSummary
    public let state: AgentRequestStateMachine.State

    public init(summary: AgentRequestSummary, state: AgentRequestStateMachine.State) {
        self.summary = summary
        self.state = state
    }
}

/// The app's one request slot: an open request, or the last result until the next request or its retention ends.
///
/// Expiry is applied lazily against `now` on every call, so a late or lost timer never keeps a request staged.
public struct AgentRequestSlot: Sendable, Equatable {
    public typealias Effect = AgentRequestStateMachine.Effect

    /// What a call produced, and the effects the caller performs either way.
    public struct Answer<Value: Sendable & Equatable, Failure: Error & Equatable>: Sendable, Equatable {
        public let result: Result<Value, Failure>
        public let effects: [Effect]
    }

    private struct Record: Sendable, Equatable {
        let summary: AgentRequestSummary
        var machine: AgentRequestStateMachine
    }

    private var record: Record?
    public let timeToLive: TimeInterval
    public let retention: TimeInterval

    public init(
        timeToLive: TimeInterval = AgentRequestStateMachine.defaultTimeToLive,
        retention: TimeInterval = AgentRequestStateMachine.defaultRetention
    ) {
        self.timeToLive = timeToLive
        self.retention = retention
    }

    /// True while the slot holds a request that is open at `now`.
    public func hasOpenRequest(at now: Date) -> Bool {
        guard let machine = record?.machine else { return false }
        return machine.state.isOpen && !machine.isExpiryDue(at: now)
    }

    /// The request's state at `now`, or nil when no retained request has this id.
    public func status(of id: UUID, at now: Date) -> AgentRequestStatus? {
        var copy = self
        _ = copy.refresh(at: now)
        guard let record = copy.record, record.summary.id == id else { return nil }
        return AgentRequestStatus(summary: record.summary, state: record.machine.state)
    }

    /// Whether `refresh(at:)` would change anything.
    public func needsRefresh(at now: Date) -> Bool {
        guard let machine = record?.machine else { return false }
        return machine.isExpiryDue(at: now) || !machine.isRetained(at: now)
    }

    /// Expires a staged request whose time is up and drops a result whose retention has lapsed.
    public mutating func refresh(at now: Date) -> [Effect] {
        guard var current = record else { return [] }
        var effects: [Effect] = []
        if current.machine.isExpiryDue(at: now) {
            effects = (try? current.machine.handle(.ttlElapsed, at: now)) ?? []
            record = current
        }
        if !current.machine.isRetained(at: now) { record = nil }
        return effects
    }

    /// Stages `summary` at `now`, replacing a resolved request; refused while another is open.
    public mutating func stage(_ summary: AgentRequestSummary, at now: Date) -> Answer<AgentRequestSummary, DeletionPlanningError> {
        let expired = refresh(at: now)
        guard !hasOpenRequest(at: now) else {
            return Answer(result: .failure(.agentRequestOpen), effects: expired)
        }
        let machine = AgentRequestStateMachine(stagedAt: now, timeToLive: timeToLive, retention: retention)
        record = Record(summary: summary, machine: machine)
        return Answer(result: .success(summary), effects: expired + [.cancelExpiry, .scheduleExpiry(fireAt: machine.expiresAt)])
    }

    /// Applies `event` to request `id` at `now`; nil when no retained request has this id.
    public mutating func send(
        _ event: AgentRequestStateMachine.Event,
        to id: UUID,
        at now: Date
    ) -> Answer<AgentRequestStatus, AgentRequestRefusal>? {
        let expired = refresh(at: now)
        guard var current = record, current.summary.id == id else { return nil }
        do {
            let effects = try current.machine.handle(event, at: now)
            record = current
            let status = AgentRequestStatus(summary: current.summary, state: current.machine.state)
            return Answer(result: .success(status), effects: expired + effects)
        } catch {
            return Answer(result: .failure(error), effects: expired)
        }
    }

    /// Handles the staging timer: expires a due request, or reschedules one the timer reached early.
    public mutating func expiryTimerFired(at now: Date) -> [Effect] {
        let expired = refresh(at: now)
        guard expired.isEmpty, let machine = record?.machine, machine.state == .staged else { return expired }
        return [.scheduleExpiry(fireAt: machine.expiresAt)]
    }
}
