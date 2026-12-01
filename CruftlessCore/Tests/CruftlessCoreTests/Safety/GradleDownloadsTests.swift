@testable import CruftlessCore
import CruftlessFixtures
import Foundation
import Testing

@Suite("Gradle downloads")
struct GradleDownloadsTests {
    @Test("Recognizes JDKs, JDK archives, distributions and daemon versions, nothing else")
    func classifiesEntries() throws {
        let fixture = try Fixture()
        defer { fixture.remove() }
        let roots = fixture.roots

        #expect(GradleDownloads.kind(of: fixture.dir("jdks/jetbrains_s_r_o_-25-aarch64-os_x.2"), roots: roots) == .jdk)
        #expect(GradleDownloads.kind(of: fixture.file("jdks/jbrsdk-25.tar.gz"), roots: roots) == .jdkArchive)
        #expect(GradleDownloads.kind(of: fixture.file("jdks/jbrsdk-25.tar.gz.lock"), roots: roots) == nil)
        #expect(GradleDownloads.kind(of: fixture.file("jdks/CACHEDIR.TAG"), roots: roots) == nil)
        #expect(GradleDownloads.kind(of: fixture.dir("wrapper/dists/gradle-9.7.1-bin"), roots: roots)
            == .distribution(version: "9.7.1"))
        #expect(GradleDownloads.kind(of: fixture.dir("wrapper/dists/gradle-8.14.3-all"), roots: roots)
            == .distribution(version: "8.14.3"))
        #expect(GradleDownloads.kind(of: fixture.dir("wrapper/dists/other"), roots: roots) == nil)
        #expect(GradleDownloads.kind(of: fixture.dir("daemon/9.7.1"), roots: roots) == .daemonLogs(version: "9.7.1"))
        #expect(GradleDownloads.kind(of: fixture.dir("daemon/registry"), roots: roots) == nil)
        #expect(GradleDownloads.kind(of: fixture.dir("daemon/9.7.1/nested"), roots: roots) == nil)
    }

    @Test("The guard admits recognized entries and rejects everything outside the download folders")
    func guardRejectsOutsideRoots() throws {
        let fixture = try Fixture()
        defer { fixture.remove() }
        let pathGuard = PathGuard(roots: [], protectedPaths: fixture.policy())

        let distribution = fixture.dir("wrapper/dists/gradle-9.7.1-bin")
        #expect(try pathGuard.validateGradleDownloadEntry(distribution, roots: fixture.roots).path
            == ProtectedPaths.normalize(distribution))

        let outside = [
            fixture.dir("caches/modules-2"),
            fixture.dir("native"),
            fixture.dir("wrapper/dists"),
            fixture.dir("jdks"),
            fixture.file("gradle.properties"),
            fixture.home.appendingPathComponent("elsewhere/gradle-9.7.1-bin", isDirectory: true)
        ]
        for url in outside {
            #expect(throws: PathGuardError.self) { try pathGuard.validateGradleDownloadEntry(url, roots: fixture.roots) }
        }
    }

    @Test("The guard rejects a symlinked entry and a user-protected entry")
    func guardRejectsLinksAndProtection() throws {
        let fixture = try Fixture()
        defer { fixture.remove() }
        let target = fixture.dir("outside")
        let link = fixture.gradle.appendingPathComponent("jdks/linked-17-x", isDirectory: true)
        try FileManager.default.createSymbolicLink(at: link, withDestinationURL: target)
        let jdk = fixture.dir("jdks/eclipse_adoptium-17-aarch64-os_x.2")

        #expect(throws: PathGuardError.self) {
            try PathGuard(roots: [], protectedPaths: fixture.policy()).validateGradleDownloadEntry(link, roots: fixture.roots)
        }
        #expect(throws: PathGuardError.self) {
            try PathGuard(roots: [], protectedPaths: fixture.policy(protecting: [jdk]))
                .validateGradleDownloadEntry(jdk, roots: fixture.roots)
        }
    }

    @Test("The planner gates each entry on Gradle being idle and refuses entries in use")
    func plansAndRefuses() throws {
        let fixture = try Fixture()
        defer { fixture.remove() }
        let context = PlanningContext(protectedPaths: fixture.policy())
        let distribution = fixture.child(fixture.dir("wrapper/dists/gradle-9.7.1-bin"))
        let logs = fixture.child(fixture.dir("daemon/8.14.3"))

        let plan = try DeletionPlanner.gradleDownloads(
            [distribution, logs],
            in: LocationCatalog.gradleDownloads,
            context: context,
            roots: fixture.roots,
            processes: .idle
        )
        #expect(plan.count == 2)
        #expect(plan.isPlannerAuthorized)
        #expect(plan.items.map(\.name) == ["Gradle 9.7.1 distribution", "Gradle 8.14.3 daemon logs"])
        #expect(plan.items.first?.precondition
            == .gradleIdle(entryPath: ProtectedPaths.normalize(distribution.url), version: "9.7.1"))

        let running = GradleProcessSnapshot(daemonVersions: ["9.7.1"], executablePaths: [], javaArguments: [])
        #expect(throws: DeletionPlanningError.gradleInUse(name: "Gradle 9.7.1 distribution")) {
            try DeletionPlanner.gradleDownloads(
                [distribution], in: LocationCatalog.gradleDownloads, context: context, roots: fixture.roots, processes: running
            )
        }
        #expect(throws: DeletionPlanningError.self) {
            try DeletionPlanner.gradleDownloads(
                [distribution], in: LocationCatalog.gradleCaches, context: context, roots: fixture.roots, processes: .idle
            )
        }
        let native = fixture.child(fixture.dir("native/lib"))
        #expect(throws: DeletionPlanningError.self) {
            try DeletionPlanner.gradleDownloads(
                [native], in: LocationCatalog.gradleDownloads, context: context, roots: fixture.roots, processes: .idle
            )
        }
    }

    @Test("A JDK is in use when a process runs from it or a Java process names it")
    func processUse() {
        let jdk = "/Users/me/.gradle/jdks/eclipse_adoptium-17-aarch64-os_x.2"
        let fromJDK = GradleProcessSnapshot(
            daemonVersions: [],
            executablePaths: [jdk + "/jdk-17/Contents/Home/bin/java"],
            javaArguments: []
        )
        let named = GradleProcessSnapshot(
            daemonVersions: [],
            executablePaths: [],
            javaArguments: ["-Dorg.gradle.java.home=" + jdk + "/jdk-17/Contents/Home"]
        )
        #expect(fromJDK.isUsing(entryPath: jdk, version: nil))
        #expect(named.isUsing(entryPath: jdk, version: nil))
        #expect(!GradleProcessSnapshot.idle.isUsing(entryPath: jdk, version: nil))
        #expect(!fromJDK.isUsing(entryPath: jdk + "2", version: nil))
    }

    @Test("Process arguments parse from a KERN_PROCARGS2 buffer and name the daemon version")
    func parsesArguments() {
        var bytes: [UInt8] = [3, 0, 0, 0]
        bytes += Array("/usr/bin/java".utf8) + [0, 0, 0]
        for argument in ["java", GradleProcesses.daemonMainClass, "9.7.1"] {
            bytes += Array(argument.utf8) + [0]
        }
        bytes += Array("HOME=/Users/me".utf8) + [0]

        let arguments = GradleProcesses.parseProcessArguments(bytes)
        #expect(arguments == ["java", GradleProcesses.daemonMainClass, "9.7.1"])
        #expect(GradleProcesses.daemonVersion(in: arguments ?? []) == "9.7.1")
        #expect(GradleProcesses.daemonVersion(in: ["java", "-jar", "app.jar"]) == nil)
    }

    @Test("Titles read as JDK vendor and Gradle version")
    func titles() {
        #expect(GradleDownloads.title(for: "jetbrains_s_r_o_-25-aarch64-os_x.2", kind: .jdk) == "JDK 25 · JetBrains")
        #expect(GradleDownloads.title(for: "eclipse_adoptium-17-aarch64-os_x.2", kind: .jdk) == "JDK 17 · Eclipse Adoptium")
        #expect(GradleDownloads.title(for: "custom", kind: .jdk) == "custom")
        #expect(GradleDownloads.title(for: "gradle-9.7.1-bin", kind: .distribution(version: "9.7.1")) == "Gradle 9.7.1")
    }

    private struct Fixture {
        let base: URL
        var home: URL {
            base.appendingPathComponent("home", isDirectory: true)
        }

        var gradle: URL {
            home.appendingPathComponent(".gradle", isDirectory: true)
        }

        var roots: [URL] {
            ["jdks", "wrapper/dists", "daemon"].map { gradle.appendingPathComponent($0, isDirectory: true) }
        }

        init() throws {
            base = URL(fileURLWithPath: ProtectedPaths.normalize(FileManager.default.temporaryDirectory), isDirectory: true)
                .appendingPathComponent("cruftless-gradle-downloads-\(UUID().uuidString)", isDirectory: true)
            for root in ["jdks", "wrapper/dists", "daemon"] {
                try FileManager.default.createDirectory(
                    at: base.appendingPathComponent("home/.gradle/\(root)", isDirectory: true),
                    withIntermediateDirectories: true
                )
            }
        }

        func dir(_ relativePath: String) -> URL {
            let url = gradle.appendingPathComponent(relativePath, isDirectory: true)
            try? FileManager.default.createDirectory(at: url, withIntermediateDirectories: true)
            return url
        }

        func file(_ relativePath: String) -> URL {
            let url = gradle.appendingPathComponent(relativePath)
            try? Data("x".utf8).write(to: url)
            return url
        }

        func child(_ url: URL) -> ChildEntry {
            ChildEntry(
                id: "\(LocationCatalog.gradleDownloads.id)-\(ProtectedPaths.normalize(url))",
                name: url.lastPathComponent,
                url: url,
                reclaimableBytes: 10,
                staleness: StalenessInfo(lastUsedDate: nil),
                tier: LocationCatalog.gradleDownloads.tier,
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
