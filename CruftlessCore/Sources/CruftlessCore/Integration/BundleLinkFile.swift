import Darwin
import Foundation

/// Reads, creates and removes bundle links; it only ever replaces or removes a symlink it recognizes as its own.
public enum BundleLinkFile {
    /// Classifies what is at `link.url` without following it.
    public static func state(of link: BundleLink, app: URL) -> BundleLinkState {
        let path = link.url.path
        var info = stat()
        guard lstat(path, &info) == 0 else { return errno == ENOENT ? .absent : .occupied }
        guard info.st_mode & S_IFMT == S_IFLNK, let destination = destination(of: link.url) else { return .occupied }
        guard let linkedApp = link.app(fromDestination: destination) else { return .occupied }
        return isSameApp(linkedApp, app) ? .installed : .otherCopy(appPath: linkedApp)
    }

    /// Points `link` at `app`, creating its folder when needed and replacing only a link Cruftless made.
    public static func install(_ link: BundleLink, app: URL) throws {
        if let issue = AppLinkability.issue(for: app) { throw issue }
        let folder = link.url.deletingLastPathComponent()
        do {
            try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
        } catch {
            throw BundleLinkError.system(action: "create", path: folder.path, message: error.localizedDescription)
        }
        let destination = link.destination(in: app)
        switch state(of: link, app: app) {
        case .occupied:
            throw BundleLinkError.occupied(path: link.url.path)
        case .absent:
            guard symlink(destination, link.url.path) == 0 else {
                let failure = errno
                if failure == EEXIST, state(of: link, app: app).isOwned { return try replace(link, destination: destination, app: app) }
                throw failure == EEXIST ? .occupied(path: link.url.path) : systemError("create", link.url.path, failure)
            }
        case .installed, .otherCopy:
            try replace(link, destination: destination, app: app)
        }
    }

    /// Removes `link` when Cruftless made it; returns false when nothing is there.
    @discardableResult
    public static func remove(_ link: BundleLink, app: URL) throws -> Bool {
        switch state(of: link, app: app) {
        case .absent:
            return false
        case .occupied:
            throw BundleLinkError.occupied(path: link.url.path)
        case .installed, .otherCopy:
            guard unlink(link.url.path) == 0 else {
                if errno == ENOENT { return false }
                throw systemError("remove", link.url.path, errno)
            }
            return true
        }
    }

    /// Swaps a link Cruftless made for a fresh one in a single rename.
    private static func replace(_ link: BundleLink, destination: String, app: URL) throws {
        let temporary = link.url.deletingLastPathComponent()
            .appendingPathComponent(".\(link.url.lastPathComponent).cruftless-\(UUID().uuidString)").path
        guard symlink(destination, temporary) == 0 else { throw systemError("create", link.url.path, errno) }
        let current = state(of: link, app: app)
        guard current.isOwned || current == .absent else {
            unlink(temporary)
            throw BundleLinkError.occupied(path: link.url.path)
        }
        guard rename(temporary, link.url.path) == 0 else {
            let failure = errno
            unlink(temporary)
            throw systemError("replace", link.url.path, failure)
        }
    }

    /// The link's destination as an absolute, standardized path.
    private static func destination(of url: URL) -> String? {
        var buffer = [CChar](repeating: 0, count: Int(PATH_MAX) + 1)
        let length = readlink(url.path, &buffer, buffer.count - 1)
        guard length > 0 else { return nil }
        guard let raw = String(bytes: buffer[0 ..< length].map { UInt8(bitPattern: $0) }, encoding: .utf8) else { return nil }
        let base = url.deletingLastPathComponent()
        let resolved = raw.hasPrefix("/") ? URL(fileURLWithPath: raw) : base.appendingPathComponent(raw)
        return resolved.standardized.path
    }

    private static func isSameApp(_ linked: String, _ app: URL) -> Bool {
        let current = app.standardized.path
        if linked == current { return true }
        guard let linkedReal = realpath(linked), let currentReal = realpath(current) else { return false }
        return linkedReal == currentReal
    }

    private static func realpath(_ path: String) -> String? {
        guard let resolved = Darwin.realpath(path, nil) else { return nil }
        defer { free(resolved) }
        return String(cString: resolved)
    }

    private static func systemError(_ action: String, _ path: String, _ code: Int32) -> BundleLinkError {
        .system(action: action, path: path, message: String(cString: strerror(code)))
    }
}
