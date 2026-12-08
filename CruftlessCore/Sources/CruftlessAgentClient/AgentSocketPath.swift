import CruftlessAgentProtocol
import Darwin
import Foundation

public enum AgentSocketVariant: String, Sendable, Hashable {
    case release
    case debug

    public var fileName: String {
        switch self {
        case .release: "agent.sock"
        case .debug: "agent-debug.sock"
        }
    }
}

public enum AgentSocketPath {
    /// `sun_path` holds 104 bytes including the terminating NUL.
    public static let maxPathBytes = 103
    public static let relativeDirectory = "Library/Application Support/Cruftless/Agent"

    public static func path(home: String, variant: AgentSocketVariant) throws -> String {
        let base = home.hasSuffix("/") ? String(home.dropLast()) : home
        let path = "\(base)/\(relativeDirectory)/\(variant.fileName)"
        guard path.utf8.count <= maxPathBytes else {
            throw AgentError.unavailable(
                .socketPathTooLong,
                "The Cruftless socket path is too long for a Unix socket (\(path.utf8.count) of \(maxPathBytes) bytes): \(path)"
            )
        }
        return path
    }

    /// The account's home directory from the user database, never `$HOME`.
    public static func accountHome() -> String? {
        guard let entry = getpwuid(getuid()), let directory = entry.pointee.pw_dir else { return nil }
        return String(cString: directory)
    }

    public static func current(variant: AgentSocketVariant) throws -> String {
        guard let home = accountHome() else {
            throw AgentError.unavailable(.socketPathUnusable, "Cannot determine the home directory of this account.")
        }
        return try path(home: home, variant: variant)
    }
}
