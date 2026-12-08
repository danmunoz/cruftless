import Foundation

extension DeletionPlanner {
    /// Plans Gradle and Flutter build output inside the user's project folders, refusing the batch if any one is not.
    public static func projectBuildOutput(
        _ children: [ChildEntry],
        in location: TrackedLocation,
        context: PlanningContext,
        folders: [URL] = ProjectFoldersStore.shared.folders()
    ) throws -> DeletionPlan {
        guard location.id == LocationCatalog.projectBuildFolders.id,
              location.itemRemoval == .projectBuildOutput,
              location.mutationPolicy == .readOnly
        else { throw DeletionPlanningError.readOnlyLocation(title: location.title) }
        guard !children.isEmpty else { throw DeletionPlanningError.nothingToPlan(title: location.title) }

        let pathGuard = PathGuard(roots: [], protectedPaths: context.protectedPaths)
        var seen: [String] = []
        var targets: [DeletionTarget] = []
        for child in children {
            let target = try projectBuildTarget(child, in: location, pathGuard: pathGuard, folders: folders)
            guard let path = target.validatedPath?.path else { continue }
            if let outer = seen.first(where: { path == $0 || path.hasPrefix($0 + "/") || $0.hasPrefix(path + "/") }) {
                throw outer == path
                    ? DeletionPlanningError.duplicateTarget(name: target.name)
                    : DeletionPlanningError.nestedTargets(outer: outer, inner: path)
            }
            seen.append(path)
            targets.append(target)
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

    private static func projectBuildTarget(
        _ child: ChildEntry,
        in location: TrackedLocation,
        pathGuard: PathGuard,
        folders: [URL]
    ) throws -> DeletionTarget {
        let name = displayName(for: child.url)
        guard child.id == "\(location.id)-\(ProtectedPaths.normalize(child.url))" else {
            throw DeletionPlanningError.unrecognizedBuildOutput(name: name)
        }
        let validated: ValidatedPath
        do {
            validated = try pathGuard.validateProjectBuildOutput(child.url, folders: folders)
        } catch PathGuardError.outsideAllowlistedRoots {
            throw DeletionPlanningError.unrecognizedBuildOutput(name: name)
        } catch let error as PathGuardError {
            throw DeletionPlanningError.refused(name: name, error: error)
        }
        guard let fingerprint = Fingerprint.capture(at: validated.url) else {
            throw DeletionPlanningError.missingOnDisk(name: name)
        }
        return .path(
            id: child.id,
            name: name,
            validatedPath: validated,
            fingerprint: fingerprint,
            tier: .regen,
            consequence: "The next build recreates this folder. A clean build takes longer.",
            reclaimableBytes: child.reclaimableBytes,
            precondition: .projectBuildOutput(path: validated.path)
        )
    }

    /// "fossil-vault-android · app/build".
    private static func displayName(for output: URL) -> String {
        let title = ProjectBuildOutput.title(for: output)
        guard let project = ProjectBuildOutput.projectName(for: output) else { return title }
        return "\(project) · \(title)"
    }
}
