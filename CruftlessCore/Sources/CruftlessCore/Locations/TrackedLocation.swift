import Foundation

/// How a tracked location's contents may be mutated.
public enum MutationPolicy: Sendable, Hashable {
    /// Paths under the location's roots are deleted through `PathGuard`.
    case pathDeletion
    /// Everything goes through `simctl`.
    case simctl
    /// Inventory only. Every planner entry point refuses mutation.
    case readOnly

    public var isReadOnly: Bool {
        self == .readOnly
    }
}

/// A dedicated, reviewed per-item removal route that a `.readOnly` location still offers outside `DeletionPlanner`'s path routes.
public enum ItemRemoval: Sendable, Hashable {
    case none
    /// Eligible cache folders, after a one-time risk acknowledgement.
    case gradleCacheRiskReview
    /// One stopped device at a time, through Google's Android CLI.
    case androidVirtualDevice
    /// One installed SDK package at a time, through Google's Android CLI.
    case androidSDKPackage
    /// Rebuildable entries inside Android Studio's system directories, while Studio is closed.
    case androidStudioCaches
    /// Re-downloadable entries in Gradle User Home that no running Gradle process uses.
    case gradleDownloads
    /// Gradle and Flutter build output inside folders the user chose.
    case projectBuildOutput
}

/// Where a tracked location's size comes from.
public enum SizeSource: Sendable, Hashable {
    /// Walk the location's resolved filesystem roots.
    case filesystemRoots
    /// Size from `SimulatorService.runtimes()`.
    case simulatorRuntimes
}

/// Defines a tracked bloat location, its tier, icon, staleness logic, and root directories.
public struct TrackedLocation: Sendable, Hashable, Identifiable {
    public let id: String
    public let platform: DevelopmentPlatform
    public let title: String
    public let icon: RowIcon
    public let tier: Tier
    public let hasDrillDown: Bool
    public let stalenessSource: StalenessSource
    public let sizeSource: SizeSource
    public let mutationPolicy: MutationPolicy
    public let itemRemoval: ItemRemoval
    public let resolveRoots: @Sendable () -> [URL]

    public let consequence: String
    public let discoveryIssue: @Sendable () -> String?

    /// The roots this location has when nothing outside the app redirects it.
    public let resolveDefaultRoots: (@Sendable () -> [URL])?

    public init(
        id: String,
        platform: DevelopmentPlatform = .apple,
        title: String,
        icon: RowIcon,
        tier: Tier,
        hasDrillDown: Bool,
        stalenessSource: StalenessSource,
        sizeSource: SizeSource = .filesystemRoots,
        mutationPolicy: MutationPolicy = .pathDeletion,
        itemRemoval: ItemRemoval = .none,
        consequence: String? = nil,
        discoveryIssue: @escaping @Sendable () -> String? = { nil },
        resolveRoots: @escaping @Sendable () -> [URL],
        resolveDefaultRoots: (@Sendable () -> [URL])? = nil
    ) {
        self.id = id
        self.platform = platform
        self.title = title
        self.icon = icon
        self.tier = tier
        self.hasDrillDown = hasDrillDown
        self.stalenessSource = stalenessSource
        self.sizeSource = sizeSource
        self.mutationPolicy = mutationPolicy
        self.itemRemoval = itemRemoval
        self.consequence = consequence ?? Self.defaultConsequence(for: tier)
        self.discoveryIssue = discoveryIssue
        self.resolveRoots = resolveRoots
        self.resolveDefaultRoots = resolveDefaultRoots
    }

    /// True when the app can remove nothing in this location: read-only, with no dedicated per-item route.
    public var isInventoryOnly: Bool {
        mutationPolicy.isReadOnly && itemRemoval == .none
    }

    /// True when `DeletionPlanner.wholeLocation` can plan this location: path-deleted, deletable and not flagged.
    public var supportsWholeLocationClear: Bool {
        mutationPolicy == .pathDeletion && tier.isDeletable && !tier.isFlagged
    }

    /// True when Select Items can stage more than one child of this location in one reviewed batch.
    public var supportsBatchSelection: Bool {
        hasDrillDown && !mutationPolicy.isReadOnly && itemRemoval == .none && tier.isDeletable
    }

    /// The fallback consequence for a location with nothing more specific to say: what its tier already promises.
    public static func defaultConsequence(for tier: Tier) -> String {
        switch tier {
        case .regen: "Xcode recreates this on the next build."
        case .judgment: "Needs a re-download or reinstall if you want it back."
        case .irreversible: "This cannot be recovered."
        case .reveal: "Reveal in Finder."
        case .info: "Root-owned. Run the copied command in Terminal to delete."
        }
    }

    /// True when `root` is not one of this location's default roots: it was redirected by configuration this app does not own.
    public func isCustomRoot(_ root: URL) -> Bool {
        guard let resolveDefaultRoots else { return false }
        let rootPath = ProtectedPaths.normalize(root)
        return !resolveDefaultRoots().contains { ProtectedPaths.normalize($0) == rootPath }
    }

    public func hash(into hasher: inout Hasher) {
        hasher.combine(id)
    }

    public static func == (lhs: TrackedLocation, rhs: TrackedLocation) -> Bool {
        lhs.id == rhs.id
    }
}
