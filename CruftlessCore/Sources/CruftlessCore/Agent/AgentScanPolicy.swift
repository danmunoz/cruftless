import Foundation

/// What a command-line `scan --refresh` does.
public enum AgentScanDecision: Sendable, Equatable {
    case refuse(DeletionPlanningError)
    /// No scan has started this session: start the first one through its own entrance.
    case startInitialScan
    /// No scan has started this session and Low Power Mode holds the first one back.
    case deferredForLowPowerMode
    /// The session's last full scan is recent enough to answer with.
    case answerFromCache(scannedAt: Date)
    /// A full scan is running or queued: wait for it instead of queuing another.
    case awaitRunningScan
    /// Start a scan of everything someone is waiting for.
    case startAgentScan
}

/// Whether a command-line scan starts the session's first scan while Low Power Mode is on.
public enum AgentLowPowerScanRule: Sendable, Equatable {
    /// An explicit request, like a click in the popover.
    case scanAnyway
    /// Held back, like the launch timer's scan.
    case deferScan

    /// The rule the app ships with.
    public static let current: AgentLowPowerScanRule = .scanAnyway
}

/// The app state a command-line scan request is decided against.
public struct AgentScanConditions: Sendable, Equatable {
    public var isSetupPending = false
    public var isUninstallInProgress = false
    public var isDeleting = false
    public var hasStartedInitialScan = true
    public var isLowPowerMode = false
    /// A selection or Review the user has open, which a rescan would refresh under them.
    public var hasOpenCleanupFlow = false
    /// When an open command-line request lets another in, or nil when none is open.
    public var openAgentRequestWait: AgentRequestWait?
    /// When this session last finished a scan of every location.
    public var lastFullScanCompletedAt: Date?
    public var activeScanScope: InvalidationScope?
    public var pendingScanScope: InvalidationScope?

    public init() {}

    /// True when a running or queued scan already walks every location.
    var isFullScanInFlight: Bool {
        [activeScanScope, pendingScanScope].contains(.everything)
    }
}

/// Decides a command-line `scan --refresh` without disturbing a cleanup, a person mid-review, or a scan already running.
public enum AgentScanPolicy {
    /// How recent a full scan answers a refresh without walking again.
    public static var defaultFreshness: TimeInterval {
        60
    }

    public static func decide(
        _ conditions: AgentScanConditions,
        at now: Date,
        freshness: TimeInterval = defaultFreshness,
        lowPowerRule: AgentLowPowerScanRule = .current
    ) -> AgentScanDecision {
        if conditions.isSetupPending { return .refuse(.setupPending) }
        if conditions.isUninstallInProgress { return .refuse(.uninstallInProgress) }
        if conditions.isDeleting { return .refuse(.deletionInProgress) }
        guard conditions.hasStartedInitialScan else {
            let deferred = conditions.isLowPowerMode && lowPowerRule == .deferScan
            return deferred ? .deferredForLowPowerMode : .startInitialScan
        }
        if let scannedAt = conditions.lastFullScanCompletedAt, now.timeIntervalSince(scannedAt) < freshness {
            return .answerFromCache(scannedAt: scannedAt)
        }
        if conditions.isFullScanInFlight { return .awaitRunningScan }
        if let wait = conditions.openAgentRequestWait { return .refuse(.agentRequestOpen(wait)) }
        if conditions.hasOpenCleanupFlow { return .refuse(.cleanupFlowOpen) }
        return .startAgentScan
    }
}

/// When this session last finished walking every location, which partial and filesystem-event rescans never move.
public struct FullScanRecord: Sendable, Equatable {
    public private(set) var completedAt: Date?

    public init() {}

    /// Records a finished scan; only a full one under the catalog it started with counts.
    public mutating func recordCompletion(of scope: InvalidationScope, generationMatches: Bool, at now: Date) {
        guard generationMatches, scope == .everything else { return }
        completedAt = now
    }

    /// Forgets the last full scan, for a catalog change that leaves it covering the wrong locations.
    public mutating func reset() {
        completedAt = nil
    }
}
