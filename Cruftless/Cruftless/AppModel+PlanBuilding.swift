import CruftlessCore
import Foundation

/// The plan builder behind selection and whole-location Review, shared with the agent request dry run.
extension AppModel {
    /// The planning context current settings and this session's clone tables give.
    var livePlanningContext: PlanningContext {
        PlanningContext.live(
            protectedPaths: settings.protectedPathPolicy,
            policyGeneration: settings.platformGeneration,
            cloneSharing: cloneSharing
        )
    }

    /// Plans `target` and nothing else: it sets no notice or `planFailure`, navigates nowhere and starts no scan.
    func buildPlan(for target: CleanupPlanTarget, context: PlanningContext? = nil) throws -> DeletionPlan {
        try DeletionPlanner.plan(for: target, context: context ?? livePlanningContext)
    }
}
