import CruftlessAgentClient
import CruftlessAgentProtocol
@testable import CruftlessAgentServer
import Darwin
import Foundation
import Synchronization
import Testing

@Suite("Server Round Trip Tests")
struct ServerRoundTripTests {
    @Test("Real client round trip reaches the handler with peer credentials")
    func realClientRoundTripReachesTheHandler() async throws {
        let sandbox = try SocketSandbox()
        defer { sandbox.cleanUp() }
        let seen = Mutex<SeenRequest?>(nil)
        let handler = ScriptedHandler { request, context, _ in
            seen.withLock { $0 = SeenRequest(request: request, uid: context.uid, pid: context.pid) }
            return .status(AgentStatusInfo(appVersion: "9.9", scanning: true))
        }
        let server = sandbox.server(handler: handler)
        try server.start()
        defer { server.stop() }

        let response = try await ClientDriver.perform(.scan(refresh: true), at: sandbox.socketPath)

        #expect(response == .status(AgentStatusInfo(appVersion: "9.9", scanning: true)))
        let recorded = try #require(seen.withLock { $0 })
        #expect(recorded.request == .scan(refresh: true))
        #expect(recorded.uid == getuid())
        #expect(recorded.pid == getpid())
    }

    @Test("Streamed non-final lines arrive before the final response")
    func streamedNonFinalLinesArriveBeforeTheFinal() async throws {
        let sandbox = try SocketSandbox()
        defer { sandbox.cleanUp() }
        let handler = ScriptedHandler { _, _, emit in
            emit(.status(AgentStatusInfo(lastScanAt: "1")))
            emit(.status(AgentStatusInfo(lastScanAt: "2")))
            return .status(AgentStatusInfo(lastScanAt: "final"))
        }
        let server = sandbox.server(handler: handler)
        try server.start()
        defer { server.stop() }
        let updates = Mutex<[AgentResponse]>([])

        let response = try await ClientDriver.perform(.requestStatus(id: "r1", wait: 5), at: sandbox.socketPath) { update in
            updates.withLock { $0.append(update) }
        }

        #expect(response == .status(AgentStatusInfo(lastScanAt: "final")))
        #expect(updates.withLock { $0 } == [.status(AgentStatusInfo(lastScanAt: "1")), .status(AgentStatusInfo(lastScanAt: "2"))])
    }

    @Test("Sequential requests share one connection")
    func sequentialRequestsShareOneConnection() async throws {
        let sandbox = try SocketSandbox()
        defer { sandbox.cleanUp() }
        let server = sandbox.server(handler: ScriptedHandler { request, _, _ in
            .status(AgentStatusInfo(openRequestID: request == .status ? "first" : "second"))
        })
        try server.start()
        defer { server.stop() }

        let responses = try await ClientDriver.run {
            let connection = try AgentConnection.connect(path: sandbox.socketPath)
            defer { connection.close() }
            let client = AgentClient()
            _ = try client.handshake(connection)
            return try [
                client.perform(.status, over: connection, timeout: 5),
                client.perform(.cancel(id: "x"), over: connection, timeout: 5)
            ]
        }

        #expect(responses == [.status(AgentStatusInfo(openRequestID: "first")), .status(AgentStatusInfo(openRequestID: "second"))])
    }

    @Test("Uid mismatch closes without handling")
    func uidMismatchClosesWithoutHandling() async throws {
        let sandbox = try SocketSandbox()
        defer { sandbox.cleanUp() }
        let handler = ScriptedHandler { _, _, _ in .status(AgentStatusInfo()) }
        let server = sandbox.server(handler: handler) { configuration in
            configuration.credentialReader = FixedCredentialReader(credentials: AgentPeerCredentials(uid: getuid() + 1, pid: getpid()))
        }
        try server.start()
        defer { server.stop() }

        let error = await #expect(throws: AgentError.self) {
            try await ClientDriver.perform(.status, at: sandbox.socketPath)
        }

