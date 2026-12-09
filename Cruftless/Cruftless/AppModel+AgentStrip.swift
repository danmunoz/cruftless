import CruftlessCore
import SwiftUI

/// What the request strip, the menu bar badge and a request's screens read from the coordinator.
extension AppModel {
    /// The strip the model's state calls for, or nil when no request needs one; the strip on screen is `agentRequests.shownStrip`.
    var agentStripState: AgentRequestStripState? {
        let requests = agentRequests
        let status = requests.displayedStatus
        var input = AgentRequestStripPolicy.Input(status: status)
        input.isWaitingOnScan = status.map { requests.deferredApplyID == $0.summary.id } ?? false
        input.acknowledgedRequestID = requests.acknowledgedNoticeID
        input.blockedReason = requests.blockedReason
        if let status, let cached = requests.liveFigures, cached.requestID == status.summary.id {
            input.live = cached.figures
        }
        return AgentRequestStripPolicy.state(for: input)
    }

    /// The menu bar glyph's request mark.
    var agentRequestBadge: AgentRequestBadge {
        AgentRequestBadge(agentRequests.displayedStatus?.state)
    }

    /// Moves the strip on screen toward the model's state, holding height changes `AgentRequestStripPresentation` defers.
    func syncAgentStrip(_ context: AgentRequestStripPresentation.Context, animation: Animation?) {
        let next = agentStripState
        switch AgentRequestStripPresentation.decide(shown: agentRequests.shownStrip, next: next, in: context) {
        case .keep, .hold:
            return
        case .apply:
            agentRequests.shownStrip = next
        case .applyAnimated:
            withAnimation(animation) { agentRequests.shownStrip = next }
        }
    }

    /// Drops an executing strip inside the Result push's own transaction, so the popover resizes once.
    func releaseExecutingAgentStrip() {
        guard case .executing = agentRequests.shownStrip, agentStripState == nil else { return }
        agentRequests.shownStrip = nil
    }

    /// Opens the staged request the strip names.
    func openStagedAgentRequest() {
        guard let id = agentRequests.displayedStatus?.summary.id else { return }
        applyAgentRequest(id)
    }

    /// Dismisses the notice on screen: a refused click clears its reason, a resolved request's notice is acknowledged.
    func dismissAgentNotice(animation: Animation? = nil) {
        guard case let .notice(id, notice) = agentRequests.shownStrip ?? agentStripState else { return }
        if case .blocked = notice {
            agentRequests.blockedReason = nil
            if let status = agentRequests.displayedStatus, !status.state.isOpen {
                agentRequests.acknowledgedNoticeID = status.summary.id
            }
        } else if let id {
            agentRequests.acknowledgedNoticeID = id
        }
        syncAgentStrip(AgentRequestStripPresentation.Context(isUserTransition: true), animation: animation)
    }

    /// Marks the notices on show as seen once the popover closes, so each shows once.
    func acknowledgeAgentNotices() {
        agentRequests.blockedReason = nil
        if let status = agentRequests.displayedStatus, !status.state.isOpen {
            agentRequests.acknowledgedNoticeID = status.summary.id
        }
    }

    /// The Result line saying what was reported, when `result` is the finished request's own.
    func agentReportLine(for result: DeletionResult) -> String? {
        guard let report = agentRequests.resultReport, report.result == result else { return nil }
        return report.line
    }

    /// Forgets the report line once no Result screen is left on the stack.
    func releaseAgentResultReportIfLeft() {
        guard agentRequests.resultReport != nil else { return }
        let showsResult = navigationPath.contains { route in
            switch route {
            case .result, .selectionResult: true
            default: false
            }
        }
        if !showsResult { agentRequests.resultReport = nil }
    }
}
