@testable import CruftlessCore
import Foundation
import Testing

@Suite("RevealTarget")
struct RevealTargetTests {
    @Test("An existing path reveals itself")
    func existingPathRevealsItself() {
        let url = URL(fileURLWithPath: "/Users/dev/Library/Developer/Xcode/DerivedData/App-abc", isDirectory: true)
        let existing: Set<String> = ["/Users/dev/Library/Developer/Xcode/DerivedData/App-abc"]

        let target = RevealTarget.resolve(url) { existing.contains($0.trimmingTrailingSlash) }

        #expect(target?.path(percentEncoded: false).trimmingTrailingSlash == "/Users/dev/Library/Developer/Xcode/DerivedData/App-abc")
    }

    @Test("A deleted path reveals its nearest existing ancestor")
    func deletedPathRevealsNearestAncestor() {
        let url = URL(fileURLWithPath: "/Users/dev/Library/Developer/Xcode/DerivedData/Gone-xyz/Build")
        let existing: Set<String> = ["/Users/dev/Library/Developer/Xcode/DerivedData", "/Users/dev"]

        let target = RevealTarget.resolve(url) { existing.contains($0.trimmingTrailingSlash) }

        #expect(target?.path(percentEncoded: false).trimmingTrailingSlash == "/Users/dev/Library/Developer/Xcode/DerivedData")
    }

    @Test("Nothing to reveal when no ancestor below the volume root exists")
    func nothingWhenOnlyRootExists() {
        let url = URL(fileURLWithPath: "/Volumes/Unplugged/Android/sdk")

        let target = RevealTarget.resolve(url) { $0 == "/" }

        #expect(target == nil)
    }

    @Test("Dot segments are resolved before checking")
    func dotSegmentsAreStandardized() {
        let url = URL(fileURLWithPath: "/Users/dev/Library/../Library/Caches/./Gone")
        var checked: [String] = []

        _ = RevealTarget.resolve(url) { path in
            checked.append(path)
            return false
        }

        #expect(checked.first == "/Users/dev/Library/Caches/Gone")
        #expect(!checked.contains { $0.contains("..") || $0.contains("/./") })
    }

    @Test("Copied paths are absolute and drop a directory's trailing slash")
    func copyablePathIsAbsolute() {
        let directory = URL(fileURLWithPath: "/Users/dev/.gradle/caches", isDirectory: true)
        let spaced = URL(fileURLWithPath: "/Users/dev/Library/Developer/Xcode/iOS DeviceSupport/iPhone18,1 27.0")

        #expect(RevealTarget.copyablePath(directory) == "/Users/dev/.gradle/caches")
        #expect(RevealTarget.copyablePath(spaced) == "/Users/dev/Library/Developer/Xcode/iOS DeviceSupport/iPhone18,1 27.0")
        #expect(RevealTarget.copyablePath(URL(fileURLWithPath: "/")) == "/")
    }
}

private extension String {
    var trimmingTrailingSlash: String {
        count > 1 && hasSuffix("/") ? String(dropLast()) : self
    }
}
