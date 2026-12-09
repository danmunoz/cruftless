import CruftlessAgentClient
import CruftlessAgentProtocol
import Darwin
import Foundation
import Synchronization

/// An in-process Unix socket server speaking the agent protocol, for client tests.
final class FakeAgentServer: @unchecked Sendable {
    enum Step {
        /// Raw bytes, written exactly as given.
        case bytes(Data)
        case pause(milliseconds: Int)
        case hangUp
        /// Keeps the connection open and silent until the client leaves or the server stops.
        case stayOpen
    }

    typealias Handler = @Sendable (AgentRequestEnvelope) -> [Step]

    let path: String
    private let welcome: Data
    private let handler: Handler
    private let listener: Int32
    private let stopped = Mutex(false)
    private let received = Mutex<[AgentRequestEnvelope]>([])

    var requests: [AgentRequestEnvelope] {
        received.withLock { $0 }
    }

    static func shortPath() -> String {
        "/tmp/cft\(UInt32.random(in: 0 ... 0xFFFFFF)).sock"
    }

    init(
        path: String = FakeAgentServer.shortPath(),
        welcome: AgentWelcome = AgentWelcome(appVersion: "test"),
        handler: @escaping Handler
    ) throws {
        self.path = path
        self.handler = handler
        self.welcome = try AgentLineCodec().encode(welcome)
        listener = try Self.bindListener(path: path)
        Thread.detachNewThread { [self] in serve() }
    }

    /// One encoded line per envelope, each as its own write.
    static func lines(_ responses: [AgentResponseEnvelope]) -> [Step] {
        responses.compactMap { try? AgentLineCodec().encode($0) }.map { .bytes($0) }
    }

    func stop() {
        stopped.withLock { $0 = true }
        Thread.sleep(forTimeInterval: 0.1)
        TestFileSystem.removeFile(atPath: path)
    }

    private static func bindListener(path: String) throws -> Int32 {
        let descriptor = socket(AF_UNIX, SOCK_STREAM, 0)
        var address = sockaddr_un()
        address.sun_family = sa_family_t(AF_UNIX)
        address.sun_len = UInt8(MemoryLayout<sockaddr_un>.size)
        withUnsafeMutableBytes(of: &address.sun_path) { raw in
            for (offset, byte) in path.utf8.enumerated() {
                raw[offset] = byte
            }
        }
        let bound = withUnsafePointer(to: &address) { pointer in
            pointer.withMemoryRebound(to: sockaddr.self, capacity: 1) {
                Darwin.bind(descriptor, $0, socklen_t(MemoryLayout<sockaddr_un>.size))
            }
        }
        guard bound == 0, listen(descriptor, 4) == 0 else {
            Darwin.close(descriptor)
            throw AgentError.protocolFailure("fake server cannot bind \(path)")
        }
        return descriptor
    }

    private func serve() {
        defer { Darwin.close(listener) }
        while !stopped.withLock({ $0 }) {
            var pollfd = pollfd(fd: listener, events: Int16(POLLIN), revents: 0)
            guard poll(&pollfd, 1, 50) > 0 else { continue }
            let client = accept(listener, nil, nil)
            if client >= 0 {
                var enable: Int32 = 1
                setsockopt(client, SOL_SOCKET, SO_NOSIGPIPE, &enable, socklen_t(MemoryLayout<Int32>.size))
                handle(client)
                Darwin.close(client)
            }
        }
    }

    private func handle(_ client: Int32) {
        var buffer = AgentLineBuffer()
        var lines: [Data] = []
        func nextLine() -> Data? {
            while lines.isEmpty {
                var chunk = [UInt8](repeating: 0, count: 65536)
                let count = Darwin.read(client, &chunk, chunk.count)
                guard count > 0, let parsed = try? buffer.append(Data(chunk[0 ..< count])) else { return nil }
                lines.append(contentsOf: parsed)
            }
            return lines.removeFirst()
        }
        guard nextLine() != nil else { return }
        write(client, welcome)
        guard let line = nextLine(),
              let envelope = try? AgentLineCodec().decode(AgentRequestEnvelope.self, from: line) else { return }
        received.withLock { $0.append(envelope) }
        for step in handler(envelope) {
            switch step {
            case let .bytes(data): write(client, data)
            case let .pause(milliseconds): Thread.sleep(forTimeInterval: Double(milliseconds) / 1000)
            case .hangUp: return
            case .stayOpen: holdOpen(client)
            }
        }
    }

    private func holdOpen(_ client: Int32) {
        while !stopped.withLock({ $0 }) {
            var pollfd = pollfd(fd: client, events: Int16(POLLIN), revents: 0)
            guard poll(&pollfd, 1, 50) >= 0 else { return }
            var byte: UInt8 = 0
            if pollfd.revents != 0, Darwin.read(client, &byte, 1) <= 0 { return }
        }
    }

    private func write(_ client: Int32, _ data: Data) {
        var offset = 0
        while offset < data.count {
            let written = data.withUnsafeBytes { Darwin.write(client, $0.baseAddress! + offset, data.count - offset) }
            guard written > 0 else { return }
            offset += written
        }
    }
}

/// Collects what the CLI writes.
final class OutputCapture: Sendable {
    private let out = Mutex("")
    private let err = Mutex("")
    private let order = Mutex<[String]>([])

    /// Each write in arrival order, prefixed `out:` or `err:`.
    var writes: [String] {
        order.withLock { $0 }
    }

    var stdout: String {
        out.withLock { $0 }
    }

    var stderr: String {
        err.withLock { $0 }
    }

    var writeOut: @Sendable (String) -> Void {
        { [self] text in
            out.withLock { $0 += text }
            order.withLock { $0.append("out:" + text) }
        }
    }

    var writeErr: @Sendable (String) -> Void {
        { [self] text in
            err.withLock { $0 += text }
            order.withLock { $0.append("err:" + text) }
        }
    }
}

final class FakeWelcome: WelcomeStateReading {
    private let completed: Bool
    private let reads = Mutex(0)

    var readCount: Int {
        reads.withLock { $0 }
    }

    init(completed: Bool) {
        self.completed = completed
    }

    func isWelcomeCompleted() -> Bool {
        reads.withLock { $0 += 1 }
        return completed
    }
}

final class FakeLauncher: AppLaunching {
    private let calls = Mutex(0)
    private let action: @Sendable () async throws -> Void

    var launchCount: Int {
        calls.withLock { $0 }
    }

    init(action: @escaping @Sendable () async throws -> Void = {}) {
        self.action = action
    }

    func launch() async throws {
        calls.withLock { $0 += 1 }
        try await action()
    }
}
