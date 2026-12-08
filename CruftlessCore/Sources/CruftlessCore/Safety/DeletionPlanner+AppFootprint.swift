import Foundation

public extension DeletionPlanner {
    /// Plans the removal of every footprint folder that exists, each as a root of its own.
    ///
    /// An absent folder is skipped. Any folder the guard refuses refuses the whole plan.
    static func appFootprint(
        _ footprint: AppFootprint,
        context: PlanningContext,
        exists: (URL) -> Bool = AppFootprintPlanning.existsWithoutFollowingLinks,
        size: (URL) -> ItemSize = AppFootprintPlanning.measuredSize
    ) throws -> DeletionPlan {
        let present = footprint.folders.filter { exists($0.url) }
        let pathGuard = PathGuard(roots: present.map(\.url), protectedPaths: context.protectedPaths)
        var freeable: [String: Int64] = [:]
        let targets: [DeletionTarget] = try present.map { folder in
            let validated: ValidatedPath
            do {
                validated = try pathGuard.validateRoot(folder.url)
            } catch let error as PathGuardError {
                throw DeletionPlanningError.refused(name: folder.title, error: error)
            }
            guard let fingerprint = Fingerprint.capture(at: folder.url) else {
                throw DeletionPlanningError.missingOnDisk(name: folder.title)
            }
            let measured = size(folder.url)
            let id = "app-footprint-\(folder.id)"
            freeable[id] = measured.freeableBytes
            return .path(
                id: id,
                name: folder.title,
                validatedPath: validated,
                fingerprint: fingerprint,
                tier: .regen,
                consequence: folder.consequence,
                reclaimableBytes: measured.allocatedBytes
            )
        }
        try rejectOverlaps(among: targets)
        return DeletionPlan.plannedBatch(
            targets,
            confirmLabel: "Remove Cruftless Data",
            policyGeneration: context.policyGeneration,
            freeableBytesByTargetID: freeable
        )
    }
}

/// Filesystem reads for planning a footprint removal.
public enum AppFootprintPlanning {
    /// `lstat` only, so a symlinked folder still reaches the guard and is refused there.
    public static func existsWithoutFollowingLinks(_ url: URL) -> Bool {
        var info = stat()
        return lstat(url.path(percentEncoded: false), &info) == 0
    }

    /// Allocated bytes and what deleting the folder alone frees, from one walk with its own inode set.
    public static func measuredSize(_ url: URL) -> ItemSize {
        ItemSize(DirectoryWalker.walk(url: url, inodeSet: InodeSet()))
    }
}
