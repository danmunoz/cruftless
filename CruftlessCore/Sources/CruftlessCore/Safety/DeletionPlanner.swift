import Foundation

/// Builds review-ready `DeletionPlan`s from what a screen has on hand.
public enum DeletionPlanner {
    /// Plans a clear of every root belonging to one tracked location.
    public static func wholeLocation(
        _ entry: InventoryEntry,
        context: PlanningContext
    ) throws -> DeletionPlan {
        let location = entry.location
        try requireMutationSupport(location)
        guard location.tier.isDeletable else {
            throw DeletionPlanningError.notDeletable(title: location.title)
        }
        // A row that skipped protected roots is refused whole, never shrunk to the roots it could read.
        if let need = entry.accessNeed {
            throw DeletionPlanningError.needsAccess(title: location.title, need: need)
        }
        if let reason = entry.unavailableReason {
            throw DeletionPlanningError.unavailable(title: location.title, reason: reason)
        }

        guard !location.tier.isFlagged else {
            throw DeletionPlanningError.flaggedLocation(title: location.title)
        }

        try requirePathDeletion(location)

        let (targets, freeableByTarget) = try wholeLocationTargets(entry, context: context)
        try rejectOverlaps(among: targets)
        // Allocated bytes stay on each target; the clone-aware figure is Review's estimate only.
        // The location's figure is exact unless the plan leaves part of the location behind.
        let plan = DeletionPlan.plannedBatch(
            targets,
            affectedLocationIds: [location.id],
            policyGeneration: context.policyGeneration,
            estimatedFreeableBytes: entry.eligibleFreeableBytes,
            freeableBasis: entry.eligibleCleanupBytes == entry.reclaimableBytes ? .exact : .locationFloor,
            freeableBytesByTargetID: freeableByTarget
        )
        guard !plan.isEmpty else {
            throw DeletionPlanningError.nothingToPlan(title: location.title)
        }
        return plan
    }

    /// Every root's targets with what each frees alone: a custom root's children, else the root itself.
    private static func wholeLocationTargets(
        _ entry: InventoryEntry,
        context: PlanningContext
    ) throws -> (targets: [DeletionTarget], freeable: [String: Int64]) {
        let location = entry.location
        let pathGuard = PathGuard(roots: location.resolveRoots(), protectedPaths: context.protectedPaths)
        var targets: [DeletionTarget] = []
        var freeable: [String: Int64] = [:]
        for root in entry.roots {
            if location.isCustomRoot(root.url) {
                let children = context.childrenProvider(location)
                try targets.append(contentsOf: customRootTargets(
                    under: root.url,
                    location: location,
                    children: children,
                    pathGuard: pathGuard,
                    context: context
                ))
                freeable.merge(freeableBytesByID(children)) { first, _ in first }
                continue
            }
            let target = try defaultRootTarget(root, entry: entry, pathGuard: pathGuard, context: context)
            targets.append(target)
            freeable[target.id] = root.freeableBytes
        }
        return (targets, freeable)
    }

    /// The single target for one of the location's own roots: the folder itself, through `validateRoot`.
    private static func defaultRootTarget(
        _ root: RootSize,
        entry: InventoryEntry,
        pathGuard: PathGuard,
        context: PlanningContext
    ) throws -> DeletionTarget {
        let location = entry.location
        let name = entry.roots.count > 1
            ? "\(location.title) · \(root.url.lastPathComponent)"
            : location.title
        let validated: ValidatedPath
        do {
            validated = try pathGuard.validateRoot(root.url)
        } catch let error as PathGuardError {
            throw DeletionPlanningError.refused(name: name, error: error)
        }
        guard let fingerprint = Fingerprint.capture(at: root.url) else {
            throw DeletionPlanningError.missingOnDisk(name: name)
        }
        return .path(
            id: "\(entry.id)-\(root.url.lastPathComponent)",
            name: name,
            validatedPath: validated,
            fingerprint: fingerprint,
            tier: location.tier,
            // The copy is the location's own (`LocationCatalog`); the planner only prepends the active-toolchain warning to it.
            consequence: toolchainAwareConsequence(
                base: location.consequence,
                location: location,
                targetURL: root.url,
                activeToolchainOverrideIdentifier: context.activeToolchainOverrideIdentifier
            ),
            reclaimableBytes: root.allocatedBytes
        )
    }

    /// The per-child targets for a redirected root.
    private static func customRootTargets(
        under root: URL,
        location: TrackedLocation,
        children: [ChildEntry],
        pathGuard: PathGuard,
        context: PlanningContext
    ) throws -> [DeletionTarget] {
        let rootPrefix = ProtectedPaths.normalize(root) + "/"
        let inside = children.filter { ProtectedPaths.normalize($0.url).hasPrefix(rootPrefix) }
        return try inside.map { child in
            try target(
                for: child,
                in: location,
                pathGuard: pathGuard,
                context: context,
                displayName: "\(location.title) · \(child.name)"
            )
        }
    }

