import CruftlessCore
import Foundation

/// An execution that carries a command-line request, so its outcome is reported to that request alone.
struct AgentExecutionRun {
    let requestID: UUID
    let confirmedItemIDs: Set<String>
    let plan: DeletionPlan
}

/// Opens a staged command-line request on the popover's existing screens, and reports how it ended.
extension AppModel {
    /// Opens Review on exactly the request's items, or on the whole location.
    func applyAgentRequest(_ id: UUID) {
        if agentRequests.deferredApplyID == id { agentRequests.deferredApply = nil }
        agentRequests.blockedReason = nil
        var decision = decideAgentApply(id)
        if decision == .alreadyOpen {
            reconcileAgentReview()
            decision = decideAgentApply(id)
        }
        switch decision {
        case .alreadyOpen:
            return
        case let .closed(notice):
            agentRequests.blockedReason = notice
        case .deferUntilRefreshed:
            let locationId = agentRequests.status(of: id)?.summary.locationId ?? ""
            agentRequests.deferredApply = AgentDeferredApply(requestID: id, locationId: locationId, pathAtClick: navigationPath)
        case let .refuse(error):
            refuseAgentRequest(id, error)
        case let .openReview(target):
            openAgentReview(id, target: target)
        }
    }

    /// Declines the request the user has open and ends its screens.
    func declineAgentRequest(_ id: UUID) {
        guard !isDeleting, case .success = agentRequests.send(.decline, to: id) else { return }
        dismissAgentScreens(for: id)
    }

    /// Withdraws the screens of a request the requester cancelled or the app invalidated; the strip says why.
    func withdrawAgentReview(_ id: UUID) {
        dismissAgentScreens(for: id)
    }

    /// Why a Delete click on the request's Review is refused, or nil while the request is under review.
    func agentConfirmRefusal(for id: UUID) -> String? {
        AgentApplyPolicy.confirmRefusal(state: agentRequests.status(of: id)?.state)
    }

    /// Moves a request's Review to executing at the Delete click, or refuses the click once the request has left review.
    func startAgentExecution(_ id: UUID?) -> Bool {
        guard let id else { return true }
        if let notice = agentConfirmRefusal(for: id) {
            dismissAgentScreens(for: id)
            agentRequests.blockedReason = notice
            return false
        }
        agentRequests.send(.executionStarted, to: id)
        return true
    }

    /// Sends `reviewClosed` once the request under review has no Review route left.
    func reconcileAgentReview() {
        guard let id = agentRequests.reviewingRequestID,
              !navigationPath.contains(where: { $0.agentRequestID == id })
        else { return }
        agentRequests.send(.reviewClosed, to: id)
    }

    /// Applies a request that waited on a scan once it lands, if the user is still where they clicked; otherwise forgets the click.
    func resumeDeferredAgentApply(affectedLocationIDs: Set<String>) {
        guard let deferred = agentRequests.deferredApply else { return }
        let resumption = deferred.resumption(
            landedLocationIDs: affectedLocationIDs,
            isStaged: agentRequests.status(of: deferred.requestID)?.state == .staged,
            isPopoverShown: isPopoverShown,
            currentPath: navigationPath
        )
        switch resumption {
        case .wait:
            return
        case .resume:
            applyAgentRequest(deferred.requestID)
        case .drop:
            agentRequests.deferredApply = nil
        }
    }

    /// The items a request's Review confirms: exactly those requested, since that Review cannot change them.
    func agentConfirmedItemIDs(for id: UUID?) -> Set<String> {
        guard let id, let itemIDs = agentRequests.status(of: id)?.summary.itemIDs else { return [] }
        return Set(itemIDs)
    }

    /// Reports how a request's execution ended.
    func finishAgentExecution(_ run: AgentExecutionRun, _ execution: AgentRequestResult) {
        let freeSpace: AgentFreeSpaceChange? = if case .ran = execution, let freeSpaceDelta {
            AgentFreeSpaceChange(before: freeSpaceDelta.before, after: freeSpaceDelta.after, coversPlan: freeSpaceDelta.coversPlan)
        } else {
            nil
        }
        agentRequests.finishExecution(
            of: run.requestID,
            execution,
            confirmedIDs: run.confirmedItemIDs,
            plannedTargets: run.plan.items,
            freeSpace: freeSpace
        )
        if case let .ran(result) = execution, let status = agentRequests.status(of: run.requestID),
           case let .finished(outcome) = status.state {
            let line = AgentRequestNoticeCopy.report(to: status.summary.requester, outcome)
            agentRequests.resultReport = AgentResultReport(result: result, line: line)
        }
    }

    /// Pops the request's Review, leaving any running cleanup alone.
    func dismissAgentScreens(for id: UUID) {
        guard !isDeleting, let index = navigationPath.firstIndex(where: { $0.agentRequestID == id }) else { return }
        pushing { navigationPath.removeSubrange(index...) }
    }

    /// The decision for opening request `id` now; an item request is matched against its location's selection rows.
    private func decideAgentApply(_ id: UUID) -> AgentApplyDecision {
        let status = agentRequests.status(of: id)
        let session = status.flatMap(agentSelectionSession(for:)).map {
            AgentApplySession(isReady: $0.isReady, isRefreshing: $0.isRefreshing, rows: $0.rows.map(\.eligibility))
        }
        return AgentApplyPolicy.decide(status, in: self, session: session)
    }

    /// The selection session whose rows an item request is matched against, brought up to date without starting a scan.
    private func agentSelectionSession(for status: AgentRequestStatus) -> CleanupSelectionSession? {
        guard status.state == .staged, status.summary.itemIDs != nil, !isDeleting, !hasOpenCleanupFlow,
              let location = activeCatalog.locations.first(where: { $0.id == status.summary.locationId })
        else { return nil }
        let session = cleanupSessions[location.id]
            ?? CleanupSelectionSession(location: location, policyGeneration: settings.platformGeneration)
        cleanupSessions[location.id] = session
        synchronizeSelectionSession(session, startsScan: false)
        return session
    }

    /// Resolves the request as refused; the strip shows the reason the requester is given.
    private func refuseAgentRequest(_ id: UUID, _ error: DeletionPlanningError) {
        agentRequests.send(.invalidate(error), to: id)
    }

    /// Plans `target` and opens its Review, so the user sees exactly what the request deletes and nothing else.
    private func openAgentReview(_ id: UUID, target: CleanupPlanTarget) {
        let plan: DeletionPlan
        do {
            plan = try buildPlan(for: target)
            try target.verify(plan)
        } catch {
            return refuseAgentRequest(id, DeletionPlanningError(wrapping: error))
        }
        guard case .success = agentRequests.send(.open, to: id) else { return }
        openReview(for: plan, agentRequestID: id)
    }
}
