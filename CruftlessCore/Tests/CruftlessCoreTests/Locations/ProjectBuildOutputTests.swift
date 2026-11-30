@testable import CruftlessCore
import CruftlessFixtures
import Foundation
import Testing

@Suite("Project build output")
struct ProjectBuildOutputTests {
    /// A Gradle project with a module, a Flutter project, and folders that only look like build output.
    private func makeProjects(_ fixture: AccessFixture) throws -> URL {
        try fixture.file("Projects/shop/settings.gradle.kts", bytes: 16)
        try fixture.file("Projects/shop/app/build.gradle.kts", bytes: 16)
        try fixture.file("Projects/shop/app/build/out.bin")
        try fixture.file("Projects/shop/.gradle/state.bin")
        try fixture.file("Projects/shop/build/reports.bin")
        try fixture.file("Projects/shop/app/src/main/build/Source.kt", bytes: 16)
        try fixture.file("Projects/shop/.git/refs/tags/build/ref", bytes: 16)
        try fixture.file("Projects/clients/flutterapp/pubspec.yaml", bytes: 16)
        try fixture.file("Projects/clients/flutterapp/build/app.bin")
        try fixture.file("Projects/clients/flutterapp/.dart_tool/cache.bin")
        try fixture.file("Projects/notes/build/keep.txt", bytes: 16)
        try fixture.file("Projects/web/node_modules/pkg/build.gradle", bytes: 16)
        try fixture.file("Projects/web/node_modules/pkg/build/x.bin")
        try fixture.file("Projects/a/b/c/d/deep/build.gradle", bytes: 16)
        try fixture.file("Projects/a/b/c/d/deep/build/x.bin")
        return fixture.home.appendingPathComponent("Projects", isDirectory: true)
    }

    private func relative(_ urls: [URL], to folder: URL) -> Set<String> {
        Set(urls.map { String(ProtectedPaths.normalize($0).dropFirst(ProtectedPaths.normalize(folder).count + 1)) })
    }

