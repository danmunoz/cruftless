import CruftlessAgentClient
import CruftlessAgentProtocol
import Foundation
import Testing

struct CLIResult {
    let code: Int32
    let out: String
    let err: String
    let writes: [String]
}

@Suite("Client Tests")
struct ClientTests {
    private func run(
        _ arguments: [String],
        server: FakeAgentServer,
        launcher: FakeLauncher = FakeLauncher(),
        welcomeCompleted: Bool = true
    ) async -> CLIResult {
        let capture = OutputCapture()
        let path = server.path
        let environment = CLIEnvironment(
            socketPath: { path },
            launcher: launcher,
            welcome: FakeWelcome(completed: welcomeCompleted),
            skill: StaticSkillSource("skill text"),
            writeOut: capture.writeOut,
            writeErr: capture.writeErr,
            launchTimeout: .seconds(1)
        )
        let code = await CruftlessCLI.run(arguments: arguments, environment: environment)
        return CLIResult(code: code, out: capture.stdout, err: capture.stderr, writes: capture.writes)
    }

    private func serve(
        welcome: AgentWelcome = AgentWelcome(appVersion: "test"),
        _ responses: @escaping @Sendable (AgentRequestEnvelope) -> [AgentResponse]
    ) throws -> FakeAgentServer {
        try FakeAgentServer(welcome: welcome) { envelope in
            let all = responses(envelope)
            return FakeAgentServer.lines(all.enumerated().map {
                AgentResponseEnvelope(id: envelope.id, isFinal: $0.offset == all.count - 1, response: $0.element)
            })
        }
    }

    private let location = AgentLocationRow(
        id: "derivedData", title: "Derived Data", tier: .regen, freeableBytes: 5_000_000, measured: true, itemCount: 3,
        allowsItems: true, allowsAll: true
    )

    @Test("Status human and j s o n")
    func statusHumanAndJSON() async throws {
        let server = try serve { _ in [.status(AgentStatusInfo(appVersion: "1.7.0", lastScanAt: "2026-12-08T10:00:00Z"))] }
        defer { server.stop() }
        let human = await run(["status"], server: server)
        #expect(human.code == 0)
        #expect(human.out.contains("1.7.0"))
        let json = await run(["--json", "status"], server: server)
        #expect(json.code == 0)
        let decoded = try JSONDecoder().decode(AgentResponse.self, from: Data(json.out.utf8))
        #expect(decoded == .status(AgentStatusInfo(appVersion: "1.7.0", lastScanAt: "2026-12-08T10:00:00Z")))
        #expect(server.requests.first?.request == .status)
    }

