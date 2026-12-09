import Foundation

/// A request the user opened while a scan of its location was pending, with the screens on show at that click.
public struct AgentDeferredApply<Screen: Equatable>: Equatable {
    /// What to do with a deferred request when a scan lands.
    public enum Resumption: Sendable, Equatable {
        /// The landed scan does not cover the request's location.
        case wait
        /// Apply the request now, as the click asked.
        case resume
        /// Forget the click and leave the request staged, so the user opens it again.
        case drop
    }

    public let requestID: UUID
    public let locationId: String
    /// The navigation path when the user clicked, which must still be on show for the request to open.
    public let pathAtClick: [Screen]

    public init(requestID: UUID, locationId: String, pathAtClick: [Screen]) {
        self.requestID = requestID
        self.locationId = locationId
        self.pathAtClick = pathAtClick
    }

    /// Resumes only while the request is staged, the popover is shown and the user has not navigated since the click.
    public func resumption(
        landedLocationIDs: Set<String>,
        isStaged: Bool,
        isPopoverShown: Bool,
        currentPath: [Screen]
    ) -> Resumption {
        guard isStaged else { return .drop }
        guard landedLocationIDs.contains(locationId) else { return .wait }
        guard isPopoverShown, currentPath == pathAtClick else { return .drop }
        return .resume
    }
}
