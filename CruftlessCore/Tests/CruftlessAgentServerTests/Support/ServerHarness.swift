import CruftlessAgentClient
import CruftlessAgentProtocol
@testable import CruftlessAgentServer
import Darwin
import Foundation
import Synchronization
import Testing

/// A per-test folder short enough for `sun_path`, holding `Agent/agent.sock`.
final class SocketSandbox: Sendable {
    let root: String
    let directory: String
    let socketPath: String
    let lockPath: String
    private let extraFiles = Mutex<[String]>([])

    init() throws {
        var template = Array("/tmp/cfs.XXXXXX".utf8CString)
        let created = template.withUnsafeMutableBufferPointer { mkdtemp($0.baseAddress!) }
        try #require(created != nil)
        root = try #require(String(bytes: template.prefix { $0 != 0 }.map { UInt8(bitPattern: $0) }, encoding: .utf8))
        directory = root + "/Agent"
        socketPath = directory + "/agent.sock"
        lockPath = socketPath + ".lock"
    }

    /// Records a file at `path` to remove on cleanup.
    func track(_ path: String) {
        extraFiles.withLock { $0.append(path) }
    }

    func cleanUp() {
        for path in extraFiles.withLock({ $0 }) + [socketPath, lockPath] {
            TestFileSystem.removeFile(atPath: path)
        }
        TestFileSystem.removeEmptyDirectory(atPath: directory)
        TestFileSystem.removeEmptyDirectory(atPath: root)
    }

    func server(
        handler: any AgentRequestHandling = ScriptedHandler { _, _, _ in .status(AgentStatusInfo()) },
        configure: (inout AgentServerConfiguration) -> Void = { _ in }
    ) -> AgentSocketServer {
        var configuration = AgentServerConfiguration(socketPath: socketPath, appVersion: "test")
        configure(&configuration)
        return AgentSocketServer(configuration: configuration, handler: handler)
    }
}

struct ScriptedHandler: AgentRequestHandling {
    typealias Body = @Sendable (AgentRequest, AgentPeerContext, AgentResponseEmitter) async -> AgentResponse

    private let body: Body
    private let calls = CallCounter()

    init(_ body: @escaping Body) {
        self.body = body
    }

    var callCount: Int {
        calls.value
    }

    func handle(_ request: AgentRequest, context: AgentPeerContext, emit: AgentResponseEmitter) async -> AgentResponse {
        calls.increment()
        return await body(request, context, emit)
    }
}

final class CallCounter: Sendable {
    private let count = Mutex(0)

    var value: Int {
        count.withLock { $0 }
    }

    func increment() {
        count.withLock { $0 += 1 }
    }
}

/// Suspends handlers until opened.
final class Gate: Sendable {
    private let state = Mutex<(open: Bool, waiters: [CheckedContinuation<Void, Never>])>((false, []))

    func wait() async {
        await withCheckedContinuation { continuation in
            let resumeNow = state.withLock { state in
                if state.open { return true }
                state.waiters.append(continuation)
                return false
            }
            if resumeNow { continuation.resume() }
        }
    }

    func open() {
        let waiters = state.withLock { state in
            state.open = true
            defer { state.waiters = [] }
            return state.waiters
        }
        for waiter in waiters {
            waiter.resume()
        }
    }
}

struct FixedCredentialReader: AgentPeerCredentialReading {
    let credentials: AgentPeerCredentials?

    func credentials(of _: Int32) -> AgentPeerCredentials? {
        credentials
    }
}

enum ClientDriver {
    /// Runs blocking client I/O on its own thread so the cooperative pool stays free for the handlers.
    static func run<T: Sendable>(_ work: @escaping @Sendable () throws -> T) async throws -> T {
        try await withCheckedThrowingContinuation { continuation in
            Thread.detachNewThread {
                continuation.resume(with: Result { try work() })
            }
        }
    }

    /// Connects, handshakes and performs one request with the real client.
    static func perform(
        _ request: AgentRequest,
        at path: String,
        timeout: TimeInterval = 5,
        onUpdate: @escaping @Sendable (AgentResponse) -> Void = { _ in }
    ) async throws -> AgentResponse {
        try await run {
            let connection = try AgentConnection.connect(path: path)
            defer { connection.close() }
            let client = AgentClient(clientVersion: "test")
            _ = try client.handshake(connection)
            return try client.perform(request, over: connection, timeout: timeout, onUpdate: onUpdate)
        }
    }

    static func line(_ message: some Encodable) throws -> Data {
        try AgentLineCodec().encode(message)
    }

    static func decode<T: Decodable>(_ type: T.Type, _ line: Data) throws -> T {
        try AgentLineCodec().decode(type, from: line)
    }

    /// Polls `condition` every 10 ms for up to `seconds`.
    static func eventually(within seconds: Double = 3, _ condition: @Sendable () -> Bool) async throws -> Bool {
        let deadline = Date().addingTimeInterval(seconds)
        while Date() < deadline {
            if condition() { return true }
            try await Task.sleep(for: .milliseconds(10))
        }
        return condition()
    }
}

extension AgentResponse {
    var errorValue: AgentError? {
        if case let .error(error) = self { return error }
        return nil
    }
}
