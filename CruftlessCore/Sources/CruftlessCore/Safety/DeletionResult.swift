import Foundation

public enum NotAttemptedReason: Sendable, Hashable {
    /// The run was cancelled before execution reached this item.
    case cancelled
    /// The user stopped the run while an earlier item was in progress.
    case stoppedByUser
    case executorBusy
    case policyChanged
    case toolchainChanged
    case unverifiedPlan

    /// User-facing copy for this reason.
    public var copy: String {
        switch self {
        case .cancelled:
            "Not attempted: the operation was cancelled."
        case .stoppedByUser:
            "Not attempted: you stopped the deletion before it reached this item."
        case .executorBusy:
            "Not attempted: another deletion is already running."
        case .policyChanged:
            "Not attempted: platform selection changed after this review was created. Review the current inventory again."
        case .toolchainChanged:
            "Not attempted: the Xcode simulator tools changed or are no longer available. " +
                "Refresh simulator listings and review the action again."
        case .unverifiedPlan:
            "Not attempted: path deletion plans must come from the deletion planner. Review the current inventory again."
        }
    }
}

public enum ItemOutcomeStatus: Sendable, Hashable {
    case succeeded
    case failed(reason: String)
    /// Some of the target came off disk and some did not.
    case partiallyFailed(reason: String)
    /// Nothing was tried on this item, so nothing changed on disk.
    case notAttempted(reason: NotAttemptedReason)

    /// Only a complete delete is a success; a partial one is not.
    public var isSuccess: Bool {
        if case .succeeded = self { return true }
        return false
    }

    /// True only for `partiallyFailed`.
    public var isPartialFailure: Bool {
        if case .partiallyFailed = self { return true }
        return false
    }

    /// True only for `.notAttempted`: an item the run never reached, as opposed to one it reached and failed on.
    public var isNotAttempted: Bool {
        if case .notAttempted = self { return true }
        return false
    }

    /// `nil` for `.notAttempted`: it is not a failure, so it carries no failure reason.
    public var failureReason: String? {
        switch self {
        case .succeeded, .notAttempted:
            nil
        case let .failed(reason), let .partiallyFailed(reason):
            reason
        }
    }

    public var notAttemptedReason: String? {
        guard case let .notAttempted(reason) = self else { return nil }
        return reason.copy
    }
}

public struct ItemOutcome: Sendable, Hashable, Identifiable {
    public var id: String {
        target.id
    }

    public let target: DeletionTarget
    public let status: ItemOutcomeStatus
    /// Allocated bytes: the plan's size for this item on success, or what a partial failure measured as gone.
    public let freedBytes: Int64
    /// What this item frees on its own, as the plan estimated it; never above `freedBytes`.
    public let estimatedFreeableBytes: Int64

    public init(
        target: DeletionTarget,
        status: ItemOutcomeStatus,
        freedBytes: Int64,
        estimatedFreeableBytes: Int64? = nil
    ) {
        self.target = target
        self.status = status
        self.freedBytes = freedBytes
        self.estimatedFreeableBytes = min(max(0, estimatedFreeableBytes ?? freedBytes), max(0, freedBytes))
    }

    /// The same outcome with the plan's freeable estimate for its target, when the plan has one.
    func estimating(_ freeableBytes: Int64?) -> ItemOutcome {
        guard let freeableBytes else { return self }
        return ItemOutcome(target: target, status: status, freedBytes: freedBytes, estimatedFreeableBytes: freeableBytes)
    }
}

/// The immutable outcome of executing a `DeletionPlan`.
public struct DeletionResult: Sendable, Hashable {
    public let items: [ItemOutcome]
    /// How the plan's one wait for `simctl` free space ended; nil when no `simctl` target succeeded.
    public let spaceSettle: SpaceSettleOutcome?
    /// A whole-location plan's own freeable figure, which counts clones shared between its targets once.
    public let planFreeableBytes: Int64?

    /// What the items that came off disk free by estimate: the plan's figure when every item succeeded, else their own sum.
    public var estimatedFreeableBytes: Int64 {
        if allSucceeded, let planFreeableBytes { return planFreeableBytes }
        return items.reduce(0) { sum, item in
            item.status.isSuccess || item.status.isPartialFailure ? sum + item.estimatedFreeableBytes : sum
        }
    }

    /// Allocated bytes of what came off disk, including the part a partially failed item did manage to remove.
    public var totalFreedBytes: Int64 {
        items.reduce(0) { sum, item in
            item.status.isSuccess || item.status.isPartialFailure ? sum + item.freedBytes : sum
        }
    }

    public var succeededCount: Int {
        items.count(where: { $0.status.isSuccess })
    }

    /// Items that came off disk in part.
    public var partiallyFailedCount: Int {
        items.count(where: { $0.status.isPartialFailure })
    }

    /// Items that came off disk not at all.
    public var failedCount: Int {
        items.count(where: {
            !$0.status.isSuccess && !$0.status.isPartialFailure && !$0.status.isNotAttempted
        })
    }

    /// Items nothing was tried on: the run was cancelled or stopped before reaching them, or the executor was busy.
    public var notAttemptedCount: Int {
        items.count(where: { $0.status.isNotAttempted })
    }

    /// Anything that did not come off disk whole.
    public var hasFailures: Bool {
        failedCount > 0 || partiallyFailedCount > 0
    }

    public var allSucceeded: Bool {
        !items.isEmpty && succeededCount == items.count
    }

    public init(items: [ItemOutcome], spaceSettle: SpaceSettleOutcome? = nil, planFreeableBytes: Int64? = nil) {
        self.items = items
        self.spaceSettle = spaceSettle
        self.planFreeableBytes = planFreeableBytes
    }
}
