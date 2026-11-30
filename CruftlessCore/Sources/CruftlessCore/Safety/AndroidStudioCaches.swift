import Darwin
import Foundation

/// The Android Studio system-directory entries Cruftless may clear, and how they read in the list.
public enum AndroidStudioCaches {
    /// A child is clearable only when it is a recognized entry directly inside a default Studio system directory.
    public static func isEligible(
        _ child: ChildEntry,
        home: URL = FileManager.default.homeDirectoryForCurrentUser,
        protectedPaths: ProtectedPaths = .default
    ) -> Bool {
        let path = ProtectedPaths.normalize(child.url)
        return child.id == "\(LocationCatalog.androidStudioSystem.id)-\(path)"
            && child.name == child.url.lastPathComponent
            && AndroidStudioIndexPath.validateCacheEntry(child.url, home: home, protectedPaths: protectedPaths) != nil
    }

    /// A readable name for a recognized entry, or `nil` for anything else.
    public static func title(for name: String) -> String? {
        switch name {
        case "tmp": "Temporary files"
        case "index": "Indexes"
        case "caches": "Caches"
        default: nil
        }
    }

    /// "Android Studio 2026.1.4" for a child of `AndroidStudio2026.1.4`, or `nil` when the parent is not a Studio directory.
    public static func versionTitle(for child: URL) -> String? {
        let parent = child.deletingLastPathComponent().lastPathComponent
        guard RootResolver.isStudioDirectoryName(parent) else { return nil }
        if parent.hasPrefix("AndroidStudioPreview") {
            return "Android Studio Preview " + parent.dropFirst("AndroidStudioPreview".count)
        }
        return "Android Studio " + parent.dropFirst("AndroidStudio".count)
    }
}

/// Finds running Android Studio processes without spawning anything.
public enum AndroidStudioProcess {
    /// True when any process of this user runs an Android Studio executable.
    public static func isRunning() -> Bool {
        runningExecutablePaths().contains(where: isStudioExecutable)
    }

    /// True for the launcher inside an Android Studio app bundle, wherever the bundle lives.
    public static func isStudioExecutable(_ path: String) -> Bool {
        let components = path.split(separator: "/")
        guard components.count >= 4,
              components[components.count - 1] == "studio",
              components[components.count - 2] == "MacOS",
              components[components.count - 3] == "Contents"
        else { return false }
        let bundle = components[components.count - 4]
        return bundle.hasSuffix(".app") && bundle.localizedCaseInsensitiveContains("android studio")
    }

    /// Executable paths of every process the current user can inspect.
    static func runningExecutablePaths() -> [String] {
        runningExecutablePathsByPID().map(\.path)
    }

    /// Each inspectable process with its executable path.
    static func runningExecutablePathsByPID() -> [(pid: pid_t, path: String)] {
        let capacity = proc_listallpids(nil, 0)
        guard capacity > 0 else { return [] }
        var pids = [pid_t](repeating: 0, count: Int(capacity) + 64)
        let count = pids.withUnsafeMutableBytes { buffer in
            proc_listallpids(buffer.baseAddress, Int32(buffer.count))
        }
        guard count > 0 else { return [] }
        var buffer = [CChar](repeating: 0, count: Int(MAXPATHLEN) * 4)
        return pids.prefix(Int(count)).compactMap { pid in
            guard pid > 0 else { return nil }
            let length = proc_pidpath(pid, &buffer, UInt32(buffer.count))
            guard length > 0,
                  let path = String(bytes: buffer.prefix(Int(length)).map { UInt8(bitPattern: $0) }, encoding: .utf8)
            else { return nil }
            return (pid, path)
        }
    }
}
