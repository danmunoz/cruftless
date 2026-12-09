import AppKit
import CruftlessAgentBridge
import CruftlessAgentProtocol
import CruftlessCore
#if DEBUG
    import CruftlessFixtures
#endif
import SwiftUI

/// Owns the model and starts the work that must not wait for the popover.
@MainActor
final class AppDelegate: NSObject, NSApplicationDelegate {
    let model = AppModel()
    /// The command-line socket server, which only stages and inspects requests.
    let agentServer = AgentServerController()
    private(set) lazy var welcome = WelcomeModel(settings: model.settings, hasSavedInventory: model.hasSavedInventory)
    /// The access list the welcome shows, which is also the one Settings shows under Access.
    private(set) lazy var accessList: AccessListModel = {
        #if DEBUG
            if UserDefaults.standard.bool(forKey: DebugLaunch.accessFixture) {
                return .preview(PreviewFixtures.accessAreasMixed)
            }
        #endif
        return model.makeAccessListModel()
    }()

    func applicationDidFinishLaunching(_: Notification) {
        DockIconController.shared.start()
        if welcome.isPending {
            model.isWelcomePending = true
            welcome.onFinish = { [model] in model.welcomeDidFinish() }
        }
        startAgentServer()
        model.startAtLaunch()
    }

    func applicationWillTerminate(_: Notification) {
        agentServer.stop()
    }

    /// Binds the command-line socket before the first scan is scheduled; a failed start is logged and the app runs without it.
    private func startAgentServer() {
        #if DEBUG
            let variant = AgentSocketVariant.debug
        #else
            let variant = AgentSocketVariant.release
        #endif
        agentServer.start(
            host: model,
            variant: variant,
            appVersion: CruftlessVersion.shortVersion(),
            ownBundlePath: Bundle.main.bundlePath
        )
    }

    /// Keeps a reopen from Finder or Spotlight from presenting the welcome again once it is done.
    func applicationShouldHandleReopen(_: NSApplication, hasVisibleWindows _: Bool) -> Bool {
        welcome.isPending
    }
}

struct CruftlessApp: App {
    @NSApplicationDelegateAdaptor(AppDelegate.self) private var appDelegate

    private var model: AppModel { appDelegate.model }

    var body: some Scene {
        MenuBarExtra {
            MainView(model: model)
                .onAppear {
                    AppActivation.bringOpenWindowsForward()
                    model.popoverDidAppear()
                }
        } label: {
            MenuBarLabel(model: model)
        }
        .menuBarExtraStyle(.window)

        Window("Welcome to Cruftless", id: WelcomeWindow.id) {
            WelcomeView(model: appDelegate.welcome, accessList: appDelegate.accessList, app: appDelegate.model)
        }
        .defaultLaunchBehavior(appDelegate.welcome.isPending ? .presented : .suppressed)
        .restorationBehavior(.disabled)
        .windowResizability(.contentSize)
        .windowStyle(.hiddenTitleBar)

        Settings {
            SettingsView(
                settings: model.settings,
                simulatorToolchainResolver: .shared,
                appModel: model,
                accessModel: appDelegate.accessList
            )
        }
        .windowResizability(.contentSize)
    }
}

/// Reads the request badge inside a view body, so the status item redraws when it changes.
private struct MenuBarLabel: View {
    let model: AppModel

    var body: some View {
        MenuBarGlyph(badge: model.agentRequestBadge)
    }
}
