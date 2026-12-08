import CruftlessCore
import Foundation
import Testing

@Suite("Agent request outcome mapping")
struct AgentOutcomeMapperTests {
    private static let udids = (1 ... 5).map { "B0000000-0000-0000-0000-00000000000\($0)" }
    private static let space = AgentFreeSpaceChange(before: 1000, after: 9000, coversPlan: true)

    private func itemID(_ index: Int) -> String {
        "ordinary:\(Self.udids[index])"
    }

    private func target(_ index: Int) -> DeletionTarget {
        .simulatorErase(udid: Self.udids[index], name: "iPhone \(index)", isBooted: false, consequence: "", reclaimableBytes: 100)
    }

    private func outcome(_ index: Int, _ status: ItemOutcomeStatus, freed: Int64 = 100) -> ItemOutcome {
        ItemOutcome(target: target(index), status: status, freedBytes: freed)
    }

    private func map(
        requested: [String]?,
        confirmed: Set<String>,
        planned: [DeletionTarget] = [],
        _ execution: AgentRequestResult
    ) -> AgentRequestOutcome {
        AgentOutcomeMapper.map(
            requestedIDs: requested,
            confirmedIDs: confirmed,
            plannedTargets: planned,
            execution: execution,
            freeSpace: Self.space
        )
    }

    @Test("Every executor status maps to the requested id it was planned from, with the bytes that came off disk")
    func everyItemStatus() {
        let result = DeletionResult(items: [
            outcome(0, .succeeded),
            outcome(1, .failed(reason: "Permission denied")),
            outcome(2, .partiallyFailed(reason: "An item is locked"), freed: 40),
            outcome(3, .notAttempted(reason: .stoppedByUser))
        ])
        let requested = (0 ... 3).map(itemID)
        let mapped = map(requested: requested, confirmed: Set(requested), .ran(result))

        #expect(mapped.items == [
            .init(id: itemID(0), status: .succeeded, freedBytes: 100),
            .init(id: itemID(1), status: .failed(reason: "Permission denied"), freedBytes: 0),
            .init(id: itemID(2), status: .partiallyFailed(reason: "An item is locked", freedBytes: 40), freedBytes: 40),
            .init(id: itemID(3), status: .notAttempted(reason: NotAttemptedReason.stoppedByUser.copy), freedBytes: 0)
        ])
        #expect(mapped.freeSpace == Self.space)
        #expect(mapped.userAdded == .none)
        #expect(mapped.totalFreedBytes == 140)
        #expect(!mapped.ranAsRequested)
    }

    @Test("A requested id the user deselected is removedByUser, and the run is not as requested")
    func removedByUser() {
        let result = DeletionResult(items: [outcome(0, .succeeded)])
        let mapped = map(requested: [itemID(0), itemID(1)], confirmed: [itemID(0)], .ran(result))
        #expect(mapped.items.map(\.status) == [.succeeded, .removedByUser])
        #expect(!mapped.ranAsRequested)
    }

    @Test("Items the user added are a count and the bytes they freed, never ids or names")
    func userAdded() {
        let result = DeletionResult(items: [
            outcome(0, .succeeded),
            outcome(1, .succeeded, freed: 300),
            outcome(2, .partiallyFailed(reason: "Locked"), freed: 50),
            outcome(3, .failed(reason: "Gone"), freed: 0)
        ])
        let mapped = map(requested: [itemID(0)], confirmed: Set((0 ... 3).map(itemID)), .ran(result))
        #expect(mapped.items.map(\.id) == [itemID(0)])
        #expect(mapped.userAdded == .init(count: 3, freedBytes: 350))
        #expect(mapped.ranAsRequested)
        #expect(mapped.totalFreedBytes == 450)
    }

    @Test("An execution that never started reports every confirmed item not attempted, with no free-space reading")
    func notAttempted() {
        let reason = "Another cleanup is already running. Wait for it to finish before starting this one."
        let mapped = map(
            requested: [itemID(0), itemID(1)],
            confirmed: [itemID(0), itemID(2)],
            .notAttempted(reason: reason)
        )
        #expect(mapped.items == [
            .init(id: itemID(0), status: .notAttempted(reason: reason)),
            .init(id: itemID(1), status: .removedByUser)
        ])
        #expect(mapped.userAdded == .init(count: 1, freedBytes: 0))
        #expect(mapped.freeSpace == nil)
        #expect(!mapped.ranAsRequested)
    }

    @Test("A whole-location request reports each planned target by its id and display name")
    func wholeLocation() {
        let ran = map(
            requested: nil,
            confirmed: [],
            .ran(DeletionResult(items: [outcome(0, .succeeded), outcome(1, .failed(reason: "Busy"))]))
        )
        #expect(ran.items == [
            .init(id: target(0).id, name: "iPhone 0", status: .succeeded, freedBytes: 100),
            .init(id: target(1).id, name: "iPhone 1", status: .failed(reason: "Busy"))
        ])
        #expect(ran.userAdded == .none)
        #expect(ran.freeSpace == Self.space)

        let skipped = map(requested: nil, confirmed: [], planned: [target(0), target(1)], .notAttempted(reason: "Changed"))
        #expect(skipped.items == [
            .init(id: target(0).id, name: "iPhone 0", status: .notAttempted(reason: "Changed")),
            .init(id: target(1).id, name: "iPhone 1", status: .notAttempted(reason: "Changed"))
        ])
    }

    @Test("A succeeded run as requested, with a lowercase UDID matched to the planner's canonical one")
    func ranAsRequested() {
        let lowercase = "ordinary:\(Self.udids[0].lowercased())"
        let mapped = map(requested: [lowercase], confirmed: [lowercase], .ran(DeletionResult(items: [outcome(0, .succeeded)])))
        #expect(mapped.items == [.init(id: lowercase, status: .succeeded, freedBytes: 100)])
        #expect(mapped.ranAsRequested)
        #expect(AgentOutcomeMapper.matchKey(lowercase) == itemID(0))
        #expect(AgentOutcomeMapper.matchKey("derivedData-/a/ordinary:x") == "derivedData-/a/ordinary:x")
    }

    @Test("A confirmed item the executor's outcomes do not account for is reported failed, never succeeded")
    func unmatched() {
        let mapped = map(requested: [itemID(0)], confirmed: [itemID(0)], .ran(DeletionResult(items: [outcome(1, .succeeded)])))
        #expect(mapped.items.map(\.status) == [.failed(reason: AgentOutcomeMapper.unmatchedReason)])
    }
}