    @Test("Scan renders aligned columns")
    func scanRendersAlignedColumns() async throws {
        let server = try serve { _ in [.scan(AgentScanResult(scannedAt: "now", locations: [location]))] }
        defer { server.stop() }
        let result = await run(["scan"], server: server)
        #expect(result.code == 0)
        let lines = result.out.split(separator: "\n").map(String.init)
        #expect(lines[0].hasPrefix("LOCATION"))
        let freeable = ByteCountFormatter.string(fromByteCount: 5_000_000, countStyle: .file)
        #expect(lines[1].contains(freeable))
        #expect(lines[0].range(of: "FREEABLE")?.lowerBound.utf16Offset(in: lines[0]) == lines[1].range(of: freeable)?.lowerBound
            .utf16Offset(in: lines[1]))
    }

    @Test("List sends location selector and limit")
    func listSendsLocationSelectorAndLimit() async throws {
        let item = AgentItemRow(id: "id with #:", name: "n", freeableBytes: 1, tier: .regen, action: .delete, selectable: true)
        let server = try serve { _ in [.list(AgentListResult(location: "l", items: [item], total: 4, truncated: true))] }
        defer { server.stop() }
        let result = await run(["list", "l", "--select", "orphaned", "--limit", "1"], server: server)
        #expect(result.code == 0)
        #expect(result.out.contains("id with #:"))
        #expect(result.out.contains("showing 1 of 4"))
        #expect(server.requests.first?.request == .list(location: "l", selector: .orphaned, limit: 1))
    }

    @Test("Request streams updates then finishes")
    func requestStreamsUpdatesThenFinishes() async throws {
        let finished = AgentRequestSnapshot(
            requestID: "r1", state: .finished, outcomes: [AgentItemOutcome(itemID: "a#1", status: .succeeded, freedBytes: 10)],
            freedBytes: 10
        )
        let server = try serve { _ in
            [
                .request(AgentRequestSnapshot(requestID: "r1", state: .staged)),
                .request(AgentRequestSnapshot(requestID: "r1", state: .reviewing)),
                .request(finished)
            ]
        }
        defer { server.stop() }
        let result = await run(["request", "l", "--items", "a#1", "--wait", "5"], server: server)
        #expect(result.code == 0)
        #expect(result.out.contains("finished"))
        #expect(server.requests.first?.request == .stage(AgentStageRequest(location: "l", target: .items(["a#1"]), waitSeconds: 5)))
    }

    @Test("Interim states go to stderr as they arrive, before stdout's one document")
    func interimStatesGoToStderr() async throws {
        let server = try serve { _ in
            [
                .request(AgentRequestSnapshot(requestID: "r1", state: .staged, resolvedItemIDs: ["a#1"])),
                .request(AgentRequestSnapshot(requestID: "r1", state: .executing, resolvedItemIDs: ["a#1"])),
                .request(AgentRequestSnapshot(requestID: "r1", state: .executing, resolvedItemIDs: ["a#1"]))
            ]
        }
        defer { server.stop() }

        let human = await run(["request", "l", "--all", "--wait", "5"], server: server)
        #expect(human.code == 10)
        #expect(human.writes.prefix(2) == ["err:request r1: staged\n", "err:request r1: executing\n"])
        #expect(human.writes.dropFirst(2).allSatisfy { $0.hasPrefix("out:") })
        #expect(human.out.contains("Approved. Cruftless is deleting now."))
        #expect(human.out.contains("cruftless request-status 'r1' --wait 60"))

        let json = await run(["--json", "request", "l", "--all", "--wait", "5"], server: server)
        #expect(json.code == 10)
        let lines = json.err.split(separator: "\n").map(String.init)
        #expect(lines.count == 2)
        for (line, state) in zip(lines, ["staged", "executing"]) {
            let object = try #require(try JSONSerialization.jsonObject(with: Data(line.utf8)) as? [String: Any])
            #expect(object["kind"] as? String == "progress")
            #expect(object["protocol"] as? String == AgentProtocolVersion.current.description)
            let request = try #require(object["request"] as? [String: Any])
            #expect(request["requestID"] as? String == "r1")
            #expect(request["state"] as? String == state)
            #expect(request["resolvedItemIDs"] == nil)
        }
        let decoded = try JSONDecoder().decode(AgentResponse.self, from: Data(json.out.utf8))
        #expect(decoded == .request(AgentRequestSnapshot(requestID: "r1", state: .executing, resolvedItemIDs: ["a#1"])))
    }

    @Test("A reader that closed its pipe does not stop a write")
    func closedReaderDoesNotStopAWrite() throws {
        let pipe = Pipe()
        let writer = pipe.fileHandleForWriting
        #expect(fcntl(writer.fileDescriptor, F_SETNOSIGPIPE, 1) == 0)
        try pipe.fileHandleForReading.close()

        let write = CLIEnvironment.bestEffortWriter(to: writer)
        write("request r1: executing\n")
        write("request r1: finished\n")
    }

    @Test("Request outcomes map to exit codes")
    func requestOutcomesMapToExitCodes() async throws {
        let cases: [(AgentRequestSnapshot, Int32)] = [
            (AgentRequestSnapshot(requestID: "r", state: .staged), 8),
            (AgentRequestSnapshot(requestID: "r", state: .reviewing), 8),
            (AgentRequestSnapshot(requestID: "r", state: .executing), 10),
            (AgentRequestSnapshot(requestID: "r", state: .declined), 4),
            (AgentRequestSnapshot(requestID: "r", state: .expired), 5),
            (
                AgentRequestSnapshot(requestID: "r", state: .refused, refusal: AgentRefusal(
                    code: "nothingToPlan",
                    message: "Nothing to clear."
                )),
                3
            ),
            (
                AgentRequestSnapshot(requestID: "r", state: .finished, outcomes: [AgentItemOutcome(
                    itemID: "a",
                    status: .failed,
                    reason: "busy"
                )]),
                7
            )
        ]
        for (snapshot, expected) in cases {
            let server = try serve { _ in [.request(snapshot)] }
            defer { server.stop() }
            let result = await run(["request", "l", "--all"], server: server)
            #expect(result.code == expected, "\(snapshot.state)")
        }
    }

    @Test("Errors map to exit codes and stderr")
    func errorsMapToExitCodesAndStderr() async throws {
        let server = try serve { _ in [.error(.busy("Another request is open."))] }
        defer { server.stop() }
        let human = await run(["scan"], server: server)
        #expect(human.code == 9)
        #expect(human.err.contains("Another request is open."))
        #expect(human.out.isEmpty)
        let json = await run(["--json", "scan"], server: server)
        #expect(json.code == 9)
        #expect(json.out.contains("\"busy\""))
    }

    @Test("Major version mismatch is app unavailable")
    func majorVersionMismatchIsAppUnavailable() async throws {
        let server = try serve(welcome: AgentWelcome(protocolVersion: AgentProtocolVersion(major: 9, minor: 0))) { _ in [] }
        defer { server.stop() }
        let result = await run(["status"], server: server)
        #expect(result.code == 6)
        #expect(result.err.contains("Restart Cruftless"))
    }

    @Test("Newer minor version is accepted")
    func newerMinorVersionIsAccepted() async throws {
        let newer = AgentWelcome(protocolVersion: AgentProtocolVersion(major: 1, minor: 99))
        let server = try serve(welcome: newer) { _ in [.status(AgentStatusInfo())] }
        defer { server.stop() }
        #expect(await run(["status"], server: server).code == 0)
    }

    @Test("--wait-for-slot reaches an app that speaks 1.2")
    func waitForSlotReachesACurrentApp() async throws {
        let server = try serve { _ in [.request(AgentRequestSnapshot(requestID: "r1", state: .staged))] }
        defer { server.stop() }
        let result = await run(["request", "l", "--all", "--wait", "0", "--wait-for-slot", "30"], server: server)
        #expect(result.code == 8)
        let expected = AgentStageRequest(location: "l", target: .all, waitSeconds: 0, waitForSlotSeconds: 30)
        #expect(server.requests.first?.request == .stage(expected))
    }

    @Test("An app older than 1.2 gets no --wait-for-slot request: exit 1, restart Cruftless")
    func waitForSlotNeedsACurrentApp() async throws {
        let older = AgentWelcome(protocolVersion: AgentProtocolVersion(major: 1, minor: 1))
        let server = try serve(welcome: older) { _ in [.request(AgentRequestSnapshot(requestID: "r1", state: .staged))] }
        defer { server.stop() }
        let result = await run(["request", "l", "--all", "--wait-for-slot", "30"], server: server)
        #expect(result.code == 1)
        #expect(result.err.contains("Restart Cruftless"))
        #expect(server.requests.isEmpty)
        #expect(await run(["request", "l", "--all", "--wait", "0"], server: server).code == 8)
    }

    @Test("Oversize response is a protocol error")
    func oversizeResponseIsAProtocolError() async throws {
        let server = try FakeAgentServer { _ in [.bytes(Data(repeating: 0x61, count: AgentLineCodec.maxLineBytes + 10) + Data([0x0A]))] }
        defer { server.stop() }
        #expect(await run(["status"], server: server).code == 1)
    }

    @Test("Unknown response kind is an internal error")
    func unknownResponseKindIsAnInternalError() async throws {
        let server = try serve { _ in [.unknown("hologram")] }
        defer { server.stop() }
        let result = await run(["status"], server: server)
        #expect(result.code == 1)
        #expect(result.err.contains("update cruftless"))
    }

    @Test("Usage and help and skill")
    func usageAndHelpAndSkill() async throws {
        let server = try serve { _ in [] }
        defer { server.stop() }
        let usage = await run(["request", "l"], server: server)
        #expect(usage.code == 2)
        #expect(usage.err.contains("exactly one of"))
        let help = await run(["--help"], server: server)
        #expect(help.code == 0)
        #expect(help.out.contains("usage: cruftless"))
        let skill = await run(["skill"], server: server)
        #expect(skill.code == 0)
        #expect(skill.out == "skill text\n")
        #expect(server.requests.isEmpty)
    }
}
