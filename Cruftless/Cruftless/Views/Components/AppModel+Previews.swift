#if DEBUG
    import CruftlessCore
    import CruftlessFixtures
    import Foundation

    /// Shared preview models.
    @MainActor
    extension AppModel {
        static func previewPopulated(scannedAt: Date = .now.addingTimeInterval(-360)) -> AppModel {
            let model = AppModel()
            model.inventory = Inventory(
                entries: PreviewFixtures.sampleEntries,
                capacity: PreviewFixtures.sampleCapacity,
                scannedAt: scannedAt
            )
            model.scannedLocationIds = Set(PreviewFixtures.sampleEntries.map(\.location.id))
            return model
        }

        static func previewNothingToReclaim() -> AppModel {
            let model = AppModel()
            model.inventory = Inventory(
                entries: [],
                capacity: PreviewFixtures.sampleCapacity,
                scannedAt: .now.addingTimeInterval(-360)
            )
            return model
        }

        static func previewPlanRefusal() -> AppModel {
            let model = previewPopulated()
            model.planFailure = "Archives hold dSYMs for shipped builds. Delete them one at a time from the Archives screen."
            return model
        }

        /// `entries` replace the populated rows with the same location id.
        static func previewDrillDown(
            _ contents: DrillDownContent,
            for locationId: String,
            entries: [InventoryEntry] = [],
            cloneSharing: CloneSharing? = nil
        ) -> AppModel {
            let model = previewPopulated()
            model.drillDowns[locationId] = contents
            model.cloneSharing[locationId] = cloneSharing
            if !entries.isEmpty {
                let replaced = Set(entries.map(\.id))
                model.inventory = Inventory(
                    entries: PreviewFixtures.sampleEntries.filter { !replaced.contains($0.id) } + entries,
                    capacity: PreviewFixtures.sampleCapacity
                )
            }
            return model
        }

        static func previewDrillDownFailure(
            _ reason: String,
            for locationId: String
        ) -> AppModel {
            previewDrillDown(.unavailable(reason), for: locationId)
        }

        /// A first ever scan, part way through: three locations measured, the rest still pending, and the header total climbing.
        static func previewScanning() -> AppModel {
            let model = AppModel()
            model.scanScheduler = ScanScheduler(active: ScanRequest(scope: .everything, trigger: .user))
            model.scanProgress = PreviewFixtures.partialScanProgress
            return model
        }

        static func previewRescanning(
            measuring location: TrackedLocation = LocationCatalog.derivedData
        ) -> AppModel {
            let model = previewPopulated()
            model.scanScheduler = ScanScheduler(active: ScanRequest(scope: .locations([location.id]), trigger: .user))
            model.scanProgress = PreviewFixtures.rescanProgress(measuring: location)
            return model
        }

        /// The frame before the scan has said what it will cover: no checklist yet, just "Scanning…".
        static func previewScanningWithoutPlan() -> AppModel {
            let model = AppModel()
            model.scanScheduler = ScanScheduler(active: ScanRequest(scope: .everything, trigger: .user))
            return model
        }

        static func previewRestored(scannedAt: Date = .now.addingTimeInterval(-7200)) -> AppModel {
            let model = previewPopulated(scannedAt: scannedAt)
            // Marks every row as restored.
            model.scannedLocationIds = []
            return model
        }

        /// Restored rows with the automatic scan paused, and the refusal an action on one of those rows produces.
        static func previewPausedInLowPowerMode() -> AppModel {
            let model = previewRestored()
            model.isAutomaticScanPaused = true
            model.planFailure = "These sizes are from 2 hours ago. Measuring now: try again in a moment."
            return model
        }

        static func previewFailed(
            _ reason: String = "permission denied",
            locationId: String = LocationCatalog.derivedData.id
        ) -> AppModel {
            let model = AppModel()
            model.setScanFailure(reason, for: locationId)
            return model
        }

        static func previewWithXcodeRunning() -> AppModel {
            let model = previewPopulated()
            model.runningApps = RunningDeveloperApps(names: [RunningDeveloperApps.xcode])
            return model
        }

        static func previewWithXcodeAndSimulatorRunning() -> AppModel {
            let model = previewPopulated()
            model.runningApps = .previewXcodeAndSimulator
            return model
        }
    }
#endif
