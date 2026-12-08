import CruftlessAgentClient
import CruftlessAgentProtocol
@testable import CruftlessAgentServer
import Darwin
import Foundation
import Synchronization
import Testing

@Suite("Server Limits Tests")
struct ServerLimitsTests {
    @Test("Oversize line gets an error and closes")
    func oversizeLineGetsAnErrorAndCloses() async throws {
        let sandbox = try SocketSandbox()
        defer { sandbox.cleanUp() }
        let handler = ScriptedHandler { _, _, _ in .status(AgentStatusInfo()) }
        let server = sandbox.server(handler: handler)
        try server.start()
        defer { server.stop() }

        let (envelope, closed) = try await ClientDriver.run {
            let connection = try AgentConnection.connect(path: sandbox.socketPath)
            defer { connection.close() }
            _ = try AgentClient().handshake(connection)
            let deadline = AgentDeadline(seconds: 10)
            try connection.send(Data(repeating: 0x61, count: AgentLineCodec.maxLineBytes + 1), deadline: deadline)
            let envelope = try ClientDriver.decode(AgentResponseEnvelope.self, connection.readLine(deadline: deadline))
            let closed = Result { try connection.readLine(deadline: deadline) }
            return (envelope, closed)
        }

        #expect(envelope.response.errorValue?.kind == .protocolError)
        #expect(envelope.response.errorValue?.message.contains("1 MiB") == true)
        #expect(throws: AgentError.self) { try closed.get() }
        #expect(handler.callCount == 0)
    }

    @Test("Idle connection is closed after the timeout")
    func idleConnectionIsClosedAfterTheTimeout() async throws {
        let sandbox = try SocketSandbox()
        defer { sandbox.cleanUp() }
        let server = sandbox.server { $0.idleTimeout = .milliseconds(150) }
        try server.start()
        defer { server.stop() }

        let outcome = try await ClientDriver.run {
            let connection = try AgentConnection.connect(path: sandbox.socketPath)
            defer { connection.close() }
            _ = try AgentClient().handshake(connection)
            return Result { try connection.readLine(deadline: AgentDeadline(seconds: 5)) }
        }

        let error = #expect(throws: AgentError.self) { try outcome.get() }
        #expect(error?.reason == .connectionClosed)
        #expect(try await ClientDriver.eventually { server.connectionCount == 0 })
    }

    @Test("A handler outlasting the idle timeout keeps its connection")
    func handlerOutlastingTheIdleTimeoutKeepsItsConnection() async throws {
        let sandbox = try SocketSandbox()
        defer { sandbox.cleanUp() }
        let handler = ScriptedHandler { _, _, emit in
            try? await Task.sleep(for: .milliseconds(250))
            emit(.status(AgentStatusInfo(lastScanAt: "waiting")))
            try? await Task.sleep(for: .milliseconds(250))
            return .status(AgentStatusInfo(lastScanAt: "done"))
        }
        let server = sandbox.server(handler: handler) { $0.idleTimeout = .milliseconds(100) }
        try server.start()
        defer { server.stop() }

        let response = try await ClientDriver.perform(.requestStatus(id: "r", wait: 1), at: sandbox.socketPath)

        #expect(response == .status(AgentStatusInfo(lastScanAt: "done")))
    }

    @Test("Requester leaving mid-request cancels the handler task")
    func requesterLeavingCancelsTheHandlerTask() async throws {
        let sandbox = try SocketSandbox()
        defer { sandbox.cleanUp() }
        let cancelled = CallCounter()
        let handler = ScriptedHandler { _, _, _ in
            while !Task.isCancelled {
                try? await Task.sleep(for: .milliseconds(10))
            }
            cancelled.increment()
            return .status(AgentStatusInfo())
        }
        let server = sandbox.server(handler: handler)
        try server.start()
        defer { server.stop() }

        try await ClientDriver.run {
            let connection = try AgentConnection.connect(path: sandbox.socketPath)
            _ = try AgentClient().handshake(connection)
            let request = AgentRequestEnvelope(id: "gone", request: .requestStatus(id: "r", wait: 60))
            try connection.send(ClientDriver.line(request), deadline: AgentDeadline(seconds: 5))
            connection.close()
        }

        #expect(try await ClientDriver.eventually { cancelled.value == 1 })
        #expect(try await ClientDriver.eventually { server.connectionCount == 0 })
    }

    @Test("Fifth concurrent connection is told busy")
    func fifthConcurrentConnectionIsToldBusy() async throws {
        let sandbox = try SocketSandbox()
        defer { sandbox.cleanUp() }
        let gate = Gate()
        let handler = ScriptedHandler { _, _, _ in
            await gate.wait()
            return .status(AgentStatusInfo())
        }
        let server = sandbox.server(handler: handler)
        try server.start()
        defer { server.stop() }

        let held = (0 ..< 4).map { _ in
            Task { try await ClientDriver.perform(.status, at: sandbox.socketPath, timeout: 10) }
        }
        #expect(try await ClientDriver.eventually { handler.callCount == 4 })

        let fifth = try await ClientDriver.perform(.status, at: sandbox.socketPath)
        gate.open()
        for task in held {
            #expect(try await task.value == .status(AgentStatusInfo()))
        }

        #expect(fifth.errorValue?.kind == .busy)
        #expect(handler.callCount == 4)
    }

