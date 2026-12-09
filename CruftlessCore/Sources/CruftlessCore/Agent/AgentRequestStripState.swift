import Foundation

/// What a request strip names: who asked, how many items and what they free.
public struct AgentRequestStripSummary: Sendable, Equatable {
    public let requester: AgentRequesterLabel
    public let locationTitle: String
    public let itemCount: Int
    public let freeableBytes: Int64

    public init(requester: AgentRequesterLabel, locationTitle: String, itemCount: Int, freeableBytes: Int64) {
        self.requester = requester
        self.locationTitle = locationTitle
        self.itemCount = itemCount
        self.freeableBytes = freeableBytes
    }
}

/// A request notice the user dismisses, shown once.
public enum AgentRequestNotice: Sendable, Equatable {
    /// The requester withdrew the request.
    case withdrawn(AgentRequesterLabel)
    /// The request waited past its time to live.
    case expired(AgentRequesterLabel)
    /// The app could no longer apply the request, with the reason the requester was given.
    case couldNotApply(AgentRequesterLabel, reason: String)
    /// An Open or Delete click on a request that cannot go ahead now.
    case blocked(reason: String)

    /// The notice's sentence.
    public var copy: String {
        AgentRequestNoticeCopy.notice(self)
    }
}

/// What the strip above the popover's screens shows for the retained request.
public enum AgentRequestStripState: Sendable, Equatable {
    /// Waiting for the user, with an Open action.
    case staged(AgentRequestStripSummary)
    /// The user clicked Open while a scan of its location was pending.
    case waitingOnScan(AgentRequestStripSummary)
    /// The request's screens are open.
    case underReview(requester: AgentRequesterLabel, requestedAt: Date?)
    /// The reviewed cleanup is running.
    case executing(requester: AgentRequesterLabel)
    /// A dismissible notice, with the request it is about when one is retained.
    case notice(id: UUID?, AgentRequestNotice)

    /// True for a warning the user dismisses.
    public var isNotice: Bool {
        if case .notice = self { return true }
        return false
    }
}

/// A request's item count and size read from the live rows.
public struct AgentRequestLiveFigures: Sendable, Equatable {
    public let itemCount: Int
    public let freeableBytes: Int64

    public init(itemCount: Int, freeableBytes: Int64) {
        self.itemCount = itemCount
        self.freeableBytes = freeableBytes
    }
}

/// Picks the strip's state from the coordinator's state; the app supplies what it reads live.
public enum AgentRequestStripPolicy {
    public struct Input: Sendable, Equatable {
        /// The retained request and its state, or nil when the slot is empty.
        public var status: AgentRequestStatus?
        /// True while the user's Open click waits on a scan.
        public var isWaitingOnScan = false
        /// The resolved request whose notice the user already saw or dismissed.
        public var acknowledgedRequestID: UUID?
        /// Why the last Open click could not go ahead, or nil.
        public var blockedReason: String?
        /// The request's count and size from the live rows, or nil to use the figures from staging.
        public var live: AgentRequestLiveFigures?

        public init(status: AgentRequestStatus?) {
            self.status = status
        }
    }

    /// The strip to show, or nil when no request needs one; a refused click shows first, whatever the request's state.
    public static func state(for input: Input) -> AgentRequestStripState? {
        if let reason = input.blockedReason {
            return .notice(id: input.status?.summary.id, .blocked(reason: reason))
        }
        guard let status = input.status else { return nil }
        let summary = status.summary
        let requester = summary.requester
        switch status.state {
        case .staged, .reviewing:
            guard status.state == .staged else {
                return .underReview(requester: requester, requestedAt: summary.requestedAt)
            }
            let strip = AgentRequestStripSummary(
                requester: requester,
                locationTitle: LocationCatalog.all.first { $0.id == summary.locationId }?.title ?? summary.locationId,
                itemCount: input.live?.itemCount ?? summary.itemCount,
                freeableBytes: input.live?.freeableBytes ?? summary.freeableBytes
            )
            return input.isWaitingOnScan ? .waitingOnScan(strip) : .staged(strip)
        case .executing:
            return .executing(requester: requester)
        case .finished, .declined:
            return nil
        case .expired, .cancelled, .refused:
            guard input.acknowledgedRequestID != summary.id else { return nil }
            return .notice(id: summary.id, notice(for: status.state, requester: requester))
        }
    }

    private static func notice(for state: AgentRequestStateMachine.State, requester: AgentRequesterLabel) -> AgentRequestNotice {
        switch state {
        case .cancelled: .withdrawn(requester)
        case let .refused(reason): .couldNotApply(requester, reason: reason.localizedDescription)
        default: .expired(requester)
        }
    }
}

/// The menu bar glyph's request mark.
public enum AgentRequestBadge: Sendable, Equatable {
    case none
    /// A request waits for the user to open it.
    case staged
    /// A request's cleanup is running.
    case deleting

    /// Only a staged or running request badges; opening, declining, expiry and withdrawal all clear it.
    public init(_ state: AgentRequestStateMachine.State?) {
        switch state {
        case .staged: self = .staged
        case .executing: self = .deleting
        case nil, .reviewing, .finished, .declined, .expired, .cancelled, .refused: self = .none
        }
    }

    /// The status item's accessibility label.
    public var accessibilityLabel: String {
        switch self {
        case .none: "Cruftless"
        case .staged: "Cruftless, 1 cleanup request"
        case .deleting: "Cruftless, deleting"
        }
    }
}

public extension AgentRequestLiveFigures {
    /// Reads `summary`'s items from the current listing, or its location's row for a whole-location request; nil when neither is there.
    static func read(_ summary: AgentRequestSummary, in snapshot: some AgentStagingSnapshot) -> AgentRequestLiveFigures? {
        guard let location = LocationCatalog.all.first(where: { $0.id == summary.locationId }) else { return nil }
        guard let itemIDs = summary.itemIDs else {
            guard let entry = snapshot.inventory?.entries.first(where: { $0.id == location.id }) else { return nil }
            return AgentRequestLiveFigures(itemCount: summary.itemCount, freeableBytes: entry.eligibleFreeableBytes)
        }
        guard let listing = snapshot.listing(forLocation: location.id) else { return nil }
        let requested = Set(itemIDs)
        let rows = CleanupEligibility.rows(for: location, contents: listing, protectedPaths: snapshot.protectedPathPolicy)
        let present = rows.filter { requested.contains($0.id) }
        guard !present.isEmpty else { return nil }
        let resolution = CleanupSelection(selectedIDs: Set(present.map(\.id)))
            .resolution(in: rows.map(\.item), sharing: snapshot.listingCloneSharing(forLocation: location.id))
        return AgentRequestLiveFigures(itemCount: present.count, freeableBytes: resolution.freeableBytes)
    }
}
