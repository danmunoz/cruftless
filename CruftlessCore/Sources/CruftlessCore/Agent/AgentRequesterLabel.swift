import Foundation

/// Who sent a request, as the popover names it: a hint read from the process tree, never an identity.
public struct AgentRequesterLabel: Sendable, Hashable {
    /// The longest label the popover shows.
    public static let maximumLength = 40
    /// Shown when the process tree names nothing usable.
    public static let unknown = AgentRequesterLabel(validated: "a command-line tool")

    /// The label as it reads mid-sentence, such as "claude via Claude Code"; copy never starts a sentence with it.
    public let text: String

    /// Keeps ASCII letters, digits, spaces and `-_()`, collapses spaces and caps the length; empty input reads as `unknown`.
    public init(_ raw: String?) {
        let kept = String(String.UnicodeScalarView((raw ?? "").unicodeScalars.filter(Self.isAllowed)))
        let collapsed = kept.split(separator: " ").joined(separator: " ")
        let capped = String(collapsed.prefix(Self.maximumLength)).trimmingCharacters(in: .whitespaces)
        text = capped.isEmpty ? Self.unknown.text : capped
    }

    private init(validated text: String) {
        self.text = text
    }

    private static func isAllowed(_ scalar: Unicode.Scalar) -> Bool {
        switch scalar {
        case "a" ... "z", "A" ... "Z", "0" ... "9", " ", "-", "_", "(", ")": true
        default: false
        }
    }
}
