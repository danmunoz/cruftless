/// What a `stage` request names: explicit ids, a selector, or the whole location.
public enum AgentStageTarget: Sendable, Hashable {
    case items([String])
    case selector(AgentSelector)
    case all
    case unknown
}

public struct AgentStageRequest: Sendable, Hashable {
    public let location: String
    public let target: AgentStageTarget
    /// Seconds to wait for the user once the request is staged.
    public let waitSeconds: Int
    /// Seconds to wait, in arrival order, for the app to take the request while it is busy; 0 answers busy at once.
    public let waitForSlotSeconds: Int

    public init(location: String, target: AgentStageTarget, waitSeconds: Int, waitForSlotSeconds: Int = 0) {
        self.location = location
        self.target = target
        self.waitSeconds = waitSeconds
        self.waitForSlotSeconds = waitForSlotSeconds
    }
}

public enum AgentRequest: Sendable, Hashable {
    case status
    case scan(refresh: Bool)
    case list(location: String, selector: AgentSelector?, limit: Int?)
    case stage(AgentStageRequest)
    case requestStatus(id: String, wait: Int?)
    case cancel(id: String)
    case unknown(String)

    /// The oldest app protocol minor that honours every field this request sets.
    public var minimumMinorVersion: Int {
        if case let .stage(stage) = self, stage.waitForSlotSeconds > 0 { return 2 }
        return 0
    }
}

public struct AgentRequestEnvelope: Sendable, Hashable, Codable {
    public let id: String
    public let request: AgentRequest

    public init(id: String, request: AgentRequest) {
        self.id = id
        self.request = request
    }
}

public struct AgentStatusInfo: Sendable, Hashable, Codable {
    public let appVersion: String?
    public let protocolVersion: AgentProtocolVersion
    public let lastScanAt: String?
    public let scanning: Bool
    public let cleanupInFlight: Bool
    /// True while any request is staged, under review or running; whose it is never goes on the wire.
    public let requestInFlight: Bool

    public init(
        appVersion: String? = nil,
        protocolVersion: AgentProtocolVersion = .current,
        lastScanAt: String? = nil,
        scanning: Bool = false,
        cleanupInFlight: Bool = false,
        requestInFlight: Bool = false
    ) {
        self.appVersion = appVersion
        self.protocolVersion = protocolVersion
        self.lastScanAt = lastScanAt
        self.scanning = scanning
        self.cleanupInFlight = cleanupInFlight
        self.requestInFlight = requestInFlight
    }

    /// Reads a status from an app on any 1.x protocol, where `requestInFlight` may be missing.
    public init(from decoder: any Decoder) throws {
        let container = try decoder.container(keyedBy: CodingKeys.self)
        appVersion = try container.decodeIfPresent(String.self, forKey: .appVersion)
        protocolVersion = try container.decode(AgentProtocolVersion.self, forKey: .protocolVersion)
        lastScanAt = try container.decodeIfPresent(String.self, forKey: .lastScanAt)
        scanning = try container.decodeIfPresent(Bool.self, forKey: .scanning) ?? false
        cleanupInFlight = try container.decodeIfPresent(Bool.self, forKey: .cleanupInFlight) ?? false
        requestInFlight = try container.decodeIfPresent(Bool.self, forKey: .requestInFlight) ?? false
    }
}

public struct AgentScanResult: Sendable, Hashable, Codable {
    public let scannedAt: String?
    public let queued: Bool
    public let locations: [AgentLocationRow]

    public init(scannedAt: String? = nil, queued: Bool = false, locations: [AgentLocationRow]) {
        self.scannedAt = scannedAt
        self.queued = queued
        self.locations = locations
    }

    public init(from decoder: any Decoder) throws {
        let container = try decoder.container(keyedBy: CodingKeys.self)
        scannedAt = try container.decodeIfPresent(String.self, forKey: .scannedAt)
        queued = try container.decodeIfPresent(Bool.self, forKey: .queued) ?? false
        locations = try container.decode([AgentLocationRow].self, forKey: .locations)
    }
}

public struct AgentListResult: Sendable, Hashable, Codable {
    public let location: String
    public let items: [AgentItemRow]
    public let total: Int
    public let truncated: Bool

    public init(location: String, items: [AgentItemRow], total: Int, truncated: Bool) {
        self.location = location
        self.items = items
        self.total = total
        self.truncated = truncated
    }
}

public enum AgentResponse: Sendable, Hashable {
    case status(AgentStatusInfo)
    case scan(AgentScanResult)
    case list(AgentListResult)
    case request(AgentRequestSnapshot)
    case error(AgentError)
    case unknown(String)
}

/// One response line; `isFinal` is false for streamed state updates.
public struct AgentResponseEnvelope: Sendable, Hashable, Codable {
    public let id: String
    public let isFinal: Bool
    public let response: AgentResponse

    public init(id: String, isFinal: Bool = true, response: AgentResponse) {
        self.id = id
        self.isFinal = isFinal
        self.response = response
    }
}
