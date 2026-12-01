import Foundation

extension RootResolver {
    /// The Gradle User Home folders that hold re-downloadable files: provisioned JDKs, wrapper distributions, daemon logs.
    public static func gradleDownloadRoots() -> [URL] {
        gradleDownloadRoots(home: homeURL, environment: ProcessInfo.processInfo.environment)
    }

    public static func gradleDownloadIssue() -> String? {
        let value = ProcessInfo.processInfo.environment["GRADLE_USER_HOME"]
        guard value != nil, gradleUserHome(home: homeURL, environment: ProcessInfo.processInfo.environment) == nil else {
            return nil
        }
        return "GRADLE_USER_HOME is set to an unsupported path. Gradle downloads are not listed."
    }

    static func gradleDownloadRoots(home: URL, environment: [String: String]) -> [URL] {
        guard let gradleHome = gradleUserHome(home: home, environment: environment) else { return [] }
        return GradleDownloads.rootRelativePaths.compactMap {
            usableAndroidRoot(gradleHome.appendingPathComponent($0, isDirectory: true), home: home)
        }
    }
}
