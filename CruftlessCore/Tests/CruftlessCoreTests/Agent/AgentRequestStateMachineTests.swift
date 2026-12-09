import CruftlessCore
import Foundation
import Testing

@Suite("Agent request state machine")
struct AgentRequestStateMachineTests {
    private typealias Machine = AgentRequestStateMachine
    private typealias State = Machine.State
    private typealias Event = Machine.Event

    private static let start = Date(timeIntervalSinceReferenceDate: 1_000_000)
    private static let later = start.addingTimeInterval(30)
    private static let done = AgentRequestOutcome(
        items: [.init(id: "derivedData-/tmp/App", status: .notAttempted(reason: "Another cleanup is already running."))]
    )

    private static let allEvents: [Event] = [
        .open, .reviewClosed, .executionStarted, .executionFinished(done), .decline, .cancel, .ttlElapsed,
        .invalidate(.deletionInProgress)
    ]

    /// A machine driven into `state` through legal events.
    private func machine(in state: State) throws -> Machine {
        var machine = Machine(stagedAt: Self.start)
        let path: [Event] = switch state {
        case .staged, .expired: []
        case .reviewing: [.open]
        case .executing: [.open, .executionStarted]
        case let .finished(result): [.open, .executionStarted, .executionFinished(result)]
        case .declined: [.open, .decline]
        case .cancelled: [.cancel]
        case let .refused(reason): [.invalidate(reason)]
        }
        for event in path {
            _ = try machine.handle(event, at: Self.later)
        }
        if case .expired = state {
            _ = try machine.handle(.ttlElapsed, at: machine.expiresAt)
        }
        #expect(machine.state == state)
        return machine
    }

    private func outcome(
        of event: Event,
        from state: State,
        at now: Date = later
    ) throws -> Result<(State, [Machine.Effect]), AgentRequestRefusal> {
        var machine = try machine(in: state)
        do {
            let effects = try machine.handle(event, at: now)
            return .success((machine.state, effects))
        } catch {
            #expect(machine.state == state, "a refused event changes nothing")
            return .failure(error)
        }
    }

    private func expectTransition(
        _ event: Event,
        from state: State,
        to expected: State,
        effects: [Machine.Effect],
        at now: Date = later
    ) throws {
        switch try outcome(of: event, from: state, at: now) {
        case let .success((next, produced)):
            #expect(next == expected, "\(event) from \(state)")
            #expect(produced == effects, "\(event) from \(state)")
        case let .failure(refusal):
            Issue.record("\(event) from \(state) was refused: \(refusal)")
        }
    }

    private func expectRefusal(_ event: Event, from state: State, _ refusal: AgentRequestRefusal) throws {
        switch try outcome(of: event, from: state) {
        case let .success((next, _)):
            Issue.record("\(event) from \(state) moved to \(next)")
        case let .failure(error):
            #expect(error == refusal, "\(event) from \(state)")
        }
    }

    // MARK: - Legal transitions

    @Test("Staged: open starts review, cancel and invalidate resolve, each stopping the timer")
    func stagedTransitions() throws {
        try expectTransition(.open, from: .staged, to: .reviewing, effects: [.cancelExpiry])
        try expectTransition(.cancel, from: .staged, to: .cancelled, effects: [.cancelExpiry, .resolved])
        try expectTransition(
            .invalidate(.scanPending(title: "Derived Data")),
            from: .staged,
            to: .refused(.scanPending(title: "Derived Data")),
            effects: [.cancelExpiry, .resolved]
        )
    }

    @Test("Staged: the timer expires the request only once its time to live has passed")
    func stagedExpiry() throws {
        let expiry = Self.start.addingTimeInterval(Machine.defaultTimeToLive)
        try expectTransition(.ttlElapsed, from: .staged, to: .expired, effects: [.resolved], at: expiry)
        switch try outcome(of: .ttlElapsed, from: .staged, at: expiry.addingTimeInterval(-1)) {
        case .success: Issue.record("expired early")
        case let .failure(error): #expect(error == .notYetExpired)
        }
        let machine = try machine(in: .staged)
        #expect(!machine.isExpiryDue(at: expiry.addingTimeInterval(-1)))
        #expect(machine.isExpiryDue(at: expiry))
    }

    @Test("Reviewing: open again is a no-op; Delete starts execution; decline, cancel and invalidate resolve")
    func reviewingTransitions() throws {
        try expectTransition(.open, from: .reviewing, to: .reviewing, effects: [])
        try expectTransition(.executionStarted, from: .reviewing, to: .executing, effects: [])
        try expectTransition(.decline, from: .reviewing, to: .declined, effects: [.resolved])
        try expectTransition(.cancel, from: .reviewing, to: .cancelled, effects: [.invalidateReview, .resolved])
        try expectTransition(
            .invalidate(.deletionInProgress),
            from: .reviewing,
            to: .refused(.deletionInProgress),
            effects: [.invalidateReview, .resolved]
        )
    }

