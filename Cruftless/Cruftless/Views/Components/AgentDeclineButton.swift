import CruftlessCore
import SwiftUI

/// Declines the request a screen belongs to from the footer's leading slot; it deletes nothing, so it is never destructive.
struct AgentDeclineButton: View {
    let action: () -> Void

    var body: some View {
        Button(AgentRequestNoticeCopy.declineAction, action: action)
            .buttonStyle(.glass)
            .controlSize(.large)
            .help(AgentRequestNoticeCopy.declineHelp)
            .accessibilityHint(AgentRequestNoticeCopy.declineHelp)
            .accessibilityIdentifier("agent-request.decline")
    }
}

#if DEBUG
    #Preview("Decline button") {
        PopoverFooter {
            HStack(spacing: 10) {
                AgentDeclineButton {}
                Spacer(minLength: 8)
                Button("Review Selection") {}
                    .buttonStyle(.glassProminent)
                    .controlSize(.large)
            }
        }
        .frame(width: PopoverMetrics.width)
    }
#endif
