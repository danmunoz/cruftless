#if DEBUG
    import CruftlessCore
    import CruftlessFixtures
    import Foundation

    /// Command-line request states for previews, seeded straight into the coordinator without staging gates.
    @MainActor
    enum AgentRequestPreviewFixtures {
        static let requester = AgentRequesterLabel("claude via Claude Code")
        static let location = LocationCatalog.derivedData
        static let items = CleanupSelectionPreviewFixtures.childItems

        static func summary(
            itemIDs: [String]? = items.map(\.id),
            requestedAt: Date = .now.addingTimeInterval(-120)
        ) -> AgentRequestSummary {
            AgentRequestSummary(
                id: UUID(),
                locationId: location.id,
                itemIDs: itemIDs,
                itemCount: itemIDs?.count ?? 3,
                freeableBytes: 3_400_000_000,
                requester: requester,
                requestedAt: requestedAt
            )
        }

        /// `model` holding `summary` after `events`; staged twenty minutes ago when `expired`.
        @discardableResult
        static func seed(
            _ model: AppModel,
            _ summary: AgentRequestSummary = summary(),
            events: [AgentRequestStateMachine.Event] = [],
            expired: Bool = false
        ) -> AgentRequestSummary {
            let stagedAt = expired ? Date.now.addingTimeInterval(-20 * 60) : summary.requestedAt ?? .now
            model.agentRequests.seedForPreview(summary, stagedAt: stagedAt, events: events)
            showStrip(model)
            return summary
        }

        /// Reads the live figures and puts the model's strip on screen, as opening the popover does.
        static func showStrip(_ model: AppModel) {
            model.agentRequests.refreshLiveFigures()
            model.agentRequests.shownStrip = model.agentStripState
        }

        /// A populated Overview with Derived Data measured and listed, as a request needs.
        static func populatedModel() -> AppModel {
            let model = AppModel.previewDrillDown(.children(items), for: location.id)
            model.hasStartedInitialScan = true
            return model
        }

        static func stagedOnOverview() -> AppModel {
            let model = populatedModel()
            seed(model)
            return model
        }

        static func stagedOnDetail() -> AppModel {
            let model = populatedModel()
            seed(model)
            model.navigationPath = [.detail(location)]
            return model
        }

        static func waitingOnScan() -> AppModel {
            let model = populatedModel()
            let summary = seed(model)
            model.agentRequests.deferredApply = AgentDeferredApply(requestID: summary.id, locationId: location.id, pathAtClick: [])
            showStrip(model)
            return model
        }

        /// A Delete click refused after the request left review, shown over the strip.
        static func blocked() -> AppModel {
            let model = populatedModel()
            seed(model)
            model.agentRequests.blockedReason = DeletionPlanningError.cleanupFlowOpen.localizedDescription
            showStrip(model)
            return model
        }

        /// An item request open on its Review, which lists only the requested items.
        static func reviewingItems() -> AppModel {
            let model = populatedModel()
            let requested = Array(items.prefix(2))
            let summary = seed(model, summary(itemIDs: requested.map(\.id)), events: [.open])
            model.navigationPath = [.review(plan(for: requested, confirmLabel: "Delete Permanently"), agentRequestID: summary.id)]
            return model
        }

        /// A whole-location request open on its Review.
        static func reviewingWholeLocation() -> AppModel {
            let model = populatedModel()
            let summary = seed(model, summary(itemIDs: nil), events: [.open])
            model.navigationPath = [.review(wholeLocationPlan, agentRequestID: summary.id)]
            return model
        }

        static func executing() -> AppModel {
            let model = populatedModel()
            seed(model, events: [.open, .executionStarted])
            return model
        }

        static func withdrawn() -> AppModel {
            let model = populatedModel()
            seed(model, events: [.cancel])
            return model
        }

        static func couldNotApply() -> AppModel {
            let model = populatedModel()
            seed(model, events: [.invalidate(.unknownItem(id: items[1].id, locationTitle: location.title))])
            return model
        }

        static func expired() -> AppModel {
            let model = populatedModel()
            seed(model, expired: true)
            return model
        }

        static let wholeLocationPlan = plan(for: items, confirmLabel: "Clear Derived Data")

        static func plan(for children: [ChildEntry], confirmLabel: String) -> DeletionPlan {
            DeletionPlan.batch(
                children.map { child in
                    .simulatorDelete(
                        udid: child.id,
                        name: child.name,
                        isBooted: false,
                        consequence: location.consequence,
                        reclaimableBytes: child.reclaimableBytes
                    )
                },
                confirmLabel: confirmLabel
            )
        }

        static let finishedOutcome = AgentRequestOutcome(
            items: items.map { .init(id: $0.id, status: .succeeded, freedBytes: $0.reclaimableBytes) }
        )

        static let finishedResult = DeletionResult(items: items.map { child in
            ItemOutcome(
                target: .simulatorDelete(
                    udid: child.id,
                    name: child.name,
                    isBooted: false,
                    consequence: "",
                    reclaimableBytes: child.reclaimableBytes
                ),
                status: .succeeded,
                freedBytes: child.reclaimableBytes
            )
        })

        static var reportLine: String {
            AgentRequestNoticeCopy.report(to: requester, finishedOutcome)
        }

        private static let stripSummary = AgentRequestStripSummary(
            requester: requester,
            locationTitle: location.title,
            itemCount: 2,
            freeableBytes: 3_400_000_000
        )

        static let longRequesterStrip = AgentRequestStripState.staged(AgentRequestStripSummary(
            requester: AgentRequesterLabel("an-extremely-long-agent-name via Some Terminal Emulator"),
            locationTitle: location.title,
            itemCount: 12,
            freeableBytes: 48_300_000_000
        ))

        /// Every strip state, titled for a gallery.
        static let stripGallery: [(title: String, state: AgentRequestStripState)] = [
            ("Staged", .staged(stripSummary)),
            ("Waiting on scan", .waitingOnScan(stripSummary)),
            ("Under review", .underReview(requester: requester, requestedAt: .now.addingTimeInterval(-120))),
            ("Executing", .executing(requester: requester)),
            ("Withdrawn", .notice(id: UUID(), .withdrawn(requester))),
            ("Expired", .notice(id: UUID(), .expired(requester))),
            ("Could not apply", .notice(id: UUID(), .couldNotApply(
                requester,
                reason: DeletionPlanningError.unknownItem(id: "ProjectTwo-ModuleCache", locationTitle: location.title)
                    .localizedDescription
            ))),
            ("Blocked", .notice(id: UUID(), .blocked(reason: DeletionPlanningError.cleanupFlowOpen.localizedDescription)))
        ]
    }
#endif
