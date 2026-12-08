/// The wire version: a different major is incompatible, a different minor is accepted.
public struct AgentProtocolVersion: Sendable, Hashable, Codable, CustomStringConvertible {
    public static let current = AgentProtocolVersion(major: 1, minor: 0)

    public let major: Int
    public let minor: Int

    public init(major: Int, minor: Int) {
        self.major = major
        self.minor = minor
    }

    public func isCompatible(with other: AgentProtocolVersion) -> Bool {
        major == other.major
    }

    public var description: String {
        "\(major).\(minor)"
    }
}

/// First line a client sends after connecting.
public struct AgentHello: Sendable, Hashable, Codable {
    public let protocolVersion: AgentProtocolVersion
    public let clientVersion: String?

    public init(protocolVersion: AgentProtocolVersion = .current, clientVersion: String? = nil) {
        self.protocolVersion = protocolVersion
        self.clientVersion = clientVersion
    }
}

/// The server's reply to a hello.
public struct AgentWelcome: Sendable, Hashable, Codable {
    public let protocolVersion: AgentProtocolVersion
    public let appVersion: String?

    public init(protocolVersion: AgentProtocolVersion = .current, appVersion: String? = nil) {
        self.protocolVersion = protocolVersion
        self.appVersion = appVersion
    }
}
