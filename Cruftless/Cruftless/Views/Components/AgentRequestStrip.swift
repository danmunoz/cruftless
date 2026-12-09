import CruftlessCore
import SwiftUI

/// The one-line band above the popover's screens that names a command-line request and what it is waiting on.
struct AgentRequestStrip: View {
    static let minimumHeight: CGFloat = 30

    let state: AgentRequestStripState
    let onOpen: () -> Void
    let onDismiss: () -> Void

    @State private var isHovered = false

    var body: some View {
        TimelineView(.periodic(from: .now, by: 30)) { context in
            content(AgentRequestNoticeCopy.line(for: state, now: context.date))
        }
    }

    private func content(_ line: AgentRequestStripLine) -> some View {
        VStack(spacing: 0) {
            HStack(spacing: 8) {
                HStack(spacing: 8) {
                    Image(systemName: symbol)
                        .font(.system(size: 11, weight: .medium))
                        .foregroundStyle(tint)
                        .frame(width: 14)
                    text(line)
                        .frame(maxWidth: .infinity, alignment: .leading)
                }
                .contentShape(.rect)
                .onTapGesture { if isOpenable { onOpen() } }
                trailing
            }
            .font(.system(size: 12))
            .padding(.horizontal, 12)
            .padding(.vertical, state.isNotice ? 6 : 0)
            .frame(minHeight: Self.minimumHeight)
            .background { band }
            Hairline()
        }
        .onHover { isHovered = $0 }
        .animation(.snappy(duration: 0.16), value: isHovered)
        .help(line.accessibilityLabel)
        .accessibilityElement(children: .ignore)
        .accessibilityLabel(line.accessibilityLabel)
        .modifier(StripActions(isOpenable: isOpenable, isNotice: state.isNotice, onOpen: onOpen, onDismiss: onDismiss))
    }

    @ViewBuilder
    private func text(_ line: AgentRequestStripLine) -> some View {
        if state.isNotice {
            Text(line.leading)
                .foregroundStyle(.primary)
                .lineLimit(4)
                .fixedSize(horizontal: false, vertical: true)
        } else {
            HStack(spacing: 4) {
                Text(line.leading)
                    .fontWeight(.medium)
                    .lineLimit(1)
                    .truncationMode(.tail)
                if !line.trailing.isEmpty {
                    Text(line.trailing)
                        .foregroundStyle(.secondary)
                        .monospacedDigit()
                        .lineLimit(1)
                        .fixedSize()
                        .layoutPriority(1)
                }
            }
        }
    }

    @ViewBuilder
    private var trailing: some View {
        switch state {
        case .staged:
            Button(AgentRequestNoticeCopy.openAction, action: onOpen)
                .font(.system(size: 12, weight: .medium))
                .buttonStyle(.glass)
                .controlSize(.small)
                .tint(.accentColor)
        case .waitingOnScan:
            ProgressView()
                .controlSize(.small)
        case .notice:
            Button(action: onDismiss) {
                Image(systemName: "xmark")
                    .font(.system(size: 9, weight: .semibold))
                    .foregroundStyle(.secondary)
                    .frame(width: 18, height: 18)
                    .contentShape(.rect)
            }
            .buttonStyle(.plain)
            .help("Dismiss")
            .accessibilityLabel("Dismiss")
        case .underReview, .executing:
            EmptyView()
        }
    }

    private var band: some View {
        ZStack {
            Rectangle().fill(.ultraThinMaterial)
            Rectangle().fill(tint.opacity(0.12))
            Rectangle().fill(.quaternary.opacity(isOpenable && isHovered ? 1 : 0))
        }
    }

    private var isOpenable: Bool {
        if case .staged = state { return true }
        return false
    }

    private var symbol: String {
        switch state {
        case .staged, .waitingOnScan, .underReview: "terminal"
        case .executing: "clock"
        case .notice: "exclamationmark.triangle.fill"
        }
    }

    private var tint: Color {
        state.isNotice ? DesignTokens.tierColor(for: .judgment) : .accentColor
    }
}

/// The strip's VoiceOver actions: Open on a staged request, Dismiss on a notice.
private struct StripActions: ViewModifier {
    let isOpenable: Bool
    let isNotice: Bool
    let onOpen: () -> Void
    let onDismiss: () -> Void

    func body(content: Content) -> some View {
        if isOpenable {
            content.accessibilityAction(named: AgentRequestNoticeCopy.openAction, onOpen)
        } else if isNotice {
            content.accessibilityAction(named: "Dismiss", onDismiss)
        } else {
            content
        }
    }
}

#if DEBUG
    #Preview("Request strip: every state") {
        VStack(spacing: 0) {
            ForEach(AgentRequestPreviewFixtures.stripGallery, id: \.title) { entry in
                AgentRequestStrip(state: entry.state, onOpen: {}, onDismiss: {})
            }
            Spacer()
        }
        .frame(width: PopoverMetrics.width, height: 360)
    }

    #Preview("Request strip: long requester") {
        AgentRequestStrip(state: AgentRequestPreviewFixtures.longRequesterStrip, onOpen: {}, onDismiss: {})
            .frame(width: PopoverMetrics.width)
    }
#endif
