@testable import CruftlessCore
import CruftlessFixtures
import Foundation
import Testing

@Suite("Maven, Flutter and Kotlin/Native locations")
struct JVMCacheLocationsTests {
    private static let locations = [
        LocationCatalog.mavenRepository,
        LocationCatalog.flutterPubCache,
        LocationCatalog.kotlinNative
    ]

    @Test("Each is read-only inventory with no removal route")
    func readOnly() {
        for location in Self.locations {
            #expect(location.mutationPolicy == .readOnly)
            #expect(location.itemRemoval == .none)
            #expect(location.isInventoryOnly)
            #expect(location.platform == .android)
        }
    }

    @Test("The planner refuses every child, and the guard rejects paths outside each root")
    func refusesDeletion() throws {
        let fixture = try Fixture()
        defer { fixture.remove() }
        let roots = [
            fixture.dir(".m2/repository"),
            fixture.dir(".pub-cache"),
            fixture.dir(".konan")
        ]
        for (location, root) in zip(Self.locations, roots) {
            let inside = root.appendingPathComponent("entry", isDirectory: true)
            try FileManager.default.createDirectory(at: inside, withIntermediateDirectories: true)
            let child = ChildEntry(
                id: "\(location.id)-\(ProtectedPaths.normalize(inside))",
                name: "entry",
                url: inside,
                reclaimableBytes: 1,
                staleness: StalenessInfo(lastUsedDate: nil),
                tier: location.tier,
                consequence: location.consequence
            )
            #expect(throws: DeletionPlanningError.self) {
                try DeletionPlanner.child(child, in: location, context: PlanningContext(protectedPaths: fixture.policy()))
            }

            let pathGuard = PathGuard(roots: [root], protectedPaths: fixture.policy())
            #expect(throws: PathGuardError.self) {
                try pathGuard.validate(fixture.dir("Projects/\(location.id)"))
            }
            #expect(throws: PathGuardError.self) {
                try pathGuard.validate(root.deletingLastPathComponent().appendingPathComponent("sibling", isDirectory: true))
            }
        }
    }

    @Test("Roots resolve to the default folders and ignore a relative environment override")
    func resolvesRoots() throws {
        let fixture = try Fixture()
        defer { fixture.remove() }
        let maven = fixture.dir(".m2/repository")
        let pub = fixture.dir(".pub-cache")

        #expect(RootResolver.mavenRepositoryRoots(home: fixture.home).map(ProtectedPaths.normalize)
            == [ProtectedPaths.normalize(maven)])
        #expect(RootResolver.environmentRoot(
            key: "PUB_CACHE", defaultRelativePath: ".pub-cache", home: fixture.home, environment: [:]
        ).map(ProtectedPaths.normalize) == [ProtectedPaths.normalize(pub)])
        #expect(RootResolver.environmentRoot(
            key: "PUB_CACHE", defaultRelativePath: ".pub-cache", home: fixture.home, environment: ["PUB_CACHE": "relative"]
        ).isEmpty)
        #expect(RootResolver.environmentRoot(
            key: "KONAN_DATA_DIR", defaultRelativePath: ".konan", home: fixture.home, environment: [:]
        ).isEmpty)
    }

    @Test("A custom Maven local repository is reported, not silently missed")
    func reportsCustomMavenRepository() throws {
        let fixture = try Fixture()
        defer { fixture.remove() }
        #expect(RootResolver.mavenRepositoryIssue(home: fixture.home) == nil)
        let settings = fixture.dir(".m2").appendingPathComponent("settings.xml")
        try "<settings><localRepository>/opt/m2</localRepository></settings>".write(
            to: settings, atomically: true, encoding: .utf8
        )
        #expect(RootResolver.mavenRepositoryIssue(home: fixture.home) != nil)
    }

    private struct Fixture {
        let base: URL
        var home: URL {
            base.appendingPathComponent("home", isDirectory: true)
        }

        init() throws {
            base = URL(fileURLWithPath: ProtectedPaths.normalize(FileManager.default.temporaryDirectory), isDirectory: true)
                .appendingPathComponent("cruftless-jvm-caches-\(UUID().uuidString)", isDirectory: true)
            try FileManager.default.createDirectory(at: home, withIntermediateDirectories: true)
        }

        func dir(_ relativePath: String) -> URL {
            let url = home.appendingPathComponent(relativePath, isDirectory: true)
            try? FileManager.default.createDirectory(at: url, withIntermediateDirectories: true)
            return url
        }

        func policy() -> ProtectedPaths {
            ProtectedPaths(customProtectedPaths: [], home: home)
        }

        func remove() {
            TestFileSystem.removeDirectoryRecursively(at: base)
        }
    }
}
