@testable import CruftlessAgentBridge
import CruftlessAgentClient
import CruftlessAgentProtocol
import CruftlessCore
import Testing

@Suite("Refusal mapping")
struct RefusalMappingTests {
    private static let need = LocationAccessNeed(blocked: [], measuredRootCount: 0)

    /// One value of every case; `expectedExit` fails to compile when a case is added and not decided there.
    static let samples: [DeletionPlanningError] = [
        .notDeletable(title: "T"), .unavailable(title: "T", reason: "r"), .flaggedLocation(title: "T"),
        .flaggedItem(name: "N"), .simulatorLocation(title: "T"), .readOnlyLocation(title: "T"),
        .unrecognizedGradleCacheEntry(name: "N"), .unrecognizedAndroidStudioEntry(name: "N"), .androidStudioRunning,
        .unrecognizedGradleDownload(name: "N"), .gradleInUse(name: "N"), .unrecognizedBuildOutput(name: "N"),
        .refused(name: "N", error: .protectedPath("/p")), .missingOnDisk(name: "N"), .nothingToPlan(title: "T"),
        .duplicateTarget(name: "N"), .nestedTargets(outer: "O", inner: "I"), .simulatorNotShutdown(name: "N"),
        .runtimeNotDeletable(name: "N"), .runtimeBeingDeleted(name: "N"), .runtimeToolingUnavailable(name: "N", reason: "r"),
        .protectedDescendantInSimulator(name: "N", path: "/p"), .simulatorToolchainMismatch, .deletionInProgress,
        .inventoryChanged(title: "T"), .orphanedProjectChanged(name: "N"), .needsAccess(title: "T", need: need),
        .separateCleanupRoute(title: "T"), .wholeLocationOnly(title: "T"), .unknownItem(id: "item-1", locationTitle: "T"),
        .itemNotSelectable(id: "item-2", name: "N", reason: "r"), .duplicateItem(id: "item-3", name: "N"), .setupPending,
        .uninstallInProgress, .agentRequestOpen(.reviewingNow), .cleanupFlowOpen, .unknownLocation(id: "nowhere"),
        .locationNotActive(title: "T"), .notScanned(title: "T"), .measuredLastSession(title: "T"), .scanPending(title: "T"),
        .noListing(title: "T"), .selectionNotVerified, .planningFailed(reason: "r")
    ]

    static func expectedExit(_ error: DeletionPlanningError) -> AgentExitCode {
        switch error {
        case .deletionInProgress, .agentRequestOpen, .cleanupFlowOpen, .uninstallInProgress, .scanPending:
            .busy
        case .setupPending:
            .appUnavailable
        case .notDeletable, .unavailable, .flaggedLocation, .flaggedItem, .simulatorLocation, .readOnlyLocation,
             .unrecognizedGradleCacheEntry, .unrecognizedAndroidStudioEntry, .androidStudioRunning, .unrecognizedGradleDownload,
             .gradleInUse, .unrecognizedBuildOutput, .refused, .missingOnDisk, .nothingToPlan, .duplicateTarget, .nestedTargets,
             .simulatorNotShutdown, .runtimeNotDeletable, .runtimeBeingDeleted, .runtimeToolingUnavailable,
             .protectedDescendantInSimulator, .simulatorToolchainMismatch, .inventoryChanged, .orphanedProjectChanged,
             .needsAccess, .separateCleanupRoute, .wholeLocationOnly, .unknownItem, .itemNotSelectable, .duplicateItem,
             .unknownLocation, .locationNotActive, .notScanned, .measuredLastSession, .noListing, .selectionNotVerified,
             .planningFailed:
            .refused
        }
    }

    @Test("Every refusal reaches the client's intended exit code", arguments: samples)
    func exitCodes(_ error: DeletionPlanningError) {
        let wire = AgentRefusalMapping.agentError(for: error)
        #expect(AgentExitMapping.exitCode(for: wire) == Self.expectedExit(error))
    }

    @Test("Copy is Core's description, never rewritten", arguments: samples)
    func copyIsCore(_ error: DeletionPlanningError) {
        let wire = AgentRefusalMapping.agentError(for: error)
        #expect(wire.message == error.errorDescription)
        #expect(wire.refusal?.message == error.errorDescription)
    }

    @Test("Codes are stable, distinct and one per case")
    func codesAreDistinct() {
        let codes = Self.samples.map(AgentRefusalMapping.code(for:))
        #expect(Set(codes).count == Self.samples.count)
        #expect(codes.allSatisfy { !$0.isEmpty })
        #expect(AgentRefusalMapping.code(for: .unknownLocation(id: "x")) == "unknownLocation")
        #expect(AgentRefusalMapping.code(for: .refused(name: "N", error: .protectedPath("/p"))) == "pathRefused")
    }

    @Test("Refusals about a requested item carry its id; the copy does not")
    func itemIDs() {
        #expect(AgentRefusalMapping.refusal(for: .unknownItem(id: "item-1", locationTitle: "T")).itemId == "item-1")
        #expect(AgentRefusalMapping.refusal(for: .itemNotSelectable(id: "item-2", name: "N", reason: "r")).itemId == "item-2")
        #expect(AgentRefusalMapping.refusal(for: .duplicateItem(id: "item-3", name: "N")).itemId == "item-3")
        #expect(AgentRefusalMapping.refusal(for: .nothingToPlan(title: "T")).itemId == nil)
        #expect(!AgentRefusalMapping.message(for: .unknownItem(id: "item-1", locationTitle: "T")).contains("item-1"))
    }

    @Test("Setup pending reports setup not finished")
    func setupPendingReason() {
        let wire = AgentRefusalMapping.agentError(for: .setupPending)
        #expect(wire.kind == .appUnavailable)
        #expect(wire.reason == .setupNotFinished)
    }

    @Test("A declined request event keeps Core's copy and refuses")
    func requestRefusals() {
        let running = AgentRefusalMapping.refusal(for: AgentRequestRefusal.cleanupRunning)
        #expect(running.code == "cleanupRunning")
        #expect(running.message == AgentRequestRefusal.cleanupRunning.errorDescription)
        #expect(AgentExitMapping.exitCode(for: AgentError.refused(running)) == .refused)
    }
}
