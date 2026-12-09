import CruftlessAgentProtocol
import Darwin
import Foundation

/// Starts the Cruftless app without activating it.
public protocol AppLaunching: Sendable {
    func launch() async throws
}

/// Reads whether the first-run welcome has been completed.
public protocol WelcomeStateReading: Sendable {
    func isWelcomeCompleted() -> Bool
}

/// Setup counts as done when the welcome flag is set or a saved inventory exists, as in the app's welcome policy.
public struct PreferencesWelcomeReader: WelcomeStateReading {
    public static let key = "cruftless.welcomeCompleted"
    public static let defaultDomain = "com.danmunoz.Cruftless"
    public static let inventoryRelativePath = "Library/Application Support/Cruftless/inventory.json"

    public let flagIsSet: @Sendable () -> Bool
    public let inventoryPath: @Sendable () -> String?

    public init(domain: String = PreferencesWelcomeReader.defaultDomain) {
        flagIsSet = {
            let value = CFPreferencesCopyAppValue(Self.key as CFString, domain as CFString)
            return (value as? Bool) ?? false
        }
        inventoryPath = { AgentSocketPath.accountHome().map { "\($0)/\(Self.inventoryRelativePath)" } }
    }

    public init(flagIsSet: @escaping @Sendable () -> Bool, inventoryPath: @escaping @Sendable () -> String?) {
        self.flagIsSet = flagIsSet
        self.inventoryPath = inventoryPath
    }

    public func isWelcomeCompleted() -> Bool {
        if flagIsSet() { return true }
        guard let path = inventoryPath() else { return false }
        var info = stat()
        return stat(path, &info) == 0
    }
}

public enum AppBundleLocator {
    /// The `.app` directory enclosing a resolved executable path, or nil.
    public static func enclosingApp(ofResolvedPath path: String) -> URL? {
        var url = URL(fileURLWithPath: path)
        while url.path != "/" {
            if url.pathExtension == "app" { return url }
            url.deleteLastPathComponent()
        }
        return nil
    }

    public static let expectedBundleIdentifier = "com.danmunoz.Cruftless"

    /// Returns `app` when its bundle identifier is the expected one.
    public static func verified(
        _ app: URL,
        expectedIdentifier: String = expectedBundleIdentifier,
        identifier: (URL) -> String? = { Bundle(url: $0)?.bundleIdentifier }
    ) throws -> URL {
        guard identifier(app) == expectedIdentifier else {
            throw AgentError.unavailable(
                .notInstalled,
                "The app enclosing this cruftless binary is not Cruftless (expected bundle \(expectedIdentifier))."
            )
        }
        return app
    }

    /// The app bundle that contains the running executable, following symlinks.
    public static func enclosingApp() -> URL? {
        var size: UInt32 = 0
        _ = _NSGetExecutablePath(nil, &size)
        var buffer = [CChar](repeating: 0, count: Int(size))
        guard _NSGetExecutablePath(&buffer, &size) == 0 else { return nil }
        guard let resolved = realpath(buffer, nil) else { return nil }
        defer { free(resolved) }
        return enclosingApp(ofResolvedPath: String(cString: resolved))
    }
}

public enum LaunchErrorMapper {
    public static let sandboxMessage = "Cannot launch Cruftless from this sandbox. Open Cruftless yourself, then retry."

    private static let launchServicesDenied = -10827
    private static let cocoaCorruptFileCode = 259

    /// LaunchServices reports a sandbox denial as Cocoa 259 wrapping -10827; 259 alone means a corrupt file.
    public static func map(_ error: any Error) -> AgentError {
        if let agent = error as? AgentError { return agent }
        let nsError = error as NSError
        let underlying = nsError.userInfo[NSUnderlyingErrorKey] as? NSError
        if nsError.domain == NSCocoaErrorDomain, nsError.code == cocoaCorruptFileCode,
           underlying?.code == launchServicesDenied {
            return .unavailable(.cannotLaunchFromSandbox, sandboxMessage)
        }
        return .unavailable(.willNotLaunch, "Cruftless did not launch: \(nsError.localizedDescription)")
    }
}
