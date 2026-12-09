import CruftlessAgentProtocol
import CruftlessCore

/// Maps Core refusals to wire errors, always carrying Core's `errorDescription` as the copy.
public enum AgentRefusalMapping {
    /// The wire error a requester receives for `error`: setup pending is unavailable, busy refusals are busy, the rest refused.
    public static func agentError(for error: DeletionPlanningError) -> AgentError {
        let refusal = refusal(for: error)
        switch kind(for: error) {
        case .appUnavailable:
            return AgentError(kind: .appUnavailable, reason: .setupNotFinished, message: refusal.message, refusal: refusal)
        case .busy:
            return AgentError(kind: .busy, message: refusal.message, refusal: refusal)
        default:
            return .refused(refusal)
        }
    }

    /// The error kind the client turns into an exit code: 6 for setup pending, 9 to retry later, 3 otherwise.
    public static func kind(for error: DeletionPlanningError) -> AgentErrorKind {
        if error == .setupPending { return .appUnavailable }
        return isRetryLater(error) ? .busy : .refused
    }

    /// Refusals that clear on their own: Core's busy ones, an uninstall in progress and a scan still measuring the location.
    public static func isRetryLater(_ error: DeletionPlanningError) -> Bool {
        if error.isBusy || error == .uninstallInProgress { return true }
        if case .scanPending = error { return true }
        return false
    }

    /// The stable code, Core's copy, and the requested item id the refusal names, if any.
    public static func refusal(for error: DeletionPlanningError) -> AgentRefusal {
        AgentRefusal(code: code(for: error), message: message(for: error), itemId: itemID(for: error))
    }

    public static func message(for error: DeletionPlanningError) -> String {
        error.errorDescription ?? "This cleanup couldn't be prepared."
    }

    /// A refusal for a request event the state machine declined, with its Core copy.
    public static func refusal(for refusal: AgentRequestRefusal) -> AgentRefusal {
        let code = switch refusal {
        case .cleanupRunning: "cleanupRunning"
        case .alreadyResolved: "alreadyResolved"
        case .notApplicable: "notApplicable"
        case .notYetExpired: "notYetExpired"
        }
        return AgentRefusal(code: code, message: refusal.errorDescription ?? "This request can't be changed now.")
    }

    /// One stable code per case, spelled as the case name.
    public static func code(for error: DeletionPlanningError) -> String {
        error.agentRefusalCode
    }

    /// The requested id a refusal is about, which the requester holds and the copy never prints.
    public static func itemID(for error: DeletionPlanningError) -> String? {
        switch error {
        case let .unknownItem(id, _), let .itemNotSelectable(id, _, _), let .duplicateItem(id, _): id
        default: nil
        }
    }
}

public extension DeletionPlanningError {
    /// The refusal's stable wire code, which a new case must name here before it compiles.
    var agentRefusalCode: String {
        switch self {
        case .notDeletable: "notDeletable"
        case .unavailable: "unavailable"
        case .flaggedLocation: "flaggedLocation"
        case .flaggedItem: "flaggedItem"
        case .simulatorLocation: "simulatorLocation"
        case .readOnlyLocation: "readOnlyLocation"
        case .unrecognizedGradleCacheEntry: "unrecognizedGradleCacheEntry"
        case .unrecognizedAndroidStudioEntry: "unrecognizedAndroidStudioEntry"
        case .androidStudioRunning: "androidStudioRunning"
        case .unrecognizedGradleDownload: "unrecognizedGradleDownload"
        case .gradleInUse: "gradleInUse"
        case .unrecognizedBuildOutput: "unrecognizedBuildOutput"
        case .refused: "pathRefused"
        case .missingOnDisk: "missingOnDisk"
        case .nothingToPlan: "nothingToPlan"
        case .duplicateTarget: "duplicateTarget"
        case .nestedTargets: "nestedTargets"
        case .simulatorNotShutdown: "simulatorNotShutdown"
        case .runtimeNotDeletable: "runtimeNotDeletable"
        case .runtimeBeingDeleted: "runtimeBeingDeleted"
        case .runtimeToolingUnavailable: "runtimeToolingUnavailable"
        case .protectedDescendantInSimulator: "protectedDescendantInSimulator"
        case .simulatorToolchainMismatch: "simulatorToolchainMismatch"
        case .deletionInProgress: "deletionInProgress"
        case .inventoryChanged: "inventoryChanged"
        case .orphanedProjectChanged: "orphanedProjectChanged"
        case .needsAccess: "needsAccess"
        case .separateCleanupRoute: "separateCleanupRoute"
        case .wholeLocationOnly: "wholeLocationOnly"
        case .unknownItem: "unknownItem"
        case .itemNotSelectable: "itemNotSelectable"
        case .duplicateItem: "duplicateItem"
        case .setupPending: "setupPending"
        case .uninstallInProgress: "uninstallInProgress"
        case .agentRequestOpen: "agentRequestOpen"
        case .cleanupFlowOpen: "cleanupFlowOpen"
        case .unknownLocation: "unknownLocation"
        case .locationNotActive: "locationNotActive"
        case .notScanned: "notScanned"
        case .measuredLastSession: "measuredLastSession"
        case .scanPending: "scanPending"
        case .noListing: "noListing"
        case .selectionNotVerified: "selectionNotVerified"
        case .planningFailed: "planningFailed"
        }
    }
}
