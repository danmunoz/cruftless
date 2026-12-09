import CruftlessCore
import Foundation
import Testing

@Suite("Cleanup plan targets against the planner calls they stand for")
struct CleanupPlanTargetTests {
    private let generation = UUID()
    private let context = PlanningContext(protectedPaths: ProtectedPaths(), policyGeneration: 9)

    private func makeRoot() throws -> URL {
        let root = FileManager.default.temporaryDirectory
            .appendingPathComponent(UUID().uuidString, isDirectory: true)
            .appendingPathComponent("DerivedData", isDirectory: true)
            .resolvingSymlinksInPath()
        try FileManager.default.createDirectory(at: root, withIntermediateDirectories: true)
        return root
    }

    private func location(root: URL) -> TrackedLocation {
        TrackedLocation(
            id: "derivedDataFixture",
            title: "Derived Data",
            icon: .symbol("hammer"),
            tier: .regen,
            hasDrillDown: true,
            stalenessSource: .newestChildMtime,
            resolveRoots: { [root] }
        )
    }

    private func runtime(_ identifier: String) -> SimRuntime {
        SimRuntime(
            identifier: identifier,
            runtimeIdentifier: EligibilityFixture.runtime,
            name: "iOS 18.0",
            build: "22A1",
            sizeBytes: 100,
            isDeletable: true,
            state: .ready,
            mutationCapability: .available,
            toolchainGeneration: generation
        )
    }

    @Test("Child rows plan exactly what DeletionPlanner.children plans for their entries")
    func childRows() throws {
        let root = try makeRoot()
        defer { TestFileSystem.removeDirectoryRecursively(at: root.deletingLastPathComponent()) }
        let location = location(root: root)
        let children = try ["App-abc", "Tool-def"].map { name in
            let url = root.appendingPathComponent(name, isDirectory: true)
            try FileManager.default.createDirectory(at: url, withIntermediateDirectories: true)
            return EligibilityFixture.child(name, in: location, root: root)
        }
        let rows = CleanupEligibility.rows(for: location, contents: .children(children), protectedPaths: ProtectedPaths())

        let viaTarget = try DeletionPlanner.plan(for: .rows(rows, location: location), context: context)
        let direct = try DeletionPlanner.children(children, in: location, context: context)

        #expect(viaTarget == direct)
        #expect(viaTarget.count == 2)
        try CleanupPlanTarget.rows(rows, location: location).verify(viaTarget)
    }

    @Test("Device rows plan exactly what DeletionPlanner.simulatorDevices plans with their sizes")
    func deviceRows() throws {
        let devices = [
            EligibilityFixture.device("C0000000-0000-0000-0000-000000000001", toolchainGeneration: generation),
            EligibilityFixture.device("C0000000-0000-0000-0000-000000000002", availability: .missing,
                                      toolchainGeneration: generation)
        ]
        let sizes = [devices[0].udid: ItemSize(allocatedBytes: 300, freeableBytes: 200)]
        let rows = CleanupEligibility.rows(
            for: LocationCatalog.simulatorDevices,
            contents: .devices(devices, sizes: sizes),
            protectedPaths: ProtectedPaths()
        )

        let viaTarget = try DeletionPlanner.plan(
            for: .rows(rows, location: LocationCatalog.simulatorDevices),
            context: context
        )
        let direct = try DeletionPlanner.simulatorDevices(
            [(devices[0], ItemSize(allocatedBytes: 300, freeableBytes: 200)), (devices[1], ItemSize(allocatedBytes: 0))],
            context: context
        )

        #expect(viaTarget == direct)
        #expect(viaTarget.count == 2)
    }

    @Test("Runtime rows plan exactly what DeletionPlanner.simulatorRuntimes plans")
    func runtimeRows() throws {
        let runtimes = [runtime("D0000000-0000-0000-0000-000000000001"), runtime("D0000000-0000-0000-0000-000000000002")]
        let rows = CleanupEligibility.rows(
            for: LocationCatalog.simulatorRuntimes,
            contents: .runtimes(runtimes),
            protectedPaths: ProtectedPaths()
        )

        let viaTarget = try DeletionPlanner.plan(
            for: .rows(rows, location: LocationCatalog.simulatorRuntimes),
            context: context
        )
        let direct = try DeletionPlanner.simulatorRuntimes(runtimes, context: context)

        #expect(viaTarget == direct)
    }

