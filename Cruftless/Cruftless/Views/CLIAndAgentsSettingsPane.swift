import AppKit
import CruftlessCore
import SwiftUI

/// Installs the `cruftless` command and the agent skill as links into the app, only when the user clicks.
public struct CLIAndAgentsSettingsPane: View {
    let model: CommandLineIntegrationModel

    public var body: some View {
        Form {
            if let issue = model.status.appIssue {
                Section {
                    SettingsErrorRow(message: issue.localizedDescription)
                }
            }

            Section {
                CommandLineToolRow(
                    status: model.status.tool,
                    canInstall: model.status.appIssue == nil,
                    install: model.installTool,
                    remove: model.removeTool
                )
                SettingsErrorRow(message: model.toolError)
                if model.status.tool.mayNeedPathSetup {
                    PathSetupRow()
                }
            } header: {
                Text("Command-Line Tool")
            } footer: {
                Text(
                    "Coding agents use the cruftless command to see what Cruftless found and to ask for a cleanup. "
                        + "Nothing is deleted until you approve it in Review."
                )
            }

            Section {
                ForEach(AgentSkillHost.allCases) { host in
                    AgentSkillRow(
                        host: host,
                        status: model.skillStatus(for: host),
                        error: model.skillErrors[host],
                        canInstall: model.status.appIssue == nil,
                        install: { model.installSkill(for: host) },
                        remove: { model.removeSkill(for: host) }
                    )
                }
                if model.skillNeedsTool {
                    SettingsNoticeRow(message: "The skill tells agents to run cruftless, so install the command-line tool too.")
                }
            } header: {
                Text("Agent Skill")
            } footer: {
                Text(
                    "The skill teaches an agent when and how to use cruftless. Installing it adds a link in the tool's "
                        + "skills folder, so the skill stays inside Cruftless and updates with it."
                )
            }
        }
        .formStyle(.grouped)
        .onAppear(perform: model.refresh)
        .onReceive(NotificationCenter.default.publisher(for: NSApplication.didBecomeActiveNotification)) { _ in
            model.refresh()
        }
        .settingsPaneSizing(estimate: 520, cap: 800)
    }
}

private struct CommandLineToolRow: View {
    let status: CommandLineToolStatus
    let canInstall: Bool
    let install: () -> Void
    let remove: () -> Void

    var body: some View {
        VStack(alignment: .leading, spacing: 6) {
            Text(title)
                .font(.headline)
            Text(detail)
                .foregroundStyle(.secondary)
                .fixedSize(horizontal: false, vertical: true)
            Text(status.link.path)
                .font(.callout.monospaced())
                .foregroundStyle(.secondary)
                .textSelection(.enabled)
            buttons
                .padding(.top, 4)
        }
        .padding(.vertical, 4)
    }

    @ViewBuilder private var buttons: some View {
        switch status {
        case .notInstalled:
            Button("Install", action: install)
                .disabled(!canInstall)
        case .installed, .otherCopy:
            HStack {
                Button("Reinstall", action: install)
                    .disabled(!canInstall)
                Button("Remove", action: remove)
            }
        case .managedByHomebrew, .occupied:
            EmptyView()
        }
    }

    private var title: String {
        switch status {
        case .notInstalled: "Not Installed"
        case .installed: "Installed"
        case .otherCopy: "Installed for Another Copy"
        case .managedByHomebrew: "Installed by Homebrew"
        case .occupied: "Name Already in Use"
        }
    }

    private var detail: String {
        switch status {
        case .notInstalled:
            "Install adds this link to the cruftless command inside this app."
        case .installed:
            "Cruftless added this link. It keeps working when the app updates."
        case let .otherCopy(_, appPath):
            "The link points to the copy of Cruftless at \(appPath). Reinstall points it at this copy."
        case .managedByHomebrew:
            "Homebrew linked it when it installed Cruftless, and updates or removes it with the app."
        case .occupied:
            "Something Cruftless did not create is already at this path. Move it away yourself to install the tool."
        }
    }
}

private struct PathSetupRow: View {
    static let command = #"export PATH="$HOME/.local/bin:$PATH""#
    @State private var didCopy = false

