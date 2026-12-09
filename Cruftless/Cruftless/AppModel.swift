import AppKit
import CruftlessCore
import Foundation
import Observation
import SwiftUI

public struct FreeSpaceDelta: Hashable, Sendable {
    public let before: Int64
    public let after: Int64
    /// False when some target lives on a volume whose space these readings cannot see.
    public let coversPlan: Bool

    public init(before: Int64, after: Int64, coversPlan: Bool = true) {
        self.before = before
        self.after = after
        self.coversPlan = coversPlan
    }
}

@MainActor
@Observable
public final class AppModel {
    public let settings: SettingsModel
    public var inventory: Inventory? {
        didSet { agentRequests.refreshLiveFigures() }
    }

    /// How far the scan the user is watching has got.
    public internal(set) var scanProgress = ScanProgress()

    /// Admits, queues and throttles scans, one at a time.
    var scanScheduler = ScanScheduler()

    /// Who asked for the scan that is running, or nil when none is.
    var activeScan: ScanTrigger? {
        scanScheduler.active?.trigger
    }

    /// True only while a scan someone asked for is running.
    public var isScanning: Bool {
        activeScan?.showsProgress == true
    }

    /// True while a scan nobody is watching runs: a filesystem event or a command-line request.
    public var isRevalidating: Bool {
        activeScan.map { !$0.showsProgress } ?? false
    }

    var scanFailures: [String: String] = [:]

    public var scanFailure: String? {
        guard !scanFailures.isEmpty else { return nil }
        return scanFailures.keys.sorted()
            .compactMap { id in
                guard let reason = scanFailures[id] else { return nil }
                let title = LocationCatalog.all.first(where: { $0.id == id })?.title ?? "Development location"
                return "\(title): \(reason)"
            }
            .joined(separator: "\n")
    }

    /// Seeds a notice without running a scan.
    func setScanFailure(_ reason: String, for locationId: String) {
        scanFailures[locationId] = reason
    }

    /// Which developer apps are running right now, nil when neither is.
    public var runningApps: RunningDeveloperApps?

    /// The full sentence, shown in Review and carried by the footer's `.help` and accessibility label.
    public var runningAppsWarning: String? {
        runningApps?.warning
    }

    /// The footer's condensed form of the same fact: "Xcode running".
    public var runningAppsFooterLabel: String? {
        runningApps?.footerLabel
    }

    /// What each drill-down screen renders, produced by the scan that measured the location, keyed by location id.
    public internal(set) var drillDowns: [String: DrillDownContent] = [:] {
        didSet { agentRequests.refreshLiveFigures() }
    }

    /// Clone families split between each listing's items, from the walk that produced the listing, keyed by location id.
    public internal(set) var cloneSharing: [String: CloneSharing] = [:] {
        didSet { agentRequests.refreshLiveFigures() }
    }

    /// In-memory selections keyed by tracked location.
    var cleanupSessions: [String: CleanupSelectionSession] = [:]

    /// The location whose Detail screen is in selection mode, if any.
    public internal(set) var selectingLocationID: String?

    public internal(set) var preparingLocationId: String?
    /// The location whose whole-location plan is being prepared.
    public internal(set) var planningLocationId: String?
    /// The `planFailure` text that came from refusing a restored row, cleared when a scan lands.
    var restoredRefusalMessage: String?

    /// The in-flight cold fetch, so a second click supersedes the first and closing the popover cancels it.
    var prepareTask: Task<Void, Never>?

    /// True while the popover is on screen.
    public internal(set) var isPopoverShown = false

    /// True from the moment a push or pop is requested until its animation has logically completed.
    public internal(set) var isNavigating = false

    public var navigationPath: [AppRoute] = []
    public var freeSpaceDelta: FreeSpaceDelta?
    public var firstContact = FirstContactState()

    /// Free space captured when Review opens.
    var reviewFreeSpaceBytes: Int64?

    /// Custom Xcode locations (Derived Data, Archives) refused for safety, with the default root used in their place.
    public var preferenceIssues: [RootPreferenceIssue] = []

    public var planFailure: String?
    public var androidToolsStage: AndroidToolsStage = .checking
    var androidPreparationTask: Task<Void, Never>?
    var androidPreparationID: UUID?
    public let androidAVDRemoval: AndroidAVDRemoval
    public let androidSDKPackageRemoval: AndroidSDKPackageRemoval

    /// True while a plan is being executed.
    public internal(set) var isDeleting = false

    /// Current deletion progress shown in Review.
    public internal(set) var deletionProgress: DeletionProgress?

    /// Per-item state of the plan being executed, shown in Review.
    public internal(set) var deletionRun: DeletionRunState?

    /// Stop request handed to the executor for the plan being executed.
    var deletionStopRequest: DeletionStopRequest?

