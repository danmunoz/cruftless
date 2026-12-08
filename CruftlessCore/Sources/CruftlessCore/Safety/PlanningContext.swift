import Foundation

/// Everything `DeletionPlanner` needs that is not the thing being planned.
public struct PlanningContext: Sendable {
    /// The paths the user marked as never-delete, plus the built-in denylist.
    public let protectedPaths: ProtectedPaths

    /// The toolchain Xcode is currently set to use, or `nil` when it is on its bundled default.
    public let activeToolchainOverrideIdentifier: String?
    public let policyGeneration: UInt64

    public let childrenProvider: @Sendable (TrackedLocation) -> [ChildEntry]

    /// This session's clone tables by location id, for sizing a selection exactly.
    public let cloneSharing: [String: CloneSharing]

    public init(
        protectedPaths: ProtectedPaths = .default,
        activeToolchainOverrideIdentifier: String? = nil,
        policyGeneration: UInt64 = 0,
        cloneSharing: [String: CloneSharing] = [:],
        childrenProvider: @escaping @Sendable (TrackedLocation) -> [ChildEntry] = {
            DrillDownProvider.loadChildren(for: $0)
        }
    ) {
        self.protectedPaths = protectedPaths
        self.activeToolchainOverrideIdentifier = activeToolchainOverrideIdentifier
        self.policyGeneration = policyGeneration
        self.cloneSharing = cloneSharing
        self.childrenProvider = childrenProvider
    }

    public static func live(
        protectedPaths: ProtectedPaths,
        policyGeneration: UInt64 = 0,
        cloneSharing: [String: CloneSharing] = [:]
    ) -> PlanningContext {
        PlanningContext(
            protectedPaths: protectedPaths,
            activeToolchainOverrideIdentifier: ActiveToolchain.overrideIdentifier(),
            policyGeneration: policyGeneration,
            cloneSharing: cloneSharing
        )
    }

    public func withChildren(
        _ provider: @escaping @Sendable (TrackedLocation) -> [ChildEntry]
    ) -> PlanningContext {
        PlanningContext(
            protectedPaths: protectedPaths,
            activeToolchainOverrideIdentifier: activeToolchainOverrideIdentifier,
            policyGeneration: policyGeneration,
            cloneSharing: cloneSharing,
            childrenProvider: provider
        )
    }

    /// What `items` in `locationId` free together: exact from this session's table, else their sum.
    func freeableTotal(of items: [CloneSharing.Item], in locationId: String) -> FreeableTotal {
        cloneSharing[locationId]?.freeableBytes(of: items) ?? .sum(items.map(\.freeableBytes))
    }
}

extension FreeableTotal {
    /// The plan basis this total stands for.
    var basis: FreeableBasis {
        if isExact { return .exact }
        return isCapped ? .cappedItemSum : .itemSum
    }
}
