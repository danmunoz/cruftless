@testable import CruftlessCore
import Foundation
import Testing

/// A scratch home, Homebrew prefix and two app copies, each with the files a link points at.
private struct LinkFixture {
    let root: URL
    let home: URL
    let homebrew: URL
    let app: URL
    let otherApp: URL

    init(homebrewBin: Bool = true, hosts: [AgentSkillHost] = AgentSkillHost.allCases) throws {
        root = URL(fileURLWithPath: PathNormalizer.normalize(
            FileManager.default.temporaryDirectory.appendingPathComponent("links-\(UUID().uuidString)").path
        ))
        home = root.appendingPathComponent("home")
        homebrew = root.appendingPathComponent("homebrew")
        app = root.appendingPathComponent("Applications/Cruftless.app")
        otherApp = root.appendingPathComponent("Downloads/Cruftless.app")
        let manager = FileManager.default
        for copy in [app, otherApp] {
            try manager.createDirectory(at: copy.appendingPathComponent("Contents/Helpers"), withIntermediateDirectories: true)
            try Data().write(to: copy.appendingPathComponent(CommandLineIntegration.toolBundlePath))
            try manager.createDirectory(
                at: copy.appendingPathComponent(CommandLineIntegration.skillBundlePath),
                withIntermediateDirectories: true
            )
        }
        try manager.createDirectory(at: home, withIntermediateDirectories: true)
        for host in hosts {
            try manager.createDirectory(at: home.appendingPathComponent(host.configFolder), withIntermediateDirectories: true)
        }
        if homebrewBin {
            try manager.createDirectory(at: homebrew.appendingPathComponent("bin"), withIntermediateDirectories: true)
        }
    }

    var integration: CommandLineIntegration {
        CommandLineIntegration(app: app, home: home, homebrewPrefixes: [homebrew])
    }

    var toolLinkPath: String {
        homebrew.appendingPathComponent("bin/cruftless").path
    }

    func skillLinkPath(_ host: AgentSkillHost) -> String {
        home.appendingPathComponent("\(host.configFolder)/skills/cruftless-xcode-android-cleanup").path
    }

    func destination(_ path: String) throws -> String {
        try FileManager.default.destinationOfSymbolicLink(atPath: path)
    }

    func remove() {
        TestFileSystem.removeDirectoryRecursively(at: root)
    }
}

@Suite("Command-line tool and skill links")
struct CommandLineIntegrationTests {
    @Test("Nothing is installed until asked, and Install links the tool into the Homebrew bin")
    func installTool() throws {
        let fixture = try LinkFixture()
        defer { fixture.remove() }
        let integration = fixture.integration
        #expect(integration.status().tool == .notInstalled(installsTo: URL(fileURLWithPath: fixture.toolLinkPath)))
        #expect(!FileManager.default.fileExists(atPath: fixture.toolLinkPath))

        try integration.installTool()

        #expect(try fixture.destination(fixture.toolLinkPath) == fixture.app.path + "/Contents/Helpers/cruftless")
        #expect(integration.status().tool == .installed(link: URL(fileURLWithPath: fixture.toolLinkPath)))
    }

    @Test("Without a writable Homebrew bin the tool goes to ~/.local/bin, which may need PATH setup")
    func userBinFallback() throws {
        let fixture = try LinkFixture(homebrewBin: false)
        defer { fixture.remove() }
        let integration = fixture.integration

        try integration.installTool()

        let link = fixture.home.appendingPathComponent(".local/bin/cruftless")
        #expect(integration.status().tool == .installed(link: link))
        #expect(integration.status().tool.mayNeedPathSetup)
    }

    @Test("Reinstall repoints a link to another copy at this one; Remove deletes only the link")
    func reinstallAndRemove() throws {
        let fixture = try LinkFixture()
        defer { fixture.remove() }
        try FileManager.default.createSymbolicLink(
            atPath: fixture.toolLinkPath,
            withDestinationPath: fixture.otherApp.path + "/Contents/Helpers/cruftless"
        )
        let integration = fixture.integration
        #expect(integration.status().tool == .otherCopy(link: URL(fileURLWithPath: fixture.toolLinkPath), appPath: fixture.otherApp.path))

        try integration.installTool()
        #expect(try fixture.destination(fixture.toolLinkPath) == fixture.app.path + "/Contents/Helpers/cruftless")

        try integration.removeTool()
        #expect((try? fixture.destination(fixture.toolLinkPath)) == nil)
        #expect(FileManager.default.fileExists(atPath: fixture.app.appendingPathComponent(CommandLineIntegration.toolBundlePath).path))
        let leftovers = try FileManager.default.contentsOfDirectory(atPath: fixture.homebrew.appendingPathComponent("bin").path)
        #expect(leftovers.isEmpty)
    }

