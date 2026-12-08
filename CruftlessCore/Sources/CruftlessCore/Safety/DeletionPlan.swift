import Foundation

/// How a plan's freed-space figure was reached.
public enum FreeableBasis: Sendable, Hashable {
    /// Each item's own freeable size added up; low where the items share clones among themselves.
    case itemSum
    /// An item sum because the location shares too many clones between items to count a selection exactly.
    case cappedItemSum
    /// Clones shared among exactly the planned items counted once.
    case exact
    /// The location's freeable less what the plan leaves behind; a floor.
    case locationFloor
}

/// A validated, review-ready plan representing one or more deletion targets.
public struct DeletionPlan: Sendable, Hashable {
    public let items: [DeletionTarget]
    public let confirmLabel: String
    /// Tracked locations affected by execution.
    public let affectedLocationIds: Set<String>
    public let policyGeneration: UInt64
    /// Toolchain snapshot used by simulator listings in this plan.
    public let simulatorToolchainGeneration: UUID?
    package let isPlannerAuthorized: Bool
    package let gradleCacheRiskAcknowledgement: GradleCacheRiskAcknowledgement?
    /// Clone-aware bytes the plan frees as a whole: a whole-location clear, or a selection sized exactly; nil for an item sum.
    public let estimatedFreeableBytes: Int64?
    public let freeableBasis: FreeableBasis
    /// Clone-aware bytes per target id, for the targets that know theirs.
    public let freeableBytesByTargetID: [String: Int64]

    /// Allocated bytes of every target: what the executor's partial-failure accounting compares against.
    public var totalReclaimableBytes: Int64 {
        items.reduce(0) { $0 + $1.reclaimableBytes }
    }

    /// Whether `expectedFreedBytes` counts clones shared among the items, so Review can show it without "about".
    public var isFreeableExact: Bool {
        freeableBasis == .exact
    }

    /// The figure Review shows as the space this plan returns: the plan-wide figure when there is one, else the items' sum.
    public var expectedFreedBytes: Int64 {
        estimatedFreeableBytes ?? items.reduce(0) { $0 + expectedFreedBytes(for: $1) }
    }

    /// The figure Review shows beside one target.
    public func expectedFreedBytes(for target: DeletionTarget) -> Int64 {
        freeableBytesByTargetID[target.id] ?? target.reclaimableBytes
    }

    public var isEmpty: Bool {
        items.isEmpty
    }

    public var count: Int {
        items.count
    }

    public var hasFlaggedItem: Bool {
        items.contains { $0.isFlagged }
    }

    /// Rescan scope derived from affected locations.
    public var rescanScope: InvalidationScope {
        affectedLocationIds.isEmpty ? .everything : .locations(affectedLocationIds)
    }

    init(
        items: [DeletionTarget],
        confirmLabel: String = "Delete Permanently",
        affectedLocationIds: Set<String> = [],
        policyGeneration: UInt64 = 0,
        simulatorToolchainGeneration: UUID? = nil,
        isPlannerAuthorized: Bool = false,
        gradleCacheRiskAcknowledgement: GradleCacheRiskAcknowledgement? = nil,
        estimatedFreeableBytes: Int64? = nil,
        freeableBasis: FreeableBasis = .locationFloor,
        freeableBytesByTargetID: [String: Int64] = [:]
    ) {
        self.items = items
        self.confirmLabel = confirmLabel
        self.affectedLocationIds = affectedLocationIds
        self.policyGeneration = policyGeneration
        self.simulatorToolchainGeneration = simulatorToolchainGeneration
        self.isPlannerAuthorized = isPlannerAuthorized
        self.gradleCacheRiskAcknowledgement = gradleCacheRiskAcknowledgement
        let allocated = items.reduce(Int64(0)) { $0 + $1.reclaimableBytes }
        self.estimatedFreeableBytes = estimatedFreeableBytes.map { min(max(0, $0), allocated) }
        self.freeableBasis = Self.basis(
            freeableBasis,
            hasPlanFigure: estimatedFreeableBytes != nil,
            isSingleKnownItem: items.count == 1 && freeableBytesByTargetID[items[0].id] != nil
        )
        let allocatedByID = Dictionary(items.map { ($0.id, max(0, $0.reclaimableBytes)) }) { first, _ in first }
        self.freeableBytesByTargetID = freeableBytesByTargetID.reduce(into: [:]) { kept, entry in
            guard let held = allocatedByID[entry.key] else { return }
            kept[entry.key] = min(max(0, entry.value), held)
        }
    }

