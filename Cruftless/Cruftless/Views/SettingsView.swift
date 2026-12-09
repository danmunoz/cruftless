import CruftlessCore
#if DEBUG
    import CruftlessFixtures
#endif
import SwiftUI

public enum SettingsSection: CaseIterable, Identifiable, Hashable {
    case general
    case access
    case agents
    case support
    case about

    public var id: Self {
        self
    }

    var title: LocalizedStringResource {
        switch self {
        case .general: "General"
        case .access: "Access"
        case .agents: "CLI and Agents"
        case .support: "Support"
        case .about: "About"
        }
    }

    var symbol: String {
        switch self {
        case .general: "gearshape"
        case .access: "hand.raised"
        case .agents: "terminal"
        case .support: "questionmark.circle"
        case .about: "info.circle"
        }
    }
}

public struct SettingsView: View {
    public let settings: SettingsModel
    public let simulatorToolchainResolver: SimulatorToolchainResolver
    public let appModel: AppModel?
    @State private var selection: SettingsSection
    @State private var accessModel: AccessListModel
    @State private var commandLineModel: CommandLineIntegrationModel
    private let discoversToolchainsOnAppear: Bool

    public init(
        settings: SettingsModel,
        simulatorToolchainResolver: SimulatorToolchainResolver = .shared,
        appModel: AppModel? = nil,
        accessModel: AccessListModel? = nil,
        commandLineModel: CommandLineIntegrationModel? = nil,
        initialSection: SettingsSection = .general,
        discoversToolchainsOnAppear: Bool = true
    ) {
        self.settings = settings
        self.simulatorToolchainResolver = simulatorToolchainResolver
        self.appModel = appModel
        self.discoversToolchainsOnAppear = discoversToolchainsOnAppear
        _selection = State(initialValue: initialSection)
        _accessModel = State(initialValue: accessModel ?? appModel?.makeAccessListModel() ?? AccessListModel())
        _commandLineModel = State(initialValue: commandLineModel ?? CommandLineIntegrationModel())
    }

    public var body: some View {
        TabView(selection: $selection) {
            Tab(value: .general) {
                GeneralSettingsPane(settings: settings)
            } label: {
                Label(SettingsSection.general.title, systemImage: SettingsSection.general.symbol)
            }

            Tab(value: .access) {
                AccessSettingsPane(model: accessModel)
            } label: {
                Label(SettingsSection.access.title, systemImage: SettingsSection.access.symbol)
            }

            Tab(value: .agents) {
                CLIAndAgentsSettingsPane(model: commandLineModel)
            } label: {
                Label(SettingsSection.agents.title, systemImage: SettingsSection.agents.symbol)
            }

            Tab(value: .support) {
                SupportSettingsPane(
                    resolver: simulatorToolchainResolver,
                    discoversCandidatesOnAppear: discoversToolchainsOnAppear,
                    model: appModel
                )
            } label: {
                Label(SettingsSection.support.title, systemImage: SettingsSection.support.symbol)
            }

            Tab(value: .about) {
                AboutSettingsPane()
            } label: {
                Label(SettingsSection.about.title, systemImage: SettingsSection.about.symbol)
            }
        }
        .frame(width: SettingsMetrics.paneWidth)
        .onChange(of: settings.requestedSettingsSection, initial: true) { _, requested in
            guard let requested else { return }
            selection = requested
            settings.requestedSettingsSection = nil
        }
    }
}

enum SettingsMetrics {
    /// Matches the width Apple uses for a two-column preferences pane.
    static let paneWidth: CGFloat = 540
}

#if DEBUG
    #Preview("Settings: General") {
        SettingsView(settings: .preview())
    }

    #Preview("Settings: Android selected") {
        SettingsView(settings: .preview(platforms: [.android]))
    }

    #Preview("Settings: Android first") {
        SettingsView(settings: .preview(
            platforms: Set(DevelopmentPlatform.allCases),
            platformSectionOrder: .androidFirst
        ))
    }

    #Preview("Settings: Protected paths") {
        SettingsView(settings: .preview(protectedPaths: SettingsPreviewFixtures.protectedPaths))
    }

    #Preview("Settings: Support") {
        SettingsView(settings: .preview(), initialSection: .support, discoversToolchainsOnAppear: false)
    }

    #Preview("Settings: Access") {
        SettingsView(
            settings: .preview(),
            accessModel: .preview(PreviewFixtures.accessAreasMixed),
            initialSection: .access,
            discoversToolchainsOnAppear: false
        )
    }

    #Preview("Settings: CLI and Agents") {
        SettingsView(
            settings: .preview(),
            commandLineModel: .preview(CommandLineIntegrationPreviewFixtures.fresh),
            initialSection: .agents,
            discoversToolchainsOnAppear: false
        )
    }

    #Preview("Settings: About") {
        SettingsView(settings: .preview(), initialSection: .about)
    }
#endif
