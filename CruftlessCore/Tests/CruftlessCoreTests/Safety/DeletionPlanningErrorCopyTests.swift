import CruftlessCore
import Testing

@Suite("DeletionPlanningError copy")
struct DeletionPlanningErrorCopyTests {
    @Test("Deletion in progress explains the refusal")
    func deletionInProgressHasCopy() {
        let text = DeletionPlanningError.deletionInProgress.errorDescription
        #expect(text?.isEmpty == false)
    }

    @Test("Inventory changed names the location")
    func inventoryChangedMentionsTitle() {
        let text = DeletionPlanningError.inventoryChanged(title: "Derived Data").errorDescription
        #expect(text?.contains("Derived Data") == true)
    }
}

@Suite("Agent staging refusal copy")
struct AgentStagingRefusalCopyTests {
    private static let staging: [DeletionPlanningError] = [
        .setupPending, .uninstallInProgress, .agentRequestOpen(.expiresInMinutes(3)), .cleanupFlowOpen,
        .unknownLocation(id: "secret-id"), .locationNotActive(title: "Derived Data"), .notScanned(title: "Derived Data"),
        .measuredLastSession(title: "Derived Data"), .scanPending(title: "Derived Data"), .noListing(title: "Derived Data"),
        .selectionNotVerified, .planningFailed(reason: "simctl refused the identifier.")
    ]

    @Test("Every staging refusal has copy that never echoes a raw id or uses an em dash")
    func stagingCopy() {
        for error in Self.staging {
            let text = error.errorDescription ?? ""
            #expect(!text.isEmpty, "\(error)")
            #expect(!text.contains("secret-id"), "\(error)")
            #expect(!text.contains("\u{2014}"), "\(error)")
        }
    }

    @Test("Only a running cleanup, an open request and an open flow are busy")
    func busyCases() {
        let busy = (Self.staging + [.deletionInProgress, .nothingToPlan(title: "X")]).filter(\.isBusy)
        #expect(busy == [.agentRequestOpen(.expiresInMinutes(3)), .cleanupFlowOpen, .deletionInProgress])
    }

    @Test("Wrapping keeps a planning refusal and describes any other error")
    func wrapping() {
        #expect(DeletionPlanningError(wrapping: DeletionPlanningError.selectionNotVerified) == .selectionNotVerified)
        let wrapped = DeletionPlanningError(wrapping: SimctlError.invalidIdentifier("all"))
        guard case .planningFailed = wrapped else {
            Issue.record("\(wrapped) is not planningFailed")
            return
        }
    }
}
