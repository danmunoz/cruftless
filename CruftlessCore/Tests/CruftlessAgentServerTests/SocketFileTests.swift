import CruftlessAgentClient
import CruftlessAgentProtocol
@testable import CruftlessAgentServer
import Darwin
import Foundation
import Testing

@Suite("Socket File Tests")
struct SocketFileTests {
    @Test("Directory is 0700 and the socket 0600")
    func directoryIs0700AndTheSocket0600() throws {
        let sandbox = try SocketSandbox()
        defer { sandbox.cleanUp() }
        let server = sandbox.server()
        try server.start()
        defer { server.stop() }

        #expect(try mode(of: sandbox.directory) == S_IFDIR | 0o700)
        #expect(try mode(of: sandbox.socketPath) == S_IFSOCK | 0o600)
    }

    @Test("Existing loose directory is tightened to 0700")
    func existingLooseDirectoryIsTightened() throws {
        let sandbox = try SocketSandbox()
        defer { sandbox.cleanUp() }
        try #require(mkdir(sandbox.directory, 0o755) == 0)
        try #require(chmod(sandbox.directory, 0o755) == 0)
        let server = sandbox.server()
        try server.start()
        defer { server.stop() }

        #expect(try mode(of: sandbox.directory) == S_IFDIR | 0o700)
    }

