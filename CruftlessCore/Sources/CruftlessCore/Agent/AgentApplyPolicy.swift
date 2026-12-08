import Foundation

/// The selection session a staged item request opens into, as far as applying it is concerned.
public struct AgentApplySession: Sendable, Equatable {
    public let isReady: Bool
    public let isRefreshing: Bool
    /// The session's live rows, which the request must match exactly.
    public let rows: [CleanupEligibility.Row]

    public init(isReady: Bool, isRefreshing: Bool, rows: [CleanupEligibility.Row]) {
        self.isReady = isReady
        self.isRefreshing = isRefreshing
        self.rows = rows
    }
}

/// What opening a staged request does.
public enum AgentApplyDecision: Sendable, Equatable {
    /// Open Select Items with exactly these rows selected.
    case openSelection(location: TrackedLocation, rows: [CleanupEligibility.Row])
    /// Plan this target and open its Review.
    case openWholeLocation(CleanupPlanTarget)
    /// A scan covering the location is pending, so the request applies once it lands; the notice says so.
    case deferUntilRefreshed(notice: String)
    /// The request is already open on its screens or running.
    case alreadyOpen
    /// The request cannot open now; the notice is shown and the request is left as it is.
    case closed(notice: String)
    /// The request is resolved as refused, and the copy is shown in the popover and returned to the requester.
    case refuse(DeletionPlanningError)
}

/// Decides how a staged request opens, and whether a Delete click on its Review may run.
public enum AgentApplyPolicy {
    /// Shown when the requester withdraws a request the user has open.
    public static let withdrawnNotice = "This request was withdrawn."

    /// Shown when a click on a request waits for the scan measuring its location.
    public static func deferredNotice(title: String) -> String {
        "Cruftless is measuring \(title). This request opens when that scan finishes."
    }

    /// Applies the gates in order; a running cleanup, an open flow or a pending scan leave the request staged.
    public static func decide(
        _ status: AgentRequestStatus?,
        in snapshot: some AgentStagingSnapshot,
        session: AgentApplySession?
    ) -> AgentApplyDecision {
        guard let status else { return .closed(notice: closedNotice(for: nil)) }
        switch status.state {
        case .staged: break
        case .reviewing, .executing: return .alreadyOpen
        case .finished, .declined, .expired, .cancelled, .refused: return .closed(notice: closedNotice(for: status.state))
        }
        do {
            return try resolve(status.summary, in: snapshot, session: session)
        } catch {
            switch error {
            case let .scanPending(title): return .deferUntilRefreshed(notice: deferredNotice(title: title))
            case .deletionInProgress, .cleanupFlowOpen: return .closed(notice: error.localizedDescription)
            default: return .refuse(error)
            }
        }
    }

    /// The notice a Delete click gets when the request is no longer under review, or nil when it may run.
    public static func confirmRefusal(state: AgentRequestStateMachine.State?) -> String? {
        state == .reviewing ? nil : closedNotice(for: state)
    }

    private static func resolve(
        _ request: AgentRequestSummary,
        in snapshot: some AgentStagingSnapshot,
        session: AgentApplySession?
    ) throws(DeletionPlanningError) -> AgentApplyDecision {
        if snapshot.isDeleting { throw .deletionInProgress }
        if snapshot.hasOpenCleanupFlow { throw .cleanupFlowOpen }
        let location = try AgentStagingPolicy.activeLocation(request.locationId, in: snapshot)
        if session?.isRefreshing == true { throw .scanPending(title: location.title) }
        let entry = try AgentStagingPolicy.measuredEntry(for: location, in: snapshot)
        let listing = try AgentStagingPolicy.currentListing(for: location, in: snapshot)
        guard let itemIDs = request.itemIDs else {
            guard entry.canClearWholeLocation else { throw .nothingToPlan(title: location.title) }
            let children = DeletionPlanner.wholeLocationUsesListing(entry) ? listing?.children ?? [] : []
            return .openWholeLocation(.wholeLocation(entry, children: children))
        }
        guard let session, session.isReady else { throw .noListing(title: location.title) }
        let rows = try CleanupEligibility.exactMatch(requested: Set(itemIDs), rows: session.rows, in: location)
        return .openSelection(location: location, rows: rows)
    }

    private static func closedNotice(for state: AgentRequestStateMachine.State?) -> String {
        switch state {
        case .finished, .declined: AgentRequestRefusal.alreadyResolved.localizedDescription
        case .executing: AgentRequestRefusal.cleanupRunning.localizedDescription
        case nil, .staged, .reviewing, .expired, .cancelled, .refused: withdrawnNotice
        }
    }
}
