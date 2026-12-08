import CruftlessCore
import Foundation

/// An execution that carries a command-line request, so its outcome is reported to that request alone.
struct AgentExecutionRun {
    let requestID: UUID
    let cleanupSessionID: String?
    let confirmedItemIDs: Set<String>
    let plan: DeletionPlan
}

/// Opens a staged command-line request on the popover's existing screens, and reports how it ended.
extension AppModel {
    /// Opens Select Items with exactly the request's items, or Review for a whole-location request.
    func applyAgentRequest(_ id: UUID) {
        if agentRequests.deferredApplyID == id { agentRequests.deferredApply = nil }
        agentRequests.blockedReason = nil
        var (decision, session) = decideAgentApply(id)
        if decision == .alreadyOpen {
            reconcileAgentReview()
            (decision, session) = decideAgentApply(id)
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
        case let .openSelection(location, rows):
            guard let session else { return refuseAgentRequest(id, .noListing(title: location.title)) }
            openAgentSelection(id, in: session, rows: rows)
        case let .openWholeLocation(target):
            openAgentWholeLocationReview(id, target: target)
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

    /// Sends `reviewClosed` once the request under review has no screen left: no Review route and no selection.
    func reconcileAgentReview() {
        guard let id = agentRequests.reviewingRequestID, !isAgentRequestOnScreen(id) else { return }
        agentRequests.send(.reviewClosed, to: id)
    }

    /// Drops the request a session carries, with any review of it, unless its cleanup has started.
    func releaseAgentRequest(from session: CleanupSelectionSession) {
        guard session.agentRequestID != nil else { return }
        switch session.stage {
        case .executing, .result:
            return
        case .selection, .gradleRisk, .review:
            session.agentRequestID = nil
            session.reviewPlan = nil
            session.stage = .selection
        }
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

    /// Reports how a request's execution ended and stops its session carrying it.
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
        if let sessionID = run.cleanupSessionID, cleanupSessions[sessionID]?.agentRequestID == run.requestID {
            cleanupSessions[sessionID]?.agentRequestID = nil
        }
    }

    /// Ends the request's selection or pops its Review, leaving any running cleanup alone.
    func dismissAgentScreens(for id: UUID) {
        if let session = cleanupSessions.values.first(where: { $0.agentRequestID == id }), session.stage != .executing {
            session.agentRequestID = nil
            if isDeleting {
                endAgentSelectionDuringOtherCleanup(session)
            } else {
                finishSelection(session)
            }
        }
        if !isDeleting, let index = navigationPath.firstIndex(where: { $0.agentRequestID == id }) {
            pushing { navigationPath.removeSubrange(index...) }
        }
    }

    /// Drops a withdrawn selection while another cleanup holds `finishSelection` back, leaving that cleanup's screens alone.
    private func endAgentSelectionDuringOtherCleanup(_ session: CleanupSelectionSession) {
        session.selection.clear()
        session.reviewPlan = nil
        session.stage = .selection
        session.notice = nil
        if isSelecting(in: session.location) { selectingLocationID = nil }
        reconcileAgentReview()
    }

    /// The decision for opening request `id` now, with the selection session an item request applies to.
    private func decideAgentApply(_ id: UUID) -> (AgentApplyDecision, CleanupSelectionSession?) {
        let status = agentRequests.status(of: id)
        let session = status.flatMap(agentSelectionSession(for:))
        let applySession = session.map {
            AgentApplySession(isReady: $0.isReady, isRefreshing: $0.isRefreshing, rows: $0.rows.map(\.eligibility))
        }
        return (AgentApplyPolicy.decide(status, in: self, session: applySession), session)
    }

    private func isAgentRequestOnScreen(_ id: UUID) -> Bool {
        if navigationPath.contains(where: { $0.agentRequestID == id }) { return true }
        return cleanupSessions.values.contains { session in
            guard session.agentRequestID == id else { return false }
            return switch session.stage {
            case .selection: selectingLocationID == session.location.id
            case .gradleRisk, .review, .executing, .result: true
            }
        }
    }

    /// The selection session an item request applies to, created and brought up to date without starting a scan.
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

    /// Selects exactly `rows`, tags the session, and pushes its Detail in the same turn, so the screen holds its rows.
    private func openAgentSelection(_ id: UUID, in session: CleanupSelectionSession, rows: [CleanupEligibility.Row]) {
        let location = session.location
        if let other = selectingLocationID, other != location.id { endSelectionMode() }
        cancelPreparation()
        if session.stage == .result {
            session.result = nil
            session.freeSpaceDelta = nil
            session.reviewPlan = nil
            session.stage = .selection
        }
        session.selection = CleanupSelection(selectedIDs: Set(rows.map(\.id)))
        session.notice = nil
        session.agentRequestID = id
        guard case .success = agentRequests.send(.open, to: id) else {
            session.agentRequestID = nil
            session.selection.clear()
            return
        }
        planFailure = nil
        selectingLocationID = location.id
        pushing {
            navigationPath.removeAll { $0 == .selectionResult(location) }
            push(.detail(location))
        }
    }

    private func openAgentWholeLocationReview(_ id: UUID, target: CleanupPlanTarget) {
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
