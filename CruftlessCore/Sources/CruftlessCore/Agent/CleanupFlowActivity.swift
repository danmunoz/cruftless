import Foundation

/// A screen on the popover's navigation path, as far as an open cleanup flow is concerned.
public enum CleanupFlowScreen: Sendable, Equatable {
    case detail(locationId: String)
    /// Review, of a whole location or a selection.
    case review
    /// The Gradle cache risk step, from a row or a selection.
    case riskReview
    case androidTools
    /// A finished cleanup's result, which closes nothing and holds nothing.
    case result
}

/// Where a location's selection session stands.
public enum CleanupSessionStep: Sendable, Equatable {
    case selection
    case riskReview
    case review
    case executing
    case result
}

/// Decides whether the user has a cleanup flow in progress that a request or rescan would disturb.
public enum CleanupFlowActivity {
    /// True for selection mode on a Detail still on the path, a review or risk step, Android tools, or a plan being prepared.
    public static func isOpen(
        selectingLocationId: String?,
        path: [CleanupFlowScreen],
        sessionSteps: [CleanupSessionStep],
        isPreparingWholeLocationPlan: Bool
    ) -> Bool {
        if isPreparingWholeLocationPlan { return true }
        if let id = selectingLocationId, path.contains(.detail(locationId: id)) { return true }
        if path.contains(where: { [.review, .riskReview, .androidTools].contains($0) }) { return true }
        return sessionSteps.contains { [.riskReview, .review, .executing].contains($0) }
    }
}
