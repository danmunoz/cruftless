import Foundation

extension DeletionPlanner {
    /// Plans re-downloadable Gradle entries, refusing the batch if any one is unrecognized or in use.
    public static func gradleDownloads(
        _ children: [ChildEntry],
        in location: TrackedLocation,
        context: PlanningContext,
        roots: [URL]? = nil,
        processes: GradleProcessSnapshot? = nil
    ) throws -> DeletionPlan {
        guard location.id == LocationCatalog.gradleDownloads.id,
              location.itemRemoval == .gradleDownloads,
              location.mutationPolicy == .readOnly
        else { throw DeletionPlanningError.readOnlyLocation(title: location.title) }
        guard !children.isEmpty else { throw DeletionPlanningError.nothingToPlan(title: location.title) }

        let roots = roots ?? location.resolveRoots()
        let processes = processes ?? .current()
        let pathGuard = PathGuard(roots: [], protectedPaths: context.protectedPaths)
        var seen: Set<String> = []
        var targets: [DeletionTarget] = []
        for child in children {
            guard GradleDownloads.isEligible(child, roots: roots),
                  let kind = GradleDownloads.kind(of: child.url, roots: roots)
            else { throw DeletionPlanningError.unrecognizedGradleDownload(name: child.name) }
            let name = reviewName(for: child.name, kind: kind)
            let validated: ValidatedPath
            do {
                validated = try pathGuard.validateGradleDownloadEntry(child.url, roots: roots)
            } catch let error as PathGuardError {
                throw DeletionPlanningError.refused(name: name, error: error)
            }
            guard seen.insert(validated.path).inserted else { throw DeletionPlanningError.duplicateTarget(name: name) }
            guard !processes.isUsing(entryPath: validated.path, version: kind.gradleVersion) else {
                throw DeletionPlanningError.gradleInUse(name: name)
            }
            guard let fingerprint = Fingerprint.capture(at: validated.url) else {
                throw DeletionPlanningError.missingOnDisk(name: name)
            }
            targets.append(.path(
                id: child.id,
                name: name,
                validatedPath: validated,
                fingerprint: fingerprint,
                tier: .judgment,
                consequence: consequence(for: kind),
                reclaimableBytes: child.reclaimableBytes,
                precondition: .gradleIdle(entryPath: validated.path, version: kind.gradleVersion)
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

    /// Distinct in Review, where a version's distribution and its daemon logs would otherwise share a name.
    private static func reviewName(for name: String, kind: GradleDownloadKind) -> String {
        let title = GradleDownloads.title(for: name, kind: kind)
        switch kind {
        case .jdk, .jdkArchive: return title
        case .distribution: return "\(title) distribution"
        case .daemonLogs: return "\(title) daemon logs"
        }
    }

    private static func consequence(for kind: GradleDownloadKind) -> String {
        switch kind {
        case .jdk: "The next build that needs this JDK downloads it again. Offline builds that need it fail."
        case .jdkArchive: "Gradle downloads this archive again if it needs to provision the JDK a second time."
        case .distribution: "The next build with this Gradle version downloads it again. Offline builds with it fail."
        case .daemonLogs: "Removes past daemon logs. Gradle starts new ones with the next build."
        }
    }
}
