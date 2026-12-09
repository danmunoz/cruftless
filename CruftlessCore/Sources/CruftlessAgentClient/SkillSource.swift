import CruftlessAgentProtocol
import Foundation

public protocol SkillSource: Sendable {
    func skillText() throws -> String
}

public struct StaticSkillSource: SkillSource {
    public let text: String

    public init(_ text: String) {
        self.text = text
    }

    public func skillText() throws -> String {
        text
    }
}

/// A source for builds that bundle no skill text; `cruftless skill` then exits 1.
public struct MissingSkillSource: SkillSource {
    public init() {}

    public func skillText() throws -> String {
        throw AgentError.protocolFailure("This build does not bundle the skill.")
    }
}

/// Reads the bundled skill's `SKILL.md` from the app enclosing this binary.
public struct BundleSkillSource: SkillSource {
    /// The skill folder inside the app bundle, which the Settings install links to.
    public static let skillFolder = "Contents/Resources/skills/cruftless-xcode-android-cleanup"
    public static let resourceName = "SKILL.md"

    public let enclosingApp: @Sendable () -> URL?
    public let readFile: @Sendable (URL) throws -> Data
    public let bundleIdentifier: @Sendable (URL) -> String?

    public init(
        enclosingApp: @escaping @Sendable () -> URL? = { AppBundleLocator.enclosingApp() },
        readFile: @escaping @Sendable (URL) throws -> Data = { try Data(contentsOf: $0) },
        bundleIdentifier: @escaping @Sendable (URL) -> String? = { Bundle(url: $0)?.bundleIdentifier }
    ) {
        self.enclosingApp = enclosingApp
        self.readFile = readFile
        self.bundleIdentifier = bundleIdentifier
    }

    public func skillText() throws -> String {
        guard let app = enclosingApp() else {
            throw AgentError.unavailable(.notInstalled, "This cruftless binary is not inside Cruftless.app.")
        }
        let verified = try AppBundleLocator.verified(app, identifier: bundleIdentifier)
        let file = verified.appendingPathComponent("\(Self.skillFolder)/\(Self.resourceName)")
        let data: Data
        do {
            data = try readFile(file)
        } catch {
            throw AgentError.protocolFailure("The bundled skill is missing at \(file.path).")
        }
        guard let text = String(data: data, encoding: .utf8) else {
            throw AgentError.protocolFailure("The bundled skill at \(file.path) is not valid UTF-8.")
        }
        return text
    }
}
