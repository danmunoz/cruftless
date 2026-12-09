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
    /// Who sent the request, as the popover names it.
    public let requester: AgentRequesterLabel
    /// When the request was staged, or nil when the caller did not record it.
    public let requestedAt: Date?

    public init(
        id: UUID,
        locationId: String,
        itemIDs: [String]?,
        itemCount: Int,
        freeableBytes: Int64,
        requester: AgentRequesterLabel = .unknown,
        requestedAt: Date? = nil
    ) {
        self.id = id
        self.locationId = locationId
        self.itemIDs = itemIDs
        self.itemCount = itemCount
        self.freeableBytes = freeableBytes
        self.requester = requester
        self.requestedAt = requestedAt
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
/// Expiry and the unattended-review limit are applied lazily against `now`, so a late or lost timer never holds the slot.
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
    /// The resolved request the latest stage replaced, kept for its retention so a requester still waiting can read its result.
    private var displaced: Record?
    public let timeToLive: TimeInterval
    public let retention: TimeInterval
    public let reviewIdleLimit: TimeInterval
    /// When the popover was last closed, or nil while it is shown or before the app reports it closed.
    public private(set) var popoverHiddenSince: Date?

    public init(
        timeToLive: TimeInterval = AgentRequestStateMachine.defaultTimeToLive,
        retention: TimeInterval = AgentRequestStateMachine.defaultRetention,
        reviewIdleLimit: TimeInterval = AgentRequestStateMachine.defaultReviewIdleLimit
    ) {
        self.timeToLive = timeToLive
        self.retention = retention
        self.reviewIdleLimit = reviewIdleLimit
    }

    /// When a request under review with the popover closed is staged again, or nil when none is waiting on that.
    public var reviewIdleDeadline: Date? {
        guard let machine = record?.machine, machine.state == .reviewing,
              let reviewingSince = machine.reviewingSince, let popoverHiddenSince
        else { return nil }
        return max(popoverHiddenSince, reviewingSince).addingTimeInterval(reviewIdleLimit)
    }

    /// True while the slot holds a request that is open at `now`.
    public func hasOpenRequest(at now: Date) -> Bool {
        refreshed(at: now).record?.machine.state.isOpen == true
    }

    /// The request's state at `now`, or nil when no retained request has this id.
    public func status(of id: UUID, at now: Date) -> AgentRequestStatus? {
        guard let current = current(at: now), current.summary.id == id else { return nil }
        return current
    }

    /// The final state of a resolved request a later one replaced, or nil once its retention ends or for any other id.
    public func displacedStatus(of id: UUID, at now: Date) -> AgentRequestStatus? {
        guard let displaced, displaced.summary.id == id, displaced.machine.isRetained(at: now) else { return nil }
        return AgentRequestStatus(summary: displaced.summary, state: displaced.machine.state)
    }

    /// The retained request and its state at `now`, open or resolved, or nil when the slot is empty.
    public func current(at now: Date) -> AgentRequestStatus? {
        guard let record = refreshed(at: now).record else { return nil }
        return AgentRequestStatus(summary: record.summary, state: record.machine.state)
    }

    /// When the open request lets another in, for the busy refusal, or nil when none is open at `now`.
    public func openRequestWait(at now: Date) -> AgentRequestWait? {
        let slot = refreshed(at: now)
        guard let machine = slot.record?.machine else { return nil }
        switch machine.state {
        case .staged:
            return .expiring(in: machine.expiresAt.timeIntervalSince(now))
        case .reviewing:
            return slot.reviewIdleDeadline.map { .expiring(in: $0.timeIntervalSince(now)) } ?? .reviewingNow
        case .executing:
            return .running
        case .finished, .declined, .expired, .cancelled, .refused:
            return nil
        }
    }

    /// Whether `refresh(at:)` would change anything.
    public func needsRefresh(at now: Date) -> Bool {
        guard let machine = record?.machine else { return false }
        if let deadline = reviewIdleDeadline, now >= deadline { return true }
        return machine.isExpiryDue(at: now) || !machine.isRetained(at: now)
    }

    /// Stages an unattended review again, expires a staged request whose time is up, and drops a lapsed result.
    public mutating func refresh(at now: Date) -> [Effect] {
        guard var current = record else { return [] }
        var effects: [Effect] = []
        if let deadline = reviewIdleDeadline, now >= deadline {
            effects += (try? current.machine.handle(.reviewClosed, at: deadline)) ?? []
            effects.append(.closeIdleReview(requestID: current.summary.id))
            record = current
        }
        if current.machine.isExpiryDue(at: now) {
            effects += (try? current.machine.handle(.ttlElapsed, at: now)) ?? []
            record = current
        }
        if !current.machine.isRetained(at: now) { record = nil }
        if let displaced, !displaced.machine.isRetained(at: now) { self.displaced = nil }
        return effects
    }

    /// Stages `summary` at `now`, replacing a resolved request; refused while another is open, with when it lets one in.
    public mutating func stage(_ summary: AgentRequestSummary, at now: Date) -> Answer<AgentRequestSummary, DeletionPlanningError> {
        let expired = refresh(at: now)
        if let wait = openRequestWait(at: now) {
            return Answer(result: .failure(.agentRequestOpen(wait)), effects: expired)
        }
        let machine = AgentRequestStateMachine(stagedAt: now, timeToLive: timeToLive, retention: retention)
        displaced = record ?? displaced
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
        let deadlineBefore = reviewIdleDeadline
        do {
            let effects = try current.machine.handle(event, at: now)
            record = current
            let status = AgentRequestStatus(summary: current.summary, state: current.machine.state)
            return Answer(result: .success(status), effects: expired + effects + reviewIdleEffects(changedFrom: deadlineBefore))
        } catch {
            return Answer(result: .failure(error), effects: expired)
        }
    }

    /// Records the popover opening or closing, which starts or stops the unattended-review timer.
    public mutating func popoverVisibilityChanged(isShown: Bool, at now: Date) -> [Effect] {
        let effects = refresh(at: now)
        if isShown {
            popoverHiddenSince = nil
        } else if popoverHiddenSince == nil {
            popoverHiddenSince = now
        }
        return effects + [reviewIdleDeadline.map { .scheduleReviewIdle(fireAt: $0) } ?? .cancelReviewIdle]
    }

    /// Handles the staging timer: expires a due request, or reschedules one the timer reached early.
    public mutating func expiryTimerFired(at now: Date) -> [Effect] {
        let expired = refresh(at: now)
        guard expired.isEmpty, let machine = record?.machine, machine.state == .staged else { return expired }
        return [.scheduleExpiry(fireAt: machine.expiresAt)]
    }

    /// Handles the unattended-review timer: stages the request again, or reschedules a timer that fired early.
    public mutating func reviewIdleTimerFired(at now: Date) -> [Effect] {
        let effects = refresh(at: now)
        guard effects.isEmpty, let deadline = reviewIdleDeadline else { return effects }
        return [.scheduleReviewIdle(fireAt: deadline)]
    }

    private func refreshed(at now: Date) -> AgentRequestSlot {
        var copy = self
        _ = copy.refresh(at: now)
        return copy
    }

    private func reviewIdleEffects(changedFrom before: Date?) -> [Effect] {
        let after = reviewIdleDeadline
        guard after != before else { return [] }
        return [after.map { .scheduleReviewIdle(fireAt: $0) } ?? .cancelReviewIdle]
    }
}
