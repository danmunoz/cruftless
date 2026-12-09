import Foundation

/// Free space on the volume around a reviewed cleanup, as the Result screen reports it.
public struct AgentFreeSpaceChange: Sendable, Equatable {
    public let before: Int64
    public let after: Int64
    /// False when some target lives on a volume whose space these readings cannot see.
    public let coversPlan: Bool

    public init(before: Int64, after: Int64, coversPlan: Bool) {
        self.before = before
        self.after = after
        self.coversPlan = coversPlan
    }
}

/// What happened to one requested item, or to one planned target of a whole-location request.
public enum AgentItemStatus: Sendable, Equatable {
    case succeeded
    case failed(reason: String)
    /// Part of the item came off disk; `freedBytes` is what did.
    case partiallyFailed(reason: String, freedBytes: Int64)
    case notAttempted(reason: String)
    /// The user deselected the item before Delete.
    case removedByUser

    public var isSuccess: Bool {
        self == .succeeded
    }
}

/// A finished request's report to its requester; items the user added are counted, never named.
public struct AgentRequestOutcome: Sendable, Equatable {
    public struct Item: Sendable, Equatable {
        /// The requested item id, or the planned target's id for a whole-location request.
        public let id: String
        /// The target's display name for a whole-location request; nil for a requested item, whose id the requester holds.
        public let name: String?
        public let status: AgentItemStatus
        /// Allocated bytes that came off disk for this item.
        public let freedBytes: Int64

        public init(id: String, name: String? = nil, status: AgentItemStatus, freedBytes: Int64 = 0) {
            self.id = id
            self.name = name
            self.status = status
            self.freedBytes = freedBytes
        }
    }

    /// Items the user selected on top of the request, as a count and the bytes they freed.
    public struct UserAdded: Sendable, Equatable {
        public let count: Int
        public let freedBytes: Int64

        public static let none = UserAdded(count: 0, freedBytes: 0)

        public init(count: Int, freedBytes: Int64) {
            self.count = count
            self.freedBytes = freedBytes
        }
    }

    /// One entry per requested id in request order, or per planned target for a whole-location request.
    public let items: [Item]
    public let userAdded: UserAdded
    /// The free-space reading Result shows, or nil when execution never started.
    public let freeSpace: AgentFreeSpaceChange?

    public init(items: [Item], userAdded: UserAdded = .none, freeSpace: AgentFreeSpaceChange? = nil) {
        self.items = items
        self.userAdded = userAdded
        self.freeSpace = freeSpace
    }

    /// True when every requested item succeeded; anything else is reported as not run as requested.
    public var ranAsRequested: Bool {
        !items.isEmpty && items.allSatisfy(\.status.isSuccess)
    }

    /// Allocated bytes that came off disk, user-added items included.
    public var totalFreedBytes: Int64 {
        items.reduce(userAdded.freedBytes) { $0 + $1.freedBytes }
    }
}
