@testable import CruftlessCore
import CruftlessFixtures
import Foundation
import Testing

@Suite("Android Studio caches")
struct AndroidStudioCachesTests {
    @Test("The guard admits only tmp, index and caches inside a default Studio directory")
    func guardAdmitsOnlyRebuildableEntries() throws {
        let fixture = try Fixture()
        defer { fixture.remove() }
        let pathGuard = PathGuard(roots: [], protectedPaths: fixture.policy())

        for name in ["tmp", "index", "caches"] {
            let entry = fixture.makeDirectory("Library/Caches/Google/AndroidStudio2026.1/\(name)")
            let validated = try pathGuard.validateAndroidStudioCacheEntry(entry, home: fixture.home)
            #expect(validated.path == ProtectedPaths.normalize(entry))
        }
        for name in ["LocalHistory", "plugins", "projects"] {
            let entry = fixture.makeDirectory("Library/Caches/Google/AndroidStudio2026.1/\(name)")
            #expect(throws: PathGuardError.self) { try pathGuard.validateAndroidStudioCacheEntry(entry, home: fixture.home) }
        }
    }

    @Test("The guard rejects paths outside a Studio system directory")
    func guardRejectsOutsideRoot() throws {
        let fixture = try Fixture()
        defer { fixture.remove() }
        let pathGuard = PathGuard(roots: [], protectedPaths: fixture.policy())
        let outside = [
            fixture.makeDirectory("Library/Caches/Google/AndroidStudio2026.1"),
            fixture.makeDirectory("Library/Caches/Google/Chrome/tmp"),
            fixture.makeDirectory("Library/Caches/Google/AndroidStudioBackup/tmp"),
            fixture.makeDirectory("Library/Application Support/Google/AndroidStudio2026.1/tmp"),
            fixture.makeDirectory("Library/Caches/Google/AndroidStudio2026.1/index/nested"),
            fixture.makeDirectory("tmp"),
            fixture.base.appendingPathComponent("elsewhere/AndroidStudio2026.1/tmp", isDirectory: true)
        ]
        for url in outside {
            #expect(throws: PathGuardError.self) { try pathGuard.validateAndroidStudioCacheEntry(url, home: fixture.home) }
        }
    }

