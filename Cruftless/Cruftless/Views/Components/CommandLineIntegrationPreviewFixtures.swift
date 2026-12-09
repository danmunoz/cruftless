#if DEBUG
    import CruftlessCore
    import Foundation

    /// An integration that reports a fixed status and changes nothing.
    struct PreviewCommandLineIntegration: CommandLineIntegrating {
        let fixed: CommandLineIntegrationStatus

        func status() -> CommandLineIntegrationStatus {
            fixed
        }

        func installTool() throws {}
        func removeTool() throws {}
        func installSkill(for _: AgentSkillHost) throws {}
        func removeSkill(for _: AgentSkillHost) throws {}
    }

    /// Link states for the CLI and Agents settings previews.
    enum CommandLineIntegrationPreviewFixtures {
        static let homebrewBin = URL(fileURLWithPath: "/opt/homebrew/bin/cruftless")
        static let userBin = URL(fileURLWithPath: "/Users/dev/.local/bin/cruftless")
        static let oldCopy = "/Users/dev/Downloads/Cruftless.app"

        static let fresh = CommandLineIntegrationStatus(
            appIssue: nil,
            tool: .notInstalled(installsTo: homebrewBin),
            skills: [.claudeCode: .notInstalled, .codex: .hostNotFound]
        )

        static let installed = CommandLineIntegrationStatus(
            appIssue: nil,
            tool: .installed(link: homebrewBin),
            skills: [.claudeCode: .installed, .codex: .installed]
        )

        static let homebrew = CommandLineIntegrationStatus(
            appIssue: nil,
            tool: .managedByHomebrew(link: homebrewBin),
            skills: [.claudeCode: .installed, .codex: .notInstalled]
        )

        static let userBinNeedsPath = CommandLineIntegrationStatus(
            appIssue: nil,
            tool: .installed(link: userBin),
            skills: [.claudeCode: .installed, .codex: .notInstalled]
        )

        static let needsAttention = CommandLineIntegrationStatus(
            appIssue: nil,
            tool: .otherCopy(link: homebrewBin, appPath: oldCopy),
            skills: [
                .claudeCode: .otherCopy(appPath: oldCopy),
                .codex: .occupied(link: URL(fileURLWithPath: "/Users/dev/.codex/skills/cruftless-xcode-android-cleanup"))
            ]
        )

        static let skillWithoutTool = CommandLineIntegrationStatus(
            appIssue: nil,
            tool: .occupied(link: homebrewBin),
            skills: [.claudeCode: .installed, .codex: .hostNotFound]
        )

        static let runningFromDiskImage = CommandLineIntegrationStatus(
            appIssue: .appNeedsMove(appPath: "/Volumes/Cruftless/Cruftless.app"),
            tool: .notInstalled(installsTo: homebrewBin),
            skills: [.claudeCode: .notInstalled, .codex: .notInstalled]
        )

        static let permissionError = BundleLinkError.system(
            action: "create",
            path: "/usr/local/bin/cruftless",
            message: "Permission denied"
        ).localizedDescription
    }
#endif
