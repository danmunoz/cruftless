import CruftlessCore
import Foundation
import Observation

enum AgentStageAnswer: Equatable {
    case staged(AgentRequestSummary)
    /// Nothing was staged; the copy is Core's and the popover shows nothing.
    case refused(DeletionPlanningError)
}

/// The Result line for one finished request, kept with the result it describes.
struct AgentResultReport: Equatable {
    let result: DeletionResult
    let line: String
}

/// A request's live figures, kept with the request they were read for.
struct AgentCachedLiveFigures: Equatable {
    let requestID: UUID
    let figures: AgentRequestLiveFigures?
}

/// Wires the staging snapshot, `AgentStagingPolicy`, the request slot and the `buildPlan` dry run to tasks and `AppModel`.
@MainActor
@Observable
final class AgentRequestCoordinator {
    @ObservationIgnored private unowned let model: AppModel
    @ObservationIgnored private let now: () -> Date
    private var slot: AgentRequestSlot
    @ObservationIgnored private var expiryTask: Task<Void, Never>?
    @ObservationIgnored private var reviewIdleTask: Task<Void, Never>?
    /// Withdraws the screens open for a request when it is cancelled or invalidated under review.
    @ObservationIgnored var withdrawReview: (@MainActor (UUID) -> Void)?
    /// Closes a request's screens without a notice when an unattended review stages it again.
    @ObservationIgnored var closeIdleReview: (@MainActor (UUID) -> Void)?
    /// The request the user opened while a scan of its location was pending, with the screens on show at that click.
    var deferredApply: AgentDeferredApply<AppRoute>?
    /// Why the last Open click could not go ahead; the strip shows it until dismissed.
    var blockedReason: String?
    /// The resolved request whose notice the user has seen or dismissed.
    var acknowledgedNoticeID: UUID?
    /// What the finished request's Result screen says was reported, cleared once that Result leaves.
    var resultReport: AgentResultReport?
    /// The strip on screen, which follows `AgentRequestStripPresentation` rather than every model change.
    var shownStrip: AgentRequestStripState?
    /// The open request's count and size from the live rows, refreshed when the rows or the request change.
    private(set) var liveFigures: AgentCachedLiveFigures?

    /// The request waiting on a scan to open, or nil when none is.
    var deferredApplyID: UUID? {
        deferredApply?.requestID
    }

    init(
        model: AppModel,
        timeToLive: TimeInterval = AgentRequestStateMachine.defaultTimeToLive,
        retention: TimeInterval = AgentRequestStateMachine.defaultRetention,
        reviewIdleLimit: TimeInterval = AgentRequestStateMachine.defaultReviewIdleLimit,
        now: @escaping () -> Date = Date.init
    ) {
        self.model = model
        self.now = now
        slot = AgentRequestSlot(timeToLive: timeToLive, retention: retention, reviewIdleLimit: reviewIdleLimit)
    }

    var hasOpenRequest: Bool {
        applyDueExpiry()
        return slot.hasOpenRequest(at: now())
    }

    /// The retained request as views read it, without applying a due expiry during a render.
    var displayedStatus: AgentRequestStatus? {
        slot.current(at: now())
    }

    /// Stages `request` if every gate passes and a dry-run plan succeeds; it never sets `planFailure`.
    func stage(_ request: AgentStagingRequest, requester: AgentRequesterLabel = .unknown) -> AgentStageAnswer {
        applyDueExpiry()
        let staged: AgentStagedCleanup
        let plan: DeletionPlan
        do {
            staged = try AgentStagingPolicy.evaluate(request, in: model)
        } catch {
            return .refused(error)
        }
        do {
            plan = try model.buildPlan(for: staged.planTarget)
            try staged.planTarget.verify(plan)
        } catch {
            return .refused(DeletionPlanningError(wrapping: error))
        }
        let summary = AgentRequestSummary(
            id: UUID(),
            locationId: staged.location.id,
            itemIDs: staged.itemIDs,
            itemCount: staged.itemIDs?.count ?? plan.count,
            freeableBytes: staged.freeableBytes,
            requester: requester,
            requestedAt: now()
        )
        let answer = slot.stage(summary, at: now())
        if case .success = answer.result {
            blockedReason = nil
            resultReport = nil
            refreshLiveFigures()
        }
        perform(answer.effects, for: summary.id)
        switch answer.result {
        case let .success(staged): return .staged(staged)
        case let .failure(refusal): return .refused(refusal)
        }
    }

    /// The request's state, or nil when no retained request has this id.
    func status(of id: UUID) -> AgentRequestStatus? {
        applyDueExpiry()
        return slot.status(of: id, at: now())
    }

    /// The request's state, or its final state when a later request replaced it within its retention.
    func result(of id: UUID) -> AgentRequestStatus? {
        status(of: id) ?? slot.displacedStatus(of: id, at: now())
    }

    /// Reads the open request's figures from the live rows again; it reads nothing while no request is open.
    func refreshLiveFigures() {
        guard let status = displayedStatus, status.state.isOpen else {
            if liveFigures != nil { liveFigures = nil }
            return
        }
        let cached = AgentCachedLiveFigures(
            requestID: status.summary.id,
            figures: AgentRequestLiveFigures.read(status.summary, in: model)
        )
        if liveFigures != cached { liveFigures = cached }
    }

