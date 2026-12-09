import CruftlessCore
import Foundation

/// Running a scan: admitting a request, following its event stream, and folding what it produced back into the model.
@MainActor
extension AppModel {
    func platformSelectionDidChange(_ catalog: ActiveCatalog) {
        cancelAndroidPreparation()
        guard !isDeleting else { return }
        cancelPreparation()
        planFailure = nil
        scannedLocationIds = []
        fullScanRecord.reset()
        throttleWake?.cancel()
        throttleWake = nil
        scanScheduler.reset()
        scanProgress.reset()
        scanFailures = scanFailures.filter { catalog.ids.contains($0.key) }
        if !catalog.selection.platforms.contains(.apple) {
            preferenceIssues = []
        }
        drillDowns = drillDowns.filter { catalog.ids.contains($0.key) }
        cloneSharing = cloneSharing.filter { catalog.ids.contains($0.key) }
        for session in cleanupSessions.values {
            session.invalidate(
                message: "Platform or protection settings changed. Scan this location again before reviewing.",
                policyChanged: true,
                isRefreshing: catalog.ids.contains(session.location.id)
            )
            session.policyGeneration = catalog.generation
        }

        if let inventory {
            let retainsGradleCleanableBytes = catalog.ids.contains(LocationCatalog.gradleCaches.id)
                && inventory.entries.contains { $0.location.id == LocationCatalog.gradleCaches.id }
            self.inventory = Inventory(
                entries: inventory.entries.filter { catalog.ids.contains($0.id) },
                capacity: inventory.capacity,
                scannedAt: inventory.scannedAt,
                optInReclaimableBytes: retainsGradleCleanableBytes
                    ? inventory.optInReclaimableBytes
                    : 0
            )
        }

        pushing { navigationPath.removeAll(where: shouldRemoveRouteAfterPlatformChange) }
        endSelectionMode()

        Task {
            await scanEngine.invalidate(generation: catalog.generation)
        }
        startMonitoring(for: catalog)
        guard !isWelcomePending else { return }
        refreshScan()
    }

    /// Runs the scan a scope calls for: everything, or just the locations a filesystem event touched.
    func startScan(_ requested: InvalidationScope, trigger: ScanTrigger) {
        guard !isUninstalling else { return }
        let admission = scanScheduler.request(
            ScanRequest(scope: requested, trigger: trigger),
            at: .now,
            catalog: activeCatalog.ids,
            conditions: scanConditions
        )
        follow(admission)
    }

    /// Starts whatever background work a finished deletion was holding back.
    func resumeDeferredScans() {
        guard !isUninstalling else { return }
        follow(scanScheduler.resume(at: .now, catalog: activeCatalog.ids, conditions: scanConditions))
    }

    private var scanConditions: ScanConditions {
        ScanConditions(hasStartedInitialScan: hasStartedInitialScan, isDeleting: isDeleting)
    }

    /// Acts on the scheduler's answer: marks the sessions it will refresh, and runs the scan it started.
    private func follow(_ admission: ScanScheduler.Admission?) {
        scheduleThrottleWake()
        let request: ScanRequest
        switch admission {
        case nil, .declined:
            return
        case let .queued(queued):
            request = queued
        case let .start(started):
            request = started
        }

        let catalog = activeCatalog
        let invalidatedIDs: Set<String> = switch request.scope {
        case .everything: catalog.ids
        case let .locations(ids): ids
        }
        for (id, session) in cleanupSessions where invalidatedIDs.contains(id) {
            session.invalidate(message: "Refreshing this location…")
        }

        guard case .start = admission, !isUninstalling else { return }
        checkRunningApps()
        Task { await self.run(request.scope, catalog: catalog) }
    }

    private func shouldRemoveRouteAfterPlatformChange(_ route: AppRoute) -> Bool {
        if case .result = route { return false }
        if case .selectionResult = route { return false }
        return true
    }

    private func apply(
        _ event: ScanEvent,
        to tally: inout ScanTally,
        tracksProgress: Bool,
        generation: UInt64
    ) {
        guard settings.platformGeneration == generation else { return }
        if tracksProgress { updateProgress(for: event) }
        switch event {
        case .started:
            break
        case .planned, .locationStarted:
            break
        case let .locationScanned(entry):
            tally.scannedIds.insert(entry.location.id)
            tally.landedIds.insert(entry.location.id)
        case let .locationCloneSharing(locationId, sharing):
            cloneSharing[locationId] = sharing
        case let .locationContents(locationId, contents):
            drillDowns[locationId] = contents
            tally.contentsReceived.insert(locationId)
            if tracksProgress, locationId == LocationCatalog.gradleCaches.id {
                scanProgress.recordOptInReclaimableBytes(
                    GradleCacheEntryPolicy.cleanableBytes(
                        in: contents.children ?? [],
                        cacheRoots: LocationCatalog.gradleCaches.resolveRoots()
                    )
                )
            }
        case let .completed(newInventory):
            inventory = newInventory
            scannedLocationIds.formUnion(tally.landedIds)
            clearRestoredRefusal()
            isAutomaticScanPaused = false
            persistInventory()
        case let .failed(locationId, reason):
            tally.scannedIds.insert(locationId)
            tally.failures[locationId] = reason
        }
    }

