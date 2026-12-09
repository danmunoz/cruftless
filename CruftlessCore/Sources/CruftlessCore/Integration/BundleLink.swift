import Foundation

/// A symlink Cruftless places outside its bundle, pointing at a fixed path inside a Cruftless app bundle.
public struct BundleLink: Sendable, Equatable {
    /// Where the link lives, such as `/opt/homebrew/bin/cruftless`.
    public let url: URL
    /// The path inside the app bundle it points at, such as `Contents/Helpers/cruftless`.
    public let bundlePath: String

    public init(url: URL, bundlePath: String) {
        self.url = url
        self.bundlePath = bundlePath
    }

    /// The absolute destination this link has when it points into `app`.
    public func destination(in app: URL) -> String {
        app.standardized.path + "/" + bundlePath
    }

    /// The app bundle a link destination points into, when it has this link's shape.
    func app(fromDestination destination: String) -> String? {
        let suffix = "/" + bundlePath
        guard destination.hasSuffix(suffix) else { return nil }
        let app = String(destination.dropLast(suffix.count))
        return URL(fileURLWithPath: app).pathExtension == "app" ? app : nil
    }
}

/// What is at a link's path.
public enum BundleLinkState: Sendable, Equatable {
    case absent
    /// A link Cruftless made, pointing into this app.
    case installed
    /// A link Cruftless made, pointing into another copy of the app, which may no longer exist.
    case otherCopy(appPath: String)
    /// A file, folder or link that Cruftless did not create.
    case occupied

    /// Whether Cruftless made what is there, so it may replace or remove it.
    public var isOwned: Bool {
        switch self {
        case .installed, .otherCopy: true
        case .absent, .occupied: false
        }
    }
}

/// Why a link could not be installed or removed.
public enum BundleLinkError: Error, Equatable, LocalizedError {
    case occupied(path: String)
    case appNeedsMove(appPath: String)
    case system(action: String, path: String, message: String)

    public var errorDescription: String? {
        switch self {
        case let .occupied(path):
            "Something Cruftless did not create is already at \(path). Move it away yourself, then try again."
        case let .appNeedsMove(appPath):
            "Cruftless is running from \(appPath). Move it to the Applications folder, open it from there, then try again."
        case let .system(action, path, message):
            "Could not \(action) \(path): \(message)"
        }
    }
}

/// Whether the running app sits somewhere a link can point at for good.
public enum AppLinkability {
    /// Nil when links may point into `app`; an error when it runs from a disk image or a translocated copy.
    public static func issue(for app: URL) -> BundleLinkError? {
        let path = app.standardized.path
        guard path.contains("/AppTranslocation/") || path.hasPrefix("/Volumes/") else { return nil }
        return .appNeedsMove(appPath: path)
    }
}
