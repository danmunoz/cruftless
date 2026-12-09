import Foundation

/// When the strip on screen moves to the model's state, so content never shifts under the pointer.
public enum AgentRequestStripPresentation {
    /// The strip's height class: absent, one line, or a notice that may wrap.
    public enum Layout: Sendable, Equatable {
        case none
        case line
        case notice
    }

    /// What to do with the strip on screen.
    public enum Decision: Sendable, Equatable {
        /// It already shows the model's state.
        case keep
        /// Swap the content in place; the strip's height does not change.
        case apply
        /// Change the strip's height in an animation of its own.
        case applyAnimated
        /// Wait for the push to settle, or for the pointer to leave the popover.
        case hold
    }

    public struct Context: Sendable, Equatable {
        public var isNavigating = false
        public var isPointerInside = false
        /// True when the popover just opened or the user navigated, which may move content under the pointer.
        public var isUserTransition = false

        public init(isNavigating: Bool = false, isPointerInside: Bool = false, isUserTransition: Bool = false) {
            self.isNavigating = isNavigating
            self.isPointerInside = isPointerInside
            self.isUserTransition = isUserTransition
        }
    }

    public static func layout(of state: AgentRequestStripState?) -> Layout {
        switch state {
        case nil: .none
        case .notice: .notice
        case .staged, .waitingOnScan, .underReview, .executing: .line
        }
    }

    /// Holds height changes while a push runs or the pointer is inside, unless the user's own transition is moving content anyway.
    public static func decide(
        shown: AgentRequestStripState?,
        next: AgentRequestStripState?,
        in context: Context
    ) -> Decision {
        guard shown != next else { return .keep }
        if layout(of: shown) == layout(of: next) { return .apply }
        if context.isNavigating { return .hold }
        if context.isPointerInside, !context.isUserTransition { return .hold }
        return .applyAnimated
    }

    /// Whether VoiceOver announces `next`: a request that just became staged, or a notice not shown before.
    public static func announces(from previous: AgentRequestStripState?, to next: AgentRequestStripState?) -> Bool {
        switch next {
        case .staged:
            if case .staged = previous { return false }
            return true
        case let .notice(id, notice):
            if case let .notice(previousID, previousNotice) = previous {
                return previousID != id || previousNotice != notice
            }
            return true
        case nil, .waitingOnScan, .underReview, .executing:
            return false
        }
    }
}