    /// A plan without its own figure sums its items, which is exact only for one item that knows what it frees.
    private static func basis(_ requested: FreeableBasis, hasPlanFigure: Bool, isSingleKnownItem: Bool) -> FreeableBasis {
        if hasPlanFigure { return requested }
        if isSingleKnownItem { return .exact }
        return requested == .cappedItemSum ? .cappedItemSum : .itemSum
    }

    /// Creates a plan for a single explicitly chosen target (supports flagged items).
    public static func single(
        _ target: DeletionTarget,
        confirmLabel: String? = nil,
        affectedLocationIds: Set<String> = [],
        policyGeneration: UInt64 = 0,
        simulatorToolchainGeneration: UUID? = nil
    ) -> DeletionPlan {
        let label: String = if let explicitLabel = confirmLabel {
            explicitLabel
        } else {
            switch target {
            case .simulatorErase:
                "Shut Down and Erase"
            case .path, .simulatorDelete, .xctestSimulatorDelete, .runtimeDelete, .androidAVDDelete, .androidSDKPackageDelete:
                "Delete Permanently"
            }
        }
        return DeletionPlan(
            items: [target],
            confirmLabel: label,
            affectedLocationIds: affectedLocationIds,
            policyGeneration: policyGeneration,
            simulatorToolchainGeneration: simulatorToolchainGeneration
        )
    }

    /// Creates a batch plan, strictly excluding any flagged (⚠) entries.
    public static func batch(
        _ targets: [DeletionTarget],
        confirmLabel: String = "Delete Permanently",
        affectedLocationIds: Set<String> = [],
        policyGeneration: UInt64 = 0
    ) -> DeletionPlan {
        let unflagged = targets.filter { !$0.isFlagged }
        return DeletionPlan(
            items: unflagged,
            confirmLabel: confirmLabel,
            affectedLocationIds: affectedLocationIds,
            policyGeneration: policyGeneration
        )
    }

    package static func plannedSingle(
        _ target: DeletionTarget,
        confirmLabel: String? = nil,
        affectedLocationIds: Set<String> = [],
        policyGeneration: UInt64 = 0,
        simulatorToolchainGeneration: UUID? = nil,
        gradleCacheRiskAcknowledgement: GradleCacheRiskAcknowledgement? = nil,
        freeableBytes: Int64? = nil
    ) -> DeletionPlan {
        let plan = single(
            target,
            confirmLabel: confirmLabel,
            affectedLocationIds: affectedLocationIds,
            policyGeneration: policyGeneration,
            simulatorToolchainGeneration: simulatorToolchainGeneration
        )
        return DeletionPlan(
            items: plan.items,
            confirmLabel: plan.confirmLabel,
            affectedLocationIds: affectedLocationIds,
            policyGeneration: policyGeneration,
            simulatorToolchainGeneration: simulatorToolchainGeneration,
            isPlannerAuthorized: true,
            gradleCacheRiskAcknowledgement: gradleCacheRiskAcknowledgement,
            freeableBytesByTargetID: freeableBytes.map { [target.id: $0] } ?? [:]
        )
    }

    package static func plannedBatch(
        _ targets: [DeletionTarget],
        confirmLabel: String = "Delete Permanently",
        affectedLocationIds: Set<String> = [],
        policyGeneration: UInt64 = 0,
        simulatorToolchainGeneration: UUID? = nil,
        estimatedFreeableBytes: Int64? = nil,
        freeableBasis: FreeableBasis = .locationFloor,
        freeableBytesByTargetID: [String: Int64] = [:]
    ) -> DeletionPlan {
        let plan = batch(
            targets,
            confirmLabel: confirmLabel,
            affectedLocationIds: affectedLocationIds,
            policyGeneration: policyGeneration
        )
        return DeletionPlan(
            items: plan.items,
            confirmLabel: plan.confirmLabel,
            affectedLocationIds: affectedLocationIds,
            policyGeneration: policyGeneration,
            simulatorToolchainGeneration: simulatorToolchainGeneration,
            isPlannerAuthorized: true,
            estimatedFreeableBytes: estimatedFreeableBytes,
            freeableBasis: freeableBasis,
            freeableBytesByTargetID: freeableBytesByTargetID
        )
    }
}
