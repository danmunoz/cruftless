@testable import CruftlessCore
import Darwin
import Foundation
import Testing

@Suite("Clone-aware location sizing")
struct CloneAwareLocationTests {
    private static let payloadSize = 1024 * 1024
    private static let copies = 6

    private static func location(_ roots: [URL]) -> TrackedLocation {
        TrackedLocation(
            id: "cloneFixture",
            title: "Clone fixture",
            icon: .symbol("folder"),
            tier: .regen,
            hasDrillDown: true,
            stalenessSource: .topLevelMtime,
            resolveRoots: { roots }
        )
    }

    @Test("Clones of one device tree report about one copy freeable and every copy allocated")
    func clonedDeviceTreesFreeOneCopy() throws {
        let base = try makeBase()
        defer { TestFileSystem.removeDirectoryRecursively(at: base) }
        let root = base.appendingPathComponent("XCTestDevices", isDirectory: true)
        try FileManager.default.createDirectory(at: root, withIntermediateDirectories: true)
        let template = root.appendingPathComponent(UUID().uuidString, isDirectory: true)
        try writeDeviceTree(at: template)
        for _ in 1 ..< Self.copies {
            try cloneItem(template, to: root.appendingPathComponent(UUID().uuidString, isDirectory: true))
        }
        let oneCopy = DirectoryWalker.walk(url: template, inodeSet: InodeSet()).allocatedBytes
        let location = Self.location([root])

        let outcome = ScanEngine.scanFilesystemLocation(
            location,
            gated: AccessGate.shared.partition([root], for: location),
            inodeSet: InodeSet()
        )
        let entry = try #require(outcome.entry)

        #expect(entry.reclaimableBytes == oneCopy * Int64(Self.copies))
        #expect(entry.freeableBytes == oneCopy)
        #expect(entry.roots.first?.freeableBytes == oneCopy)
        #expect(entry.eligibleFreeableBytes == oneCopy)
    }

    @Test("A scan's recorded device sizes give a plan's settle wait an arrivable figure")
    func scanFeedsArrivableSettleExpectation() async throws {
        let base = try makeBase()
        defer { TestFileSystem.removeDirectoryRecursively(at: base) }
        let root = base.appendingPathComponent("XCTestDevices", isDirectory: true)
        try FileManager.default.createDirectory(at: root, withIntermediateDirectories: true)
        let udids = (0 ..< Self.copies).map { _ in UUID().uuidString }
        let template = root.appendingPathComponent(udids[0], isDirectory: true)
        try writeDeviceTree(at: template)
        for udid in udids.dropFirst() {
            try cloneItem(template, to: root.appendingPathComponent(udid, isDirectory: true))
        }
        let oneCopy = DirectoryWalker.walk(url: template, inodeSet: InodeSet()).allocatedBytes
        let location = Self.location([root])
        let engine = ScanEngine()
        for await _ in await engine.scan(catalog: [location]) {}
        let targets = udids.map { udid in
            DeletionTarget.simulatorDelete(udid: udid, name: udid, isBooted: false, consequence: "", reclaimableBytes: oneCopy)
        }

        let expectation = await engine.spaceSettleExpectation(for: .batch(targets, affectedLocationIds: [location.id]))

        #expect(expectation.location == .init(allocatedBytes: oneCopy * Int64(Self.copies), freeableBytes: oneCopy))
        #expect(expectation.exclusiveBytesByTargetID.values.allSatisfy { $0 == 0 })
        #expect(expectation.expectedBytes(for: targets) == oneCopy)
        #expect(expectation.expectedBytes(for: Array(targets.prefix(2))) == 0)
    }

