import Darwin

/// Removes the socket sandbox a test created, and nothing else.
enum TestFileSystem: Sendable {
    static func removeFile(atPath path: String) {
        unlink(path)
    }

    static func removeEmptyDirectory(atPath path: String) {
        rmdir(path)
    }
}
