import CruftlessCore
import Foundation

/// The live state `AgentStagingPolicy` and `AgentScanPolicy` decide against.
extension AppModel: @MainActor AgentStagingSnapshot {
    public var isSetupPending: Bool {
        isWelcomePending
    }

    public var isUninstallInProgress: Bool {
        isUninstalling
    }

    public var openAgentRequestWait: AgentRequestWait? {
        agentRequests.openRequestWait
    }

    /// Decided by `CleanupFlowActivity` from the navigation path, selection mode and every session's stage.
    public var hasOpenCleanupFlow: Bool {
        CleanupFlowActivity.isOpen(
            selectingLocationId: selectingLocationID,
            path: navigationPath.map(Self.flowScreen),
            sessionSteps: cleanupSessions.values.map { Self.sessionStep($0.stage) },
            isPreparingWholeLocationPlan: planningLocationId != nil
        )
    }

    public var activeLocations: [TrackedLocation] {
        activeCatalog.locations
    }

    public var protectedPathPolicy: ProtectedPaths {
        settings.protectedPathPolicy
    }

    public func isMeasuredThisSession(_ locationId: String) -> Bool {
        scannedLocationIds.contains(locationId)
    }

    public func scanFailure(forLocation locationId: String) -> String? {
        scanFailures[locationId]
    }

    /// True for a running or queued scan of the location, and for the launch timer's first scan before it starts.
    public func isScanPending(forLocation locationId: String) -> Bool {
        let catalog = activeCatalog.ids
        return scanScheduler.covers(locationId, catalog: catalog) || (isLaunchScanDue && catalog.contains(locationId))
    }

    public func listing(forLocation locationId: String) -> DrillDownContent? {
        drillDowns[locationId]
    }

    public func listingCloneSharing(forLocation locationId: String) -> CloneSharing? {
        cloneSharing[locationId]
    }

    /// What a command-line `scan --refresh` is decided against.
    public var agentScanConditions: AgentScanConditions {
        var conditions = AgentScanConditions()
        conditions.isSetupPending = isSetupPending
        conditions.isUninstallInProgress = isUninstallInProgress
        conditions.isDeleting = isDeleting
        conditions.hasStartedInitialScan = hasStartedInitialScan
        conditions.isLowPowerMode = ProcessInfo.processInfo.isLowPowerModeEnabled
        conditions.hasOpenCleanupFlow = hasOpenCleanupFlow
        conditions.openAgentRequestWait = openAgentRequestWait
        conditions.lastFullScanCompletedAt = fullScanRecord.completedAt
        conditions.activeScanScope = scanScheduler.active?.scope
        conditions.pendingScanScope = scanScheduler.pending?.scope
        return conditions
    }

    private static func flowScreen(_ route: AppRoute) -> CleanupFlowScreen {
        switch route {
        case let .detail(location): .detail(locationId: location.id)
        case .review, .selectionReview: .review
        case .gradleCacheRisk, .selectionRisk: .riskReview
        case .androidTools: .androidTools
        case .result, .selectionResult: .result
        }
    }

    private static func sessionStep(_ stage: CleanupSelectionStage) -> CleanupSessionStep {
        switch stage {
        case .selection: .selection
        case .gradleRisk: .riskReview
        case .review: .review
        case .executing: .executing
        case .result: .result
        }
    }
}
