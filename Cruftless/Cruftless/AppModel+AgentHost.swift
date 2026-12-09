import CruftlessAgentBridge
import CruftlessCore
import Foundation

/// What the agent socket server reads and asks for, all through `AgentRequestCoordinator`.
extension AppModel: AgentRequestHost {
    public var agentSnapshot: any AgentStagingSnapshot {
        self
    }

    public func requestAgentScan() -> AgentScanDecision {
        agentRequests.requestScan()
    }

    public func stageAgentRequest(
        _ request: AgentStagingRequest,
        requester: AgentRequesterLabel
    ) -> Result<AgentRequestSummary, DeletionPlanningError> {
        switch agentRequests.stage(request, requester: requester) {
        case let .staged(summary): .success(summary)
        case let .refused(error): .failure(error)
        }
    }

    public func agentRequestStatus(_ id: UUID) -> AgentRequestStatus? {
        agentRequests.status(of: id)
    }

    public func agentRequestResult(_ id: UUID) -> AgentRequestStatus? {
        agentRequests.result(of: id)
    }

    public func cancelAgentRequest(_ id: UUID) -> Result<AgentRequestStatus, AgentRequestRefusal>? {
        agentRequests.cancel(id)
    }

    public var currentAgentRequest: AgentRequestStatus? {
        agentRequests.current
    }
}
