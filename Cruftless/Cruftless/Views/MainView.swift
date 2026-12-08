import CruftlessCore
#if DEBUG
    import CruftlessFixtures
#endif
import SwiftUI

/// The popover root and the owner of the push stack.
public struct MainView: View {
    @Bindable public var model: AppModel
    private let isPreviewFixture: Bool
    @Environment(\.openSettings) private var openSettings

    @Environment(\.accessibilityReduceMotion) private var reduceMotion

    /// The natural height `ReviewView`/`ResultView` last reported through `ContentHeightPreference`.
    @State private var reportedContentHeight: CGFloat = PopoverMetrics.height
    @State private var stripHeight: CGFloat = AgentRequestStrip.minimumHeight
    /// True while the pointer is over the popover, which holds strip height changes.
    @State private var isPointerInside = false
    /// True from a navigation until the strip next syncs, which lets a held height change through.
    @State private var hasPendingUserTransition = false

    public init(model: AppModel, isPreviewFixture: Bool = false) {
        self.model = model
        self.isPreviewFixture = isPreviewFixture
    }

    public var body: some View {
        VStack(spacing: 0) {
            if let shownStrip = model.agentRequests.shownStrip {
                AgentRequestStrip(
                    state: shownStrip,
                    onOpen: model.openStagedAgentRequest,
                    onDismiss: { model.dismissAgentNotice(animation: stripAnimation) }
                )
                    .measuringHeight(into: $stripHeight)
                    .transition(reduceMotion ? .opacity : .move(edge: .top).combined(with: .opacity))
                    .zIndex(1)
            }
            NavigationStack(path: $model.navigationPath) {
                ListView(model: model, onOpenSettings: openSettingsWindow)
                    .popoverScreen()
                    .navigationDestination(for: AppRoute.self, destination: screen)
            }
        }
        .environment(\.openAccessSettings, OpenAccessSettingsAction(handler: openAccessSettingsWindow))
        .frame(width: PopoverMetrics.width, height: resolvedHeight, alignment: .top)
        .onPreferenceChange(ContentHeightPreference.self) { reportedContentHeight = $0 }
        .animation(PopoverMetrics.pushAnimation, value: resolvedHeight)
        .onContinuousHover { phase in
            let isInside = if case .active = phase { true } else { false }
            guard isInside != isPointerInside else { return }
            isPointerInside = isInside
            if !isInside { syncStrip() }
        }
        .onAppear {
            hasPendingUserTransition = true
            syncStrip(animated: false)
        }
        .onChange(of: model.agentStripState) { previous, next in
            announce(from: previous, to: next)
            syncStrip()
        }
        .onChange(of: model.navigationPath) { _, _ in
            hasPendingUserTransition = true
            syncStrip()
        }
        .onChange(of: model.isNavigating) { _, _ in syncStrip() }
        .onDisappear {
            model.popoverDidDisappear()
        }
    }

    private var stripAnimation: Animation {
        reduceMotion ? .easeInOut(duration: 0.2) : .smooth(duration: 0.25)
    }

    /// Moves the strip toward the model's state; a height change runs in a transaction of its own, never inside a push.
    private func syncStrip(animated: Bool = true) {
        let context = AgentRequestStripPresentation.Context(
            isNavigating: model.isNavigating,
            isPointerInside: isPointerInside,
            isUserTransition: hasPendingUserTransition
        )
        model.syncAgentStrip(context, animation: animated ? stripAnimation : nil)
        if !model.isNavigating { hasPendingUserTransition = false }
    }

    /// Tells VoiceOver about a newly staged request or a new notice, once per change.
    private func announce(from previous: AgentRequestStripState?, to next: AgentRequestStripState?) {
        guard model.isPopoverShown, let next, AgentRequestStripPresentation.announces(from: previous, to: next) else { return }
        AccessibilityNotification.Announcement(AgentRequestNoticeCopy.line(for: next, now: .now).accessibilityLabel).post()
    }

    /// The pushed screen for a route.
    private func screen(for route: AppRoute) -> some View {
        destination(for: route).popoverScreen()
    }

