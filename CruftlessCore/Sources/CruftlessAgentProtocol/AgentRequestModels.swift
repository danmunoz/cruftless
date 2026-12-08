public enum AgentRequestState: String, AgentWireEnum, CaseIterable {
    case staged
    case reviewing
    case executing
    case finished
    case declined
    case expired
    case cancelled
    case refused
    case unknown

    public static var fallback: AgentRequestState {
        .unknown
    }

    /// True while the request still waits on the user or the executor.
    public var isOpen: Bool {
        self == .staged || self == .reviewing || self == .executing
    }
}

public enum AgentOutcomeStatus: String, AgentWireEnum, CaseIterable {
    case succeeded
    case failed
    case partiallyFailed
    case notAttempted
    case removedByUser
    case unknown

    public static var fallback: AgentOutcomeStatus {
        .unknown
    }
}

/// What happened to one requested item id.
public struct AgentItemOutcome: Sendable, Hashable, Codable {
    public let itemID: String
    public let status: AgentOutcomeStatus
    public let reason: String?
    public let freedBytes: Int64?

    public init(itemID: String, status: AgentOutcomeStatus, reason: String? = nil, freedBytes: Int64? = nil) {
        self.itemID = itemID
        self.status = status
        self.reason = reason
        self.freedBytes = freedBytes
    }
}

/// A refusal with a stable code and the user-facing copy written by the app.
public struct AgentRefusal: Sendable, Hashable, Codable {
    public let code: String
    public let message: String
    public let itemId: String?

    public init(code: String, message: String, itemId: String? = nil) {
        self.code = code
        self.message = message
        self.itemId = itemId
    }
}

/// The current state of one request, and its result once finished.
public struct AgentRequestSnapshot: Sendable, Hashable, Codable {
    public let requestID: String
    public let state: AgentRequestState
    public let refusal: AgentRefusal?
    public let resolvedItemIDs: [String]?
    public let outcomes: [AgentItemOutcome]
    public let userAddedCount: Int
    public let userAddedBytes: Int64
    public let freedBytes: Int64?
    public let freeSpaceDeltaBytes: Int64?

    public init(
        requestID: String,
        state: AgentRequestState,
        refusal: AgentRefusal? = nil,
        resolvedItemIDs: [String]? = nil,
        outcomes: [AgentItemOutcome] = [],
        userAddedCount: Int = 0,
        userAddedBytes: Int64 = 0,
        freedBytes: Int64? = nil,
        freeSpaceDeltaBytes: Int64? = nil
    ) {
        self.requestID = requestID
        self.state = state
        self.refusal = refusal
        self.resolvedItemIDs = resolvedItemIDs
        self.outcomes = outcomes
        self.userAddedCount = userAddedCount
        self.userAddedBytes = userAddedBytes
        self.freedBytes = freedBytes
        self.freeSpaceDeltaBytes = freeSpaceDeltaBytes
    }

    public init(from decoder: any Decoder) throws {
        let container = try decoder.container(keyedBy: CodingKeys.self)
        requestID = try container.decode(String.self, forKey: .requestID)
        state = try container.decode(AgentRequestState.self, forKey: .state)
        refusal = try container.decodeIfPresent(AgentRefusal.self, forKey: .refusal)
        resolvedItemIDs = try container.decodeIfPresent([String].self, forKey: .resolvedItemIDs)
        outcomes = try container.decodeIfPresent([AgentItemOutcome].self, forKey: .outcomes) ?? []
        userAddedCount = try container.decodeIfPresent(Int.self, forKey: .userAddedCount) ?? 0
        userAddedBytes = try container.decodeIfPresent(Int64.self, forKey: .userAddedBytes) ?? 0
        freedBytes = try container.decodeIfPresent(Int64.self, forKey: .freedBytes)
        freeSpaceDeltaBytes = try container.decodeIfPresent(Int64.self, forKey: .freeSpaceDeltaBytes)
    }
}
