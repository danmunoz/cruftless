/// The developer apps and daemons running now, in the order the footer names them.
public struct RunningDeveloperApps: Sendable, Hashable {
    public let names: [String]
    /// Versions of the running Gradle daemons.
    public let gradleDaemonVersions: Set<String>

    /// `nil` when nothing is running, so the footer shows no segment.
    public init?(names: [String], gradleDaemonVersions: Set<String> = []) {
        guard !names.isEmpty else { return nil }
        self.names = names
        self.gradleDaemonVersions = gradleDaemonVersions
    }

    public var isAndroidStudioRunning: Bool {
        names.contains(Self.androidStudio)
    }

    public var warning: String {
        let verb = names.count == 1 ? "is" : "are"
        let pronoun = names.count == 1 ? "it changes" : "they change"
        return "\(Self.list(names)) \(verb) running. Anything \(pronoun) before deletion is skipped."
    }

    /// Two names at most, so the footer never truncates; the help text carries the full list.
    public var footerLabel: String {
        guard names.count > 2 else { return "\(Self.list(names)) running" }
        return "\(names[0]) and \(names.count - 1) more running"
    }

    static let xcode = "Xcode"
    static let simulator = "Simulator"
    static let androidStudio = "Android Studio"
    static let gradle = "Gradle"

    private static func list(_ names: [String]) -> String {
        guard let last = names.last, names.count > 1 else { return names.first ?? "" }
        return names.dropLast().joined(separator: ", ") + " and " + last
    }
}

#if DEBUG
    extension RunningDeveloperApps {
        static let previewXcodeAndSimulator = RunningDeveloperApps(names: [xcode, simulator])!
        static let previewAndroid = RunningDeveloperApps(names: [androidStudio, gradle], gradleDaemonVersions: ["9.7.1"])!
        static let previewEverything = RunningDeveloperApps(
            names: [xcode, simulator, androidStudio, gradle],
            gradleDaemonVersions: ["9.7.1"]
        )!
    }
#endif
