import CruftlessAgentProtocol
import Foundation
import Testing

@Suite("Protocol Coding Tests")
struct ProtocolCodingTests {
    private let codec = AgentLineCodec()

    private func roundTrip<T: Codable & Equatable>(_ value: T) throws -> T {
        let line = try codec.encode(value)
        #expect(line.last == 0x0A)
        #expect(line.dropLast().contains(0x0A) == false)
        return try codec.decode(T.self, from: Data(line.dropLast()))
    }

    private let row = AgentLocationRow(
        id: "derivedData", title: "Derived Data", platform: "xcode", tier: .regen, freeableBytes: 12345,
        measured: true, needsAccess: nil, unavailable: "gone", itemCount: 7, allowsItems: true, allowsAll: false, notRequestableReason: nil
    )
    private let item = AgentItemRow(
        id: "derivedData-/Users/x/App #1:a b", name: "App", freeableBytes: 99, tier: .judgment,
        staleness: "3 weeks", consequence: "Rebuilds", action: .erase, selectable: false, disabledReason: "booted"
    )
    private var snapshot: AgentRequestSnapshot {
        AgentRequestSnapshot(
            requestID: "r1", state: .finished, refusal: AgentRefusal(code: "nothingToPlan", message: "Nothing."),
            resolvedItemIDs: ["a", "b"],
            outcomes: [
                AgentItemOutcome(itemID: "a", status: .succeeded, freedBytes: 5),
                AgentItemOutcome(itemID: "b", status: .partiallyFailed, reason: "locked", freedBytes: 1)
            ],
            userAddedCount: 2, userAddedBytes: 40, freedBytes: 6, freeSpaceDeltaBytes: 7
        )
    }

    @Test("Handshake messages round trip")
    func handshakeMessagesRoundTrip() throws {
        let hello = AgentHello(protocolVersion: AgentProtocolVersion(major: 1, minor: 4), clientVersion: "1.7")
        #expect(try roundTrip(hello) == hello)
        let welcome = AgentWelcome(appVersion: "1.7.0")
        #expect(try roundTrip(welcome) == welcome)
    }

    @Test("Every request kind round trips")
    func everyRequestKindRoundTrips() throws {
        let requests: [AgentRequest] = [
            .status,
            .scan(refresh: true),
            .list(location: "simulators", selector: .unavailable, limit: 5),
            .list(location: "simulators", selector: nil, limit: nil),
            .stage(AgentStageRequest(location: "l", target: .items(["a#1", "b:2", "c d"]), waitSeconds: 60)),
            .stage(AgentStageRequest(location: "l", target: .selector(.orphaned), waitSeconds: 0)),
            .stage(AgentStageRequest(location: "l", target: .all, waitSeconds: 9)),
            .requestStatus(id: "r", wait: 3),
            .requestStatus(id: "r", wait: nil),
            .cancel(id: "r")
        ]
        for request in requests {
            let envelope = AgentRequestEnvelope(id: "client-1", request: request)
            #expect(try roundTrip(envelope) == envelope)
        }
    }

    @Test("Every response kind round trips")
    func everyResponseKindRoundTrips() throws {
        let responses: [AgentResponse] = [
            .status(AgentStatusInfo(appVersion: "1", lastScanAt: "now", scanning: true, cleanupInFlight: true, requestInFlight: true)),
            .scan(AgentScanResult(scannedAt: "now", queued: true, locations: [row])),
            .list(AgentListResult(location: "derivedData", items: [item], total: 9, truncated: true)),
            .request(snapshot),
            .error(.busy("Another request is open.")),
            .error(.refused(AgentRefusal(code: "restored", message: "Scan first.", itemId: "a#1"))),
            .error(.unknownRequest("No such request.")),
            .error(.unavailable(.socketPathTooLong, "long"))
        ]
        for response in responses {
            let envelope = AgentResponseEnvelope(id: "client-1", isFinal: false, response: response)
            #expect(try roundTrip(envelope) == envelope)
        }
    }