        #expect(error?.reason == .connectionClosed)
        #expect(handler.callCount == 0)
    }

    @Test("Unreadable credentials close without handling")
    func unreadableCredentialsCloseWithoutHandling() async throws {
        let sandbox = try SocketSandbox()
        defer { sandbox.cleanUp() }
        let handler = ScriptedHandler { _, _, _ in .status(AgentStatusInfo()) }
        let server = sandbox.server(handler: handler) { $0.credentialReader = FixedCredentialReader(credentials: nil) }
        try server.start()
        defer { server.stop() }

        await #expect(throws: AgentError.self) {
            try await ClientDriver.perform(.status, at: sandbox.socketPath)
        }
        #expect(handler.callCount == 0)
    }

    @Test("Malformed line gets an error and the connection survives")
    func malformedLineGetsAnErrorAndTheConnectionSurvives() async throws {
        let sandbox = try SocketSandbox()
        defer { sandbox.cleanUp() }
        let server = sandbox.server()
        try server.start()
        defer { server.stop() }

        let (malformed, missingKind, response) = try await ClientDriver.run {
            let connection = try AgentConnection.connect(path: sandbox.socketPath)
            defer { connection.close() }
            let client = AgentClient()
            _ = try client.handshake(connection)
            let deadline = AgentDeadline(seconds: 5)
            try connection.send(Data("{not json\n".utf8), deadline: deadline)
            let malformed = try ClientDriver.decode(AgentResponseEnvelope.self, connection.readLine(deadline: deadline))
            try connection.send(Data(#"{"id":"abc","request":{}}"#.utf8) + Data("\n".utf8), deadline: deadline)
            let missingKind = try ClientDriver.decode(AgentResponseEnvelope.self, connection.readLine(deadline: deadline))
            return try (malformed, missingKind, client.perform(.status, over: connection, timeout: 5))
        }

        #expect(malformed.id.isEmpty)
        #expect(malformed.isFinal)
        #expect(malformed.response.errorValue?.kind == .protocolError)
        #expect(missingKind.id == "abc")
        #expect(missingKind.response.errorValue?.kind == .protocolError)
        #expect(response == .status(AgentStatusInfo()))
    }

    @Test("Malformed hello gets an error and the handshake can be retried")
    func malformedHelloCanBeRetried() async throws {
        let sandbox = try SocketSandbox()
        defer { sandbox.cleanUp() }
        let server = sandbox.server()
        try server.start()
        defer { server.stop() }

        let (refusal, welcome) = try await ClientDriver.run {
            let connection = try AgentConnection.connect(path: sandbox.socketPath)
            defer { connection.close() }
            let deadline = AgentDeadline(seconds: 5)
            try connection.send(Data("hello\n".utf8), deadline: deadline)
            let refusal = try ClientDriver.decode(AgentResponseEnvelope.self, connection.readLine(deadline: deadline))
            return try (refusal, AgentClient().handshake(connection))
        }

        #expect(refusal.response.errorValue?.kind == .protocolError)
        #expect(welcome.appVersion == "test")
    }

    @Test("Peer label resolution starts at admit and runs once per connection")
    func peerLabelResolutionStartsAtAdmit() async throws {
        let sandbox = try SocketSandbox()
        defer { sandbox.cleanUp() }
        let table = FakeProcessTable(chain: [(100, "/usr/local/bin/probe"), (101, "/opt/homebrew/bin/codex")], apps: [:])
        let asks = Mutex(false)
        let labels = Mutex<[String]>([])
        let server = sandbox.server(handler: ScriptedHandler { _, context, _ in
            if asks.withLock({ $0 }) {
                for _ in 0 ..< 2 {
                    let resolved = await context.peerLabel()
                    labels.withLock { $0.append(resolved.description) }
                }
            }
            return .status(AgentStatusInfo())
        }) { configuration in
            configuration.credentialReader = FixedCredentialReader(credentials: AgentPeerCredentials(uid: getuid(), pid: 100))
            configuration.processTable = table
        }
        try server.start()
        defer { server.stop() }

        _ = try await ClientDriver.perform(.status, at: sandbox.socketPath)
        #expect(try await ClientDriver.eventually { table.lookupCount == 3 })

        asks.withLock { $0 = true }
        _ = try await ClientDriver.perform(.status, at: sandbox.socketPath)
        #expect(labels.withLock { $0 } == ["codex", "codex"])
        #expect(table.lookupCount == 6)
    }

    @Test("A stale emitter cannot write into a later request reusing its id")
    func staleEmitterCannotWriteIntoALaterRequest() async throws {
        let sandbox = try SocketSandbox()
        defer { sandbox.cleanUp() }
        let stored = Mutex<AgentResponseEmitter?>(nil)
        let server = sandbox.server(handler: ScriptedHandler { _, _, emit in
            if let stale = stored.withLock({ $0 }) {
                stale(.status(AgentStatusInfo(lastScanAt: "stale")))
                emit(.status(AgentStatusInfo(lastScanAt: "fresh")))
                return .status(AgentStatusInfo(lastScanAt: "second"))
            }
            stored.withLock { $0 = emit }
            return .status(AgentStatusInfo(lastScanAt: "first"))
        })
        try server.start()
        defer { server.stop() }
        let updates = Mutex<[AgentResponse]>([])

        let finals = try await ClientDriver.run {
            let connection = try AgentConnection.connect(path: sandbox.socketPath)
            defer { connection.close() }
            let client = AgentClient()
            _ = try client.handshake(connection)
            return try (0 ..< 2).map { _ in
                try client.perform(.status, over: connection, timeout: 5, requestID: "same") { update in
                    updates.withLock { $0.append(update) }
                }
            }
        }

        #expect(finals == [.status(AgentStatusInfo(lastScanAt: "first")), .status(AgentStatusInfo(lastScanAt: "second"))])
        #expect(updates.withLock { $0 } == [.status(AgentStatusInfo(lastScanAt: "fresh"))])
    }

    @Test("A newline flood is skipped and the connection keeps serving")
    func newlineFloodIsSkipped() async throws {
        let sandbox = try SocketSandbox()
        defer { sandbox.cleanUp() }
        let server = sandbox.server()
        try server.start()
        defer { server.stop() }

        let response = try await ClientDriver.run {
            let connection = try AgentConnection.connect(path: sandbox.socketPath)
            defer { connection.close() }
            let client = AgentClient()
            _ = try client.handshake(connection)
            try connection.send(Data(repeating: 0x0A, count: 2 * AgentLineCodec.maxLineBytes), deadline: AgentDeadline(seconds: 10))
            return try client.perform(.status, over: connection, timeout: 5)
        }

        #expect(response == .status(AgentStatusInfo()))
    }
}

private struct SeenRequest {
    let request: AgentRequest
    let uid: uid_t
    let pid: pid_t?
}
