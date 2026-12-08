public enum AgentTier: String, AgentWireEnum, CaseIterable {
    case regen
    case judgment
    case irreversible
    case reveal
    case info
    case unknown

    public static var fallback: AgentTier {
        .unknown
    }
}

public enum AgentItemAction: String, AgentWireEnum, CaseIterable {
    case delete
    case erase
    case unknown

    public static var fallback: AgentItemAction {
        .unknown
    }
}

/// Named sets of items the app resolves at staging time.
public enum AgentSelector: String, AgentWireEnum, CaseIterable {
    case orphaned
    case unavailable
    case unknown

    public static var fallback: AgentSelector {
        .unknown
    }

    /// The selectors a user may name on the command line.
    public static let userSelectable: [AgentSelector] = [.orphaned, .unavailable]
}

public struct AgentLocationRow: Sendable, Hashable, Codable {
    public let id: String
    public let title: String
    public let platform: String?
    public let tier: AgentTier
    public let freeableBytes: Int64
    public let measured: Bool
    public let needsAccess: String?
    public let unavailable: String?
    public let itemCount: Int?
    public let allowsItems: Bool
    public let allowsAll: Bool
    public let notRequestableReason: String?

    public init(
        id: String,
        title: String,
        platform: String? = nil,
        tier: AgentTier,
        freeableBytes: Int64,
        measured: Bool,
        needsAccess: String? = nil,
        unavailable: String? = nil,
        itemCount: Int? = nil,
        allowsItems: Bool,
        allowsAll: Bool,
        notRequestableReason: String? = nil
    ) {
        self.id = id
        self.title = title
        self.platform = platform
        self.tier = tier
        self.freeableBytes = freeableBytes
        self.measured = measured
        self.needsAccess = needsAccess
        self.unavailable = unavailable
        self.itemCount = itemCount
        self.allowsItems = allowsItems
        self.allowsAll = allowsAll
        self.notRequestableReason = notRequestableReason
    }
}

public struct AgentItemRow: Sendable, Hashable, Codable {
    public let id: String
    public let name: String
    public let freeableBytes: Int64
    public let tier: AgentTier
    public let staleness: String?
    public let consequence: String?
    public let action: AgentItemAction
    public let selectable: Bool
    public let disabledReason: String?

    public init(
        id: String,
        name: String,
        freeableBytes: Int64,
        tier: AgentTier,
        staleness: String? = nil,
        consequence: String? = nil,
        action: AgentItemAction,
        selectable: Bool,
        disabledReason: String? = nil
    ) {
        self.id = id
        self.name = name
        self.freeableBytes = freeableBytes
        self.tier = tier
        self.staleness = staleness
        self.consequence = consequence
        self.action = action
        self.selectable = selectable
        self.disabledReason = disabledReason
    }
}
