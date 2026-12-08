import CruftlessCore
import Foundation

extension AppModel {
    /// Executes a plan with a stop request the Review footer can trigger.
    func runStoppable(_ plan: DeletionPlan, settleExpectation: SpaceSettleExpectation) async -> DeletionResult {
        let stopRequest = DeletionStopRequest()
        deletionStopRequest = stopRequest
        isDeletionStopRequested = false
        defer {
            deletionStopRequest = nil
            isDeletionStopRequested = false
        }
        return await deletionExecutor.execute(
            plan,
            settleExpectation: settleExpectation,
            stopRequest: stopRequest,
            onProgress: { [weak self] progress in
                Task { @MainActor in self?.deletionProgress = progress }
            },
            onItemEvent: { [weak self] event in
                Task { @MainActor in self?.deletionRun?.apply(event) }
            }
        )
    }

    /// Lets the item in progress finish and skips every item after it.
    public func stopDeletionAfterCurrentItem() {
        guard isDeleting, let deletionStopRequest, !isDeletionStopRequested else { return }
        deletionStopRequest.request()
        isDeletionStopRequested = true
    }
}