    @Test("The guard rejects a symlinked entry, a file, and a user-protected entry")
    func guardRejectsLinksFilesAndProtection() throws {
        let fixture = try Fixture()
        defer { fixture.remove() }
        let studio = fixture.makeDirectory("Library/Caches/Google/AndroidStudio2026.1")
        let target = fixture.makeDirectory("outside")
        try FileManager.default.createSymbolicLink(
            at: studio.appendingPathComponent("tmp"),
            withDestinationURL: target
        )
        try Data("x".utf8).write(to: studio.appendingPathComponent("caches"))
        let index = fixture.makeDirectory("Library/Caches/Google/AndroidStudio2026.1/index")

        let pathGuard = PathGuard(roots: [], protectedPaths: fixture.policy())
        #expect(throws: PathGuardError.self) {
            try pathGuard.validateAndroidStudioCacheEntry(studio.appendingPathComponent("tmp"), home: fixture.home)
        }
        #expect(throws: PathGuardError.self) {
            try pathGuard.validateAndroidStudioCacheEntry(studio.appendingPathComponent("caches"), home: fixture.home)
        }
        let protectedGuard = PathGuard(roots: [], protectedPaths: fixture.policy(protecting: [index]))
        #expect(throws: PathGuardError.self) { try protectedGuard.validateAndroidStudioCacheEntry(index, home: fixture.home) }
    }

    @Test("The planner gates every entry on Studio being closed")
    func plansEligibleEntries() throws {
        let fixture = try Fixture()
        defer { fixture.remove() }
        let children = ["tmp", "index"].map {
            fixture.child(fixture.makeDirectory("Library/Caches/Google/AndroidStudio2026.1/\($0)"), bytes: 100)
        }

        let plan = try DeletionPlanner.androidStudioCaches(
            children,
            in: LocationCatalog.androidStudioSystem,
            context: PlanningContext(protectedPaths: fixture.policy()),
            home: fixture.home,
            isStudioRunning: { false }
        )

        #expect(plan.count == 2)
        #expect(plan.isPlannerAuthorized)
        #expect(plan.affectedLocationIds == [LocationCatalog.androidStudioSystem.id])
        #expect(plan.items.allSatisfy { $0.precondition == .androidStudioClosed && $0.tier == .regen })
        #expect(plan.items.map(\.name) == ["Temporary files · Android Studio 2026.1", "Indexes · Android Studio 2026.1"])
    }

    @Test("The planner refuses while Studio runs, for unrecognized entries, and for other locations")
    func refusals() throws {
        let fixture = try Fixture()
        defer { fixture.remove() }
        let context = PlanningContext(protectedPaths: fixture.policy())
        let tmp = fixture.child(fixture.makeDirectory("Library/Caches/Google/AndroidStudio2026.1/tmp"), bytes: 1)
        let history = fixture.child(fixture.makeDirectory("Library/Caches/Google/AndroidStudio2026.1/LocalHistory"), bytes: 1)

        #expect(throws: DeletionPlanningError.androidStudioRunning) {
            try DeletionPlanner.androidStudioCaches(
                [tmp], in: LocationCatalog.androidStudioSystem, context: context, home: fixture.home, isStudioRunning: { true }
            )
        }
        #expect(throws: DeletionPlanningError.self) {
            try DeletionPlanner.androidStudioCaches(
                [tmp, history], in: LocationCatalog.androidStudioSystem, context: context, home: fixture.home,
                isStudioRunning: { false }
            )
        }
        #expect(throws: DeletionPlanningError.self) {
            try DeletionPlanner.androidStudioCaches(
                [tmp], in: LocationCatalog.gradleCaches, context: context, home: fixture.home, isStudioRunning: { false }
            )
        }
        #expect(throws: DeletionPlanningError.self) {
            try DeletionPlanner.androidStudioCaches(
                [], in: LocationCatalog.androidStudioSystem, context: context, home: fixture.home, isStudioRunning: { false }
            )
        }
    }

    @Test("Studio is recognized by its bundle launcher only")
    func recognizesStudioExecutable() {
        #expect(AndroidStudioProcess.isStudioExecutable("/Applications/Android Studio.app/Contents/MacOS/studio"))
        #expect(AndroidStudioProcess.isStudioExecutable(
            "/Users/me/Applications/Android Studio Preview.app/Contents/MacOS/studio"
        ))
        #expect(!AndroidStudioProcess.isStudioExecutable("/Applications/IntelliJ IDEA.app/Contents/MacOS/idea"))
        #expect(!AndroidStudioProcess.isStudioExecutable("/usr/local/bin/studio"))
        #expect(!AndroidStudioProcess.isStudioExecutable(
            "/Applications/Android Studio.app/Contents/jbr/Contents/Home/bin/java"
        ))
    }

    @Test("The process list includes this test process")
    func listsRunningProcesses() throws {
        let ownPath = try #require(Bundle.main.executableURL).resolvingSymlinksInPath().path(percentEncoded: false)
        let paths = AndroidStudioProcess.runningExecutablePaths().map {
            URL(fileURLWithPath: $0).resolvingSymlinksInPath().path(percentEncoded: false)
        }
        #expect(paths.contains(ownPath))
    }

    private struct Fixture {
        let base: URL
        var home: URL {
            base.appendingPathComponent("home", isDirectory: true)
        }

        init() throws {
            base = URL(fileURLWithPath: ProtectedPaths.normalize(FileManager.default.temporaryDirectory), isDirectory: true)
                .appendingPathComponent("cruftless-studio-caches-\(UUID().uuidString)", isDirectory: true)
            try FileManager.default.createDirectory(at: home, withIntermediateDirectories: true)
        }

        func makeDirectory(_ relativePath: String) -> URL {
            let url = home.appendingPathComponent(relativePath, isDirectory: true)
            try? FileManager.default.createDirectory(at: url, withIntermediateDirectories: true)
            return url
        }

        func child(_ url: URL, bytes: Int64) -> ChildEntry {
            ChildEntry(
                id: "\(LocationCatalog.androidStudioSystem.id)-\(ProtectedPaths.normalize(url))",
                name: url.lastPathComponent,
                url: url,
                reclaimableBytes: bytes,
                staleness: StalenessInfo(lastUsedDate: nil),
                tier: LocationCatalog.androidStudioSystem.tier,
                consequence: ""
            )
        }

        func policy(protecting paths: [URL] = []) -> ProtectedPaths {
            ProtectedPaths(customProtectedPaths: paths, home: home)
        }

        func remove() {
            TestFileSystem.removeDirectoryRecursively(at: base)
        }
    }
}
