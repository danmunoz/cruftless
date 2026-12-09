import CruftlessAgentClient
import CruftlessAgentProtocol
import Foundation
import Testing

@Suite("Client framing and failure modes")
struct FramingTests {
    private func run(
        _ arguments: [String],
        steps: @escaping @Sendable (AgentRequestEnvelope) -> [FakeAgentServer.Step],
        cap: TimeInterval? = nil
    ) async throws -> CLIResult {
        let server = try FakeAgentServer(handler: steps)
        defer { server.stop() }
        let capture = OutputCapture()
        let path = server.path
        let environment = CLIEnvironment(
            socketPath: { path },
            launcher: FakeLauncher(),
            welcome: FakeWelcome(completed: true),
            skill: StaticSkillSource(""),
            writeOut: capture.writeOut,
            writeErr: capture.writeErr,
            responseTimeoutCap: cap
        )
        let code = await CruftlessCLI.run(arguments: arguments, environment: environment)
        return CLIResult(code: code, out: capture.stdout, err: capture.stderr, writes: capture.writes)
    }

    private func line(_ id: String, final: Bool, _ response: AgentResponse) throws -> Data {
        try AgentLineCodec().encode(AgentResponseEnvelope(id: id, isFinal: final, response: response))
    }

    private let finished = AgentResponse.request(
        AgentRequestSnapshot(requestID: "r", state: .finished, outcomes: [AgentItemOutcome(itemID: "a", status: .succeeded)])
    )

    @Test("A response split across two delayed writes is reassembled")
    func splitResponse() async throws {
        let result = try await run(["status"]) { envelope in
            let data = (try? line(envelope.id, final: true, .status(AgentStatusInfo(appVersion: "7.7")))) ?? Data()
            let middle = data.count / 2
            return [.bytes(data.prefix(middle)), .pause(milliseconds: 80), .bytes(data.suffix(from: middle))]
        }
        #expect(result.code == 0)
        #expect(result.out.contains("7.7"))
    }

    @Test("Two envelopes in one write are both read")
    func coalescedEnvelopes() async throws {
        let result = try await run(["request", "l", "--all"]) { envelope in
            let update = (try? line(envelope.id, final: false, .request(AgentRequestSnapshot(requestID: "r", state: .reviewing)))) ?? Data()
            let last = (try? line(envelope.id, final: true, finished)) ?? Data()
            return [.bytes(update + last)]
        }
        #expect(result.code == 0)
        #expect(result.out.contains("finished"))
    }

    @Test("A server that never answers times out with exit 1")
    func silentServer() async throws {
        let result = try await run(["status"], steps: { _ in [.stayOpen] }, cap: 0.3)
        #expect(result.code == 1)
        #expect(result.err.contains("Timed out"))
    }

    @Test("A connection closed mid-response is exit 6")
    func closedMidResponse() async throws {
        let partial = try await run(["status"]) { _ in [.bytes(Data(#"{"id":"x","isFin"#.utf8)), .hangUp] }
        #expect(partial.code == 6)
        #expect(partial.err.contains("Cruftless quit or closed the connection"))
        let immediate = try await run(["request", "l", "--all"]) { _ in [.hangUp] }
        #expect(immediate.code == 6)
    }

    @Test("A response with another request id is a protocol error")
    func idMismatch() async throws {
        let result = try await run(["status"]) { _ in
            [.bytes((try? line("someone-else", final: true, .status(AgentStatusInfo()))) ?? Data())]
        }
        #expect(result.code == 1)
    }

    @Test("A request over 1 MiB is a usage error with readable copy")
    func oversizeRequest() async throws {
        let huge = String(repeating: "x", count: AgentLineCodec.maxLineBytes + 1)
        let result = try await run(["request", "l", "--items", huge]) { _ in [] }
        #expect(result.code == 2)
        #expect(result.err.contains("larger than 1 MiB"))
        #expect(!result.err.contains("lineTooLong"))
    }

    @Test("Refusals and unknown requests map to exit 3 and 5")
    func errorKinds() async throws {
        let refused = try await run(["list", "l"]) { envelope in
            FakeAgentServer.lines([
                AgentResponseEnvelope(
                    id: envelope.id, response: .error(.refused(AgentRefusal(code: "restored", message: "Scan first.")))
                )
            ])
        }
        #expect(refused.code == 3)
        #expect(refused.err.contains("Scan first."))
        let unknown = try await run(["request-status", "r"]) { envelope in
            FakeAgentServer.lines([AgentResponseEnvelope(id: envelope.id, response: .error(.unknownRequest("No such request.")))])
        }
        #expect(unknown.code == 5)
    }

    @Test("Control characters from the app are shown as placeholders, JSON is unchanged")
    func controlCharacters() async throws {
        let item = AgentItemRow(
            id: "id\u{1B}[31m\nnext", name: "na\rme", freeableBytes: 1, tier: .regen, action: .delete, selectable: true
        )
        let steps: @Sendable (AgentRequestEnvelope) -> [FakeAgentServer.Step] = { envelope in
            FakeAgentServer.lines([
                AgentResponseEnvelope(
                    id: envelope.id, response: .list(AgentListResult(location: "l", items: [item], total: 1, truncated: false))
                )
            ])
        }
        let human = try await run(["list", "l"], steps: steps)
        #expect(!human.out.contains("\u{1B}"))
        #expect(!human.out.contains("\r"))
        #expect(human.out.contains("id\u{FFFD}[31m\u{FFFD}next"))
        #expect(human.out.split(separator: "\n").count == 3)
        let json = try await run(["--json", "list", "l"], steps: steps)
        let decoded = try JSONDecoder().decode(AgentResponse.self, from: Data(json.out.utf8))
        guard case let .list(list) = decoded else {
            Issue.record("not a list")
            return
        }
        #expect(list.items.first?.id == item.id)
    }

    @Test("JSON output carries the protocol version")
    func jsonProtocolField() async throws {
        let result = try await run(["--json", "status"]) { envelope in
            FakeAgentServer.lines([AgentResponseEnvelope(id: envelope.id, response: .status(AgentStatusInfo()))])
        }
        let object = try #require(JSONSerialization.jsonObject(with: Data(result.out.utf8)) as? [String: Any])
        #expect(object["protocol"] as? String == AgentProtocolVersion.current.description)
        #expect(object["kind"] as? String == "status")
    }

    @Test("Locations render which request forms they allow")
    func requestFormsColumn() async throws {
        let rows = [
            AgentLocationRow(id: "a", title: "A", tier: .regen, freeableBytes: 1, measured: true, allowsItems: true, allowsAll: true),
            AgentLocationRow(
                id: "b", title: "B", tier: .info, freeableBytes: 1, measured: true,
                allowsItems: false, allowsAll: false, notRequestableReason: "Has its own flow."
            )
        ]
        let result = try await run(["scan"]) { envelope in
            FakeAgentServer.lines([AgentResponseEnvelope(id: envelope.id, response: .scan(AgentScanResult(locations: rows)))])
        }
        #expect(result.out.contains("items,all"))
        #expect(result.out.contains("none"))
        #expect(result.out.contains("Has its own flow."))
    }
}
