import CruftlessCore
import CruftlessFixtures
import Foundation
import Testing

@Suite("Cleanup eligibility rows")
struct CleanupEligibilityRowTests {
    private typealias Facts = EligibilityFixture.Facts
    private let root = EligibilityFixture.derivedDataRoot
    private let runtimeID = EligibilityFixture.runtime

    private func facts(
        _ location: TrackedLocation,
        _ contents: DrillDownContent,
        protectedPaths: ProtectedPaths = .default
    ) -> [Facts] {
        CleanupEligibility.rows(for: location, contents: contents, protectedPaths: protectedPaths).map(Facts.init)
    }

    private func id(_ location: TrackedLocation, _ name: String, root: URL? = nil) -> String {
        "\(location.id)-\(ProtectedPaths.normalize((root ?? self.root).appendingPathComponent(name, isDirectory: true)))"
    }

    @Test("Derived Data children: flagged, protected, protected-descendant and reveal-only rows are unselectable")
    func derivedDataChildren() {
        let location = LocationCatalog.derivedData
        let protectedPaths = ProtectedPaths(customProtectedPaths: [
            root.appendingPathComponent("Protected", isDirectory: true),
            root.appendingPathComponent("HasProtected/Sources", isDirectory: true),
            root.appendingPathComponent("FlaggedProtected", isDirectory: true)
        ])
        let children = [
            EligibilityFixture.child("Live-abc"),
            EligibilityFixture.child("Protected"),
            EligibilityFixture.child("HasProtected"),
            EligibilityFixture.child("Flagged", tier: .irreversible),
            EligibilityFixture.child("FlaggedProtected", tier: .irreversible),
            EligibilityFixture.child("RevealOnly", tier: .reveal)
        ]
        let group = location.id

        #expect(facts(location, .children(children), protectedPaths: protectedPaths) == [
            Facts(id(location, "Live-abc"), true, nil, group: group, .delete),
            Facts(id(location, "Protected"), false, "This item or a path inside it is protected.", group: group, .delete),
            Facts(id(location, "HasProtected"), false, "This item or a path inside it is protected.", group: group, .delete),
            Facts(id(location, "Flagged"), false, "Flagged items can only be reviewed individually.", group: group, .delete),
            Facts(id(location, "FlaggedProtected"), false, "Flagged items can only be reviewed individually.",
                  group: group, .delete),
            Facts(id(location, "RevealOnly"), false, "This item can only be revealed or inspected.", group: group, .delete)
        ])
    }

    @Test("Children inherit the location's archive, read-only and reveal-only limits")
    func locationLimits() {
        let archives = LocationCatalog.archives
        let maven = LocationCatalog.mavenRepository
        let installs = LocationCatalog.xcodeInstalls

        #expect(facts(archives, .children([EligibilityFixture.child("App.xcarchive", in: archives)])) == [
            Facts(id(archives, "App.xcarchive"), false, "Flagged items can only be reviewed individually.",
                  group: archives.id, .delete)
        ])
        #expect(facts(maven, .children([EligibilityFixture.child("org", in: maven)])) == [
            Facts(id(maven, "org"), false, "This location is read-only in Cruftless.", group: maven.id, .delete)
        ])
        #expect(facts(installs, .children([EligibilityFixture.child("Xcode-beta.app", in: installs)])) == [
            Facts(id(installs, "Xcode-beta.app"), false, "This item can only be revealed or inspected.",
                  group: installs.id, .delete)
        ])
    }

    @Test("Device rows: missing runtimes delete, installed-but-unavailable erase, unknown is refused")
    func deviceRows() {
        let protectedUDID = "AAAAAAAA-0000-0000-0000-000000000006"
        let protectedDocuments = SimulatorDeviceSet.ordinary().root
            .appendingPathComponent("\(protectedUDID)/data/Documents", isDirectory: true)
        let devices = [
            EligibilityFixture.device("AAAAAAAA-0000-0000-0000-000000000001"),
            EligibilityFixture.device("AAAAAAAA-0000-0000-0000-000000000002", availability: .missing),
            EligibilityFixture.device("AAAAAAAA-0000-0000-0000-000000000003",
                                      availability: .installedUnavailable("Needs a newer Xcode.")),
            EligibilityFixture.device("AAAAAAAA-0000-0000-0000-000000000004", availability: .unknown("simctl timed out.")),
            EligibilityFixture.device("AAAAAAAA-0000-0000-0000-000000000005", state: .booted),
            EligibilityFixture.device(protectedUDID),
            EligibilityFixture.device("AAAAAAAA-0000-0000-0000-000000000007",
                                      availability: .unknown("simctl timed out."), mutationIssue: "Device is changing state."),
            EligibilityFixture.device("BBBBBBBB-0000-0000-0000-000000000001", availability: .missing, deviceSet: .xctest()),
            EligibilityFixture.device("BBBBBBBB-0000-0000-0000-000000000002", deviceSet: .xctest())
        ]
        let sizes = ["AAAAAAAA-0000-0000-0000-000000000001": ItemSize(allocatedBytes: 5000, freeableBytes: 3000)]
        let protectedPaths = ProtectedPaths(customProtectedPaths: [protectedDocuments])
        let rows = CleanupEligibility.rows(
            for: LocationCatalog.simulatorDevices,
            contents: .devices(devices, sizes: sizes),
            protectedPaths: protectedPaths
        )
        let live = "ordinary:\(runtimeID)"

        #expect(rows.map(Facts.init) == [
            Facts("ordinary:AAAAAAAA-0000-0000-0000-000000000001", true, nil, group: live, .erase),
            Facts("ordinary:AAAAAAAA-0000-0000-0000-000000000002", true, nil, group: "ordinary:runtime-removed", .delete),
            Facts("ordinary:AAAAAAAA-0000-0000-0000-000000000003", true, nil, group: live, .erase),
            Facts("ordinary:AAAAAAAA-0000-0000-0000-000000000004", false, "simctl timed out.", group: live, .erase),
            Facts("ordinary:AAAAAAAA-0000-0000-0000-000000000005", true, nil, group: live, .erase),
            Facts("ordinary:\(protectedUDID)", false, "This simulator contains a protected path.", group: live, .erase),
            Facts("ordinary:AAAAAAAA-0000-0000-0000-000000000007", false, "Device is changing state.", group: live, .erase),
            Facts("xctest:BBBBBBBB-0000-0000-0000-000000000001", true, nil, group: "xctest:runtime-removed", .delete),
            Facts("xctest:BBBBBBBB-0000-0000-0000-000000000002", true, nil, group: "xctest:\(runtimeID)", .delete)
        ])
        #expect(rows[0].item.reclaimableBytes == 5000)
        #expect(rows[0].item.freeableBytes == 3000)
        #expect(rows[0].item.sharingKey == CloneSharing.key(for: devices[0].deviceDirectory))
        #expect(rows[1].item.reclaimableBytes == 0)
        #expect(rows.map(\.action) == devices.map(CleanupEligibility.Action.device))
    }

    @Test("Runtime rows: capability, protected store, removal in progress, unmeasured and bundled runtimes are refused")
    func runtimeRows() {
        let runtimes = [
            EligibilityFixture.runtime(build: "22A1"),
            EligibilityFixture.runtime(build: "22A2", state: .deleting,
                                       capability: .unavailable("Install Xcode to change runtimes.")),
            EligibilityFixture.runtime(build: "22A3", state: .deleting),
            EligibilityFixture.runtime(build: "22A4", sizeBytes: 0),
            EligibilityFixture.runtime(build: "22A5", isDeletable: false)
        ]
        let ids = runtimes.map(\.id)
        let location = LocationCatalog.simulatorRuntimes

        #expect(facts(location, .runtimes(runtimes)) == [
            Facts(ids[0], true, nil, group: nil, .delete),
            Facts(ids[1], false, "Install Xcode to change runtimes.", group: nil, .delete),
            Facts(ids[2], false, "CoreSimulator is already removing this runtime.", group: nil, .delete),
            Facts(ids[3], false, "The runtime footprint could not be measured.", group: nil, .delete),
            Facts(ids[4], false, "This runtime is bundled with Xcode.", group: nil, .delete)
        ])
        #expect(ids[0] == "\(runtimeID)#22A1")

        let store = ProtectedPaths(customProtectedPaths: [
            URL(fileURLWithPath: "/Library/Developer/CoreSimulator/Images", isDirectory: true)
        ])
        let storeReason = "A protected path intersects the simulator runtime store."
        #expect(facts(location, .runtimes(runtimes), protectedPaths: store) == [
            Facts(ids[0], false, storeReason, group: nil, .delete),
            Facts(ids[1], false, "Install Xcode to change runtimes.", group: nil, .delete),
            Facts(ids[2], false, storeReason, group: nil, .delete),
            Facts(ids[3], false, storeReason, group: nil, .delete),
            Facts(ids[4], false, storeReason, group: nil, .delete)
        ])
    }

    @Test("Listings with an issue still produce rows; an unavailable listing produces none")
    func contentShapes() {
        let children = PreviewFixtures.derivedDataChildren
        let location = LocationCatalog.derivedData

        #expect(CleanupEligibility.rows(for: location, contents: .childrenWithIssue(children, "Partial"),
                                        protectedPaths: .default).map(\.id) == children.map(\.id))
        #expect(CleanupEligibility.rows(for: location, contents: .unavailable("Gone"), protectedPaths: .default).isEmpty)
    }

    @Test("Row names are the names the listing shows")
    func rowNames() {
        let support = LocationCatalog.deviceSupport
        let supportRoot = URL(fileURLWithPath: "/tmp/DeviceSupport", isDirectory: true)
        let supportChild = EligibilityFixture.child("iPhone18,1 27.0 (24A5418b)", in: support, root: supportRoot)
        let derived = EligibilityFixture.child("Archived-zhsdkaaauramvgnxaqhyoprhlhvh")
        let toolchain = EligibilityFixture.child("swift-6.4.xctoolchain", in: LocationCatalog.toolchains)
        let device = EligibilityFixture.device("AAAAAAAA-0000-0000-0000-000000000001")
        let runtime = EligibilityFixture.runtime(build: "22A1")

        func names(_ location: TrackedLocation, _ contents: DrillDownContent) -> [String] {
            CleanupEligibility.rows(for: location, contents: contents, protectedPaths: .default).map(\.name)
        }

        #expect(names(support, .children([supportChild])) == [Naming.deviceSupportFolder(supportChild.name)])
        #expect(names(LocationCatalog.derivedData, .children([derived])) == ["Archived"])
        #expect(names(LocationCatalog.toolchains, .children([toolchain])) == ["swift-6.4.xctoolchain"])
        #expect(names(LocationCatalog.simulatorDevices, .devices([device], sizes: [:])) == [device.name])
        #expect(names(LocationCatalog.simulatorRuntimes, .runtimes([runtime])) == ["iOS 18.0"])
    }

    @Test("Child rows carry the scan's sizes and sharing key")
    func childSizes() throws {
        let child = ChildEntry(
            id: "derivedData-/tmp/sized", name: "sized", url: URL(fileURLWithPath: "/tmp/sized", isDirectory: true),
            reclaimableBytes: 9000, staleness: StalenessInfo(lastUsedDate: nil), tier: .regen, consequence: "",
            freeableBytes: 4000
        )
        let row = try #require(CleanupEligibility.rows(
            for: LocationCatalog.derivedData, contents: .children([child]), protectedPaths: .default
        ).first)

        #expect(row.item.reclaimableBytes == 9000)
        #expect(row.item.freeableBytes == 4000)
        #expect(row.item.sharingKey == CloneSharing.key(for: child.url))
        #expect(row.action == .child(child))
    }

    @Test("Two scans of the same folders produce identical ids and eligibility")
    func idsAreStableAcrossScans() throws {
        let base = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString, isDirectory: true)
        defer { TestFileSystem.removeDirectoryRecursively(at: base) }
        let scanRoot = base.appendingPathComponent("DerivedData", isDirectory: true)
        for name in ["App-abc", "Tool-def"] {
            let folder = scanRoot.appendingPathComponent(name, isDirectory: true)
            try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
            try Data(repeating: 0x41, count: 4096).write(to: folder.appendingPathComponent("payload.bin"))
        }
        let location = TrackedLocation(
            id: "derivedData", title: "Derived Data", icon: .symbol("hammer"), tier: .regen, hasDrillDown: true,
            stalenessSource: .topLevelMtime, resolveRoots: { [scanRoot] }
        )
        func scan() -> [CleanupEligibility.Row] {
            CleanupEligibility.rows(
                for: location,
                contents: .children(DrillDownProvider.loadChildren(for: location)),
                protectedPaths: .default
            )
        }

        let first = scan()
        let second = scan()

        #expect(first.map(Facts.init) == second.map(Facts.init))
        #expect(Set(first.map(\.id)) == Set(["App-abc", "Tool-def"].map {
            "derivedData-\(ProtectedPaths.normalize(scanRoot.appendingPathComponent($0, isDirectory: true)))"
        }))
    }
}