    /// Plans a clear of a single drill-down child.
    public static func child(
        _ child: ChildEntry,
        in location: TrackedLocation,
        context: PlanningContext
    ) throws -> DeletionPlan {
        try requireMutationSupport(location)
        try requireDeletableLocation(location)
        try requirePathDeletion(location)
        let pathGuard = PathGuard(roots: location.resolveRoots(), protectedPaths: context.protectedPaths)
        let builtTarget = try target(
            for: child,
            in: location,
            pathGuard: pathGuard,
            context: context
        )
        return DeletionPlan.plannedSingle(
            builtTarget,
            affectedLocationIds: [location.id],
            policyGeneration: context.policyGeneration,
            freeableBytes: child.freeableBytes
        )
    }

    /// Plans a clear of several drill-down children at once.
    public static func children(
        _ children: [ChildEntry],
        in location: TrackedLocation,
        context: PlanningContext
    ) throws -> DeletionPlan {
        try requireMutationSupport(location)
        try requireDeletableLocation(location)
        try requirePathDeletion(location)
        if let flagged = children.first(where: { $0.isFlagged }) {
            throw DeletionPlanningError.flaggedItem(name: flagged.name)
        }
        let pathGuard = PathGuard(roots: location.resolveRoots(), protectedPaths: context.protectedPaths)
        let targets = try children.map {
            try target(
                for: $0,
                in: location,
                pathGuard: pathGuard,
                context: context
            )
        }
        try rejectOverlaps(among: targets)

        let total = context.freeableTotal(
            of: CloneSharing.items(children.map { ($0.url, $0.freeableBytes) }),
            in: location.id
        )
        let plan = DeletionPlan.plannedBatch(
            targets,
            affectedLocationIds: [location.id],
            policyGeneration: context.policyGeneration,
            estimatedFreeableBytes: total.isExact ? total.bytes : nil,
            freeableBasis: total.basis,
            freeableBytesByTargetID: freeableBytesByID(children)
        )
        guard !plan.isEmpty else {
            throw DeletionPlanningError.nothingToPlan(title: location.title)
        }
        return plan
    }

    /// Refuses a batch whose targets are not disjoint.
    static func rejectOverlaps(among targets: [DeletionTarget]) throws {
        var seen: [String: String] = [:]
        for target in targets {
            guard let path = target.validatedPath?.path else { continue }
            if seen[path] != nil {
                throw DeletionPlanningError.duplicateTarget(name: target.name)
            }
            seen[path] = target.name
        }

        for (path, name) in seen {
            for (otherPath, otherName) in seen where path.hasPrefix(otherPath + "/") {
                throw DeletionPlanningError.nestedTargets(outer: otherName, inner: name)
            }
        }
    }

    private static func requireDeletableLocation(_ location: TrackedLocation) throws {
        guard location.tier.isDeletable else {
            throw DeletionPlanningError.notDeletable(title: location.title)
        }
    }

    private static func requirePathDeletion(_ location: TrackedLocation) throws {
        guard location.mutationPolicy == .pathDeletion else {
            throw DeletionPlanningError.simulatorLocation(title: location.title)
        }
    }

    private static func requireMutationSupport(_ location: TrackedLocation) throws {
        if location.mutationPolicy == .readOnly {
            throw DeletionPlanningError.readOnlyLocation(title: location.title)
        }
    }

    private static func target(
        for child: ChildEntry,
        in location: TrackedLocation,
        pathGuard: PathGuard,
        context: PlanningContext,
        displayName: String? = nil
    ) throws -> DeletionTarget {
        guard child.tier.isDeletable else {
            throw DeletionPlanningError.notDeletable(title: child.name)
        }

        let validated: ValidatedPath
        do {
            validated = try pathGuard.validate(child.url)
        } catch let error as PathGuardError {
            throw DeletionPlanningError.refused(name: child.name, error: error)
        }
        guard let fingerprint = Fingerprint.capture(at: child.url) else {
            throw DeletionPlanningError.missingOnDisk(name: child.name)
        }
        let precondition = try orphanedProjectPrecondition(for: child)
        return .path(
            id: child.id,
            name: displayName ?? child.name,
            validatedPath: validated,
            fingerprint: fingerprint,
            tier: child.tier,
            consequence: toolchainAwareConsequence(
                base: child.consequence,
                location: location,
                targetURL: child.url,
                activeToolchainOverrideIdentifier: context.activeToolchainOverrideIdentifier
            ),
            reclaimableBytes: child.reclaimableBytes,
            precondition: precondition
        )
    }

    /// Re-reads an orphaned folder's record and keeps the claim checked again right before deletion.
    private static func orphanedProjectPrecondition(for child: ChildEntry) throws -> DeletionPrecondition? {
        guard case let .orphaned(workspacePath) = child.workspace else { return nil }
        let name = Naming.derivedDataFolder(child.name)
        guard DerivedDataWorkspaceReader.isStillOrphaned(folder: child.url, workspacePath: workspacePath) else {
            throw DeletionPlanningError.orphanedProjectChanged(name: name)
        }
        return .derivedDataProjectMissing(folder: child.url, workspacePath: workspacePath, name: name)
    }
}

extension DeletionPlanner {
    /// Each child's own freeable bytes keyed by its id, which is also the id of the path target built from it.
    static func freeableBytesByID(_ children: [ChildEntry]) -> [String: Int64] {
        Dictionary(children.map { ($0.id, $0.freeableBytes) }) { first, _ in first }
    }
}