    /// Drops the "measuring now" notice once a scan has landed.
    private func clearRestoredRefusal() {
        guard let message = restoredRefusalMessage else { return }
        if planFailure == message { planFailure = nil }
        restoredRefusalMessage = nil
    }

    private func updateProgress(for event: ScanEvent) {
        switch event {
        case .started, .completed, .locationContents, .locationCloneSharing, .failed:
            break
        case let .planned(locations):
            scanProgress.plan(locations)
        case let .locationStarted(locationId):
            scanProgress.begin(locationId)
        case let .locationScanned(entry):
            scanProgress.record(entry)
        }
    }

    /// What one scan's events accumulated, folded in after the stream ends.
    private struct ScanTally {
        var failures: [String: String] = [:]
        var scannedIds: Set<String> = []
        /// Records locations that produce `.locationScanned`.
        var landedIds: Set<String> = []
        /// Only `.locationContents` lands here.
        var contentsReceived: Set<String> = []
    }

    private func run(_ scope: InvalidationScope, catalog: ActiveCatalog) async {
        var tally = ScanTally()

        let tracksProgress = activeScan?.showsProgress == true
        scanProgress.reset()

        for await event in await stream(for: scope, catalog: catalog) {
            apply(event, to: &tally, tracksProgress: tracksProgress, generation: catalog.generation)
        }

        guard settings.platformGeneration == catalog.generation else {
            scanScheduler.complete(walked: nil, at: .now)
            scanProgress.reset()
            resumeDeferredScans()
            return
        }

        let failures = tally.failures
        let scannedIds = tally.scannedIds
        let contentsReceived = tally.contentsReceived

        // A scan is authoritative for what it walked, listings included.
        for id in walked(from: scope, touching: scannedIds, catalog: catalog).subtracting(contentsReceived) {
            drillDowns[id] = nil
            cloneSharing[id] = nil
        }

        scanScheduler.complete(walked: walked(from: scope, touching: scannedIds, catalog: catalog), at: .now)
        fullScanRecord.recordCompletion(
            of: scope,
            generationMatches: settings.platformGeneration == catalog.generation,
            at: .now
        )
        scanProgress.reset()
        record(failures: failures, from: scope, touching: scannedIds)
        let affectedIDs: Set<String> = switch scope {
        case .everything: catalog.ids
        case let .locations(ids): ids.union(scannedIds)
        }
        refreshCleanupSessions(affectedLocationIDs: affectedIDs, failures: failures)

        preferenceIssues = catalog.selection.platforms.contains(.apple) ? RootResolver.preferenceIssues() : []

        // Picks up a root whose resolution changed, such as a new Derived Data location; an unchanged set keeps its stream.
        startMonitoring(for: catalog)
        resumeDeferredScans()
    }

    /// The locations a finished scan is authoritative about: the same set `record(failures:)` replaces notices for.
    private func walked(
        from scope: InvalidationScope,
        touching scannedIds: Set<String>,
        catalog: ActiveCatalog
    ) -> Set<String> {
        switch scope {
        case .everything:
            catalog.ids
        case let .locations(requestedIds):
            requestedIds.union(scannedIds)
        }
    }

    /// Re-arms the wake-up for the throttle's earliest held location.
    private func scheduleThrottleWake() {
        throttleWake?.cancel()
        guard let wake = scanScheduler.nextWake else {
            throttleWake = nil
            return
        }

        let delay = max(0, wake.timeIntervalSinceNow)
        throttleWake = Task { [weak self] in
            try? await Task.sleep(for: .seconds(delay))
            guard !Task.isCancelled, let self else { return }
            guard let due = scanScheduler.releaseDue(at: .now) else {
                scheduleThrottleWake()
                return
            }
            startScan(due, trigger: .background)
        }
    }

    private func stream(for scope: InvalidationScope, catalog: ActiveCatalog) async -> AsyncStream<ScanEvent> {
        switch scope {
        case .everything:
            await scanEngine.scan(catalog: catalog.locations, generation: catalog.generation)
        case let .locations(ids):
            await scanEngine.rescan(
                locationIds: ids.intersection(catalog.ids),
                catalog: catalog.locations,
                generation: catalog.generation
            )
        }
    }

    /// Replaces the failure notices this scan is authoritative about, and only those.
    private func record(failures: [String: String], from scope: InvalidationScope, touching scannedIds: Set<String>) {
        switch scope {
        case .everything:
            scanFailures = failures
        case let .locations(requestedIds):
            for id in requestedIds.union(scannedIds) {
                scanFailures[id] = failures[id]
            }
        }
    }
}