    /// True once the user asked the running plan to stop after its current item.
    public internal(set) var isDeletionStopRequested = false

    public let scanEngine: ScanEngine
    public let simulatorService: SimulatorService
    public let deletionExecutor: DeletionExecutor
    var invalidator: FSEventsInvalidator?

    var hasStartedInitialScan = false
    /// True while the first-run welcome is on screen, which holds every automatic scan.
    var isWelcomePending = false
    /// Set once a removal of the app's data starts; nothing scans, watches or saves afterwards.
    var isUninstalling = false
    /// Location IDs measured during this session.
    var scannedLocationIds: Set<String> = []
    /// When this session last finished a scan of every location.
    var fullScanRecord = FullScanRecord()

    /// The delayed first scan, cancelled if the popover asks for one sooner.
    var launchScanTask: Task<Void, Never>?

    /// Watches for Low Power Mode ending, and only exists while it is on.
    var powerStateTask: Task<Void, Never>?

    var isAutomaticScanPaused = false

    let inventoryStore: InventoryStore

    /// Cleanup requests from the command line, staged for the user to review.
    @ObservationIgnored private(set) lazy var agentRequests: AgentRequestCoordinator = {
        let coordinator = AgentRequestCoordinator(model: self)
        coordinator.withdrawReview = { [weak self] id in self?.withdrawAgentReview(id) }
        coordinator.closeIdleReview = { [weak self] id in self?.dismissAgentScreens(for: id) }
        return coordinator
    }()

    /// Whether the location still uses restored snapshot data.
    public func isRestored(_ entry: InventoryEntry) -> Bool {
        inventory != nil && !scannedLocationIds.contains(entry.location.id)
    }

    /// Timestamp of the restored snapshot rows.
    var restoredInventoryDate: Date?

    /// Wakes when the throttle's earliest held location comes due.
    var throttleWake: Task<Void, Never>?

    var activeCatalog: ActiveCatalog {
        settings.activeCatalog
    }

    /// True once there are rows to show: from a scan this session, or restored from the last one.
    public var hasScanned: Bool {
        inventory != nil
    }

    public init(
        scanEngine: ScanEngine = ScanEngine(),
        simulatorService: SimulatorService = SimulatorService(),
        deletionExecutor: DeletionExecutor? = nil,
        androidAVDRemoval: AndroidAVDRemoval = AndroidAVDRemoval(),
        androidSDKPackageRemoval: AndroidSDKPackageRemoval? = nil,
        settings: SettingsModel = SettingsModel(),
        inventoryStore: InventoryStore = InventoryStore()
    ) {
        self.androidAVDRemoval = androidAVDRemoval
        let sdkPackageRemoval = androidSDKPackageRemoval ?? AndroidSDKPackageRemoval(tools: androidAVDRemoval.tools)
        self.androidSDKPackageRemoval = sdkPackageRemoval
        self.scanEngine = scanEngine
        self.simulatorService = simulatorService
        self.settings = settings
        self.deletionExecutor = deletionExecutor ?? DeletionExecutor(
            androidAVDRemoval: androidAVDRemoval,
            androidSDKPackageRemoval: sdkPackageRemoval,
            policyGenerationAuthority: settings.policyGenerationAuthority,
            protectedPathsStore: settings.protectedPathsStore
        )
        self.inventoryStore = inventoryStore

        invalidator = FSEventsInvalidator { [weak self] scope in
            Task { @MainActor in
                self?.startScan(scope, trigger: .background)
            }
        }

        settings.onPlatformSelectionChanged = { [weak self] catalog in
            self?.platformSelectionDidChange(catalog)
        }
    }

    public func checkRunningApps() {
        let platforms = activeCatalog.selection.platforms
        let bundleIDs = Set(NSWorkspace.shared.runningApplications.compactMap(\.bundleIdentifier))
        var names: [String] = []
        if platforms.contains(.apple) {
            if bundleIDs.contains("com.apple.dt.Xcode") { names.append(RunningDeveloperApps.xcode) }
            if bundleIDs.contains("com.apple.iphonesimulator") { names.append(RunningDeveloperApps.simulator) }
        }
        var daemonVersions: Set<String> = []
        if platforms.contains(.android) {
            if bundleIDs.contains(where: { $0.hasPrefix("com.google.android.studio") }) {
                names.append(RunningDeveloperApps.androidStudio)
            }
            daemonVersions = GradleProcessSnapshot.current().daemonVersions
            if !daemonVersions.isEmpty { names.append(RunningDeveloperApps.gradle) }
        }
        runningApps = RunningDeveloperApps(names: names, gradleDaemonVersions: daemonVersions)
    }

    /// Rescans everything.
    public func refreshScan() {
        startScan(.everything, trigger: .user)
    }