    @Test("Rows and outcomes round trip")
    func rowsAndOutcomesRoundTrip() throws {
        #expect(try roundTrip(row) == row)
        #expect(try roundTrip(item) == item)
        #expect(try roundTrip(snapshot) == snapshot)
    }

    @Test("Unknown fields are ignored")
    func unknownFieldsAreIgnored() throws {
        let json = #"""
        {"id":"x","title":"T","tier":"regen","freeableBytes":1,"measured":true,"allowsItems":true,"allowsAll":true,"future":{"a":[1]}}
        """#
        let decoded = try codec.decode(AgentLocationRow.self, from: Data(json.utf8))
        #expect(decoded.id == "x")
        #expect(decoded.allowsItems && decoded.allowsAll)

        let request = #"{"id":"1","request":{"kind":"scan","refresh":true,"extra":1},"more":2}"#
        let envelope = try codec.decode(AgentRequestEnvelope.self, from: Data(request.utf8))
        #expect(envelope.request == .scan(refresh: true))
    }

    @Test("Unknown enum cases decode to unknown")
    func unknownEnumCasesDecodeToUnknown() throws {
        func check<T: AgentWireEnum>(_ type: T.Type) throws {
            let value = try JSONDecoder().decode(type, from: Data(#""somethingNew""#.utf8))
            #expect(value == T.fallback)
            for known in [T(rawValue: "unknown")].compactMap(\.self) {
                #expect(known == T.fallback)
            }
        }
        try check(AgentTier.self)
        try check(AgentItemAction.self)
        try check(AgentSelector.self)
        try check(AgentRequestState.self)
        try check(AgentOutcomeStatus.self)
        try check(AgentErrorKind.self)
        try check(AgentUnavailableReason.self)

        let row = #"{"id":"x","title":"T","tier":"newTier","freeableBytes":1,"measured":true,"allowsItems":false,"allowsAll":false}"#
        let decoded = try codec.decode(AgentLocationRow.self, from: Data(row.utf8))
        #expect(decoded.tier == .unknown)
    }

    @Test("A stage's slot wait goes on the wire only when set, and an older stage reads as no slot wait")
    func stageWaitForSlot() throws {
        let waiting = AgentRequest.stage(AgentStageRequest(location: "l", target: .all, waitSeconds: 5, waitForSlotSeconds: 40))
        let line = try codec.encode(AgentRequestEnvelope(id: "1", request: waiting))
        #expect(try #require(String(bytes: line, encoding: .utf8)).contains(#""waitForSlot":40"#))
        #expect(try codec.decode(AgentRequestEnvelope.self, from: line).request == waiting)
        #expect(waiting.minimumMinorVersion == 2)

        let plain = AgentRequest.stage(AgentStageRequest(location: "l", target: .all, waitSeconds: 5))
        let plainLine = try codec.encode(AgentRequestEnvelope(id: "1", request: plain))
        #expect(try !#require(String(bytes: plainLine, encoding: .utf8)).contains("waitForSlot"))
        #expect(plain.minimumMinorVersion == 0)
        let older = #"{"id":"1","request":{"kind":"stage","location":"l","all":true,"wait":5}}"#
        #expect(try codec.decode(AgentRequestEnvelope.self, from: Data(older.utf8)).request == plain)
    }

    @Test("Stage naming two targets is a decode error")
    func stageNamingTwoTargetsIsADecodeError() {
        let json = #"{"id":"1","request":{"kind":"stage","location":"l","items":["a"],"selector":"orphaned"}}"#
        #expect(throws: AgentLineCodecError.self) { try codec.decode(AgentRequestEnvelope.self, from: Data(json.utf8)) }
        let both = #"{"id":"1","request":{"kind":"stage","location":"l","items":["a"],"all":true}}"#
        #expect(throws: AgentLineCodecError.self) { try codec.decode(AgentRequestEnvelope.self, from: Data(both.utf8)) }
    }

    @Test("Unknown request and response kinds decode")
    func unknownRequestAndResponseKindsDecode() throws {
        let request = try codec.decode(AgentRequestEnvelope.self, from: Data(#"{"id":"1","request":{"kind":"reboot"}}"#.utf8))
        #expect(request.request == .unknown("reboot"))
        let response = try codec.decode(AgentResponseEnvelope.self, from: Data(#"{"id":"1","isFinal":true,"response":{"kind":"x"}}"#.utf8))
        #expect(response.response == .unknown("x"))
    }

    @Test("Newer snapshot with missing optionals decodes")
    func newerSnapshotWithMissingOptionalsDecodes() throws {
        let json = #"{"requestID":"r","state":"hibernating"}"#
        let decoded = try codec.decode(AgentRequestSnapshot.self, from: Data(json.utf8))
        #expect(decoded.state == .unknown)
        #expect(decoded.outcomes.isEmpty)
    }

    @Test("Oversize lines are rejected")
    func oversizeLinesAreRejected() throws {
        let big = String(repeating: "a", count: AgentLineCodec.maxLineBytes + 1)
        #expect(throws: AgentLineCodecError.self) { try codec.encode(AgentRefusal(code: "x", message: big)) }
        #expect(throws: AgentLineCodecError.self) { try codec.decode(AgentRefusal.self, from: Data(big.utf8)) }

        var buffer = AgentLineBuffer()
        #expect(throws: AgentLineCodecError.self) { try buffer.append(Data(big.utf8)) }
        var terminated = AgentLineBuffer()
        #expect(throws: AgentLineCodecError.self) { try terminated.append(Data((big + "\n").utf8)) }
    }

    @Test("Line buffer splits and joins chunks")
    func lineBufferSplitsAndJoinsChunks() throws {
        var buffer = AgentLineBuffer()
        #expect(try buffer.append(Data("{\"a\"".utf8)).isEmpty)
        let lines = try buffer.append(Data(":1}\n\n{\"b\":2}\n{\"c\"".utf8))
        #expect(lines.compactMap { String(data: $0, encoding: .utf8) } == [#"{"a":1}"#, #"{"b":2}"#])
        #expect(try buffer.append(Data(":3}\n".utf8)).count == 1)
    }

    @Test("Invalid j s o n is reported")
    func invalidJSONIsReported() {
        #expect(throws: AgentLineCodecError.self) { try codec.decode(AgentWelcome.self, from: Data("nope".utf8)) }
    }

    @Test("Version compatibility requires same major")
    func versionCompatibilityRequiresSameMajor() {
        let base = AgentProtocolVersion(major: 1, minor: 2)
        #expect(base.isCompatible(with: AgentProtocolVersion(major: 1, minor: 9)))
        #expect(base.isCompatible(with: AgentProtocolVersion(major: 1, minor: 0)))
        #expect(!base.isCompatible(with: AgentProtocolVersion(major: 2, minor: 2)))
        #expect(base.description == "1.2")
    }

    @Test("Exit codes match the design")
    func exitCodesMatchTheDesign() {
        let raw = AgentExitCode.allCases.map(\.rawValue)
        #expect(raw == Array(0 ... 10))
        #expect(AgentExitCode.appUnavailable.rawValue == 6)
        #expect(AgentExitCode.pending.rawValue == 8)
        #expect(AgentExitCode.busy.rawValue == 9)
    }

    @Test("A 1.0 status, which named the open request, reads as 1.1 with no id and a request in flight unknown")
    func statusFromAnOlderApp() throws {
        let line = Data(#"{"protocolVersion":{"major":1,"minor":0},"scanning":true,"cleanupInFlight":false,"openRequestID":"r"}"#.utf8)
        let status = try JSONDecoder().decode(AgentStatusInfo.self, from: line)
        #expect(status == AgentStatusInfo(protocolVersion: AgentProtocolVersion(major: 1, minor: 0), scanning: true))
        #expect(AgentProtocolVersion.current == AgentProtocolVersion(major: 1, minor: 2))
    }
}
