import Foundation

extension DeletionExecutor {
    /// Executes all items in the plan sequentially, collecting per-item outcomes.
    ///
    /// - Parameter stopRequest: Once requested, the item in progress finishes and every later item is not attempted.
    /// - Parameter settleExpectation: What the plan's `simctl` targets can return, for the one settle wait after the last of them.
    public func execute(
        _ plan: DeletionPlan,
        settleExpectation: SpaceSettleExpectation = .unmeasured,
        stopRequest: DeletionStopRequest? = nil,
        onProgress: (@Sendable (DeletionProgress) -> Void)? = nil,
        onItemEvent: (@Sendable (DeletionItemEvent) -> Void)? = nil
    ) async -> DeletionResult {
        if let androidLocationID = plan.items.lazy.compactMap(Self.androidManagerLocationID).first,
           !plan.isPlannerAuthorized || plan.count != 1 || plan.affectedLocationIds != [androidLocationID] {
            return Self.refusedAsUnverified(plan)
        }
        if plan.items.contains(where: { $0.validatedPath != nil }), !plan.isPlannerAuthorized {
            return Self.refusedAsUnverified(plan)
        }
        guard let admission = admissionScope(for: plan) else {
            return Self.refusedAsUnverified(plan)
        }
        let admitted = policyGenerationAuthority.withCurrentGeneration(
            plan.policyGeneration,
            affectedLocationIDs: admission.locationIDs
        ) {
            guard !isExecuting else { return false }
            isExecuting = true
            return true
        }
        guard let admitted else { return Self.refusedForPolicyChange(plan) }
        guard admitted else { return Self.refusedAsConcurrent(plan) }
        let hasSimulatorMutation = plan.items.contains(where: Self.isSimulatorMutation)
        if hasSimulatorMutation,
           !(await simulatorExecutor.beginToolchainOperation(generation: plan.simulatorToolchainGeneration)) {
            isExecuting = false
            return Self.refusedForToolchainChange(plan)
        }
        self.onProgress = onProgress
        defer {
            isExecuting = false
            self.onProgress = nil
        }

        return await executeItems(
            plan,
            settleExpectation: settleExpectation,
            admission: admission,
            stopRequest: stopRequest,
            onItemEvent: onItemEvent
        )
    }

    private func executeItems(
        _ plan: DeletionPlan,
        settleExpectation: SpaceSettleExpectation,
        admission: (locationIDs: Set<String>, gradleAcknowledgement: GradleCacheRiskAcknowledgement?),
        stopRequest: DeletionStopRequest?,
        onItemEvent: (@Sendable (DeletionItemEvent) -> Void)?
    ) async -> DeletionResult {
        var outcomes: [ItemOutcome] = []
        outcomes.reserveCapacity(plan.items.count)
        var settle = PlanSettle(lastIndex: plan.items.lastIndex(where: \.settlesFreeSpace))
        for (index, item) in plan.items.enumerated() {
            guard plan.policyGeneration == policyGenerationAuthority.currentGeneration else {
                for (offset, skipped) in plan.items[index...].enumerated() {
                    let outcome = ItemOutcome(target: skipped, status: .notAttempted(reason: .policyChanged), freedBytes: 0)
                    outcomes.append(outcome)
                    onItemEvent?(.finished(index: index + offset, outcome: outcome))
                }
                break
            }
            if let reason = Self.skipReason(stopRequest: stopRequest) {
                let outcome = ItemOutcome(target: item, status: .notAttempted(reason: reason), freedBytes: 0)
                outcomes.append(outcome)
                onItemEvent?(.finished(index: index, outcome: outcome))
                continue
            }
            onItemEvent?(.started(index: index))
            if item.settlesFreeSpace, settle.baselineFreeBytes == nil {
                settle.baselineFreeBytes = await capacitySampler()
            }
            // A path delete in the settle window frees space at once; the baseline absorbs it, so arrival counts `simctl` space only.
            let freeBeforePath = settle.isOpen && !item.settlesFreeSpace ? await capacitySampler() : nil
            let outcome = await executeSingle(
                item,
                affectedLocationIds: plan.affectedLocationIds,
                policyGeneration: plan.policyGeneration,
                gradleCacheRiskAcknowledgement: admission.gradleAcknowledgement
            ).estimating(plan.freeableBytesByTargetID[item.id])
            if let freeBeforePath {
                let freeAfterPath = await capacitySampler()
                settle.absorbPathDelete(freeBefore: freeBeforePath, freeAfter: freeAfterPath, held: item.reclaimableBytes)
            }
            outcomes.append(outcome)
            // The last `simctl` target stays active in Review while the plan's space arrives.
            if index == settle.lastIndex {
                await settleFreeSpace(&settle, outcomes: outcomes, expectation: settleExpectation)
            }
            onItemEvent?(.finished(index: index, outcome: outcome))
        }
        await settleFreeSpace(&settle, outcomes: outcomes, expectation: settleExpectation)
        if plan.items.contains(where: Self.isSimulatorMutation) {
            await simulatorExecutor.endToolchainOperation(generation: plan.simulatorToolchainGeneration)
        }
        return DeletionResult(items: outcomes, spaceSettle: settle.outcome, planFreeableBytes: plan.estimatedFreeableBytes)
    }

