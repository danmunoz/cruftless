import Darwin

/// What the server can learn about a process without opening anything it runs from.
public protocol AgentProcessTableReading: Sendable {
    func parentPID(of pid: pid_t) -> pid_t?
    func executablePath(of pid: pid_t) -> String?
    /// The display name an app bundle declares, or nil when it cannot be read safely.
    func bundleName(atPath bundlePath: String) -> String?
}

/// A hint at who asked, built from the peer's ancestors and never treated as an identity.
public struct AgentPeerLabel: Sendable, Hashable, CustomStringConvertible {
    public static let fallback = "a command-line tool"
    static let maxNameLength = 40
    static let maxNameBytes = 120
    static let maxDepth = 32
    static let shells: Set<String> = ["zsh", "bash", "sh", "fish", "dash", "tcsh", "csh", "login"]

    /// The nearest ancestor that is neither a shell nor inside an app, below the app.
    public let tool: String?
    /// The outermost app bundle of the nearest ancestor inside one.
    public let app: String?

    public init(tool: String?, app: String?) {
        self.tool = tool.flatMap(Self.sanitize)
        self.app = app.flatMap(Self.sanitize)
    }

    public var description: String {
        switch (tool, app) {
        case let (tool?, app?): "\(tool) via \(app)"
        case let (nil, app?): app
        case let (tool?, nil): tool
        case (nil, nil): Self.fallback
        }
    }

    /// Walks the peer's ancestors, starting at its parent and stopping before launchd.
    public static func resolve(peerPID: pid_t, ownBundlePath: String?, processTable: any AgentProcessTableReading) -> AgentPeerLabel {
        let ownBundle = ownBundlePath.map(trimmingTrailingSlash)
        var visited: Set<pid_t> = [peerPID]
        var next = processTable.parentPID(of: peerPID)
        var tool: String?
        for _ in 0 ..< maxDepth {
            guard let pid = next, pid > 1, visited.insert(pid).inserted else { break }
            next = processTable.parentPID(of: pid)
            guard let path = processTable.executablePath(of: pid) else { continue }
            if let ownBundle, path == ownBundle || path.hasPrefix(ownBundle + "/") { continue }
            if let bundle = outermostAppBundle(in: path) {
                let name = processTable.bundleName(atPath: bundle).flatMap(sanitize) ?? folderName(of: bundle)
                return AgentPeerLabel(tool: tool, app: name)
            }
            let executable = lastComponent(of: path)
            if tool == nil, !shells.contains(executable) {
                tool = sanitize(executable)
            }
        }
        return AgentPeerLabel(tool: tool, app: nil)
    }

    /// The bundle path of the first `.app` component from the root, so helper apps resolve to their host.
    public static func outermostAppBundle(in path: String) -> String? {
        let components = path.split(separator: "/", omittingEmptySubsequences: true)
        guard components.count > 1 else { return nil }
        for index in 0 ..< components.count - 1 where isAppComponent(components[index]) {
            return "/" + components[0 ... index].joined(separator: "/")
        }
        return nil
    }

    /// Drops control and format characters, trims whitespace, and caps the name at 40 characters and 120 UTF-8 bytes.
    public static func sanitize(_ name: String) -> String? {
        let kept = name.unicodeScalars.filter { scalar in
            switch scalar.properties.generalCategory {
            case .control, .format, .lineSeparator, .paragraphSeparator: false
            default: true
            }
        }
        let cleaned = String(String.UnicodeScalarView(kept)).trimmingWhitespace()
        var capped = ""
        var bytes = 0
        for character in cleaned.prefix(maxNameLength) {
            bytes += character.utf8.count
            guard bytes <= maxNameBytes else { break }
            capped.append(character)
        }
        let trimmed = capped.trimmingWhitespace()
        return trimmed.isEmpty ? nil : trimmed
    }

    private static func isAppComponent(_ component: Substring) -> Bool {
        component.count > 4 && component.lowercased().hasSuffix(".app")
    }

    private static func folderName(of bundle: String) -> String? {
        sanitize(String(lastComponent(of: bundle).dropLast(4)))
    }

    private static func lastComponent(of path: String) -> String {
        path.split(separator: "/").last.map(String.init) ?? path
    }

    private static func trimmingTrailingSlash(_ path: String) -> String {
        path.count > 1 && path.hasSuffix("/") ? String(path.dropLast()) : path
    }
}

private extension String {
    func trimmingWhitespace() -> String {
        let scalars = unicodeScalars
        guard let start = scalars.firstIndex(where: { !$0.properties.isWhitespace }),
              let end = scalars.lastIndex(where: { !$0.properties.isWhitespace }) else { return "" }
        return String(scalars[start ... end])
    }
}
