import Darwin
import Foundation

enum TestFileSystem: Sendable {
    static func removeFile(atPath path: String) {
        unlink(path)
    }

    static func removeEmptyDirectory(atPath path: String) {
        rmdir(path)
    }
}