    @Test("A clone family split across two roots completes at the location")
    func familySplitAcrossRootsCompletes() throws {
        let base = try makeBase()
        defer { TestFileSystem.removeDirectoryRecursively(at: base) }
        let first = base.appendingPathComponent("First", isDirectory: true)
        let second = base.appendingPathComponent("Second", isDirectory: true)
        try FileManager.default.createDirectory(at: first, withIntermediateDirectories: true)
        try FileManager.default.createDirectory(at: second, withIntermediateDirectories: true)
        let original = first.appendingPathComponent("original.bin")
        try writePayload(to: original)
        try cloneItem(original, to: second.appendingPathComponent("clone.bin"))
        let single = DirectoryWalker.walk(url: original, inodeSet: InodeSet()).allocatedBytes

        let walk = ScanEngine.walkRoots(Self.location([first, second]), [first, second], inodeSet: InodeSet())

        #expect(walk.totalAllocated == single * 2)
        #expect(walk.totalFreeable == single)
        #expect(walk.rootSizes.map(\.freeableBytes) == [0, 0])
        #expect(walk.rootSizes.map(\.allocatedBytes) == [single, single])
    }

    @Test("A root that is itself a bundle still takes part in the location's clone tally")
    func bundleRootJoinsTally() throws {
        let base = try makeBase()
        defer { TestFileSystem.removeDirectoryRecursively(at: base) }
        let bundle = base.appendingPathComponent("Build.xcarchive", isDirectory: true)
        let other = base.appendingPathComponent("Other", isDirectory: true)
        try FileManager.default.createDirectory(at: bundle, withIntermediateDirectories: true)
        try FileManager.default.createDirectory(at: other, withIntermediateDirectories: true)
        let original = bundle.appendingPathComponent("payload.bin")
        try writePayload(to: original)
        try cloneItem(original, to: other.appendingPathComponent("payload.bin"))
        let single = DirectoryWalker.walk(url: original, inodeSet: InodeSet()).allocatedBytes

        let walk = ScanEngine.walkRoots(Self.location([bundle, other]), [bundle, other], inodeSet: InodeSet())

        #expect(walk.totalFreeable == single)
    }

    @Test("The recorded child sizes keep their keys and allocated sizes")
    func recordedChildSizesUnchanged() throws {
        let base = try makeBase()
        defer { TestFileSystem.removeDirectoryRecursively(at: base) }
        let child = base.appendingPathComponent("Child", isDirectory: true)
        try writeDeviceTree(at: child)

        let breakdown = DirectoryWalker.walkWithChildren(url: base, inodeSet: InodeSet())
        let recorded = try #require(breakdown.sizes[ProtectedPaths.normalize(child)])

        #expect(recorded.allocatedBytes == breakdown.total.allocatedBytes)
        #expect(breakdown.accumulator?.result() == breakdown.total)
    }

    private func makeBase() throws -> URL {
        let base = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString, isDirectory: true)
        try FileManager.default.createDirectory(at: base, withIntermediateDirectories: true)
        return URL(fileURLWithPath: ProtectedPaths.normalize(base), isDirectory: true)
    }

    /// A small stand-in for a simulator device: a plist beside a data folder holding a few files.
    private func writeDeviceTree(at directory: URL) throws {
        let data = directory.appendingPathComponent("data/Library", isDirectory: true)
        try FileManager.default.createDirectory(at: data, withIntermediateDirectories: true)
        try writePayload(to: directory.appendingPathComponent("device.bin"))
        try writePayload(to: data.appendingPathComponent("first.bin"))
        try writePayload(to: data.appendingPathComponent("second.bin"))
    }

    private func writePayload(to url: URL) throws {
        var generator = SystemRandomNumberGenerator()
        let bytes = (0 ..< Self.payloadSize / 8).flatMap { _ in withUnsafeBytes(of: generator.next() as UInt64) { Array($0) } }
        try Data(bytes).write(to: url)
    }

    private func cloneItem(_ source: URL, to destination: URL) throws {
        let status = clonefile(source.path, destination.path, 0)
        try #require(status == 0, "clonefile failed: \(String(cString: strerror(errno)))")
    }
}
