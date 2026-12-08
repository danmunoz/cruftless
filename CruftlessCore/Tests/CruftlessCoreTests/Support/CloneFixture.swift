@testable import CruftlessCore
import Darwin
import Foundation
import Testing

/// Temp folders holding real APFS clones, for tests where clone sharing changes the answer.
struct CloneFixture {
    static let payloadSize = 1024 * 1024

    let base: URL

    init() throws {
        let base = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString, isDirectory: true)
        try FileManager.default.createDirectory(at: base, withIntermediateDirectories: true)
        self.base = URL(fileURLWithPath: ProtectedPaths.normalize(base), isDirectory: true)
    }

    func remove() {
        TestFileSystem.removeDirectoryRecursively(at: base)
    }

    @discardableResult
    func folder(_ relativePath: String) throws -> URL {
        let url = base.appendingPathComponent(relativePath, isDirectory: true)
        try FileManager.default.createDirectory(at: url, withIntermediateDirectories: true)
        return url
    }

    /// Writes incompressible bytes, so every copy allocates its own blocks until cloned.
    @discardableResult
    func payload(_ relativePath: String, size: Int = payloadSize) throws -> URL {
        let url = base.appendingPathComponent(relativePath)
        try FileManager.default.createDirectory(at: url.deletingLastPathComponent(), withIntermediateDirectories: true)
        var generator = SystemRandomNumberGenerator()
        let bytes = (0 ..< size / 8).flatMap { _ in withUnsafeBytes(of: generator.next() as UInt64) { Array($0) } }
        try Data(bytes).write(to: url)
        return url
    }

    @discardableResult
    func clone(_ source: URL, to relativePath: String) throws -> URL {
        let destination = base.appendingPathComponent(relativePath)
        try FileManager.default.createDirectory(at: destination.deletingLastPathComponent(), withIntermediateDirectories: true)
        let status = clonefile(source.path, destination.path, 0)
        try #require(status == 0, "clonefile failed: \(String(cString: strerror(errno)))")
        return destination
    }

    static func allocatedSize(of url: URL) throws -> Int64 {
        var info = stat()
        try #require(lstat(url.path, &info) == 0)
        return Int64(info.st_blocks) * 512
    }

    /// A drill-down location over `root` that lists its immediate children.
    static func location(id: String, root: URL) -> TrackedLocation {
        TrackedLocation(
            id: id,
            title: id,
            icon: .symbol("folder"),
            tier: .regen,
            hasDrillDown: true,
            stalenessSource: .topLevelMtime,
            resolveRoots: { [root] }
        )
    }
}
