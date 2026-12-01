import Darwin
import Foundation

/// What a recognized entry in a Gradle download folder is.
public enum GradleDownloadKind: Sendable, Hashable {
    /// A JDK that a Gradle toolchain provisioned.
    case jdk
    /// The archive a provisioned JDK was unpacked from.
    case jdkArchive
    /// A wrapper distribution of one Gradle version.
    case distribution(version: String)
    /// The daemon logs and registry of one Gradle version.
    case daemonLogs(version: String)

    /// The Gradle version a running daemon would hold this entry for.
    public var gradleVersion: String? {
        switch self {
        case .jdk, .jdkArchive: nil
        case let .distribution(version), let .daemonLogs(version): version
        }
    }
}

/// The entries in Gradle's download folders that Cruftless may clear, and how they read in the list.
public enum GradleDownloads {
    /// Folders under Gradle User Home that hold re-downloadable files.
    static let rootRelativePaths = ["jdks", "wrapper/dists", "daemon"]

    /// Classifies a direct child of a download root by its name and file type alone.
    public static func kind(named name: String, in root: URL, isDirectory: Bool, isRegularFile: Bool) -> GradleDownloadKind? {
        guard !name.hasPrefix("."), !name.hasSuffix(".lock"), !name.hasSuffix(".lck") else { return nil }
        switch rootRole(root) {
        case .jdks:
            if isDirectory { return .jdk }
            if isRegularFile, name.hasSuffix(".tar.gz") || name.hasSuffix(".zip") { return .jdkArchive }
            return nil
        case .distributions:
            guard isDirectory, let version = distributionVersion(name) else { return nil }
            return .distribution(version: version)
        case .daemon:
            guard isDirectory, GradleCacheEntryPolicy.isGradleVersionDirectory(name) else { return nil }
            return .daemonLogs(version: name)
        case nil:
            return nil
        }
    }

    /// The kind of a direct child of one of `roots`, read with `lstat` so a symlink is never recognized.
    public static func kind(of url: URL, roots: [URL]) -> GradleDownloadKind? {
        let path = ProtectedPaths.normalize(url)
        guard let root = roots.first(where: {
            ProtectedPaths.normalize(url.deletingLastPathComponent()) == ProtectedPaths.normalize($0)
        }) else { return nil }
        let rootPath = ProtectedPaths.normalize(root)
        guard path.hasPrefix(rootPath + "/"), !path.dropFirst(rootPath.count + 1).contains("/") else { return nil }

        var info = stat()
        var rootInfo = stat()
        guard lstat(path, &info) == 0, stat(rootPath, &rootInfo) == 0, info.st_dev == rootInfo.st_dev else { return nil }
        let type = info.st_mode & S_IFMT
        return kind(named: url.lastPathComponent, in: root, isDirectory: type == S_IFDIR, isRegularFile: type == S_IFREG)
    }

    /// A child is clearable only when it is a recognized entry directly inside a resolved download root.
    public static func isEligible(_ child: ChildEntry, roots: [URL] = RootResolver.gradleDownloadRoots()) -> Bool {
        child.id == "\(LocationCatalog.gradleDownloads.id)-\(ProtectedPaths.normalize(child.url))"
            && child.name == child.url.lastPathComponent
            && kind(of: child.url, roots: roots) != nil
    }

    /// The row title: "JDK 25 · JetBrains", "Gradle 9.7.1", or the file name.
    public static func title(for name: String, kind: GradleDownloadKind) -> String {
        switch kind {
        case .jdk: jdkTitle(name) ?? name
        case .jdkArchive: "JDK archive"
        case let .distribution(version), let .daemonLogs(version): "Gradle \(version)"
        }
    }

    /// The row caption naming what the entry is.
    public static func caption(for name: String, kind: GradleDownloadKind) -> String {
        switch kind {
        case .jdk: "Downloaded by a Gradle toolchain"
        case .jdkArchive: "Downloaded archive · \(name)"
        case .distribution: name.hasSuffix("-all") ? "Wrapper distribution with sources" : "Wrapper distribution"
        case .daemonLogs: "Daemon logs"
        }
    }

    enum RootRole { case jdks, distributions, daemon }

    static func rootRole(_ root: URL) -> RootRole? {
        let name = root.lastPathComponent
        let parent = root.deletingLastPathComponent().lastPathComponent
        switch name {
        case "jdks": return .jdks
        case "dists" where parent == "wrapper": return .distributions
        case "daemon": return .daemon
        default: return nil
        }
    }

    /// "9.7.1" from `gradle-9.7.1-bin` or `gradle-9.7.1-all`.
    static func distributionVersion(_ name: String) -> String? {
        guard name.hasPrefix("gradle-") else { return nil }
        let rest = name.dropFirst("gradle-".count)
        for suffix in ["-bin", "-all"] where rest.hasSuffix(suffix) {
            let version = String(rest.dropLast(suffix.count))
            return GradleCacheEntryPolicy.isGradleVersionDirectory(version) ? version : nil
        }
        return nil
    }

    /// Gradle names provisioned JDKs `<vendor>-<major>-<arch>-<os>`, as in `jetbrains_s_r_o_-25-aarch64-os_x.2`.
    static func jdkTitle(_ name: String) -> String? {
        let parts = name.split(separator: "-", omittingEmptySubsequences: false)
        guard parts.count >= 2, !parts[1].isEmpty, parts[1].allSatisfy(\.isNumber) else { return nil }
        let vendorWords = parts[0].split(separator: "_").map(String.init)
        guard let first = vendorWords.first, !first.isEmpty else { return "JDK \(parts[1])" }
        let vendor = knownVendors[first] ?? first.prefix(1).uppercased() + first.dropFirst()
        return "JDK \(parts[1]) · \(vendor)"
    }

    private static let knownVendors = [
        "jetbrains": "JetBrains",
        "eclipse": "Eclipse Adoptium",
        "adoptium": "Adoptium",
        "amazon": "Amazon Corretto",
        "azul": "Azul Zulu",
        "oracle": "Oracle",
        "bellsoft": "BellSoft Liberica",
        "microsoft": "Microsoft",
        "graalvm": "GraalVM"
    ]
}
