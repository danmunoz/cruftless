@testable import CruftlessAgentBridge
import CruftlessAgentClient
import CruftlessAgentProtocol
import CruftlessCore
import Foundation
import Testing

@Suite("Outcome mapping")
struct OutcomeMappingTests {
    private static let summary = AgentRequestSummary(
        id: UUID(),
        locationId: "derivedData",
        itemIDs: ["a", "b", "c", "d", "e"],
        itemCount: 5,
        freeableBytes: 5000
    )
    private static let command = AgentCommand.requestStatus(id: "x", wait: nil)

    private func snapshot(_ state: AgentRequestStateMachine.State) -> AgentRequestSnapshot {
        AgentRequestMapping.snapshot(AgentRequestStatus(summary: Self.summary, state: state))
    }

    @Test("Every requested item succeeding is exit 0, with freed bytes and the free-space change")
    func ranAsRequested() {
        let outcome = AgentRequestOutcome(
            items: [.init(id: "a", status: .succeeded, freedBytes: 100), .init(id: "b", status: .succeeded, freedBytes: 200)],
            freeSpace: AgentFreeSpaceChange(before: 1000, after: 1250, coversPlan: true)
        )
        let wire = snapshot(.finished(outcome))

        #expect(outcome.ranAsRequested)
        #expect(wire.state == .finished)
        #expect(wire.outcomes == [
            AgentItemOutcome(itemID: "a", status: .succeeded, freedBytes: 100),
            AgentItemOutcome(itemID: "b", status: .succeeded, freedBytes: 200)
        ])
        #expect(wire.freedBytes == 300)
        #expect(wire.freeSpaceDeltaBytes == 250)
        #expect(AgentExitMapping.exitCode(for: wire, command: Self.command) == .success)
    }

    @Test("Any item not done as requested is exit 7, with each status and reason; user additions are count and bytes only")
    func notAsRequested() {
        let outcome = AgentRequestOutcome(
            items: [
                .init(id: "a", status: .succeeded, freedBytes: 100),
                .init(id: "b", status: .failed(reason: "locked"), freedBytes: 0),
                .init(id: "c", status: .partiallyFailed(reason: "partly", freedBytes: 40), freedBytes: 40),
                .init(id: "d", status: .notAttempted(reason: "policy changed")),
                .init(id: "e", status: .removedByUser)
            ],
            userAdded: .init(count: 2, freedBytes: 900),
            freeSpace: AgentFreeSpaceChange(before: 0, after: 1, coversPlan: false)
        )
        let wire = snapshot(.finished(outcome))

        #expect(!outcome.ranAsRequested)
        #expect(wire.outcomes.map(\.status) == [.succeeded, .failed, .partiallyFailed, .notAttempted, .removedByUser])
        #expect(wire.outcomes.map(\.reason) == [nil, "locked", "partly", "policy changed", nil])
        #expect(wire.outcomes[2].freedBytes == 40)
        #expect(wire.userAddedCount == 2)
        #expect(wire.userAddedBytes == 900)
        #expect(wire.freedBytes == 1040)
        #expect(wire.freeSpaceDeltaBytes == nil)
        #expect(AgentExitMapping.exitCode(for: wire, command: Self.command) == .notAsRequested)
    }

    @Test("Open and closed states map one to one, with the exit code each implies")
    func states() {
        let cases: [(AgentRequestStateMachine.State, expected: StateExpectation)] = [
            (.staged, StateExpectation(.staged, .pending)),
            (.reviewing, StateExpectation(.reviewing, .pending)),
            (.executing, StateExpectation(.executing, .executing)),
            (.declined, StateExpectation(.declined, .declined)),
            (.expired, StateExpectation(.expired, .expiredOrCancelled)),
            (.cancelled, StateExpectation(.cancelled, .expiredOrCancelled)),
            (.refused(.missingOnDisk(name: "N")), StateExpectation(.refused, .refused))
        ]
        for (state, expected) in cases {
            let wire = snapshot(state)
            #expect(wire.state == expected.state)
            #expect(wire.requestID == Self.summary.id.uuidString)
            #expect(wire.resolvedItemIDs == Self.summary.itemIDs)
            #expect(AgentExitMapping.exitCode(for: wire, command: Self.command) == expected.exit)
        }
    }

    @Test("A request the app could no longer apply carries Core's refusal")
    func refusedCarriesCopy() {
        let wire = snapshot(.refused(.missingOnDisk(name: "App-abc")))
        #expect(wire.refusal == AgentRefusal(
            code: "missingOnDisk",
            message: DeletionPlanningError.missingOnDisk(name: "App-abc").errorDescription ?? ""
        ))
    }

    @Test("The snapshot survives the wire round trip")
    func roundTrip() throws {
        let outcome = AgentRequestOutcome(items: [.init(id: "a", status: .failed(reason: "r"))], userAdded: .init(count: 1, freedBytes: 5))
        let wire = snapshot(.finished(outcome))
        let data = try JSONEncoder().encode(AgentResponse.request(wire))
        #expect(try JSONDecoder().decode(AgentResponse.self, from: data) == .request(wire))
    }
}

/// The wire state and exit code one Core state should produce.
private struct StateExpectation {
    let state: AgentRequestState
    let exit: AgentExitCode

    init(_ state: AgentRequestState, _ exit: AgentExitCode) {
        self.state = state
        self.exit = exit
    }
}