    var body: some View {
        VStack(alignment: .leading, spacing: 6) {
            SettingsNoticeRow(message: "If your shell cannot find cruftless, add ~/.local/bin to your PATH in ~/.zshrc:")
            HStack {
                Text(Self.command)
                    .font(.callout.monospaced())
                    .textSelection(.enabled)
                Spacer()
                Button(didCopy ? "Copied" : "Copy") {
                    NSPasteboard.general.clearContents()
                    NSPasteboard.general.setString(Self.command, forType: .string)
                    didCopy = true
                }
            }
        }
    }
}

private struct AgentSkillRow: View {
    let host: AgentSkillHost
    let status: AgentSkillStatus
    let error: String?
    let canInstall: Bool
    let install: () -> Void
    let remove: () -> Void

    var body: some View {
        VStack(alignment: .leading, spacing: 6) {
            HStack(alignment: .firstTextBaseline, spacing: 12) {
                VStack(alignment: .leading, spacing: 2) {
                    HStack(alignment: .firstTextBaseline, spacing: 6) {
                        Text(host.title)
                            .font(.headline)
                        if status == .hostNotFound {
                            Text("Not Found")
                                .foregroundStyle(.secondary)
                        }
                    }
                    Text(detail)
                        .foregroundStyle(.secondary)
                        .fixedSize(horizontal: false, vertical: true)
                }
                .opacity(status == .hostNotFound ? 0.6 : 1)
                Spacer(minLength: 8)
                buttons
            }
            SettingsErrorRow(message: error)
        }
        .padding(.vertical, 2)
    }

    @ViewBuilder private var buttons: some View {
        switch status {
        case .notInstalled:
            Button("Install", action: install)
                .disabled(!canInstall)
        case .installed:
            Button("Uninstall", action: remove)
        case .otherCopy:
            HStack {
                Button("Reinstall", action: install)
                    .disabled(!canInstall)
                Button("Uninstall", action: remove)
            }
        case .hostNotFound, .occupied:
            EmptyView()
        }
    }

    private var detail: String {
        let folder = host.displaySkillsFolder
        return switch status {
        case .hostNotFound: "Set up \(host.title) first, then come back here to install the skill."
        case .notInstalled: "Adds a link to the Cruftless skill in \(folder)."
        case .installed: "The Cruftless skill is linked in \(folder)."
        case let .otherCopy(appPath): "Linked to the copy of Cruftless at \(appPath). Reinstall links this copy."
        case let .occupied(link): "\(link.path) already exists and was not created by Cruftless."
        }
    }
}

#if DEBUG
    private typealias Fixtures = CommandLineIntegrationPreviewFixtures

    #Preview("CLI and Agents: Fresh") {
        CLIAndAgentsSettingsPane(model: .preview(Fixtures.fresh))
    }

    #Preview("CLI and Agents: Installed") {
        CLIAndAgentsSettingsPane(model: .preview(Fixtures.installed))
    }

    #Preview("CLI and Agents: Homebrew") {
        CLIAndAgentsSettingsPane(model: .preview(Fixtures.homebrew))
    }

    #Preview("CLI and Agents: ~/.local/bin") {
        CLIAndAgentsSettingsPane(model: .preview(Fixtures.userBinNeedsPath))
    }

    #Preview("CLI and Agents: Needs attention") {
        CLIAndAgentsSettingsPane(model: .preview(Fixtures.needsAttention))
    }

    #Preview("CLI and Agents: Skill without tool") {
        CLIAndAgentsSettingsPane(model: .preview(Fixtures.skillWithoutTool))
    }

    #Preview("CLI and Agents: Disk image") {
        CLIAndAgentsSettingsPane(model: .preview(Fixtures.runningFromDiskImage))
    }

    #Preview("CLI and Agents: Error") {
        CLIAndAgentsSettingsPane(model: .preview(
            Fixtures.fresh,
            toolError: Fixtures.permissionError,
            skillErrors: [.claudeCode: Fixtures.permissionError]
        ))
    }
#endif
