import Foundation

/// How a reviewed request's execution ended.
public enum AgentRequestResult: Sendable, Equatable {
    /// The executor ran the plan and reported per item.
    case ran(DeletionResult)
    /// Execution never started, with the reason the requester is told.
    case notAttempted(reason: String)
}

/// Why a request declined an event; `cleanupRunning` is the one a requester sees when cancelling too late.
public enum AgentRequestRefusal: Error, Sendable, Equatable, LocalizedError {
    /// Cancel arrived while the reviewed cleanup runs.
    case cleanupRunning
    /// The request has already reached its final state.
    case alreadyResolved
    /// The event does not apply while the request is in `phase`.
    case notApplicable(phase: AgentRequestPhase)
    /// The staging timer fired before the request's expiry time.
    case notYetExpired

    public var errorDescription: String? {
        switch self {
        case .cleanupRunning: "This cleanup is already running, so it can't be withdrawn."
        case .alreadyResolved: "This request has already finished."
        case let .notApplicable(phase): "This request is \(phase.description), so that step doesn't apply to it."
        case .notYetExpired: "This request has not expired yet."
        }
    }
}

/// The open part of a request's life, named for refusal copy.
public enum AgentRequestPhase: Sendable, Equatable, CustomStringConvertible {
    case staged
    case reviewing
    case executing

    public var description: String {
        switch self {
        case .staged: "waiting for review"
        case .reviewing: "being reviewed"
        case .executing: "running"
        }
    }
}

/// The life of one command-line cleanup request, from staging to its result; it returns effects and performs none.
public struct AgentRequestStateMachine: Sendable, Equatable {
    public static var defaultTimeToLive: TimeInterval {
        15 * 60
    }

    public static var defaultRetention: TimeInterval {
        60 * 60
    }

    public enum State: Sendable, Equatable {
        /// Waiting for the user to open it; the only state the time to live applies to.
        case staged
        /// Open in Select Items or Review.
        case reviewing
        /// The user pressed Delete and the executor runs it.
        case executing
        case finished(AgentRequestResult)
        case declined
        case expired
        case cancelled
        /// The app could no longer apply it, with the reason for the requester.
        case refused(DeletionPlanningError)

        /// True while the request still waits on the user or the executor.
        public var isOpen: Bool {
            switch self {
            case .staged, .reviewing, .executing: true
            case .finished, .declined, .expired, .cancelled, .refused: false
            }
        }
    }

    public enum Event: Sendable, Equatable {
        /// The user opened the request's screens; repeating it while reviewing changes nothing.
        case open
        /// The user left the request's screens without declining, so it waits again.
        case reviewClosed
        /// The user pressed Delete on the request's Review.
        case executionStarted
        case executionFinished(AgentRequestResult)
        /// The user declined the request on its screens.
        case decline
        /// The requester withdrew the request.
        case cancel
        /// The staging timer fired.
        case ttlElapsed
        /// The request can no longer be applied.
        case invalidate(DeletionPlanningError)
    }

    public enum Effect: Sendable, Equatable {
        /// Stop the staging timer: the request left `staged`.
        case cancelExpiry
        /// Start the staging timer so it fires at the given time.
        case scheduleExpiry(fireAt: Date)
        /// Withdraw the Select Items or Review screen open for this request.
        case invalidateReview
        /// The request reached its final state, so waiting requesters can be answered.
        case resolved
    }

    public private(set) var state: State = .staged
    public let stagedAt: Date
    /// When a staged request expires; restarted each time the user leaves its review.
    public private(set) var expiresAt: Date
    /// When the request reached its final state, or nil while it is open.
    public private(set) var resolvedAt: Date?
    public let timeToLive: TimeInterval
    public let retention: TimeInterval

    public init(
        stagedAt: Date,
        timeToLive: TimeInterval = defaultTimeToLive,
        retention: TimeInterval = defaultRetention
    ) {
        self.stagedAt = stagedAt
        expiresAt = stagedAt.addingTimeInterval(timeToLive)
        self.timeToLive = timeToLive
        self.retention = retention
    }

    /// Applies `event` at `now` and returns what the caller must do, or refuses it and changes nothing.
    public mutating func handle(_ event: Event, at now: Date) throws(AgentRequestRefusal) -> [Effect] {
        switch state {
        case .staged: try handleStaged(event, at: now)
        case .reviewing: try handleReviewing(event, at: now)
        case .executing: try handleExecuting(event, at: now)
        case .finished, .declined, .expired, .cancelled, .refused: throw .alreadyResolved
        }
    }

    /// True when the request is staged and its time to live has passed at `now`.
    public func isExpiryDue(at now: Date) -> Bool {
        state == .staged && now >= expiresAt
    }

    /// Whether the request is still answerable at `now`: open, or resolved less than `retention` ago.
    public func isRetained(at now: Date) -> Bool {
        guard let resolvedAt else { return true }
        return now < resolvedAt.addingTimeInterval(retention)
    }

    private mutating func handleStaged(_ event: Event, at now: Date) throws(AgentRequestRefusal) -> [Effect] {
        switch event {
        case .open:
            state = .reviewing
            return [.cancelExpiry]
        case .cancel:
            return resolve(.cancelled, at: now, effects: [.cancelExpiry])
        case .ttlElapsed:
            guard isExpiryDue(at: now) else { throw .notYetExpired }
            return resolve(.expired, at: now, effects: [])
        case let .invalidate(reason):
            return resolve(.refused(reason), at: now, effects: [.cancelExpiry])
        case .reviewClosed, .executionStarted, .executionFinished, .decline:
            throw .notApplicable(phase: .staged)
        }
    }

    private mutating func handleReviewing(_ event: Event, at now: Date) throws(AgentRequestRefusal) -> [Effect] {
        switch event {
        case .open:
            return []
        case .reviewClosed:
            state = .staged
            expiresAt = now.addingTimeInterval(timeToLive)
            return [.scheduleExpiry(fireAt: expiresAt)]
        case .executionStarted:
            state = .executing
            return []
        case .decline:
            return resolve(.declined, at: now, effects: [])
        case .cancel:
            return resolve(.cancelled, at: now, effects: [.invalidateReview])
        case let .invalidate(reason):
            return resolve(.refused(reason), at: now, effects: [.invalidateReview])
        case .executionFinished, .ttlElapsed:
            throw .notApplicable(phase: .reviewing)
        }
    }

    private mutating func handleExecuting(_ event: Event, at now: Date) throws(AgentRequestRefusal) -> [Effect] {
        switch event {
        case let .executionFinished(result):
            return resolve(.finished(result), at: now, effects: [])
        case .cancel:
            throw .cleanupRunning
        case .open, .reviewClosed, .executionStarted, .decline, .ttlElapsed, .invalidate:
            throw .notApplicable(phase: .executing)
        }
    }

    private mutating func resolve(_ final: State, at now: Date, effects: [Effect]) -> [Effect] {
        state = final
        resolvedAt = now
        return effects + [.resolved]
    }
}