@Suite("Planned targets name the selection rows they were planned from")
struct DeletionTargetSelectionItemTests {
    private let generation = UUID()
    private let context = PlanningContext(protectedPaths: ProtectedPaths(), policyGeneration: 9)

    private func plannedKeys(_ rows: [CleanupEligibility.Row], in location: TrackedLocation) throws -> [String] {
        let plan = try DeletionPlanner.plan(for: .rows(rows, location: location), context: context)
        return plan.items.compactMap(\.selectionItemID).map(AgentOutcomeMapper.matchKey).sorted()
    }

    @Test("Child rows plan path targets with the row's id")
    func children() throws {
        let root = FileManager.default.temporaryDirectory
            .appendingPathComponent(UUID().uuidString, isDirectory: true)
            .appendingPathComponent("DerivedData", isDirectory: true)
            .resolvingSymlinksInPath()
        defer { TestFileSystem.removeDirectoryRecursively(at: root.deletingLastPathComponent()) }
        let location = TrackedLocation(
            id: "derivedDataFixture",
            title: "Derived Data",
            icon: .symbol("hammer"),
            tier: .regen,
            hasDrillDown: true,
            stalenessSource: .newestChildMtime,
            resolveRoots: { [root] }
        )
        let children = try ["App-abc", "Tool-def"].map { name in
            try FileManager.default.createDirectory(at: root.appendingPathComponent(name), withIntermediateDirectories: true)
            return EligibilityFixture.child(name, in: location, root: root)
        }
        let rows = CleanupEligibility.rows(for: location, contents: .children(children), protectedPaths: ProtectedPaths())
        #expect(try plannedKeys(rows, in: location) == rows.map(\.id).sorted())
    }

    @Test("Device rows plan erase and delete targets that name the row, whatever the UDID's case")
    func devices() throws {
        let devices = [
            EligibilityFixture.device("c0000000-0000-0000-0000-00000000000a", toolchainGeneration: generation),
            EligibilityFixture.device("C0000000-0000-0000-0000-00000000000B", availability: .missing, toolchainGeneration: generation)
        ]
        let location = LocationCatalog.simulatorDevices
        let rows = CleanupEligibility.rows(for: location, contents: .devices(devices, sizes: [:]), protectedPaths: ProtectedPaths())
        #expect(try plannedKeys(rows, in: location) == rows.map { AgentOutcomeMapper.matchKey($0.id) }.sorted())
    }

    @Test("Runtime rows plan delete targets that name the row by runtime identifier and build")
    func runtimes() throws {
        let runtimes = ["D0000000-0000-0000-0000-000000000001", "D0000000-0000-0000-0000-000000000002"].enumerated().map {
            SimRuntime(
                identifier: $1,
                runtimeIdentifier: EligibilityFixture.runtime,
                name: "iOS 18.\($0)",
                build: "22A\($0)",
                sizeBytes: 100,
                isDeletable: true,
                state: .ready,
                mutationCapability: .available,
                toolchainGeneration: generation
            )
        }
        let location = LocationCatalog.simulatorRuntimes
        let rows = CleanupEligibility.rows(for: location, contents: .runtimes(runtimes), protectedPaths: ProtectedPaths())
        #expect(try plannedKeys(rows, in: location) == rows.map(\.id).sorted())
    }

    @Test("A runtime target without its installation names no selection row")
    func runtimeWithoutInstallation() {
        let target = DeletionTarget.runtimeDelete(identifier: "X", name: "iOS", consequence: "", reclaimableBytes: 1)
        #expect(target.selectionItemID == nil)
    }
}
