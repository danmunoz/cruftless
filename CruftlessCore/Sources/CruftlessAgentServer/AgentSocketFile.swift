import CruftlessAgentProtocol
import Darwin
import Foundation

/// The socket's folder and file: the only place the agent server may unlink anything.
enum AgentSocketFile {
    struct Identity: Sendable, Hashable {
        let device: dev_t
        let inode: ino_t
    }

    static let listenBacklog: Int32 = 16

    /// Creates the folder with mode 0700, or tightens an existing one this account owns.
    static func prepareDirectory(_ directory: String, uid: uid_t) throws {
        let parent = (directory as NSString).deletingLastPathComponent
        do {
            try FileManager.default.createDirectory(atPath: parent, withIntermediateDirectories: true)
        } catch {
            throw AgentSocketServerError.directoryUnusable(path: parent, reason: "cannot create it")
        }
        if mkdir(directory, 0o700) != 0, errno != EEXIST {
            throw AgentSocketServerError.systemCall(name: "mkdir", code: errno)
        }
        var info = stat()
        guard lstat(directory, &info) == 0 else {
            throw AgentSocketServerError.systemCall(name: "lstat", code: errno)
        }
        guard info.st_mode & S_IFMT == S_IFDIR else {
            throw AgentSocketServerError.directoryUnusable(path: directory, reason: "it is not a directory")
        }
        guard info.st_uid == uid else {
            throw AgentSocketServerError.directoryUnusable(path: directory, reason: "another account owns it")
        }
        if info.st_mode & 0o777 != 0o700, chmod(directory, 0o700) != 0 {
            throw AgentSocketServerError.systemCall(name: "chmod", code: errno)
        }
    }

    /// Takes the exclusive lock beside the socket until `unlock`, failing when another instance holds it.
    static func lock(_ socketPath: String, uid: uid_t) throws -> Int32 {
        let path = socketPath + ".lock"
        let descriptor = open(path, O_RDWR | O_CREAT | O_NOFOLLOW | O_NONBLOCK | O_CLOEXEC, 0o600)
        guard descriptor >= 0 else {
            if errno == ELOOP { throw AgentSocketServerError.pathOccupied(path: path, reason: "it is a symlink") }
            throw AgentSocketServerError.systemCall(name: "open", code: errno)
        }
        var info = stat()
        guard fstat(descriptor, &info) == 0, info.st_mode & S_IFMT == S_IFREG, info.st_uid == uid else {
            Darwin.close(descriptor)
            throw AgentSocketServerError.pathOccupied(path: path, reason: "it is not a lock file this account owns")
        }
        guard flock(descriptor, LOCK_EX | LOCK_NB) == 0 else {
            let code = errno
            Darwin.close(descriptor)
            if code == EWOULDBLOCK { throw AgentSocketServerError.anotherInstanceOwnsSocket(socketPath) }
            throw AgentSocketServerError.systemCall(name: "flock", code: code)
        }
        return descriptor
    }

    static func unlock(_ descriptor: Int32) {
        Darwin.close(descriptor)
    }

    /// Leaves the path free while the caller holds the lock, unlinking only this account's socket with no listener.
    static func claim(_ path: String, uid: uid_t) throws {
        var info = stat()
        guard lstat(path, &info) == 0 else {
            if errno == ENOENT { return }
            throw AgentSocketServerError.systemCall(name: "lstat", code: errno)
        }
        guard info.st_mode & S_IFMT == S_IFSOCK else {
            throw AgentSocketServerError.pathOccupied(path: path, reason: "it is not a socket")
        }
        guard info.st_uid == uid else {
            throw AgentSocketServerError.pathOccupied(path: path, reason: "another account owns it")
        }
        guard !acceptsConnections(path) else {
            throw AgentSocketServerError.anotherInstanceOwnsSocket(path)
        }
        guard unlink(path) == 0 || errno == ENOENT else {
            throw AgentSocketServerError.systemCall(name: "unlink", code: errno)
        }
    }

    /// Binds and listens with mode 0600, recording the bound file's identity before anything else can touch it.
    static func bind(_ path: String) throws -> (descriptor: Int32, identity: Identity) {
        let descriptor = try makeSocket()
        var address = try address(for: path)
        let bound = withUnsafePointer(to: &address) { pointer in
            pointer.withMemoryRebound(to: sockaddr.self, capacity: 1) {
                Darwin.bind(descriptor, $0, socklen_t(MemoryLayout<sockaddr_un>.size))
            }
        }
        guard bound == 0 else {
            let code = errno
            Darwin.close(descriptor)
            throw AgentSocketServerError.systemCall(name: "bind", code: code)
        }
        var info = stat()
        guard lstat(path, &info) == 0 else {
            let code = errno
            Darwin.close(descriptor)
            throw AgentSocketServerError.systemCall(name: "lstat", code: code)
        }
        let identity = Identity(device: info.st_dev, inode: info.st_ino)
        func abandon(_ name: String) -> AgentSocketServerError {
            let code = errno
            Darwin.close(descriptor)
            release(path, identity: identity)
            return .systemCall(name: name, code: code)
        }
        guard fchmodat(AT_FDCWD, path, 0o600, AT_SYMLINK_NOFOLLOW) == 0 else { throw abandon("chmod") }
        guard listen(descriptor, listenBacklog) == 0 else { throw abandon("listen") }
        let flags = fcntl(descriptor, F_GETFL)
        _ = fcntl(descriptor, F_SETFL, flags | O_NONBLOCK)
        return (descriptor, identity)
    }

    /// Unlinks the socket only while it is still the one this server bound; call it before `unlock`.
    static func release(_ path: String, identity: Identity) {
        var info = stat()
        guard lstat(path, &info) == 0, info.st_mode & S_IFMT == S_IFSOCK,
              Identity(device: info.st_dev, inode: info.st_ino) == identity else { return }
        unlink(path)
    }

    static func address(for path: String) throws -> sockaddr_un {
        guard path.utf8.count <= AgentSocketPath.maxPathBytes else {
            throw AgentSocketServerError.pathTooLong(path)
        }
        var address = sockaddr_un()
        address.sun_family = sa_family_t(AF_UNIX)
        address.sun_len = UInt8(MemoryLayout<sockaddr_un>.size)
        withUnsafeMutableBytes(of: &address.sun_path) { raw in
            for (offset, byte) in path.utf8.enumerated() {
                raw[offset] = byte
            }
        }
        return address
    }

    /// Whether something listens at the path; the lock, not this probe, is what proves an owner is gone.
    private static func acceptsConnections(_ path: String) -> Bool {
        guard let descriptor = try? makeSocket(), var address = try? address(for: path) else { return false }
        defer { Darwin.close(descriptor) }
        let result = withUnsafePointer(to: &address) { pointer in
            pointer.withMemoryRebound(to: sockaddr.self, capacity: 1) {
                Darwin.connect(descriptor, $0, socklen_t(MemoryLayout<sockaddr_un>.size))
            }
        }
        return result == 0
    }

    private static func makeSocket() throws -> Int32 {
        let descriptor = socket(AF_UNIX, SOCK_STREAM, 0)
        guard descriptor >= 0 else {
            throw AgentSocketServerError.systemCall(name: "socket", code: errno)
        }
        _ = fcntl(descriptor, F_SETFD, FD_CLOEXEC)
        var enable: Int32 = 1
        setsockopt(descriptor, SOL_SOCKET, SO_NOSIGPIPE, &enable, socklen_t(MemoryLayout<Int32>.size))
        return descriptor
    }
}
