import Darwin
import Foundation

/// A coding tool whose skills folder can hold a link to Cruftless's bundled skill.
public enum AgentSkillHost: String, Sendable, CaseIterable, Identifiable {
    case claudeCode
    case codex

    public var id: Self {
        self
    }

    public var title: String {
        switch self {
        case .claudeCode: "Claude Code"
        case .codex: "Codex"
        }
    }

    /// The tool's folder in the home directory; its absence means the tool is not set up.
    var configFolder: String {
        switch self {
        case .claudeCode: ".claude"
        case .codex: ".codex"
        }
    }

    /// The skills folder as the user would type it.
    public var displaySkillsFolder: String {
        "~/\(configFolder)/skills"
    }
}

/// The command-line tool's link, as Settings shows it.
public enum CommandLineToolStatus: Sendable, Equatable {
    case notInstalled(installsTo: URL)
    case installed(link: URL)
    case otherCopy(link: URL, appPath: String)
    /// Homebrew's cask linked it, so Homebrew updates and removes it.
    case managedByHomebrew(link: URL)
    case occupied(link: URL)

    /// The link's path, whatever its state.
    public var link: URL {
        switch self {
        case let .notInstalled(link), let .installed(link), let .otherCopy(link, _), let .managedByHomebrew(link),
             let .occupied(link): link
        }
    }

    /// Whether the link sits in `~/.local/bin`, which a shell may not have on its `PATH`.
    public var mayNeedPathSetup: Bool {
        link.deletingLastPathComponent().path.hasSuffix("/.local/bin")
    }
}

/// One tool's skill link, as Settings shows it.
public enum AgentSkillStatus: Sendable, Equatable {
    case hostNotFound
    case notInstalled
    case installed
    case otherCopy(appPath: String)
    case occupied(link: URL)
}

/// Everything the CLI and Agents settings pane shows.
public struct CommandLineIntegrationStatus: Sendable, Equatable {
    public var appIssue: BundleLinkError?
    public var tool: CommandLineToolStatus
    public var skills: [AgentSkillHost: AgentSkillStatus]

    public init(appIssue: BundleLinkError?, tool: CommandLineToolStatus, skills: [AgentSkillHost: AgentSkillStatus]) {
        self.appIssue = appIssue
        self.tool = tool
        self.skills = skills
    }
}

/// Installs and removes the command-line tool and agent skill links, only ever when the user asks.
public protocol CommandLineIntegrating: Sendable {
    func status() -> CommandLineIntegrationStatus
    func installTool() throws
    func removeTool() throws
    func installSkill(for host: AgentSkillHost) throws
    func removeSkill(for host: AgentSkillHost) throws
}

/// Links into the running app's bundle: the CLI into a `bin` folder and the skill into each tool's skills folder.
public struct CommandLineIntegration: CommandLineIntegrating, UninstallLinkRemoving {
    public static let toolName = "cruftless"
    public static let toolBundlePath = "Contents/Helpers/cruftless"
    /// The skill's folder and front-matter name, which says what it does because agents may see only the name.
    public static let skillName = "cruftless-xcode-android-cleanup"
    public static let skillBundlePath = "Contents/Resources/skills/\(skillName)"

    let app: URL
    let home: URL
    /// Homebrew prefixes whose `bin` takes the link when it exists and is writable, in order.
    let homebrewPrefixes: [URL]

    public init(
        app: URL = Bundle.main.bundleURL,
        home: URL = FileManager.default.homeDirectoryForCurrentUser,
        homebrewPrefixes: [URL] = [URL(fileURLWithPath: "/opt/homebrew"), URL(fileURLWithPath: "/usr/local")]
    ) {
        self.app = app
        self.home = home
        self.homebrewPrefixes = homebrewPrefixes
    }

    /// The fallback `bin` folder, which may not be on the shell's `PATH`.
    public var userBinFolder: URL {
        home.appendingPathComponent(".local/bin", isDirectory: true)
    }

    public func status() -> CommandLineIntegrationStatus {
        CommandLineIntegrationStatus(
            appIssue: AppLinkability.issue(for: app),
            tool: toolStatus(),
            skills: Dictionary(uniqueKeysWithValues: AgentSkillHost.allCases.map { ($0, skillStatus(for: $0)) })
        )
    }

    public func installTool() throws {
        switch toolStatus() {
        case let .installed(link), let .otherCopy(link, _), let .notInstalled(link):
            try BundleLinkFile.install(toolLink(at: link), app: app)
        case let .occupied(link):
            throw BundleLinkError.occupied(path: link.path)
        case .managedByHomebrew:
            return
        }
    }

