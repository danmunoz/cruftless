import Foundation

/// One strip line: a leading part that truncates first, a trailing part that stays whole, and the sentence VoiceOver reads.
public struct AgentRequestStripLine: Sendable, Equatable {
    public let leading: String
    public let trailing: String
    public let accessibilityLabel: String

    public init(leading: String, trailing: String, accessibilityLabel: String) {
        self.leading = leading
        self.trailing = trailing
        self.accessibilityLabel = accessibilityLabel
    }
}

/// The popover's copy for command-line requests: the strip, its notices and the Result report line.
public enum AgentRequestNoticeCopy {
    public static let openAction = "Open"
    public static let declineAction = "Decline"
    public static let declineHelp = "Declines this request without deleting anything."
    public static let waitingOnScan = "Opens when the scan finishes"

    /// The strip's line for `state`, with ages measured against `now`.
    public static func line(for state: AgentRequestStripState, now: Date) -> AgentRequestStripLine {
        switch state {
        case let .staged(summary):
            return AgentRequestStripLine(
                leading: summary.requester.text,
                trailing: "· \(items(summary.itemCount)) · \(ByteFormatter.format(summary.freeableBytes))",
                accessibilityLabel: "\(askSentence(summary))."
            )
        case let .waitingOnScan(summary):
            return AgentRequestStripLine(
                leading: summary.requester.text,
                trailing: "· \(waitingOnScan)",
                accessibilityLabel: "\(askSentence(summary)). \(waitingOnScan)."
            )
        case let .underReview(requester, requestedAt):
            let age = requestedAt.map { relativeAge(since: $0, now: now) }
            let leading = "Requested by \(requester.text)"
            return AgentRequestStripLine(
                leading: leading,
                trailing: age.map { "· \($0)" } ?? "",
                accessibilityLabel: age.map { "\(leading), \($0)." } ?? "\(leading)."
            )
        case let .executing(requester):
            let leading = "Deleting for \(requester.text)"
            return AgentRequestStripLine(leading: leading, trailing: "", accessibilityLabel: "\(leading).")
        case let .notice(_, notice):
            return AgentRequestStripLine(leading: notice.copy, trailing: "", accessibilityLabel: notice.copy)
        }
    }

    /// A notice's sentence.
    public static func notice(_ notice: AgentRequestNotice) -> String {
        switch notice {
        case let .withdrawn(requester):
            "Request from \(requester.text) was withdrawn."
        case let .expired(requester):
            "Request from \(requester.text) expired."
        case let .couldNotApply(requester, reason):
            "Couldn't open the request from \(requester.text). \(reason)"
        case let .blocked(reason):
            reason
        }
    }

    /// The Result screen's line saying what the requester was told; items the user added are a count and bytes only.
    public static func report(to requester: AgentRequesterLabel, _ outcome: AgentRequestOutcome) -> String {
        let deleted = outcome.items.count(where: \.status.isSuccess)
        let requested = outcome.items.count
        var line = "Reported to \(requester.text): \(deleted) of \(requested) requested \(noun(requested)) deleted."
        let removed = outcome.items.count { $0.status == .removedByUser }
        if removed > 0 {
            line += " You left out \(removed)."
        }
        if outcome.userAdded != .none {
            line += " You added \(items(outcome.userAdded.count)), \(ByteFormatter.format(outcome.userAdded.freedBytes))."
        }
        return line
    }

    /// "just now", "4 min ago" or "2 hr ago".
    public static func relativeAge(since date: Date, now: Date) -> String {
        let seconds = max(0, now.timeIntervalSince(date))
        if seconds < 60 { return "just now" }
        if seconds < 3600 { return "\(Int(seconds / 60)) min ago" }
        return "\(Int(seconds / 3600)) hr ago"
    }

    private static func askSentence(_ summary: AgentRequestStripSummary) -> String {
        "Cleanup request: \(summary.requester.text) asks to clear \(items(summary.itemCount)) in \(summary.locationTitle), "
            + ByteFormatter.format(summary.freeableBytes)
    }

    private static func items(_ count: Int) -> String {
        "\(count) \(noun(count))"
    }

    private static func noun(_ count: Int) -> String {
        count == 1 ? "item" : "items"
    }
}
