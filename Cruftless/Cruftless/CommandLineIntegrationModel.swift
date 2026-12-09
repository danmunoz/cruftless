import CruftlessCore
import Foundation
import Observation

/// Drives the CLI and Agents settings pane: reads the link states and installs or removes a link on a click.
@MainActor
@Observable
public final class CommandLineIntegrationModel {
    private let integration: any CommandLineIntegrating
    private(set) var status: CommandLineIntegrationStatus
    private(set) var toolError: String?
    private(set) var skillErrors: [AgentSkillHost: String] = [:]

    public init(integration: any CommandLineIntegrating = CommandLineIntegration()) {
        self.integration = integration
        status = integration.status()
    }

    /// Re-reads every link, picking up changes made outside the app.
    func refresh() {
        status = integration.status()
    }

    func installTool() {
        toolError = perform(integration.installTool)
    }

    func removeTool() {
        toolError = perform(integration.removeTool)
    }

    func installSkill(for host: AgentSkillHost) {
        skillErrors[host] = perform { try integration.installSkill(for: host) }
    }

    func removeSkill(for host: AgentSkillHost) {
        skillErrors[host] = perform { try integration.removeSkill(for: host) }
    }

    func skillStatus(for host: AgentSkillHost) -> AgentSkillStatus {
        status.skills[host] ?? .hostNotFound
    }

    /// Whether any skill link is in place while the tool it describes is not on the `PATH`.
    var skillNeedsTool: Bool {
        let hasSkill = status.skills.values.contains { $0 == .installed }
        switch status.tool {
        case .installed, .managedByHomebrew: return false
        case .notInstalled, .otherCopy, .occupied: return hasSkill
        }
    }

    /// Runs one change, then re-reads the states; returns the error copy when it failed.
    private func perform(_ change: () throws -> Void) -> String? {
        defer { refresh() }
        do {
            try change()
            return nil
        } catch {
            return error.localizedDescription
        }
    }
}

#if DEBUG
    extension CommandLineIntegrationModel {
        static func preview(
            _ status: CommandLineIntegrationStatus,
            toolError: String? = nil,
            skillErrors: [AgentSkillHost: String] = [:]
        ) -> CommandLineIntegrationModel {
            let model = CommandLineIntegrationModel(integration: PreviewCommandLineIntegration(fixed: status))
            model.toolError = toolError
            model.skillErrors = skillErrors
            return model
        }
    }
#endif
