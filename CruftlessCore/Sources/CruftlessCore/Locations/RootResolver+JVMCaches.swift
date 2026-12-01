import Foundation

extension RootResolver {
    /// `~/.m2/repository`, Maven's default local repository.
    public static func mavenRepositoryRoots() -> [URL] {
        mavenRepositoryRoots(home: homeURL)
    }

    /// Set when Maven's user settings name a local repository other than the default, which is then not listed.
    public static func mavenRepositoryIssue() -> String? {
        mavenRepositoryIssue(home: homeURL)
    }

    /// `PUB_CACHE` when it is a usable absolute path, `~/.pub-cache` when unset.
    public static func flutterPubCacheRoots() -> [URL] {
        environmentRoot(key: "PUB_CACHE", defaultRelativePath: ".pub-cache", home: homeURL, environment: currentEnvironment)
    }

    public static func flutterPubCacheIssue() -> String? {
        unsupportedEnvironmentIssue(key: "PUB_CACHE", title: "Flutter packages")
    }

    /// `KONAN_DATA_DIR` when it is a usable absolute path, `~/.konan` when unset.
    public static func kotlinNativeRoots() -> [URL] {
        environmentRoot(key: "KONAN_DATA_DIR", defaultRelativePath: ".konan", home: homeURL, environment: currentEnvironment)
    }

    public static func kotlinNativeIssue() -> String? {
        unsupportedEnvironmentIssue(key: "KONAN_DATA_DIR", title: "Kotlin/Native")
    }

    static func mavenRepositoryRoots(home: URL) -> [URL] {
        usableAndroidRoot(home.appendingPathComponent(".m2/repository", isDirectory: true), home: home).map { [$0] } ?? []
    }

    static func mavenRepositoryIssue(home: URL) -> String? {
        let settings = home.appendingPathComponent(".m2/settings.xml")
        guard let text = try? String(contentsOf: settings, encoding: .utf8),
              text.contains("<localRepository>")
        else { return nil }
        return "Maven settings name a custom local repository. Only ~/.m2/repository is listed."
    }

    static func environmentRoot(
        key: String,
        defaultRelativePath: String,
        home: URL,
        environment: [String: String]
    ) -> [URL] {
        let root: URL? = if let value = environment[key] {
            absoluteAndroidPath(value)
        } else {
            home.appendingPathComponent(defaultRelativePath, isDirectory: true)
        }
        return root.flatMap { usableAndroidRoot($0, home: home) }.map { [$0] } ?? []
    }

    private static var currentEnvironment: [String: String] {
        ProcessInfo.processInfo.environment
    }

    private static func unsupportedEnvironmentIssue(key: String, title: String) -> String? {
        guard let value = currentEnvironment[key], absoluteAndroidPath(value) == nil else { return nil }
        return "\(key) is set to an unsupported path. \(title) are not listed."
    }
}
