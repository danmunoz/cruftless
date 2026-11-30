import Foundation

/// Persists the folders the user chose for Cruftless to look for Gradle and Flutter projects in.
public final class ProjectFoldersStore: @unchecked Sendable {
    public static let shared = ProjectFoldersStore()

    private let userDefaults: UserDefaults
    private let key = "cruftless.projectFolders"
    private let lock = NSLock()

    public init(userDefaults: UserDefaults = .standard) {
        self.userDefaults = userDefaults
    }

    public func folders() -> [URL] {
        lock.lock()
        defer { lock.unlock() }
        return storedPaths().map { URL(fileURLWithPath: $0, isDirectory: true) }
    }

    public func addFolder(_ url: URL) {
        lock.lock()
        defer { lock.unlock() }
        let path = ProtectedPaths.standardize(url)
        var current = storedPaths()
        guard !current.contains(path) else { return }
        current.append(path)
        userDefaults.set(current, forKey: key)
    }

    public func removeFolder(_ url: URL) {
        lock.lock()
        defer { lock.unlock() }
        let path = ProtectedPaths.standardize(url)
        userDefaults.set(storedPaths().filter { $0 != path }, forKey: key)
    }

    private func storedPaths() -> [String] {
        var seen: Set<String> = []
        return (userDefaults.stringArray(forKey: key) ?? [])
            .filter { $0.hasPrefix("/") && !$0.contains("\0") }
            .map { ProtectedPaths.standardize(URL(fileURLWithPath: $0, isDirectory: true)) }
            .filter { seen.insert($0).inserted }
    }
}

/// Vets a folder before Cruftless looks for projects in it.
public enum ProjectFolderPolicy {
    /// Why `url` cannot be a project folder, or `nil` when it can.
    public static func rejection(
        for url: URL,
        existing: [URL],
        protectedPaths: ProtectedPaths = .default
    ) -> String? {
        let candidate = ProtectedPaths.normalize(url)
        guard protectedPaths.isUsableRoot(url) else {
            let name = url.lastPathComponent.isEmpty ? candidate : url.lastPathComponent
            return "Choose a folder that holds your projects. Cruftless doesn't search \(name) as a whole."
        }
        let covering = existing.map(ProtectedPaths.normalize).first { candidate == $0 || candidate.hasPrefix($0 + "/") }
        if let ancestor = covering {
            return "\((ancestor as NSString).lastPathComponent) already covers this folder."
        }
        return nil
    }
}
