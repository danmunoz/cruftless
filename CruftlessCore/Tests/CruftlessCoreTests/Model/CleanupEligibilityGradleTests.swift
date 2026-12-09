import CruftlessCore
import Foundation
import Testing

@Suite("Cleanup eligibility Gradle cache rows")
struct CleanupEligibilityGradleTests {
    private typealias Facts = EligibilityFixture.Facts

    private func facts(
        _ location: TrackedLocation,
        _ contents: DrillDownContent,
        protectedPaths: ProtectedPaths
    ) -> [Facts] {
        CleanupEligibility.rows(for: location, contents: contents, protectedPaths: protectedPaths).map(Facts.init)
    }

    private func id(_ location: TrackedLocation, _ name: String, root: URL) -> String {
        "\(location.id)-\(ProtectedPaths.normalize(root.appendingPathComponent(name, isDirectory: true)))"
    }

    @Test("A recognized Gradle cache entry is selectable unless it intersects a custom protected path")
    func gradleCacheEntries() throws {
        let base = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString, isDirectory: true)
        defer { TestFileSystem.removeDirectoryRecursively(at: base) }
        let caches = URL(fileURLWithPath: ProtectedPaths.normalize(base), isDirectory: true)
            .appendingPathComponent("caches", isDirectory: true)
        for name in ["modules-2", "jars-9", "notes", "transforms-3"] {
            try FileManager.default.createDirectory(
                at: caches.appendingPathComponent(name, isDirectory: true),
                withIntermediateDirectories: true
            )
        }
        let catalog = LocationCatalog.gradleCaches
        let location = TrackedLocation(
            id: catalog.id, platform: catalog.platform, title: catalog.title, icon: catalog.icon, tier: catalog.tier,
            hasDrillDown: true, stalenessSource: catalog.stalenessSource, mutationPolicy: catalog.mutationPolicy,
            itemRemoval: catalog.itemRemoval, resolveRoots: { [caches] }
        )
        let children = ["modules-2", "jars-9", "notes", "build-cache-1"].map {
            EligibilityFixture.child($0, in: location, root: caches)
        } + [EligibilityFixture.child("transforms-3", in: location, root: caches, tier: .irreversible)]
        let protectedPaths = ProtectedPaths(customProtectedPaths: [
            caches.appendingPathComponent("jars-9/inner", isDirectory: true)
        ])

        let rows = CleanupEligibility.rows(for: location, contents: .children(children), protectedPaths: protectedPaths)

        #expect(rows.map(Facts.init) == [
            Facts(id(location, "modules-2", root: caches), true, nil, group: location.id, .delete),
            Facts(id(location, "jars-9", root: caches), false, "This entry intersects a path you marked as protected.",
                  group: location.id, .delete),
            Facts(id(location, "notes", root: caches), false, "This location is read-only in Cruftless.",
                  group: location.id, .delete),
            Facts(id(location, "build-cache-1", root: caches), false, "This location is read-only in Cruftless.",
                  group: location.id, .delete),
            Facts(id(location, "transforms-3", root: caches), false, "Flagged items can only be reviewed individually.",
                  group: location.id, .delete)
        ])
        #expect(rows.map(\.isEligibleGradleCacheEntry) == [true, false, false, false, true])
    }

    @Test("A recognized entry inside the protected Gradle home stays selectable; other entries there stay protected")
    func gradleHomeProtectionBypass() throws {
        let base = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString, isDirectory: true)
        defer { TestFileSystem.removeDirectoryRecursively(at: base) }
        let home = URL(fileURLWithPath: ProtectedPaths.normalize(base), isDirectory: true)
        let caches = home.appendingPathComponent(".gradle/caches", isDirectory: true)
        for name in ["modules-2", "notes"] {
            try FileManager.default.createDirectory(
                at: caches.appendingPathComponent(name, isDirectory: true),
                withIntermediateDirectories: true
            )
        }
        let catalog = LocationCatalog.gradleCaches
        let location = TrackedLocation(
            id: catalog.id, platform: catalog.platform, title: catalog.title, icon: catalog.icon, tier: catalog.tier,
            hasDrillDown: true, stalenessSource: catalog.stalenessSource, mutationPolicy: catalog.mutationPolicy,
            itemRemoval: catalog.itemRemoval, resolveRoots: { [caches] }
        )
        let protectedPaths = ProtectedPaths(customProtectedPaths: [], home: home)
        let children = ["modules-2", "notes"].map { EligibilityFixture.child($0, in: location, root: caches) }
        #expect(children.allSatisfy { protectedPaths.isProtected($0.url) })

        #expect(facts(location, .children(children), protectedPaths: protectedPaths) == [
            Facts(id(location, "modules-2", root: caches), true, nil, group: location.id, .delete),
            Facts(id(location, "notes", root: caches), false, "This item or a path inside it is protected.",
                  group: location.id, .delete)
        ])
    }
}
