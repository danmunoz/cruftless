import CruftlessAgentClient
import CruftlessAgentProtocol
import Darwin
import Foundation
import Testing

@Suite("Socket Tests")
struct SocketTests {
    @Test("Path is derived from home")
    func pathIsDerivedFromHome() throws {
        #expect(
            try AgentSocketPath.path(home: "/Users/me", variant: .release)
                == "/Users/me/Library/Application Support/Cruftless/Agent/agent.sock"
        )
        #expect(
            try AgentSocketPath.path(home: "/Users/me/", variant: .debug)
                == "/Users/me/Library/Application Support/Cruftless/Agent/agent-debug.sock"
        )
    }

    @Test("Account home comes from the user database")
    func accountHomeComesFromTheUserDatabase() throws {
        let home = try #require(AgentSocketPath.accountHome())
        #expect(home.hasPrefix("/"))
        let path = try AgentSocketPath.current(variant: .release)
        #expect(path.hasPrefix(home))
    }

    @Test("Sun path limit boundary")
    func sunPathLimitBoundary() throws {
        let suffix = "/\(AgentSocketPath.relativeDirectory)/agent.sock"
        let fitting = "/" + String(repeating: "h", count: AgentSocketPath.maxPathBytes - suffix.utf8.count - 1)
        let path = try AgentSocketPath.path(home: fitting, variant: .release)
        #expect(path.utf8.count == 103)

        let error = #expect(throws: AgentError.self) {
            try AgentSocketPath.path(home: fitting + "h", variant: .release)
        }
        #expect(error?.kind == .appUnavailable)
        #expect(error?.reason == .socketPathTooLong)
        #expect(AgentSocketVariant.debug.fileName.utf8.count > AgentSocketVariant.release.fileName.utf8.count)
    }

    @Test("Connect refuses overlong paths")
    func connectRefusesOverlongPaths() {
        let long = "/" + String(repeating: "a", count: 120)
        let error = #expect(throws: AgentError.self) { try AgentConnection.connect(path: long) }
        #expect(error?.reason == .socketPathTooLong)
    }

    @Test("Missing socket is not running")
    func missingSocketIsNotRunning() {
        let error = #expect(throws: AgentError.self) { try AgentConnection.connect(path: FakeAgentServer.shortPath()) }
        #expect(error?.reason == .notRunning)
    }

    @Test("Stale socket file is not running")
    func staleSocketFileIsNotRunning() throws {
        let path = FakeAgentServer.shortPath()
        defer { TestFileSystem.removeFile(atPath: path) }
        try makeStaleSocket(at: path)
        let error = #expect(throws: AgentError.self) { try AgentConnection.connect(path: path) }
        #expect(error?.reason == .notRunning)
    }

    @Test("Connect errno mapping")
    func connectErrnoMapping() {
        #expect(AgentConnection.mapConnectError(ENOENT, path: "/p").reason == .notRunning)
        #expect(AgentConnection.mapConnectError(ECONNREFUSED, path: "/p").reason == .notRunning)
        for code in [EPERM] {
            let error = AgentConnection.mapConnectError(code, path: "/the/agent.sock")
            #expect(error.reason == .sandboxBlocked)
            #expect(error.message.contains("sandbox.network.allowUnixSockets"))
            #expect(error.message.contains("sandbox.excludedCommands"))
            #expect(error.message.contains("sandbox_workspace_write.network_access = true"))
            #expect(error.message.contains("/the/agent.sock"))
        }
        let denied = AgentConnection.mapConnectError(EACCES, path: "/the/agent.sock")
        #expect(denied.reason == .permissionDenied)
        #expect(!denied.message.contains("sandbox"))
        for code in [ENOTDIR, ENAMETOOLONG] {
            #expect(AgentConnection.mapConnectError(code, path: "/p").reason == .socketPathUnusable)
        }
        #expect(AgentConnection.mapConnectError(EINVAL, path: "/p").kind == .protocolError)
    }

    private func makeStaleSocket(at path: String) throws {
        let descriptor = socket(AF_UNIX, SOCK_STREAM, 0)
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
                Darwin.bind(descriptor, $0, socklen_t(MemoryLayout<sockaddr_un>.size))
            }
        }
        Darwin.close(descriptor)
        try #require(result == 0)
    }
}
