import Foundation

/// Android tool folders outside the SDK and Studio: Gradle downloads, Maven, Flutter and Kotlin/Native.
public extension LocationCatalog {
    static let gradleDownloads = TrackedLocation(
        id: "gradleDownloads",
        platform: .android,
        title: "Gradle downloads",
        icon: .symbol("arrow.down.circle"),
        tier: .info,
        hasDrillDown: true,
        stalenessSource: .topLevelMtime,
        mutationPolicy: .readOnly,
        itemRemoval: .gradleDownloads,
        consequence: "Gradle downloads JDKs and wrapper distributions again when a build needs them. "
            + "Anything a running Gradle process uses is kept.",
        discoveryIssue: RootResolver.gradleDownloadIssue,
        resolveRoots: RootResolver.gradleDownloadRoots
    )

    static let projectBuildFolders = TrackedLocation(
        id: "projectBuildFolders",
        platform: .android,
        title: "Project build folders",
        icon: .symbol("folder"),
        tier: .info,
        hasDrillDown: true,
        stalenessSource: .topLevelMtime,
        mutationPolicy: .readOnly,
        itemRemoval: .projectBuildOutput,
        consequence: "The next build recreates these; a clean build takes longer. "
            + "Only folders you add in Settings are searched.",
        resolveRoots: RootResolver.projectBuildRoots
    )

    static let mavenRepository = TrackedLocation(
        id: "mavenRepository",
        platform: .android,
        title: "Maven repository",
        icon: .symbol("shippingbox.circle"),
        tier: .info,
        hasDrillDown: true,
        stalenessSource: .topLevelMtime,
        mutationPolicy: .readOnly,
        consequence: "Read-only. It can hold artifacts you published locally, which no server can give back.",
        discoveryIssue: RootResolver.mavenRepositoryIssue,
        resolveRoots: RootResolver.mavenRepositoryRoots
    )

    static let flutterPubCache = TrackedLocation(
        id: "flutterPubCache",
        platform: .android,
        title: "Flutter packages",
        icon: .symbol("bird"),
        tier: .info,
        hasDrillDown: true,
        stalenessSource: .topLevelMtime,
        mutationPolicy: .readOnly,
        consequence: "Read-only. Packages download again with flutter pub get, but globally activated tools do not.",
        discoveryIssue: RootResolver.flutterPubCacheIssue,
        resolveRoots: RootResolver.flutterPubCacheRoots
    )

    static let kotlinNative = TrackedLocation(
        id: "kotlinNative",
        platform: .android,
        title: "Kotlin/Native",
        icon: .symbol("k.circle"),
        tier: .info,
        hasDrillDown: true,
        stalenessSource: .topLevelMtime,
        mutationPolicy: .readOnly,
        consequence: "Read-only. Kotlin/Native downloads its compilers and dependencies again on the next build.",
        discoveryIssue: RootResolver.kotlinNativeIssue,
        resolveRoots: RootResolver.kotlinNativeRoots
    )
}
