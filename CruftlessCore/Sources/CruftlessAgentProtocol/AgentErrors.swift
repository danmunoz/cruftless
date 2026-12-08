public enum AgentErrorKind: String, AgentWireEnum, CaseIterable {
    case busy
    case refused
    case unknownRequest
    case appUnavailable
    case protocolError
    case unknown

    public static var fallback: AgentErrorKind {
        .unknown
    }
}

public enum AgentUnavailableReason: String, AgentWireEnum, CaseIterable {
    case notInstalled
    case notRunning
    case willNotLaunch
    case setupNotFinished
    case versionMismatch
    case socketPathTooLong
    case sandboxBlocked
    case permissionDenied
    case connectionClosed
    case socketPathUnusable
    case cannotLaunchFromSandbox
    case unknown

    public static var fallback: AgentUnavailableReason {
        .unknown
    }
}

/// An error answer from the app, or a failure of the client's own transport.
public struct AgentError: Error, Sendable, Hashable, Codable {
    public let kind: AgentErrorKind
    public let reason: AgentUnavailableReason?
    public let message: String
    /// Set for `.refused`: the stable code and optional item the refusal names.
    public let refusal: AgentRefusal?

    public init(kind: AgentErrorKind, reason: AgentUnavailableReason? = nil, message: String, refusal: AgentRefusal? = nil) {
        self.kind = kind
        self.reason = reason
        self.message = message
        self.refusal = refusal
    }

    /// A refusal outside a stage snapshot, carrying the app's copy.
    public static func refused(_ refusal: AgentRefusal) -> AgentError {
        AgentError(kind: .refused, message: refusal.message, refusal: refusal)
    }

    /// The request id is unknown, or its result is no longer retained.
    public static func unknownRequest(_ message: String) -> AgentError {
        AgentError(kind: .unknownRequest, message: message)
    }

    public static func busy(_ message: String) -> AgentError {
        AgentError(kind: .busy, message: message)
    }

    public static func unavailable(_ reason: AgentUnavailableReason, _ message: String) -> AgentError {
        AgentError(kind: .appUnavailable, reason: reason, message: message)
    }

    public static func protocolFailure(_ message: String) -> AgentError {
        AgentError(kind: .protocolError, message: message)
    }
}