    /// Waits once for the space every succeeded `simctl` target returns, unless it already has.
    private func settleFreeSpace(
        _ settle: inout PlanSettle,
        outcomes: [ItemOutcome],
        expectation: SpaceSettleExpectation
    ) async {
        guard !settle.hasRun, let baseline = settle.baselineFreeBytes else { return }
        let succeeded = outcomes.filter { $0.status.isSuccess && $0.target.settlesFreeSpace }.map(\.target)
        guard let last = succeeded.last else { return }
        settle.hasRun = true
        settle.outcome = await waitForSpaceToSettle(
            verb: Self.verb(for: last),
            targetName: last.name,
            expectedBytes: expectation.expectedBytes(for: succeeded),
            baselineFreeBytes: baseline
        )
    }

    private static func verb(for target: DeletionTarget) -> DeletionProgress.Verb {
        switch target {
        case .simulatorErase: .erase
        case .runtimeDelete: .remove
        default: .delete
        }
    }

    private static func skipReason(stopRequest: DeletionStopRequest?) -> NotAttemptedReason? {
        if Task.isCancelled { return .cancelled }
        if stopRequest?.isRequested == true { return .stoppedByUser }
        return nil
    }

    private static func isSimulatorMutation(_ target: DeletionTarget) -> Bool {
        target.settlesFreeSpace
    }

    /// The read-only location whose one reviewed item a manager-backed target may remove.
    private static func androidManagerLocationID(_ target: DeletionTarget) -> String? {
        switch target {
        case .androidAVDDelete: LocationCatalog.androidAVDs.id
        case .androidSDKPackageDelete: LocationCatalog.androidSDK.id
        default: nil
        }
    }

    /// A planner-built plan of Studio cache entries only, each gated on Studio being closed.
    private static func isAndroidStudioCachePlan(_ plan: DeletionPlan) -> Bool {
        let locationID = LocationCatalog.androidStudioSystem.id
        return plan.isPlannerAuthorized
            && !plan.isEmpty
            && plan.affectedLocationIds == [locationID]
            && plan.items.allSatisfy { item in
                item.validatedPath != nil && item.precondition == .androidStudioClosed && item.id.hasPrefix(locationID + "-")
            }
    }

    /// A planner-built plan of Gradle download entries only, each gated on no Gradle process using it.
    private static func isGradleDownloadPlan(_ plan: DeletionPlan) -> Bool {
        let locationID = LocationCatalog.gradleDownloads.id
        return plan.isPlannerAuthorized
            && !plan.isEmpty
            && plan.affectedLocationIds == [locationID]
            && plan.items.allSatisfy { item in
                guard case let .gradleIdle(entryPath, _) = item.precondition else { return false }
                return item.validatedPath?.path == entryPath && item.id.hasPrefix(locationID + "-")
            }
    }

    /// A planner-built plan of project build output only, each gated on still being build output.
    private static func isProjectBuildOutputPlan(_ plan: DeletionPlan) -> Bool {
        let locationID = LocationCatalog.projectBuildFolders.id
        return plan.isPlannerAuthorized
            && !plan.isEmpty
            && plan.affectedLocationIds == [locationID]
            && plan.items.allSatisfy { item in
                guard let path = item.validatedPath?.path else { return false }
                return item.precondition == .projectBuildOutput(path: path) && item.id.hasPrefix(locationID + "-")
            }
    }

    private func admissionScope(
        for plan: DeletionPlan
    ) -> (locationIDs: Set<String>, gradleAcknowledgement: GradleCacheRiskAcknowledgement?)? {
        let acknowledgement = plan.gradleCacheRiskAcknowledgement
        if let acknowledgement,
           !acknowledgement.consume(
               planItems: plan.items,
               affectedLocationIDs: plan.affectedLocationIds,
               planPolicyGeneration: plan.policyGeneration
           ) {
            return nil
        }
        var authorizedIDs: Set<String> = acknowledgement == nil
            ? []
            : [LocationCatalog.gradleCaches.id]
        if plan.isPlannerAuthorized, plan.count == 1, let locationID = Self.androidManagerLocationID(plan.items[0]) {
            authorizedIDs.insert(locationID)
        }
        if Self.isAndroidStudioCachePlan(plan) {
            authorizedIDs.insert(LocationCatalog.androidStudioSystem.id)
        }
        if Self.isGradleDownloadPlan(plan) {
            authorizedIDs.insert(LocationCatalog.gradleDownloads.id)
        }
        if Self.isProjectBuildOutputPlan(plan) {
            authorizedIDs.insert(LocationCatalog.projectBuildFolders.id)
        }
        let locationIDs = plan.affectedLocationIds.subtracting(authorizedIDs).union(
            policyGenerationAuthority.readOnlyLocationIDs(matching: plan.items)
                .subtracting(authorizedIDs)
        )
        return (locationIDs, acknowledgement)
    }
}

/// The one settle wait a plan runs after its last `simctl` target.
struct PlanSettle {
    let lastIndex: Int?
    var baselineFreeBytes: Int64?
    var hasRun = false
    var outcome: SpaceSettleOutcome?

    /// Sampled and not yet waited on: free space that changes now counts toward the wait.
    var isOpen: Bool {
        baselineFreeBytes != nil && !hasRun
    }

    /// Raises the baseline by what a path delete freed, never by more than the path held.
    mutating func absorbPathDelete(freeBefore: Int64, freeAfter: Int64, held: Int64) {
        guard let baseline = baselineFreeBytes else { return }
        baselineFreeBytes = baseline + min(max(0, freeAfter - freeBefore), max(0, held))
    }
}