    /// Rescans only the given locations, merging into the current inventory.
    public func rescan(locationIds: Set<String>) {
        startScan(.locations(locationIds), trigger: .user)
    }

    public func reportPlanFailure(_ message: String) {
        planFailure = message
    }

    public func plan(_ build: (PlanningContext) throws -> DeletionPlan) {
        plan(build, onSuccess: { openReview(for: $0) }, onFailure: { _ in })
    }

    func plan(
        _ build: (PlanningContext) throws -> DeletionPlan,
        onSuccess: (DeletionPlan) -> Void,
        onFailure: (String) -> Void
    ) {
        do {
            let plan = try build(livePlanningContext)
            guard !plan.isEmpty else {
                throw DeletionPlanningError.nothingToPlan(title: "this selection")
            }
            onSuccess(plan)
        } catch {
            reportPlanFailure(error.localizedDescription)
            onFailure(error.localizedDescription)
        }
    }

    /// Runs a reviewed plan; with `agentRequestID`, the outcome is reported to that request and to no other.
    public func executeDeletion(
        plan: DeletionPlan,
        cleanupSessionID: String? = nil,
        alreadyAdmitted: Bool = false,
        agentRequestID: UUID? = nil,
        confirmedItemIDs: Set<String> = []
    ) async {
        guard alreadyAdmitted || startAgentExecution(agentRequestID) else { return }
        let agentRun = agentRequestID.map {
            AgentExecutionRun(requestID: $0, cleanupSessionID: cleanupSessionID, confirmedItemIDs: confirmedItemIDs, plan: plan)
        }
        guard plan.policyGeneration == settings.platformGeneration else {
            abandonForPolicyChange(cleanupSessionID: cleanupSessionID, alreadyAdmitted: alreadyAdmitted, agentRun: agentRun)
            return
        }
        guard alreadyAdmitted || !isDeleting else {
            let message = "Another cleanup is already running. Wait for it to finish before starting this one."
            if let agentRun { finishAgentExecution(agentRun, .notAttempted(reason: message)) }
            if let cleanupSessionID {
                cleanupSessions[cleanupSessionID]?.notice = message
            }
            return
        }
        if !alreadyAdmitted {
            recordReviewCompleted()
            isDeleting = true
            settings.isDeletionExecuting = true
        }
        defer {
            isDeleting = false
            settings.isDeletionExecuting = false
            resumeDeferredScans()
        }

        let coversPlan = FreedSpaceReport.isMeasurable(plan)
        let settleExpectation = await scanEngine.spaceSettleExpectation(for: plan)
        let before = VolumeCapacity.query().freeBytes
        deletionRun = DeletionRunState(plan: plan)
        let result = await runStoppable(plan, settleExpectation: settleExpectation)
        deletionRun?.settle(with: result)
        deletionProgress = nil
        freeSpaceDelta = FreeSpaceDelta(before: before, after: VolumeCapacity.query().freeBytes, coversPlan: coversPlan)
        if let agentRun { finishAgentExecution(agentRun, .ran(result)) }
        // Rescans only locations affected by the plan.
        startScan(plan.rescanScope, trigger: .user)
        presentDeletionResult(result, cleanupSessionID: cleanupSessionID)
        deletionRun = nil
    }

    /// The early return for a plan made under other settings, which reports the request as not attempted.
    private func abandonForPolicyChange(cleanupSessionID: String?, alreadyAdmitted: Bool, agentRun: AgentExecutionRun?) {
        let message = "Platform selection changed after this review was created. Review the current inventory again."
        if let agentRun { finishAgentExecution(agentRun, .notAttempted(reason: message)) }
        if alreadyAdmitted {
            isDeleting = false
            settings.isDeletionExecuting = false
            resumeDeferredScans()
        }
        if let cleanupSessionID, let session = cleanupSessions[cleanupSessionID] {
            session.notice = message
            session.reviewPlan = nil
            session.stage = .selection
            returnToSelection(session)
        } else { reportPlanFailure(message) }
    }
}

/// Where a finished plan's Result goes.
private extension AppModel {
    /// Pushes Result, dropping an executing request strip in the same transaction.
    func presentDeletionResult(_ result: DeletionResult, cleanupSessionID: String?) {
        if let cleanupSessionID, let session = cleanupSessions[cleanupSessionID] {
            session.result = result
            session.freeSpaceDelta = freeSpaceDelta
            session.reviewPlan = nil
            session.stage = .result
            pushing {
                releaseExecutingAgentStrip()
                if case .selectionReview = navigationPath.last { navigationPath.removeLast() }
                push(.selectionResult(session.location))
            }
        } else {
            pushing {
                releaseExecutingAgentStrip()
                if case .review = navigationPath.last {
                    navigationPath.removeLast()
                }
                push(.result(result))
            }
        }
    }
}
