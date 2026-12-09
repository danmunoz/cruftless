import AppKit
import CruftlessAgentProtocol

/// Launches the enclosing app bundle through LaunchServices without activating it.
public struct WorkspaceAppLauncher: AppLaunching {
    public let expectedBundleIdentifier: String

    public init(expectedBundleIdentifier: String = AppBundleLocator.expectedBundleIdentifier) {
        self.expectedBundleIdentifier = expectedBundleIdentifier
    }

    public func launch() async throws {
        guard let enclosing = AppBundleLocator.enclosingApp() else {
            throw AgentError.unavailable(.notInstalled, "This cruftless binary is not inside Cruftless.app.")
        }
        let appURL = try AppBundleLocator.verified(enclosing, expectedIdentifier: expectedBundleIdentifier)
        let configuration = NSWorkspace.OpenConfiguration()
        configuration.activates = false
        do {
            _ = try await NSWorkspace.shared.openApplication(at: appURL, configuration: configuration)
        } catch {
            throw LaunchErrorMapper.map(error)
        }
    }
}