    @Test("Directory owned by another account is refused")
    func directoryOwnedByAnotherAccountIsRefused() throws {
        let sandbox = try SocketSandbox()
        defer { sandbox.cleanUp() }
        let server = sandbox.server { $0.expectedUID = getuid() + 1 }

        #expect(throws: AgentSocketServerError.directoryUnusable(path: sandbox.directory, reason: "another account owns it")) {
            try server.start()
        }
    }

    @Test("Symlink in place of the directory is refused")
    func symlinkInPlaceOfTheDirectoryIsRefused() throws {
        let sandbox = try SocketSandbox()
        defer { sandbox.cleanUp() }
        try #require(symlink(sandbox.root, sandbox.directory) == 0)
        sandbox.track(sandbox.directory)

        #expect(throws: AgentSocketServerError.directoryUnusable(path: sandbox.directory, reason: "it is not a directory")) {
            try sandbox.server().start()
        }
    }

    @Test("Stale socket is replaced")
    func staleSocketIsReplaced() async throws {
        let sandbox = try SocketSandbox()
        defer { sandbox.cleanUp() }
        try #require(mkdir(sandbox.directory, 0o700) == 0)
        try makeStaleSocket(at: sandbox.socketPath)
        let before = try inode(of: sandbox.socketPath)
        let server = sandbox.server()
        try server.start()
        defer { server.stop() }

        #expect(try inode(of: sandbox.socketPath) != before)
        #expect(try await ClientDriver.perform(.status, at: sandbox.socketPath) == .status(AgentStatusInfo()))
    }

    @Test("Live socket is left to its owner")
    func liveSocketIsLeftToItsOwner() async throws {
        let sandbox = try SocketSandbox()
        defer { sandbox.cleanUp() }
        let owner = sandbox.server()
        try owner.start()
        defer { owner.stop() }
        let before = try inode(of: sandbox.socketPath)
        let second = sandbox.server()

        #expect(throws: AgentSocketServerError.anotherInstanceOwnsSocket(sandbox.socketPath)) { try second.start() }
        second.stop()

        #expect(try inode(of: sandbox.socketPath) == before)
        #expect(try await ClientDriver.perform(.status, at: sandbox.socketPath) == .status(AgentStatusInfo()))
    }

    @Test("Regular file at the path is refused and kept")
    func regularFileAtThePathIsRefusedAndKept() throws {
        let sandbox = try SocketSandbox()
        defer { sandbox.cleanUp() }
        try #require(mkdir(sandbox.directory, 0o700) == 0)
        try #require(FileManager.default.createFile(atPath: sandbox.socketPath, contents: Data("keep".utf8)))

        #expect(throws: AgentSocketServerError.pathOccupied(path: sandbox.socketPath, reason: "it is not a socket")) {
            try sandbox.server().start()
        }
        #expect(FileManager.default.contents(atPath: sandbox.socketPath) == Data("keep".utf8))
    }

    @Test("Symlink at the path is refused and kept")
    func symlinkAtThePathIsRefusedAndKept() throws {
        let sandbox = try SocketSandbox()
        defer { sandbox.cleanUp() }
        try #require(mkdir(sandbox.directory, 0o700) == 0)
        let target = sandbox.directory + "/target.sock"
        sandbox.track(target)
        try makeStaleSocket(at: target)
        try #require(symlink(target, sandbox.socketPath) == 0)

        #expect(throws: AgentSocketServerError.pathOccupied(path: sandbox.socketPath, reason: "it is not a socket")) {
            try sandbox.server().start()
        }
        #expect(try mode(of: sandbox.socketPath) & S_IFMT == S_IFLNK)
        #expect(try mode(of: target) & S_IFMT == S_IFSOCK)
    }

    @Test("Overlong path is refused before touching the disk")
    func overlongPathIsRefused() throws {
        let path = "/tmp/" + String(repeating: "x", count: 120) + "/agent.sock"
        let server = AgentSocketServer(
            configuration: AgentServerConfiguration(socketPath: path),
            handler: ScriptedHandler { _, _, _ in .status(AgentStatusInfo()) }
        )
        #expect(throws: AgentSocketServerError.pathTooLong(path)) { try server.start() }
        #expect(access((path as NSString).deletingLastPathComponent, F_OK) != 0)
    }

    @Test("Stop leaves a socket another instance put in its place")
    func stopLeavesAReplacementSocket() throws {
        let sandbox = try SocketSandbox()
        defer { sandbox.cleanUp() }
        let server = sandbox.server()
        try server.start()
        TestFileSystem.removeFile(atPath: sandbox.socketPath)
        try makeStaleSocket(at: sandbox.socketPath)
        let replacement = try inode(of: sandbox.socketPath)

        server.stop()

        #expect(try inode(of: sandbox.socketPath) == replacement)
    }

    @Test("A held lock refuses start even when the socket file is gone")
    func heldLockRefusesStartWithoutASocket() throws {
        let sandbox = try SocketSandbox()
        defer { sandbox.cleanUp() }
        let owner = sandbox.server()
        try owner.start()
        defer { owner.stop() }
        TestFileSystem.removeFile(atPath: sandbox.socketPath)

        #expect(throws: AgentSocketServerError.anotherInstanceOwnsSocket(sandbox.socketPath)) { try sandbox.server().start() }
        #expect(access(sandbox.socketPath, F_OK) != 0)
    }

    @Test("A held lock keeps a socket that is not listening")
    func heldLockKeepsANonListeningSocket() throws {
        let sandbox = try SocketSandbox()
        defer { sandbox.cleanUp() }
        try #require(mkdir(sandbox.directory, 0o700) == 0)
        try makeStaleSocket(at: sandbox.socketPath)
        let before = try inode(of: sandbox.socketPath)
        let lock = open(sandbox.lockPath, O_RDWR | O_CREAT | O_CLOEXEC, 0o600)
        try #require(lock >= 0)
        defer { close(lock) }
        try #require(flock(lock, LOCK_EX | LOCK_NB) == 0)

        #expect(throws: AgentSocketServerError.anotherInstanceOwnsSocket(sandbox.socketPath)) { try sandbox.server().start() }
        #expect(try inode(of: sandbox.socketPath) == before)
    }

    @Test("A bound socket that never listened is replaced once the lock is free")
    func boundButNotListeningSocketIsReplaced() async throws {
        let sandbox = try SocketSandbox()
        defer { sandbox.cleanUp() }
        try #require(mkdir(sandbox.directory, 0o700) == 0)
        let bound = socket(AF_UNIX, SOCK_STREAM, 0)
        defer { close(bound) }
        var address = try AgentSocketFile.address(for: sandbox.socketPath)
        let result = withUnsafePointer(to: &address) { pointer in
            pointer.withMemoryRebound(to: sockaddr.self, capacity: 1) {
                Darwin.bind(bound, $0, socklen_t(MemoryLayout<sockaddr_un>.size))
            }
        }
        try #require(result == 0)
        let server = sandbox.server()
        try server.start()
        defer { server.stop() }

        #expect(try await ClientDriver.perform(.status, at: sandbox.socketPath) == .status(AgentStatusInfo()))
    }

    @Test("A symlink in place of the lock file is refused")
    func symlinkInPlaceOfTheLockFileIsRefused() throws {
        let sandbox = try SocketSandbox()
        defer { sandbox.cleanUp() }
        try #require(mkdir(sandbox.directory, 0o700) == 0)
        try #require(symlink(sandbox.root + "/elsewhere", sandbox.lockPath) == 0)

        #expect(throws: AgentSocketServerError.pathOccupied(path: sandbox.lockPath, reason: "it is a symlink")) {
            try sandbox.server().start()
        }
        #expect(access(sandbox.root + "/elsewhere", F_OK) != 0)
    }

    @Test("Stopping releases the lock for the next instance")
    func stoppingReleasesTheLock() async throws {
        let sandbox = try SocketSandbox()
        defer { sandbox.cleanUp() }
        let first = sandbox.server()
        try first.start()
        first.stop()
        let second = sandbox.server()
        try second.start()
        defer { second.stop() }

        #expect(try mode(of: sandbox.lockPath) == S_IFREG | 0o600)
        #expect(try await ClientDriver.perform(.status, at: sandbox.socketPath) == .status(AgentStatusInfo()))
    }

    @Test("Releasing the last reference tears the server down")
    func releasingTheLastReferenceTearsTheServerDown() async throws {
        let sandbox = try SocketSandbox()
        defer { sandbox.cleanUp() }
        var server: AgentSocketServer? = sandbox.server()
        try server?.start()
        let connection = try await ClientDriver.run {
            let connection = try AgentConnection.connect(path: sandbox.socketPath)
            _ = try AgentClient().handshake(connection)
            return connection
        }
        defer { connection.close() }

        server = nil

        #expect(access(sandbox.socketPath, F_OK) != 0)
        let outcome = try await ClientDriver.run { Result { try connection.readLine(deadline: AgentDeadline(seconds: 5)) } }
        #expect(throws: AgentError.self) { try outcome.get() }
        let next = sandbox.server()
        try next.start()
        next.stop()
    }

    private func mode(of path: String) throws -> mode_t {
        var info = stat()
        try #require(lstat(path, &info) == 0)
        return info.st_mode
    }

    private func inode(of path: String) throws -> ino_t {
        var info = stat()
        try #require(lstat(path, &info) == 0)
        return info.st_ino
    }

    private func makeStaleSocket(at path: String) throws {
        let descriptor = socket(AF_UNIX, SOCK_STREAM, 0)
        var address = try AgentSocketFile.address(for: path)
        let result = withUnsafePointer(to: &address) { pointer in
            pointer.withMemoryRebound(to: sockaddr.self, capacity: 1) {
                Darwin.bind(descriptor, $0, socklen_t(MemoryLayout<sockaddr_un>.size))
            }
        }
        Darwin.close(descriptor)
        try #require(result == 0)
    }
}
