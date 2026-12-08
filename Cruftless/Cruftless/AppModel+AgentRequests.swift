import CruftlessCore
import Foundation
import Observation

enum AgentStageAnswer: Equatable {
    case staged(AgentRequestSummary)
    /// Nothing was staged; the copy is Core's and the popover shows nothing.
    case refused(DeletionPlanningError)
}

/// Wires the staging snapshot, `AgentStagingPolicy`, the request slot and the `buildPlan` dry run to tasks and `AppModel`.
@MainActor
@Observable
final class AgentRequestCoordinator {
    @ObservationIgnored private unowned let model: AppModel
    @ObservationIgnored private let now: () -> Date
    private var slot: AgentRequestSlot
    @ObservationIgnored private var expiryTask: Task<Void, Never>?
    /// Withdraws the screens open for a request when it is cancelled or invalidated under review.
    @ObservationIgnored var withdrawReview: ((UUID) -> Void)?

    init(
        model: AppModel,
        timeToLive: TimeInterval = AgentRequestStateMachine.defaultTimeToLive,
        retention: TimeInterval = AgentRequestStateMachine.defaultRetention,
        now: @escaping () -> Date = Date.init
    ) {
        self.model = model
        self.now = now
        slot = AgentRequestSlot(timeToLive: timeToLive, retention: retention)
    }

    var hasOpenRequest: Bool {
        applyDueExpiry()
        return slot.hasOpenRequest(at: now())
    }

    /// Stages `request` if every gate passes and a dry-run plan succeeds; it never sets `planFailure`.
    func stage(_ request: AgentStagingRequest) -> AgentStageAnswer {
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
            freeableBytes: staged.freeableBytes
        )
        let answer = slot.stage(summary, at: now())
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
        case .startUserScan:
            model.startScan(.everything, trigger: .user)
        case .refuse, .deferredForLowPowerMode, .answerFromCache, .awaitRunningScan:
            break
        }
        return decision
    }

    /// Resolves a staged request whose time is up, whether or not its timer has fired.
    private func applyDueExpiry() {
        guard slot.needsRefresh(at: now()) else { return }
        perform(slot.refresh(at: now()), for: nil)
    }

    private func perform(_ effects: [AgentRequestStateMachine.Effect], for id: UUID?) {
        for effect in effects {
            switch effect {
            case .cancelExpiry, .resolved:
                expiryTask?.cancel()
                expiryTask = nil
            case let .scheduleExpiry(date):
                scheduleExpiry(fireAt: date)
            case .invalidateReview:
                if let id { withdrawReview?(id) }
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
}
