import CruftlessCore
import Foundation

/// What the app does before anyone opens the popover, and what it remembers between launches.
extension AppModel {
    /// How long after launch the unattended first scan runs.
    static var launchScanDelay: Duration {
        .seconds(5)
    }

    /// Who asked for the first scan of the session.
    enum InitialScanSource: Sendable {
        case launchTimer
        case popover
        /// A command-line scan, which `AgentScanPolicy` has already admitted.
        case agent
    }

    // MARK: - Entry points

    /// Called once, from the app delegate.
    func startAtLaunch() {
        restoreSavedInventory()
        startMonitoring(for: activeCatalog)
        guard !isWelcomePending else { return }

        launchScanTask = Task { [weak self] in
            try? await Task.sleep(for: Self.launchScanDelay)
            guard !Task.isCancelled else { return }
            self?.startInitialScanIfNeeded(source: .launchTimer)
        }
    }

    /// Called every time the popover appears.
    func popoverDidAppear() {
        isNavigating = false
        isPopoverShown = true
        agentRequests.popoverVisibilityChanged(isShown: true)
        guard !isUninstalling else { return }
        checkRunningApps()
        startInitialScanIfNeeded(source: .popover)
    }

    // MARK: - First run

    /// Whether an earlier session left a scan behind, which marks someone who has used the app before.
    var hasSavedInventory: Bool {
        inventoryStore.load() != nil
    }

    /// Starts the first scan once the welcome window is finished or closed.
    func welcomeDidFinish() {
        guard isWelcomePending else { return }
        isWelcomePending = false
        startInitialScanIfNeeded(source: .popover)
    }

    // MARK: - The first scan of the session

    /// True from launch until the launch timer's scan starts, and false once Low Power Mode holds that scan back.
    var isLaunchScanDue: Bool {
        launchScanTask != nil && !hasStartedInitialScan && !isAutomaticScanPaused && !isWelcomePending && !isUninstalling
    }

    func startInitialScanIfNeeded(source: InitialScanSource) {
        guard !hasStartedInitialScan, !isWelcomePending, !isUninstalling else { return }

        if source == .launchTimer, ProcessInfo.processInfo.isLowPowerModeEnabled {
            isAutomaticScanPaused = true
            watchForPowerStateChange()
            return
        }

        launchScanTask?.cancel()
        launchScanTask = nil
        powerStateTask?.cancel()
        powerStateTask = nil

        hasStartedInitialScan = true
        isAutomaticScanPaused = false
        startMonitoring(for: activeCatalog)
        startScan(.everything, trigger: source == .agent ? .agent : .user)
    }

    /// Runs the scan that Low Power Mode held back, once it is turned off.
    private func watchForPowerStateChange() {
        guard powerStateTask == nil else { return }

        powerStateTask = Task { [weak self] in
            let changes = NotificationCenter.default.notifications(named: .NSProcessInfoPowerStateDidChange)
            for await _ in changes {
                guard !Task.isCancelled else { return }
                guard !ProcessInfo.processInfo.isLowPowerModeEnabled else { continue }
                self?.startInitialScanIfNeeded(source: .launchTimer)
                return
            }
        }
    }

    // MARK: - Filesystem monitoring

    /// Replaces the FSEvents stream for the active scope.
    func startMonitoring(for catalog: ActiveCatalog) {
        guard !isUninstalling else { return }
        Task {
            let roots = await Task.detached {
                catalog.locations
                    .flatMap { location in
                        location.resolveRoots().map { WatchedRoot(locationId: location.id, url: $0) }
                    }
            }.value
            guard settings.platformGeneration == catalog.generation, !isUninstalling else { return }
            invalidator?.replaceMonitoring(roots: roots, policyGeneration: catalog.generation)
        }
    }

    // MARK: - Remembering the last scan

    /// Puts the last session's rows on screen before anything has been walked.
    private func restoreSavedInventory() {
        guard inventory == nil,
              let snapshot = inventoryStore.load(),
              let restored = snapshot.inventory(capacity: VolumeCapacity.query(), catalog: activeCatalog.locations)
        else { return }

        inventory = restored
        // Keeps the snapshot date independent of partial-rescan timestamps.
        restoredInventoryDate = restored.scannedAt
        preferenceIssues = RootResolver.preferenceIssues()
    }

    /// Writes the current inventory out after a scan completes.
    func persistInventory() {
        guard let inventory, !isUninstalling else { return }
        inventoryStore.save(InventorySnapshot(inventory))
    }

    /// Refuses an action on a row that came from the last session, and starts the scan that will make it actionable.
    func refuseActionOnRestoredInventory() {
        let measured = restoredInventoryDate.map { "from \($0.formatted(.relative(presentation: .named)))" }
            ?? "from the last session"
        let message = "These sizes are \(measured). Measuring now: try again in a moment."
        reportPlanFailure(message)
        restoredRefusalMessage = message

        startInitialScanIfNeeded(source: .popover)
        if activeScan == nil {
            // The first scan of the session has already run and the rows are still restored: it ended without an inventory.
            refreshScan()
        }
    }
}
