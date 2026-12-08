import CruftlessAgentProtocol
import Darwin
import Foundation

/// A connected, blocking Unix stream socket. One owner at a time.
public final class AgentConnection: @unchecked Sendable {
    private var descriptor: Int32
    private var buffer = AgentLineBuffer()
    private var queued: [Data] = []

    private init(descriptor: Int32) {
        self.descriptor = descriptor
    }

    deinit {
        close()
    }

    public static func connect(path: String) throws -> AgentConnection {
        guard path.utf8.count <= AgentSocketPath.maxPathBytes else {
            throw AgentError.unavailable(.socketPathTooLong, "The Cruftless socket path is too long: \(path)")
        }
        let descriptor = socket(AF_UNIX, SOCK_STREAM, 0)
        guard descriptor >= 0 else {
            throw AgentError.protocolFailure("Cannot create a socket: \(String(cString: strerror(errno))).")
        }
        var enable: Int32 = 1
        setsockopt(descriptor, SOL_SOCKET, SO_NOSIGPIPE, &enable, socklen_t(MemoryLayout<Int32>.size))

        var address = sockaddr_un()
        address.sun_family = sa_family_t(AF_UNIX)
        address.sun_len = UInt8(MemoryLayout<sockaddr_un>.size)
        withUnsafeMutableBytes(of: &address.sun_path) { raw in
            for (offset, byte) in path.utf8.enumerated() {
                raw[offset] = byte
            }
        }
        let result = withUnsafePointer(to: &address) { pointer in
            pointer.withMemoryRebound(to: sockaddr.self, capacity: 1) {
                Darwin.connect(descriptor, $0, socklen_t(MemoryLayout<sockaddr_un>.size))
            }
        }
        guard result == 0 else {
            let code = errno
            Darwin.close(descriptor)
            throw mapConnectError(code, path: path)
        }
        return AgentConnection(descriptor: descriptor)
    }

    public static func mapConnectError(_ code: Int32, path: String) -> AgentError {
        switch code {
        case ENOENT, ECONNREFUSED:
            .unavailable(.notRunning, "Cruftless is not running.")
        case EPERM:
            .unavailable(.sandboxBlocked, sandboxMessage(path: path))
        case EACCES:
            .unavailable(
                .permissionDenied,
                "This account may not connect to the Cruftless socket at \(path). Check that the folder and socket belong to you."
            )
        case ENOTDIR, ENAMETOOLONG, ELOOP:
            .unavailable(.socketPathUnusable, "The Cruftless socket path is unusable: \(path).")
        default:
            .protocolFailure("Cannot connect to Cruftless: \(String(cString: strerror(code))).")
        }
    }

    static func sandboxMessage(path: String) -> String {
        "A sandbox blocks the Cruftless socket at \(path). "
            + "Claude Code: add that path to sandbox.network.allowUnixSockets, or add cruftless to sandbox.excludedCommands. "
            + "Codex: set sandbox_workspace_write.network_access = true."
    }

    static let closedMessage = "Cruftless quit or closed the connection."

    public func send(_ data: Data, deadline: AgentDeadline) throws {
        var offset = 0
        while offset < data.count {
            let written = data.withUnsafeBytes { raw in
                Darwin.send(descriptor, raw.baseAddress! + offset, data.count - offset, MSG_DONTWAIT)
            }
            if written >= 0 {
                offset += written
                continue
            }
            switch errno {
            case EINTR:
                continue
            case EAGAIN:
                var pollfd = pollfd(fd: descriptor, events: Int16(POLLOUT), revents: 0)
                let ready = poll(&pollfd, 1, deadline.remainingMilliseconds)
                if ready == 0 { throw AgentError.protocolFailure("Timed out sending the request to Cruftless.") }
            case EPIPE, ECONNRESET:
                throw AgentError.unavailable(.connectionClosed, Self.closedMessage)
            default:
                throw AgentError.protocolFailure("Cannot write to Cruftless: \(String(cString: strerror(errno))).")
            }
        }
    }

    /// Reads one line before the deadline passes.
    public func readLine(deadline: AgentDeadline) throws -> Data {
        while queued.isEmpty {
            var pollfd = pollfd(fd: descriptor, events: Int16(POLLIN), revents: 0)
            let ready = poll(&pollfd, 1, deadline.remainingMilliseconds)
            if ready < 0 {
                if errno == EINTR { continue }
                throw AgentError.protocolFailure("Cannot read from Cruftless: \(String(cString: strerror(errno))).")
            }
            if ready == 0 {
                throw AgentError.protocolFailure("Timed out waiting for Cruftless to answer.")
            }
            var chunk = [UInt8](repeating: 0, count: 65536)
            let count = Darwin.read(descriptor, &chunk, chunk.count)
            if count < 0 {
                if errno == EINTR { continue }
                if errno == ECONNRESET { throw AgentError.unavailable(.connectionClosed, Self.closedMessage) }
                throw AgentError.protocolFailure("Cannot read from Cruftless: \(String(cString: strerror(errno))).")
            }
            if count == 0 {
                throw AgentError.unavailable(.connectionClosed, Self.closedMessage)
            }
            do {
                try queued.append(contentsOf: buffer.append(Data(chunk[0 ..< count])))
            } catch {
                throw AgentError.protocolFailure("Cruftless sent a message over the 1 MiB limit.")
            }
        }
        return queued.removeFirst()
    }

    public func close() {
        guard descriptor >= 0 else { return }
        Darwin.close(descriptor)
        descriptor = -1
    }
}
