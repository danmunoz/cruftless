import CruftlessCore
import Foundation

/// The app side of the agent bridge on the main actor, which stages and reads requests and never executes one.
@MainActor
public protocol AgentRequestHost: AnyObject {
    /// The live state rows, listings and gates are read from.
    var agentSnapshot: any AgentStagingSnapshot { get }
    /// What a command-line scan is decided against, also read for scan progress.
    var agentScanConditions: AgentScanConditions { get }
    /// Decides a `scan --refresh` and starts the scan it calls for.
    func requestAgentScan() -> AgentScanDecision
    /// Stages a request for the user's review, or refuses it with Core's copy.
    func stageAgentRequest(
        _ request: AgentStagingRequest,
        requester: AgentRequesterLabel
    ) -> Result<AgentRequestSummary, DeletionPlanningError>
    /// The retained request with this id, or nil when none is retained.
    func agentRequestStatus(_ id: UUID) -> AgentRequestStatus?
    /// The request's state, or its final state when a later request replaced it within its retention.
    func agentRequestResult(_ id: UUID) -> AgentRequestStatus?
    /// Withdraws a staged or reviewed request, or answers nil when no retained request has this id.
    func cancelAgentRequest(_ id: UUID) -> Result<AgentRequestStatus, AgentRequestRefusal>?
    /// The retained request, open or resolved, or nil when the slot is empty.
    var currentAgentRequest: AgentRequestStatus? { get }
}
