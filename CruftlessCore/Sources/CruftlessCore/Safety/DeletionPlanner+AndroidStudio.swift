import Foundation

extension DeletionPlanner {
    /// Plans the rebuildable Android Studio entries among `children`, refusing the batch if any one is not eligible.
    public static func androidStudioCaches(
        _ children: [ChildEntry],
        in location: TrackedLocation,
        context: PlanningContext,
        home: URL = FileManager.default.homeDirectoryForCurrentUser,
        isStudioRunning: () -> Bool = AndroidStudioProcess.isRunning
    ) throws -> DeletionPlan {
        guard location.id == LocationCatalog.androidStudioSystem.id,
              location.itemRemoval == .androidStudioCaches,
              location.mutationPolicy == .readOnly
        else { throw DeletionPlanningError.readOnlyLocation(title: location.title) }
        guard !children.isEmpty else { throw DeletionPlanningError.nothingToPlan(title: location.title) }
        guard !isStudioRunning() else { throw DeletionPlanningError.androidStudioRunning }

        let pathGuard = PathGuard(roots: [], protectedPaths: context.protectedPaths)
        var seen: Set<String> = []
        var targets: [DeletionTarget] = []
        for child in children {
            let name = displayName(for: child)
            guard AndroidStudioCaches.isEligible(child, home: home, protectedPaths: context.protectedPaths) else {
                throw DeletionPlanningError.unrecognizedAndroidStudioEntry(name: name)
            }
            let validated: ValidatedPath
            do {
                validated = try pathGuard.validateAndroidStudioCacheEntry(child.url, home: home)
            } catch let error as PathGuardError {
                throw DeletionPlanningError.refused(name: name, error: error)
            }
            guard seen.insert(validated.path).inserted else { throw DeletionPlanningError.duplicateTarget(name: name) }
            guard let fingerprint = Fingerprint.capture(at: validated.url) else {
                throw DeletionPlanningError.missingOnDisk(name: name)
            }
            targets.append(.path(
                id: child.id,
                name: name,
                validatedPath: validated,
                fingerprint: fingerprint,
                tier: .regen,
                consequence: "Android Studio rebuilds this. The next launch re-indexes your projects.",
                reclaimableBytes: child.reclaimableBytes,
                precondition: .androidStudioClosed
            ))
        }

        let freeable = freeableBytesByID(children)
        let total = targets.reduce(0) { $0 + (freeable[$1.id] ?? $1.reclaimableBytes) }
        return DeletionPlan.plannedBatch(
            targets,
            confirmLabel: "Clear \(ByteFormatter.format(total))",
            affectedLocationIds: [location.id],
            policyGeneration: context.policyGeneration,
            freeableBytesByTargetID: freeable
        )
    }

    /// "Indexes · Android Studio 2026.1.4" for a recognized entry, the folder name otherwise.
    private static func displayName(for child: ChildEntry) -> String {
        guard let title = AndroidStudioCaches.title(for: child.name) else { return child.name }
        guard let version = AndroidStudioCaches.versionTitle(for: child.url) else { return title }
        return "\(title) · \(version)"
    }
}