    @Test("A file or a foreign link at the tool's path is never replaced or removed", arguments: [true, false])
    func occupiedTool(foreignLink: Bool) throws {
        let fixture = try LinkFixture()
        defer { fixture.remove() }
        if foreignLink {
            try FileManager.default.createSymbolicLink(atPath: fixture.toolLinkPath, withDestinationPath: "/usr/bin/true")
        } else {
            try Data("#!/bin/sh\n".utf8).write(to: URL(fileURLWithPath: fixture.toolLinkPath))
        }
        let integration = fixture.integration
        #expect(integration.status().tool == .occupied(link: URL(fileURLWithPath: fixture.toolLinkPath)))

        #expect(throws: BundleLinkError.occupied(path: fixture.toolLinkPath)) { try integration.installTool() }
        #expect(throws: BundleLinkError.occupied(path: fixture.toolLinkPath)) { try integration.removeTool() }
        #expect(FileManager.default.fileExists(atPath: fixture.toolLinkPath) || foreignLink)
        if foreignLink { #expect(try fixture.destination(fixture.toolLinkPath) == "/usr/bin/true") }
    }

    @Test("A link Homebrew's cask made is reported as Homebrew's and left alone")
    func homebrewManaged() throws {
        let fixture = try LinkFixture()
        defer { fixture.remove() }
        try FileManager.default.createDirectory(
            at: fixture.homebrew.appendingPathComponent("Caskroom/cruftless"),
            withIntermediateDirectories: true
        )
        try FileManager.default.createSymbolicLink(
            atPath: fixture.toolLinkPath,
            withDestinationPath: fixture.app.path + "/Contents/Helpers/cruftless"
        )
        let integration = fixture.integration
        #expect(integration.status().tool == .managedByHomebrew(link: URL(fileURLWithPath: fixture.toolLinkPath)))

        try integration.removeTool()
        #expect(try integration.removeLinksForUninstall() == false)
        #expect(try fixture.destination(fixture.toolLinkPath) == fixture.app.path + "/Contents/Helpers/cruftless")
    }

    @Test("When Homebrew installed Cruftless, Install uses ~/.local/bin so the cask can link its own bin later")
    func homebrewInstallUsesUserBin() throws {
        let fixture = try LinkFixture()
        defer { fixture.remove() }
        try FileManager.default.createDirectory(
            at: fixture.homebrew.appendingPathComponent("Caskroom/cruftless"),
            withIntermediateDirectories: true
        )
        let integration = fixture.integration
        let userLink = fixture.home.appendingPathComponent(".local/bin/cruftless")
        #expect(integration.status().tool == .notInstalled(installsTo: userLink))

        try integration.installTool()

        #expect(integration.status().tool == .installed(link: userLink))
        #expect(!FileManager.default.fileExists(atPath: fixture.toolLinkPath))
        try integration.removeTool()
        #expect(integration.status().tool == .notInstalled(installsTo: userLink))
    }

    @Test("Each skill links its tool's skills folder to the bundled skill folder", arguments: AgentSkillHost.allCases)
    func installSkill(host: AgentSkillHost) throws {
        let fixture = try LinkFixture()
        defer { fixture.remove() }
        let integration = fixture.integration
        #expect(integration.status().skills[host] == .notInstalled)

        try integration.installSkill(for: host)

        #expect(try fixture.destination(fixture.skillLinkPath(host)) == fixture.app.path + "/" + CommandLineIntegration.skillBundlePath)
        #expect(integration.status().skills[host] == .installed)

        try integration.removeSkill(for: host)
        #expect(integration.status().skills[host] == .notInstalled)
        #expect(FileManager.default.fileExists(atPath: fixture.app.appendingPathComponent(CommandLineIntegration.skillBundlePath).path))
    }

    @Test("A tool that is not set up reads as not found; a real skill folder there is never touched")
    func skillHostStates() throws {
        let fixture = try LinkFixture(hosts: [.claudeCode])
        defer { fixture.remove() }
        let integration = fixture.integration
        #expect(integration.status().skills[.codex] == .hostNotFound)

        let foreign = URL(fileURLWithPath: fixture.skillLinkPath(.claudeCode))
        try FileManager.default.createDirectory(at: foreign, withIntermediateDirectories: true)
        try Data("mine".utf8).write(to: foreign.appendingPathComponent("SKILL.md"))
        #expect(integration.status().skills[.claudeCode] == .occupied(link: foreign))

        #expect(throws: BundleLinkError.occupied(path: foreign.path)) { try integration.installSkill(for: .claudeCode) }
        #expect(throws: BundleLinkError.occupied(path: foreign.path)) { try integration.removeSkill(for: .claudeCode) }
        #expect(try String(contentsOf: foreign.appendingPathComponent("SKILL.md"), encoding: .utf8) == "mine")
    }

    @Test("A relative link with the bundle's shape counts as Cruftless's")
    func relativeLink() throws {
        let fixture = try LinkFixture()
        defer { fixture.remove() }
        let link = BundleLink(url: URL(fileURLWithPath: fixture.toolLinkPath), bundlePath: CommandLineIntegration.toolBundlePath)
        try FileManager.default.createSymbolicLink(
            atPath: fixture.toolLinkPath,
            withDestinationPath: "../../Applications/Cruftless.app/Contents/Helpers/cruftless"
        )
        #expect(BundleLinkFile.state(of: link, app: fixture.app) == .installed)
    }

    @Test("A link into a folder that is not an app bundle is someone else's")
    func notABundle() throws {
        let fixture = try LinkFixture()
        defer { fixture.remove() }
        let link = BundleLink(url: URL(fileURLWithPath: fixture.toolLinkPath), bundlePath: CommandLineIntegration.toolBundlePath)
        try FileManager.default.createSymbolicLink(
            atPath: fixture.toolLinkPath,
            withDestinationPath: fixture.root.path + "/tools/Contents/Helpers/cruftless"
        )
        #expect(BundleLinkFile.state(of: link, app: fixture.app) == .occupied)
    }

    @Test("Uninstall removes links to this app and to copies that are gone, and keeps links to a copy still there")
    func uninstallLinks() throws {
        let fixture = try LinkFixture()
        defer { fixture.remove() }
        let integration = fixture.integration
        try integration.installTool()
        try integration.installSkill(for: .claudeCode)
        try FileManager.default.createDirectory(
            at: fixture.home.appendingPathComponent(".codex/skills"),
            withIntermediateDirectories: true
        )
        try FileManager.default.createSymbolicLink(
            atPath: fixture.skillLinkPath(.codex),
            withDestinationPath: fixture.otherApp.path + "/Contents/Resources/skills/cruftless-xcode-android-cleanup"
        )

        #expect(try integration.removeLinksForUninstall())

        #expect(integration.status().tool == .notInstalled(installsTo: URL(fileURLWithPath: fixture.toolLinkPath)))
        #expect(integration.status().skills[.claudeCode] == .notInstalled)
        #expect(integration.status().skills[.codex] == .otherCopy(appPath: fixture.otherApp.path))

        TestFileSystem.removeDirectoryRecursively(at: fixture.otherApp)
        #expect(try integration.removeLinksForUninstall())
        #expect(integration.status().skills[.codex] == .notInstalled)
    }

    @Test("The bundled skill's name matches its folder and the link, and says what it does in case it is all an agent sees")
    func bundledSkillName() throws {
        let repository = URL(fileURLWithPath: #filePath)
            .deletingLastPathComponent().deletingLastPathComponent().deletingLastPathComponent()
            .deletingLastPathComponent().deletingLastPathComponent()
        let skill = repository.appendingPathComponent("Cruftless/AgentSkill/\(CommandLineIntegration.skillName)/SKILL.md")
        let text = try String(contentsOf: skill, encoding: .utf8)
        let frontMatter = text.components(separatedBy: "\n---\n").first ?? ""
        let fields = Dictionary(uniqueKeysWithValues: frontMatter.split(separator: "\n").compactMap { line -> (String, String)? in
            let parts = line.split(separator: ":", maxSplits: 1)
            return parts.count == 2 ? (String(parts[0]), parts[1].trimmingCharacters(in: .whitespaces)) : nil
        })
        #expect(fields["name"] == CommandLineIntegration.skillName)
        #expect(CommandLineIntegration.skillName.contains("xcode") && CommandLineIntegration.skillName.contains("android"))
        let description = try #require(fields["description"])
        #expect(description.hasPrefix("Clears Xcode Derived Data"))
        #expect(description.count <= 250)
    }

    @Test("An app on a disk image or translocated refuses to install, so no link points at a temporary path")
    func appNeedsMove() throws {
        for path in ["/Volumes/Cruftless/Cruftless.app", "/private/var/folders/x/AppTranslocation/ABC/d/Cruftless.app"] {
            let app = URL(fileURLWithPath: path)
            #expect(AppLinkability.issue(for: app) == .appNeedsMove(appPath: path))
            let link = BundleLink(url: URL(fileURLWithPath: "/nonexistent/cruftless"), bundlePath: "Contents/Helpers/cruftless")
            #expect(throws: BundleLinkError.appNeedsMove(appPath: path)) { try BundleLinkFile.install(link, app: app) }
        }
        #expect(AppLinkability.issue(for: URL(fileURLWithPath: "/Applications/Cruftless.app")) == nil)
    }
}