    @Test("Connections beyond the busy allowance close unanswered")
    func connectionsBeyondTheBusyAllowanceCloseUnanswered() async throws {
        let sandbox = try SocketSandbox()
        defer { sandbox.cleanUp() }
        let server = sandbox.server { $0.maxConnections = 1 }
        try server.start()
        defer { server.stop() }

        let outcome = try await ClientDriver.run {
            let first = try AgentConnection.connect(path: sandbox.socketPath)
            let second = try AgentConnection.connect(path: sandbox.socketPath)
            let third = try AgentConnection.connect(path: sandbox.socketPath)
            defer { [first, second, third].forEach { $0.close() } }
            _ = try AgentClient().handshake(first)
            _ = try AgentClient().handshake(second)
            return Result { try AgentClient().handshake(third) }
        }

        let error = #expect(throws: AgentError.self) { try outcome.get() }
        #expect(error?.reason == .connectionClosed)
    }

    @Test("Different major version is refused and closed")
    func differentMajorVersionIsRefusedAndClosed() async throws {
        let sandbox = try SocketSandbox()
        defer { sandbox.cleanUp() }
        let server = sandbox.server()
        try server.start()
        defer { server.stop() }

        let (welcome, refusal, closed) = try await ClientDriver.run {
            let connection = try AgentConnection.connect(path: sandbox.socketPath)
            defer { connection.close() }
            let deadline = AgentDeadline(seconds: 5)
            let hello = AgentHello(protocolVersion: AgentProtocolVersion(major: AgentProtocolVersion.current.major + 1, minor: 0))
            try connection.send(ClientDriver.line(hello), deadline: deadline)
            let welcome = try ClientDriver.decode(AgentWelcome.self, connection.readLine(deadline: deadline))
            let refusal = try ClientDriver.decode(AgentResponseEnvelope.self, connection.readLine(deadline: deadline))
            return (welcome, refusal, Result { try connection.readLine(deadline: deadline) })
        }

        #expect(welcome.protocolVersion == .current)
        #expect(refusal.response.errorValue?.reason == .versionMismatch)
        #expect(refusal.response.errorValue?.message.contains("Restart Cruftless") == true)
        #expect(throws: AgentError.self) { try closed.get() }
    }

    @Test("Different minor version is accepted")
    func differentMinorVersionIsAccepted() async throws {
        let sandbox = try SocketSandbox()
        defer { sandbox.cleanUp() }
        let server = sandbox.server()
        try server.start()
        defer { server.stop() }

        let response = try await ClientDriver.run {
            let connection = try AgentConnection.connect(path: sandbox.socketPath)
            defer { connection.close() }
            let deadline = AgentDeadline(seconds: 5)
            let version = AgentProtocolVersion(major: AgentProtocolVersion.current.major, minor: AgentProtocolVersion.current.minor + 7)
            try connection.send(ClientDriver.line(AgentHello(protocolVersion: version)), deadline: deadline)
            _ = try ClientDriver.decode(AgentWelcome.self, connection.readLine(deadline: deadline))
            return try AgentClient().perform(.status, over: connection, timeout: 5)
        }

        #expect(response == .status(AgentStatusInfo()))
    }

    @Test("Stop is idempotent, closes connections and removes the socket")
    func stopIsIdempotentClosesConnectionsAndRemovesTheSocket() async throws {
        let sandbox = try SocketSandbox()
        defer { sandbox.cleanUp() }
        let gate = Gate()
        let handler = ScriptedHandler { _, _, _ in
            await gate.wait()
            return .status(AgentStatusInfo())
        }
        let server = sandbox.server(handler: handler)
        try server.start()
        defer { gate.open() }
        let pending = Task { try await ClientDriver.perform(.status, at: sandbox.socketPath) }
        #expect(try await ClientDriver.eventually { handler.callCount == 1 })

        server.stop()
        server.stop()

        let error = await #expect(throws: AgentError.self) { try await pending.value }
        #expect(error?.reason == .connectionClosed)
        #expect(access(sandbox.socketPath, F_OK) != 0)
        #expect(server.connectionCount == 0)
        #expect(throws: AgentSocketServerError.alreadyStarted) { try server.start() }
        let refused = await #expect(throws: AgentError.self) { try await ClientDriver.perform(.status, at: sandbox.socketPath) }
        #expect(refused?.reason == .notRunning)
    }

    @Test("Stop before start is harmless")
    func stopBeforeStartIsHarmless() throws {
        let sandbox = try SocketSandbox()
        defer { sandbox.cleanUp() }
        let server = sandbox.server()
        server.stop()
        server.stop()
        #expect(throws: AgentSocketServerError.alreadyStarted) { try server.start() }
    }
}
