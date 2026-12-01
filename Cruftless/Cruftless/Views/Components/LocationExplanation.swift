import CruftlessCore
import Foundation

struct LocationExplanation {
    let description: LocalizedStringResource
    let risk: LocalizedStringResource

    static func explanation(for location: TrackedLocation) -> LocationExplanation {
        explanations[location.id] ?? LocationExplanation(
            description: "Development files stored in this location.",
            risk: "\(location.consequence)"
        )
    }

    private static let explanations: [String: LocationExplanation] = [
        LocationCatalog.deviceSupport.id: LocationExplanation(
            description: "Files Xcode uses to debug apps on connected Apple devices, grouped by operating system version.",
            risk: "Xcode recreates them when needed. The next connection may take longer while it prepares the device."
        ),
        LocationCatalog.simulatorDevices.id: LocationExplanation(
            description: "Virtual Apple devices, including their installed apps, settings, and app data.",
            risk: """
            Erasing resets the device and permanently removes its apps and data. \
            Deleting also removes the device itself. Clearing only caches preserves installed apps and their data.
            """
        ),
        LocationCatalog.simulatorRuntimes.id: LocationExplanation(
            description: "Operating system packages that let simulators run a particular version of iOS, watchOS, tvOS, or visionOS.",
            risk: "Simulators that need this version cannot run until you reinstall it. Reinstallation requires a large download."
        ),
        LocationCatalog.derivedData.id: LocationExplanation(
            description: "Build files and code indexes Xcode generates while you work on projects.",
            risk: "Xcode rebuilds these files. The next build and code indexing may take longer."
        ),
        LocationCatalog.previewsCache.id: LocationExplanation(
            description: "Generated files and temporary simulator storage used by Xcode’s interface previews.",
            risk: "Xcode recreates these files when previews run again. The next preview may take longer to load."
        ),
        LocationCatalog.toolchains.id: LocationExplanation(
            description: "Additional compilers and development tools, such as separately installed Swift versions.",
            risk: """
            Projects that use a removed toolchain may stop building until you reinstall it or select another \
            compatible toolchain.
            """
        ),
        LocationCatalog.swiftPMCache.id: LocationExplanation(
            description: "Cached downloads used by Swift Package Manager to load project dependencies.",
            risk: """
            Packages may need downloading again. Builds can fail without internet access or if a dependency is no \
            longer available.
            """
        ),
        LocationCatalog.ibSupport.id: LocationExplanation(
            description: "Generated support files used by Xcode to display and edit storyboards and interface files.",
            risk: "Xcode recreates these files when needed. Interface Builder may take longer to load initially."
        ),
        LocationCatalog.archives.id: LocationExplanation(
            description: "Saved app builds prepared for distribution, including files needed to interpret crash reports.",
            risk: """
            You lose the saved build and its debugging symbols. Without another copy, \
            you cannot export that build again or fully interpret its crash reports.
            """
        ),
        LocationCatalog.productsLogsDocCache.id: LocationExplanation(
            description: "Generated app builds, cached documentation, and logs collected from devices.",
            risk: """
            Builds and documentation caches can be recreated. Deleted device logs are lost \
            and may be needed to investigate problems.
            """
        ),
        LocationCatalog.xcodeInstalls.id: LocationExplanation(
            description: "Copies of the Xcode application, each with its own development tools and supported platforms.",
            risk: """
            Removing a version can disrupt projects or scripts that depend on it. \
            Cruftless shows these in Finder; it does not delete them.
            """
        ),
        LocationCatalog.simulatorDyldCache.id: LocationExplanation(
            description: "Cached system libraries used to help simulator apps start efficiently.",
            risk: """
            Manual cleanup requires administrator access and may slow simulator startup while caches are rebuilt. \
            Cruftless cannot delete these directly.
            """
        ),
        LocationCatalog.androidStudioSystem.id: LocationExplanation(
            description: "Android Studio’s caches, code indexes, and Local History, which stores earlier versions of your files.",
            risk: """
            Cruftless clears only temporary files, indexes and caches, and only while Android Studio is closed. \
            The next launch re-indexes your projects. Local History, plugins and settings are never deleted.
            """
        ),
        LocationCatalog.gradleCaches.id: LocationExplanation(
            description: """
            Downloaded dependencies and cached build work shared by Gradle projects, \
            including projects outside Android Studio.
            """,
            risk: """
            Clearing files while Gradle is using them can interrupt builds. Later builds may need rebuilding \
            or downloading dependencies, and offline builds may fail. \
            Cruftless requires separate risk acceptance before cleanup.
            """
        ),
        LocationCatalog.gradleDownloads.id: LocationExplanation(
            description: """
            JDKs that Gradle toolchains downloaded, the Gradle versions your projects' wrappers downloaded, \
            and daemon logs, all in Gradle User Home.
            """,
            risk: """
            The next build that needs a cleared JDK or Gradle version downloads it again, and offline builds that \
            need it fail. Cruftless refuses anything a running Gradle daemon or Java process is using.
            """
        ),
        LocationCatalog.projectBuildFolders.id: LocationExplanation(
            description: """
            Build output of the Gradle and Flutter projects in the folders you added in Settings: \
            build, .gradle, .kotlin and .dart_tool.
            """,
            risk: """
            The next build recreates them, so it takes longer. Clearing one while that project builds can fail \
            the build. Cruftless never looks outside the folders you added, and never inside .git.
            """
        ),
        LocationCatalog.mavenRepository.id: LocationExplanation(
            description: "Maven’s local repository: dependencies downloaded by Maven and Gradle builds that use mavenLocal().",
            risk: """
            Anything published with mvn install or publishToMavenLocal lives only here. \
            Cruftless lists this folder and never deletes from it.
            """
        ),
        LocationCatalog.flutterPubCache.id: LocationExplanation(
            description: "Dart and Flutter packages fetched by pub, plus packages activated globally with dart pub global.",
            risk: """
            Hosted packages download again with flutter pub get. Globally activated tools would need activating again. \
            Cruftless lists this folder and never deletes from it.
            """
        ),
        LocationCatalog.kotlinNative.id: LocationExplanation(
            description: "Kotlin/Native compilers and the platform libraries Kotlin Multiplatform builds download.",
            risk: """
            The next Kotlin/Native build downloads them again, which takes a while. \
            Cruftless lists this folder and never deletes from it.
            """
        ),
        LocationCatalog.androidSDK.id: LocationExplanation(
            description: "Android development packages, including build tools, platform versions, and emulator system images.",
            risk: """
            Removing required packages can stop projects building or emulators starting. \
            Cruftless removes one package at a time through Google’s Android CLI after review, \
            and keeps any system image a virtual device still uses.
            """
        ),
        LocationCatalog.androidAVDs.id: LocationExplanation(
            description: "Virtual Android devices, including installed apps, settings, saved states, and device storage.",
            risk: """
            Wiping or deleting a device permanently removes its stored apps and data. \
            Cruftless removes one stopped, inactive device through Google’s Android CLI after review. \
            Missing tools require installation permission. Do not start the device during removal.
            """
        )
    ]
}
