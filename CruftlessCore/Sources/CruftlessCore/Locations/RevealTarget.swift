import Foundation

/// Chooses what Finder shows for a path, using metadata calls only.
public enum RevealTarget {
    /// The URL itself when it exists, else its nearest existing ancestor below `/`, else nil.
    public static func resolve(
        _ url: URL,
        fileExists: (String) -> Bool = { FileManager.default.fileExists(atPath: $0) }
    ) -> URL? {
        var candidate = url.standardizedFileURL
        while candidate.path(percentEncoded: false) != "/" {
            if fileExists(candidate.path(percentEncoded: false)) {
                return candidate
            }
            let parent = candidate.deletingLastPathComponent()
            guard parent.path(percentEncoded: false) != candidate.path(percentEncoded: false) else { return nil }
            candidate = parent
        }
        return nil
    }

    /// The absolute path handed to the pasteboard, without a trailing slash.
    public static func copyablePath(_ url: URL) -> String {
        let path = url.standardizedFileURL.path(percentEncoded: false)
        guard path.count > 1, path.hasSuffix("/") else { return path }
        return String(path.dropLast())
    }
}