    @Test("A row whose action does not fit its location is refused, and an empty selection plans nothing")
    func mismatchedRows() throws {
        let runtimeRows = CleanupEligibility.rows(
            for: LocationCatalog.simulatorRuntimes,
            contents: .runtimes([runtime("E0000000-0000-0000-0000-000000000001")]),
            protectedPaths: ProtectedPaths()
        )
        #expect(throws: DeletionPlanningError.notDeletable(title: "iOS 18.0")) {
            try DeletionPlanner.plan(for: .rows(runtimeRows, location: LocationCatalog.simulatorDevices), context: context)
        }
        #expect(throws: DeletionPlanningError.nothingToPlan(title: LocationCatalog.derivedData.title)) {
            try DeletionPlanner.plan(for: .rows([], location: LocationCatalog.derivedData), context: context)
        }
    }

    @Test("A whole-location target plans what DeletionPlanner.wholeLocation plans")
    func wholeLocation() throws {
        let root = try makeRoot()
        defer { TestFileSystem.removeDirectoryRecursively(at: root.deletingLastPathComponent()) }
        try "cache".write(to: root.appendingPathComponent("blob"), atomically: true, encoding: .utf8)
        let entry = InventoryEntry.sized(
            location: location(root: root),
            reclaimableBytes: 4096,
            staleness: StalenessInfo(lastUsedDate: nil),
            roots: [RootSize(url: root, allocatedBytes: 4096)]
        )

        let viaTarget = try DeletionPlanner.plan(for: .wholeLocation(entry, children: []), context: context)
        let direct = try DeletionPlanner.wholeLocation(entry, context: context)

        #expect(viaTarget == direct)
        #expect(!DeletionPlanner.wholeLocationUsesListing(entry))
        try CleanupPlanTarget.wholeLocation(entry, children: []).verify(viaTarget)
    }

    @Test("A whole-location target on a custom root plans its listing's children, as DeletionPlanner.wholeLocation does")
    func wholeLocationCustomRoot() throws {
        let root = try makeRoot()
        defer { TestFileSystem.removeDirectoryRecursively(at: root.deletingLastPathComponent()) }
        let defaultRoot = root.deletingLastPathComponent().appendingPathComponent("Default", isDirectory: true)
        let location = TrackedLocation(
            id: "derivedDataFixture",
            title: "Derived Data",
            icon: .symbol("hammer"),
            tier: .regen,
            hasDrillDown: true,
            stalenessSource: .newestChildMtime,
            resolveRoots: { [root] },
            resolveDefaultRoots: { [defaultRoot] }
        )
        let children = try ["App-abc", "Tool-def"].map { name in
            try FileManager.default.createDirectory(at: root.appendingPathComponent(name), withIntermediateDirectories: true)
            return EligibilityFixture.child(name, in: location, root: root)
        }
        let entry = InventoryEntry.sized(
            location: location,
            reclaimableBytes: 2000,
            staleness: StalenessInfo(lastUsedDate: nil),
            roots: [RootSize(url: root, allocatedBytes: 2000)]
        )
        #expect(DeletionPlanner.wholeLocationUsesListing(entry))

        let target = CleanupPlanTarget.wholeLocation(entry, children: children)
        let viaTarget = try DeletionPlanner.plan(for: target, context: context)
        let direct = try DeletionPlanner.wholeLocation(entry, context: context.withChildren { _ in children })

        #expect(viaTarget == direct)
        #expect(viaTarget.count == 2)
        #expect(throws: DeletionPlanningError.nothingToPlan(title: "Derived Data")) {
            try DeletionPlanner.plan(for: .wholeLocation(entry, children: []), context: context)
        }
        try target.verify(viaTarget)
    }

    @Test("Verification refuses a plan that misses a selected row")
    func verifyCoverage() throws {
        let runtimes = [runtime("F0000000-0000-0000-0000-000000000001"), runtime("F0000000-0000-0000-0000-000000000002")]
        let rows = CleanupEligibility.rows(
            for: LocationCatalog.simulatorRuntimes,
            contents: .runtimes(runtimes),
            protectedPaths: ProtectedPaths()
        )
        let partial = try DeletionPlanner.simulatorRuntimes([runtimes[0]], context: context)
        let target = CleanupPlanTarget.rows(rows, location: LocationCatalog.simulatorRuntimes)
        #expect(throws: DeletionPlanningError.selectionNotVerified) { try target.verify(partial) }
        #expect(!CleanupPlanTarget.covers(partial, rows: rows))
    }
}