    @ViewBuilder
    private func destination(for route: AppRoute) -> some View {
        switch route {
        case let .detail(location):
            DetailScreen(location: location, model: model, backTitle: backTitle(under: route))

        case let .gradleCacheRisk(location, child):
            GradleCacheRiskView(
                location: location,
                child: child,
                model: model,
                backTitle: backTitle(under: route)
            )

        case let .androidTools(child):
            AndroidToolsSetupView(child: child, model: model)

        case let .review(plan, agentRequestID):
            ReviewView(
                plan: plan,
                backTitle: backTitle(under: route),
                runningAppsWarning: model.runningAppsWarning,
                isExecuting: model.isDeleting,
                progress: model.deletionProgress,
                run: model.deletionRun,
                currentFreeBytes: model.reviewFreeSpaceBytes,
                isStopRequested: model.isDeletionStopRequested,
                onConfirm: { await model.executeDeletion(plan: plan, agentRequestID: agentRequestID) },
                onCancel: model.pop,
                onStop: model.stopDeletionAfterCurrentItem,
                onDecline: agentRequestID.map { id in { model.declineAgentRequest(id) } }
            )

        case let .result(result):
            ResultView(
                result: result,
                freeSpaceDelta: model.freeSpaceDelta,
                agentReport: model.agentReportLine(for: result),
                onDone: model.popToRoot
            )

        case let .selectionRisk(location, child):
            selectionScreen(location, screen: .risk(child))

        case let .selectionReview(location):
            selectionScreen(location, screen: .review)

        case let .selectionResult(location):
            selectionScreen(location, screen: .result)
        }
    }

    private func selectionScreen(_ location: TrackedLocation, screen: SelectionScreen) -> some View {
        SelectionFlowScreen(location: location, screen: screen, model: model, isPreviewFixture: isPreviewFixture)
    }

    /// The popover's height; a content-sized screen grows by the strip within the same cap.
    private var resolvedHeight: CGFloat {
        switch model.navigationPath.last {
        case .review, .result, .selectionReview, .selectionResult:
            min(max(reportedContentHeight, PopoverMetrics.contentMinHeight) + shownStripHeight, PopoverMetrics.height)
        case nil, .detail:
            PopoverMetrics.height
        case .gradleCacheRisk, .selectionRisk, .androidTools:
            PopoverMetrics.height
        }
    }

    private var shownStripHeight: CGFloat {
        model.agentRequests.shownStrip == nil ? 0 : stripHeight
    }

    /// Title of the screen below `route`: what its back control returns to.
    private func backTitle(under route: AppRoute) -> String {
        let parent = model.navigationPath.firstIndex(of: route)
            .flatMap { $0 > 0 ? model.navigationPath[$0 - 1] : nil }
        return switch parent {
        case nil: "Overview"
        case let .detail(location): location.title
        case .gradleCacheRisk: "Gradle warning"
        case .androidTools: "Android tools"
        case .review: "Review"
        case .result: "Result"
        case .selectionRisk: "Gradle warning"
        case .selectionReview: "Review"
        case .selectionResult: "Result"
        }
    }

    private func openSettingsWindow() {
        openSettings()
        AppActivation.activate()
    }

    private func openAccessSettingsWindow() {
        model.requestAccessSettings()
        openSettingsWindow()
    }
}

/// Routes a `Detail` push to the presentation that location needs.
private struct DetailScreen: View {
    let location: TrackedLocation
    @Bindable var model: AppModel
    let backTitle: String

    var body: some View {
        if !location.hasDrillDown {
            LocationSummaryDetailView(location: location, model: model, backTitle: backTitle)
        } else {
            switch location.id {
            case LocationCatalog.simulatorDevices.id, LocationCatalog.xctestDevices.id:
                SimulatorsDetailView(location: location, model: model, backTitle: backTitle)
            case LocationCatalog.simulatorRuntimes.id:
                RuntimesDetailView(location: location, model: model, backTitle: backTitle)
            default:
                DetailView(location: location, model: model, backTitle: backTitle)
            }
        }
    }
}

struct ContentHeightPreference: PreferenceKey {
    static let defaultValue: CGFloat = PopoverMetrics.height
    static func reduce(value: inout CGFloat, nextValue: () -> CGFloat) {
        value = nextValue()
    }
}

/// Reports a view's actual rendered height into `height`, without affecting its own layout.
private struct HeightReader: ViewModifier {
    @Binding var height: CGFloat

    func body(content: Content) -> some View {
        content.background {
            GeometryReader { proxy in
                Color.clear
                    .onAppear { height = proxy.size.height }
                    .onChange(of: proxy.size.height) { _, newValue in height = newValue }
            }
        }
    }
}

extension View {
    func measuringHeight(into height: Binding<CGFloat>) -> some View {
        modifier(HeightReader(height: height))
    }

    /// Makes a view a screen in the popover's stack: opaque to the screen it slides over, and without the stack's own chrome.
    func popoverScreen() -> some View {
        background { Rectangle().fill(.ultraThinMaterial) }
            .navigationBarBackButtonHidden(true)
            .toolbarVisibility(.hidden, for: .windowToolbar)
    }
}

#if DEBUG
    #Preview("Popover") {
        MainView(model: AppModel())
    }

    #Preview("Popover: Populated list") {
        MainView(model: .previewPopulated())
    }

    #Preview("Popover: Detail pushed") {
        let model = AppModel.previewDrillDown(
            .children(PreviewFixtures.sampleChildren),
            for: LocationCatalog.derivedData.id
        )
        model.navigationPath = [.detail(LocationCatalog.derivedData)]
        return MainView(model: model)
    }
#endif