    @Test("Reviewing: leaving the screens without declining stages the request again with a fresh time to live")
    func reviewClosedRestagesRequest() throws {
        var machine = try machine(in: .reviewing)
        let closedAt = Self.start.addingTimeInterval(Machine.defaultTimeToLive + 600)
        let effects = try machine.handle(.reviewClosed, at: closedAt)
        let expiry = closedAt.addingTimeInterval(Machine.defaultTimeToLive)
        #expect(machine.state == .staged)
        #expect(machine.expiresAt == expiry)
        #expect(effects == [.scheduleExpiry(fireAt: expiry)])
        #expect(!machine.isExpiryDue(at: closedAt))
        _ = try machine.handle(.open, at: closedAt)
        #expect(machine.state == .reviewing)
    }

    @Test("Executing: the execution's outcome resolves it, whether it ran or never started")
    func executingTransitions() throws {
        try expectTransition(.executionFinished(Self.done), from: .executing, to: .finished(Self.done), effects: [.resolved])
    }

    // MARK: - Illegal transitions

    @Test("Cancel while executing is refused with copy the requester can relay")
    func cancelWhileExecuting() throws {
        try expectRefusal(.cancel, from: .executing, .cleanupRunning)
        #expect(AgentRequestRefusal.cleanupRunning.localizedDescription.contains("already running"))
    }

    @Test("The time to live applies to staged requests only")
    func ttlOutsideStaged() throws {
        try expectRefusal(.ttlElapsed, from: .reviewing, .notApplicable(phase: .reviewing))
        try expectRefusal(.ttlElapsed, from: .executing, .notApplicable(phase: .executing))
    }

    @Test("Every event outside the legal table is refused without changing state, naming the phase")
    func illegalEvents() throws {
        let legal: [AgentRequestPhase: Set<String>] = [
            .staged: ["open", "cancel", "ttlElapsed", "invalidate"],
            .reviewing: ["open", "reviewClosed", "executionStarted", "decline", "cancel", "invalidate"],
            .executing: ["executionFinished"]
        ]
        let states: [AgentRequestPhase: State] = [.staged: .staged, .reviewing: .reviewing, .executing: .executing]
        for (phase, allowed) in legal {
            for event in Self.allEvents where !allowed.contains(Self.name(of: event)) {
                let expected: AgentRequestRefusal = phase == .executing && event == .cancel
                    ? .cleanupRunning
                    : .notApplicable(phase: phase)
                try expectRefusal(event, from: states[phase] ?? .staged, expected)
            }
        }
        #expect(AgentRequestRefusal.notApplicable(phase: .executing).localizedDescription.contains("running"))
    }

    @Test("A resolved request refuses every event")
    func resolvedIsFinal() throws {
        let finals: [State] = [.finished(Self.done), .declined, .expired, .cancelled, .refused(.deletionInProgress)]
        for state in finals {
            #expect(!state.isOpen)
            for event in Self.allEvents {
                try expectRefusal(event, from: state, .alreadyResolved)
            }
        }
    }

    // MARK: - Timing

    @Test("Open requests are retained; a resolved one for its retention window only")
    func retention() throws {
        var machine = Machine(stagedAt: Self.start, timeToLive: 60, retention: 3600)
        #expect(machine.expiresAt == Self.start.addingTimeInterval(60))
        #expect(machine.isRetained(at: Self.start.addingTimeInterval(1_000_000)))
        _ = try machine.handle(.cancel, at: Self.later)
        #expect(machine.resolvedAt == Self.later)
        #expect(machine.isRetained(at: Self.later.addingTimeInterval(3599)))
        #expect(!machine.isRetained(at: Self.later.addingTimeInterval(3600)))
    }

    @Test("The defaults are a 15-minute time to live and a 1-hour retention")
    func defaults() {
        #expect(Machine.defaultTimeToLive == 900)
        #expect(Machine.defaultRetention == 3600)
        let machine = Machine(stagedAt: Self.start)
        #expect(machine.state == .staged)
        #expect(machine.state.isOpen)
        #expect(machine.resolvedAt == nil)
    }

    private static func name(of event: Event) -> String {
        switch event {
        case .open: "open"
        case .reviewClosed: "reviewClosed"
        case .executionStarted: "executionStarted"
        case .executionFinished: "executionFinished"
        case .decline: "decline"
        case .cancel: "cancel"
        case .ttlElapsed: "ttlElapsed"
        case .invalidate: "invalidate"
        }
    }
}
