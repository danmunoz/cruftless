import Foundation

/// When an open request will let another one in, as the busy refusal tells a second requester.
public enum AgentRequestWait: Sendable, Hashable {
    /// The open request expires, or leaves an unattended review, in about this many minutes.
    case expiresInMinutes(Int)
    /// Someone has the request open in the popover now.
    case reviewingNow
    /// The request's cleanup is running now.
    case running
    /// Other requests are waiting, in arrival order, to be taken before this one.
    case queued(ahead: Int)

    /// The wait for a deadline `interval` seconds away, in whole minutes rounded up and never under one.
    public static func expiring(in interval: TimeInterval) -> AgentRequestWait {
        .expiresInMinutes(max(1, Int((interval / 60).rounded(.up))))
    }

    /// The busy refusal's copy, which never names the other requester.
    public var copy: String {
        switch self {
        case let .expiresInMinutes(minutes):
            "Another cleanup request is waiting in Cruftless. It expires in about \(minutes) minute\(minutes == 1 ? "" : "s")."
        case .reviewingNow:
            "Another cleanup request is being reviewed in Cruftless now. Try again once it is resolved."
        case .running:
            "Another cleanup request is running in Cruftless now. Try again once it finishes."
        case let .queued(ahead):
            ahead == 1
                ? "Another cleanup request is waiting for Cruftless ahead of this one. Try again later."
                : "\(ahead) other cleanup requests are waiting for Cruftless ahead of this one. Try again later."
        }
    }
}