    /// When the open request lets another in, for the busy refusal, or nil when none is open.
    var openRequestWait: AgentRequestWait? {
        applyDueExpiry()
        return slot.openRequestWait(at: now())
    }

    /// Reports the popover opening or closing, which stops or starts the unattended-review timer.
    func popoverVisibilityChanged(isShown: Bool) {
        perform(slot.popoverVisibilityChanged(isShown: isShown, at: now()), for: nil)
    }

    /// The retained request and its state, open or resolved.
    var current: AgentRequestStatus? {
        applyDueExpiry()
        return slot.current(at: now())
    }

    /// The id of the request the user has open, or nil when none is under review.
    var reviewingRequestID: UUID? {
        guard let current, current.state == .reviewing else { return nil }
        return current.summary.id
    }

    /// Maps an execution the request carried to its per-item outcome and resolves the request with it.
    func finishExecution(
        of id: UUID,
        _ execution: AgentRequestResult,
        confirmedIDs: Set<String>,
        plannedTargets: [DeletionTarget],
        freeSpace: AgentFreeSpaceChange?
    ) {
        guard let status = status(of: id), status.state == .executing else { return }
        let outcome = AgentOutcomeMapper.map(
            requestedIDs: status.summary.itemIDs,
            confirmedIDs: confirmedIDs,
            plannedTargets: plannedTargets,
            execution: execution,
            freeSpace: freeSpace
        )
        send(.executionFinished(outcome), to: id)
    }

    /// Withdraws a staged or reviewed request; nil when no retained request has this id.
    func cancel(_ id: UUID) -> Result<AgentRequestStatus, AgentRequestRefusal>? {
        send(.cancel, to: id)
    }

    /// Applies `event` to request `id` and performs the effects it returns; nil when no retained request has this id.
    @discardableResult
    func send(_ event: AgentRequestStateMachine.Event, to id: UUID) -> Result<AgentRequestStatus, AgentRequestRefusal>? {
        guard let answer = slot.send(event, to: id, at: now()) else { return nil }
        perform(answer.effects, for: id)
        return answer.result
    }

    /// Decides a command-line `scan --refresh` and starts the scan it calls for through the existing entrances.
    func requestScan() -> AgentScanDecision {
        let decision = AgentScanPolicy.decide(model.agentScanConditions, at: now())
        switch decision {
        case .startInitialScan:
            model.startInitialScanIfNeeded(source: .agent)
        case .startAgentScan:
            model.startScan(.everything, trigger: .agent)
        case .refuse, .deferredForLowPowerMode, .answerFromCache, .awaitRunningScan:
            break
        }
        return decision
    }

    #if DEBUG
        /// Puts `summary` in the slot at `stagedAt` and replays `events`, skipping every gate, for previews.
        func seedForPreview(_ summary: AgentRequestSummary, stagedAt: Date, events: [AgentRequestStateMachine.Event]) {
            _ = slot.stage(summary, at: stagedAt)
            for event in events {
                _ = slot.send(event, to: summary.id, at: stagedAt)
            }
        }
    #endif

    /// Resolves a staged request whose time is up, whether or not its timer has fired.
    private func applyDueExpiry() {
        guard slot.needsRefresh(at: now()) else { return }
        perform(slot.refresh(at: now()), for: nil)
    }

    private func perform(_ effects: [AgentRequestStateMachine.Effect], for id: UUID?) {
        for effect in effects {
            switch effect {
            case .cancelExpiry:
                expiryTask?.cancel()
                expiryTask = nil
            case .resolved:
                expiryTask?.cancel()
                expiryTask = nil
                cancelReviewIdleTimer()
                if let deferred = deferredApplyID, slot.status(of: deferred, at: now())?.state.isOpen != true {
                    deferredApply = nil
                }
            case let .scheduleExpiry(date):
                scheduleExpiry(fireAt: date)
            case .invalidateReview:
                if let id { withdrawReview?(id) }
            case let .scheduleReviewIdle(date):
                scheduleReviewIdleTimer(fireAt: date)
            case .cancelReviewIdle:
                cancelReviewIdleTimer()
            case let .closeIdleReview(requestID):
                closeIdleReview?(requestID)
            }
        }
    }

    private func scheduleExpiry(fireAt date: Date) {
        expiryTask?.cancel()
        let delay = max(0, date.timeIntervalSince(now()))
        expiryTask = Task { [weak self] in
            try? await Task.sleep(for: .seconds(delay))
            guard !Task.isCancelled, let self else { return }
            expiryTask = nil
            perform(slot.expiryTimerFired(at: now()), for: nil)
        }
    }

    private func scheduleReviewIdleTimer(fireAt date: Date) {
        reviewIdleTask?.cancel()
        let delay = max(0, date.timeIntervalSince(now()))
        reviewIdleTask = Task { [weak self] in
            try? await Task.sleep(for: .seconds(delay))
            guard !Task.isCancelled, let self else { return }
            reviewIdleTask = nil
            perform(slot.reviewIdleTimerFired(at: now()), for: nil)
        }
    }

    private func cancelReviewIdleTimer() {
        reviewIdleTask?.cancel()
        reviewIdleTask = nil
    }
}