    @Test("Discovery finds Gradle and Flutter output only, and never enters .git, node_modules or too deep")
    func discovers() throws {
        let fixture = try AccessFixture()
        defer { fixture.remove() }
        let folder = try makeProjects(fixture)
        try FileManager.default.createSymbolicLink(
            at: folder.appendingPathComponent("linked"),
            withDestinationURL: folder.appendingPathComponent("shop")
        )

        let found = relative(ProjectBuildOutput.discover(in: [folder]), to: folder)
        #expect(found == [
            "shop/build",
            "shop/.gradle",
            "shop/app/build",
            "clients/flutterapp/build",
            "clients/flutterapp/.dart_tool"
        ])
    }

    @Test("Output is recognized only beside its project markers")
    func recognizes() throws {
        let fixture = try AccessFixture()
        defer { fixture.remove() }
        let folder = try makeProjects(fixture)
        let shop = folder.appendingPathComponent("shop", isDirectory: true)

        #expect(ProjectBuildOutput.projectRoot(ofOutput: shop.appendingPathComponent("app/build"))?.lastPathComponent == "shop")
        #expect(ProjectBuildOutput.title(for: shop.appendingPathComponent("app/build")) == "app/build")
        #expect(ProjectBuildOutput.projectRoot(ofOutput: shop.appendingPathComponent(".git/refs/tags/build")) == nil)
        #expect(ProjectBuildOutput.projectRoot(ofOutput: shop.appendingPathComponent("app/src/main/build")) == nil)
        #expect(ProjectBuildOutput.projectRoot(ofOutput: folder.appendingPathComponent("notes/build")) == nil)
        #expect(!ProjectBuildOutput.isRecognized(shop.appendingPathComponent(".git/refs/tags/build"), folders: [folder]))
        #expect(ProjectBuildOutput.isRecognized(shop.appendingPathComponent(".gradle"), folders: [folder]))
    }

    @Test("The guard admits recognized output and rejects everything outside the chosen folders")
    func guardRejectsOutside() throws {
        let fixture = try AccessFixture()
        defer { fixture.remove() }
        let folder = try makeProjects(fixture)
        try fixture.file("Elsewhere/other/settings.gradle", bytes: 16)
        try fixture.file("Elsewhere/other/build/x.bin")
        let pathGuard = PathGuard(roots: [])

        let build = folder.appendingPathComponent("shop/app/build", isDirectory: true)
        #expect(try pathGuard.validateProjectBuildOutput(build, folders: [folder]).path == ProtectedPaths.normalize(build))

        let rejected = [
            fixture.home.appendingPathComponent("Elsewhere/other/build", isDirectory: true),
            folder,
            folder.appendingPathComponent("shop", isDirectory: true),
            folder.appendingPathComponent("shop/app", isDirectory: true),
            folder.appendingPathComponent("shop/.git/refs/tags/build", isDirectory: true),
            folder.appendingPathComponent("notes/build", isDirectory: true)
        ]
        for url in rejected {
            #expect(throws: PathGuardError.self) { try pathGuard.validateProjectBuildOutput(url, folders: [folder]) }
        }
    }

    @Test("The guard rejects a symlinked output and a user-protected output")
    func guardRejectsLinksAndProtection() throws {
        let fixture = try AccessFixture()
        defer { fixture.remove() }
        let folder = try makeProjects(fixture)
        let target = try fixture.directory("Target")
        let flutter = folder.appendingPathComponent("clients/flutterapp", isDirectory: true)
        let linked = flutter.appendingPathComponent(".dart_tool", isDirectory: true)
        TestFileSystem.removeDirectoryRecursively(at: linked)
        try FileManager.default.createSymbolicLink(at: linked, withDestinationURL: target)
        let build = flutter.appendingPathComponent("build", isDirectory: true)

        #expect(throws: PathGuardError.self) { try PathGuard(roots: []).validateProjectBuildOutput(linked, folders: [folder]) }
        #expect(throws: PathGuardError.self) {
            try PathGuard(roots: [], protectedPaths: ProtectedPaths(customProtectedPaths: [build]))
                .validateProjectBuildOutput(build, folders: [folder])
        }
    }

    @Test("The planner gates each output on still being build output and refuses anything else")
    func plans() throws {
        let fixture = try AccessFixture()
        defer { fixture.remove() }
        let folder = try makeProjects(fixture)
        let location = LocationCatalog.projectBuildFolders
        func child(_ relativePath: String) -> ChildEntry {
            DrillDownProvider.leafEntry(root: folder.appendingPathComponent(relativePath, isDirectory: true), bytes: 10, location: location)
        }

        let plan = try DeletionPlanner.projectBuildOutput(
            [child("shop/app/build"), child("clients/flutterapp/.dart_tool")],
            in: location,
            context: PlanningContext(),
            folders: [folder]
        )
        #expect(plan.count == 2)
        #expect(plan.isPlannerAuthorized)
        #expect(plan.items.map(\.name) == ["shop · app/build", "flutterapp · .dart_tool"])
        #expect(plan.items.allSatisfy {
            $0.tier == .regen && $0.precondition == .projectBuildOutput(path: $0.validatedPath?.path ?? "")
        })

        #expect(throws: DeletionPlanningError.self) {
            try DeletionPlanner.projectBuildOutput([child("notes/build")], in: location, context: PlanningContext(), folders: [folder])
        }
        #expect(throws: DeletionPlanningError.self) {
            try DeletionPlanner.projectBuildOutput(
                [child("shop/build"), child("shop/build")], in: location, context: PlanningContext(), folders: [folder]
            )
        }
        #expect(throws: DeletionPlanningError.self) {
            try DeletionPlanner.projectBuildOutput(
                [child("shop/build")], in: LocationCatalog.derivedData, context: PlanningContext(), folders: [folder]
            )
        }
    }

    @Test("A chosen folder in Documents is reported as needing access and never listed")
    func documentsFolderIsGated() throws {
        let fixture = try AccessFixture()
        defer { fixture.remove() }
        try fixture.file("Documents/Clients/app/settings.gradle", bytes: 16)
        try fixture.file("Documents/Clients/app/build/x.bin")
        let documentsFolder = fixture.home.appendingPathComponent("Documents/Clients", isDirectory: true)
        let recorder = FileAccessRecorder()
        defer { recorder.stop() }

        let roots = RootResolver.projectBuildRoots(folders: [documentsFolder], accessGate: fixture.gate)

        #expect(roots.map(ProtectedPaths.normalize) == [ProtectedPaths.normalize(documentsFolder)])
        #expect(recorder.events(under: fixture.home.appendingPathComponent("Documents")).isEmpty)
    }

    @Test("A folder must hold projects, not be home, a protected area, or inside one already added")
    func vetsFolders() throws {
        let fixture = try AccessFixture()
        defer { fixture.remove() }
        let folder = try fixture.directory("Projects")
        let home = URL(fileURLWithPath: NSHomeDirectory(), isDirectory: true)

        #expect(ProjectFolderPolicy.rejection(for: folder, existing: []) == nil)
        #expect(ProjectFolderPolicy.rejection(for: home, existing: []) != nil)
        #expect(ProjectFolderPolicy.rejection(for: URL(fileURLWithPath: "/"), existing: []) != nil)
        #expect(ProjectFolderPolicy.rejection(for: home.appendingPathComponent("Library"), existing: []) != nil)
        #expect(ProjectFolderPolicy.rejection(for: folder.appendingPathComponent("shop"), existing: [folder]) != nil)
    }
}