    public func removeTool() throws {
        switch toolStatus() {
        case let .installed(link), let .otherCopy(link, _):
            try BundleLinkFile.remove(toolLink(at: link), app: app)
        case let .occupied(link):
            throw BundleLinkError.occupied(path: link.path)
        case .notInstalled, .managedByHomebrew:
            return
        }
    }

    public func installSkill(for host: AgentSkillHost) throws {
        try BundleLinkFile.install(skillLink(for: host), app: app)
    }

    public func removeSkill(for host: AgentSkillHost) throws {
        try BundleLinkFile.remove(skillLink(for: host), app: app)
    }

    /// Removes the links that point into this app, or into a copy that no longer exists, leaving Homebrew's own link.
    public func removeLinksForUninstall() throws -> Bool {
        var removed = false
        var failure: (any Error)?
        var candidates = AgentSkillHost.allCases.map { skillLink(for: $0) }
        if case .managedByHomebrew = toolStatus() {} else {
            candidates += toolFolders().map { toolLink(at: $0.appendingPathComponent(Self.toolName, isDirectory: false)) }
        }
        for link in candidates {
            switch BundleLinkFile.state(of: link, app: app) {
            case .installed:
                break
            case let .otherCopy(appPath) where !FileManager.default.fileExists(atPath: appPath):
                break
            default:
                continue
            }
            do {
                removed = try BundleLinkFile.remove(link, app: app) || removed
            } catch {
                failure = failure ?? error
            }
        }
        if let failure { throw failure }
        return removed
    }

    func toolStatus() -> CommandLineToolStatus {
        for folder in toolFolders() {
            let url = folder.appendingPathComponent(Self.toolName, isDirectory: false)
            switch BundleLinkFile.state(of: toolLink(at: url), app: app) {
            case .installed:
                return isHomebrewManaged(folder) ? .managedByHomebrew(link: url) : .installed(link: url)
            case let .otherCopy(appPath):
                return isHomebrewManaged(folder) ? .managedByHomebrew(link: url) : .otherCopy(link: url, appPath: appPath)
            case .absent, .occupied:
                continue
            }
        }
        let target = installFolder().appendingPathComponent(Self.toolName, isDirectory: false)
        return BundleLinkFile.state(of: toolLink(at: target), app: app) == .occupied
            ? .occupied(link: target)
            : .notInstalled(installsTo: target)
    }

    func skillStatus(for host: AgentSkillHost) -> AgentSkillStatus {
        let link = skillLink(for: host)
        switch BundleLinkFile.state(of: link, app: app) {
        case .installed: return .installed
        case let .otherCopy(appPath): return .otherCopy(appPath: appPath)
        case .occupied: return .occupied(link: link.url)
        case .absent:
            var isFolder: ObjCBool = false
            let config = home.appendingPathComponent(host.configFolder).path
            let exists = FileManager.default.fileExists(atPath: config, isDirectory: &isFolder) && isFolder.boolValue
            return exists ? .notInstalled : .hostNotFound
        }
    }

    func skillLink(for host: AgentSkillHost) -> BundleLink {
        BundleLink(
            url: home.appendingPathComponent("\(host.configFolder)/skills/\(Self.skillName)", isDirectory: false),
            bundlePath: Self.skillBundlePath
        )
    }

    private func toolLink(at url: URL) -> BundleLink {
        BundleLink(url: url, bundlePath: Self.toolBundlePath)
    }

    /// Every folder that may hold the tool's link, in the order a new link would be placed.
    private func toolFolders() -> [URL] {
        homebrewPrefixes.map { $0.appendingPathComponent("bin", isDirectory: true) } + [userBinFolder]
    }

    /// The first writable Homebrew `bin`, else `~/.local/bin`, which is also used whenever Homebrew installed Cruftless.
    private func installFolder() -> URL {
        let bins = homebrewPrefixes.map { $0.appendingPathComponent("bin", isDirectory: true) }
        guard !bins.contains(where: isHomebrewManaged) else { return userBinFolder }
        return bins.first { isWritableFolder($0) } ?? userBinFolder
    }

    private func isWritableFolder(_ url: URL) -> Bool {
        var isFolder: ObjCBool = false
        return FileManager.default.fileExists(atPath: url.path, isDirectory: &isFolder) && isFolder.boolValue
            && access(url.path, W_OK) == 0
    }

    private func isHomebrewManaged(_ folder: URL) -> Bool {
        guard folder != userBinFolder else { return false }
        let caskroom = folder.deletingLastPathComponent().appendingPathComponent("Caskroom/\(Self.toolName)").path
        return FileManager.default.fileExists(atPath: caskroom)
    }
}
