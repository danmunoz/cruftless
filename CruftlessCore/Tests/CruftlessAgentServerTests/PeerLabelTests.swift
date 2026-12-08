@testable import CruftlessAgentServer
import Darwin
import Foundation
import Testing

@Suite("Peer Label Tests")
struct PeerLabelTests {
    private static let ownBundle = "/Applications/Cruftless.app"
    private static let claudeCodeBundle = "/Users/me/Library/Application Support/Claude/claude-code-fixed/a/claude.app"

    private func label(_ chain: [(pid: pid_t, path: String)], apps: [String: String]) -> AgentPeerLabel {
        let table = FakeProcessTable(chain: chain, apps: apps)
        return AgentPeerLabel.resolve(peerPID: chain[0].pid, ownBundlePath: Self.ownBundle, processTable: table)
    }

    @Test("Claude Code chain names the outermost app of its claude binary")
    func claudeCodeChain() {
        let resolved = label(
            [
                (500, "/usr/local/bin/probe"),
                (400, "/bin/zsh"),
                (300, Self.claudeCodeBundle + "/Contents/MacOS/claude"),
                (200, "/Applications/Claude.app/Contents/Helpers/disclaimer"),
                (100, "/Applications/Claude.app/Contents/MacOS/Claude")
            ],
            apps: [Self.claudeCodeBundle: "Claude Code", "/Applications/Claude.app": "Claude"]
        )
        #expect(resolved.description == "Claude Code")
        #expect(resolved.tool == nil)
    }

    @Test("Codex in Terminal names the tool and the app")
    func codexInTerminal() {
        let resolved = label(
            [
                (500, Self.ownBundle + "/Contents/Helpers/cruftless"),
                (400, "/opt/homebrew/bin/codex"),
                (300, "/bin/zsh"),
                (250, "/usr/bin/login"),
                (200, "/System/Applications/Utilities/Terminal.app/Contents/MacOS/Terminal")
            ],
            apps: ["/System/Applications/Utilities/Terminal.app": "Terminal"]
        )
        #expect(resolved.description == "codex via Terminal")
    }

    @Test("Shell in Terminal names only the app")
    func shellInTerminal() {
        let resolved = label(
            [
                (500, "/usr/local/bin/cruftless"),
                (400, "/bin/bash"),
                (200, "/System/Applications/Utilities/Terminal.app/Contents/MacOS/Terminal")
            ],
            apps: ["/System/Applications/Utilities/Terminal.app": "Terminal"]
        )
        #expect(resolved.description == "Terminal")
    }

    @Test("VS Code helper chain names the outermost app, never the helper")
    func vsCodeHelperChain() {
        let host = "/Applications/Visual Studio Code.app"
        let helper = host + "/Contents/Frameworks/Code Helper (Plugin).app"
        let table = FakeProcessTable(
            chain: [
                (500, "/usr/local/bin/cruftless"),
                (400, "/bin/zsh"),
                (300, helper + "/Contents/MacOS/Code Helper (Plugin)"),
                (200, host + "/Contents/MacOS/Electron")
            ],
            apps: [host: "Code", helper: "Code Helper (Plugin)"]
        )
        let resolved = AgentPeerLabel.resolve(peerPID: 500, ownBundlePath: Self.ownBundle, processTable: table)
        #expect(resolved.description == "Code")
        #expect(table.bundlesRead == [host])
    }

    @Test("No app and only shells is a command-line tool")
    func noAppIsACommandLineTool() {
        #expect(label([(500, "/usr/local/bin/cruftless"), (400, "/bin/zsh"), (300, "/bin/sh")], apps: [:])
            .description == "a command-line tool")
        #expect(label([(500, "/usr/local/bin/cruftless")], apps: [:]).description == AgentPeerLabel.fallback)
    }

    @Test("A tool outside any app is named alone")
    func toolOutsideAnyAppIsNamedAlone() {
        #expect(label([(500, "/usr/local/bin/cruftless"), (400, "/bin/zsh"), (300, "/opt/homebrew/bin/tmux")], apps: [:])
            .description == "tmux")
    }

    @Test("Own bundle is skipped")
    func ownBundleIsSkipped() {
        let resolved = label(
            [
                (500, "/usr/local/bin/probe"),
                (400, Self.ownBundle + "/Contents/Helpers/cruftless"),
                (300, Self.ownBundle + "/Contents/MacOS/Cruftless")
            ],
            apps: [Self.ownBundle: "Cruftless"]
        )
        #expect(resolved.description == "a command-line tool")
    }

    @Test("Unreadable bundle falls back to its folder name")
    func unreadableBundleFallsBackToItsFolderName() {
        let resolved = label([(500, "/usr/local/bin/cruftless"), (400, "/Applications/Ghostty.app/Contents/MacOS/ghostty")], apps: [:])
        #expect(resolved.description == "Ghostty")
    }

    @Test("Names are stripped of control characters and capped")
    func namesAreSanitized() {
        let resolved = label(
            [
                (500, "/usr/local/bin/cruftless"),
                (400, "/tmp/evil\u{1B}[31m\ntool"),
                (300, "/Applications/Evil.app/Contents/MacOS/Evil")
            ],
            apps: ["/Applications/Evil.app": "Evil\u{202E}App " + String(repeating: "x", count: 80)]
        )
        #expect(resolved.tool == "evil[31mtool")
        #expect(resolved.app?.count == AgentPeerLabel.maxNameLength)
        #expect(resolved.app?.hasPrefix("EvilApp x") == true)
        #expect(resolved.description.unicodeScalars.allSatisfy { $0.properties.generalCategory != .control })
        #expect(AgentPeerLabel.sanitize("\u{0007}\u{200B} ") == nil)
    }

    @Test("A name of piled-up combining marks is capped by bytes")
    func combiningMarksAreCappedByBytes() throws {
        let piled = "a" + String(repeating: "\u{0301}", count: 500) + "b"
        #expect(AgentPeerLabel.sanitize(piled) == nil)
        let name = try #require(AgentPeerLabel.sanitize(String(repeating: "é", count: 30) + piled))
        #expect(name.utf8.count <= AgentPeerLabel.maxNameBytes)
        #expect(name == String(repeating: "é", count: 30))
    }

    @Test("A process cycle ends the walk")
    func processCycleEndsTheWalk() {
        let table = FakeProcessTable(chain: [(500, "/usr/local/bin/cruftless"), (400, "/bin/zsh")], apps: [:], parents: [400: 500])
        let resolved = AgentPeerLabel.resolve(peerPID: 500, ownBundlePath: nil, processTable: table)
        #expect(resolved.description == "a command-line tool")
    }

    @Test("Outermost app bundle is the first app component from the root")
    func outermostAppBundle() {
        #expect(AgentPeerLabel.outermostAppBundle(in: "/A.app/Contents/B.app/Contents/MacOS/b") == "/A.app")
        #expect(AgentPeerLabel.outermostAppBundle(in: "/usr/bin/zsh") == nil)
        #expect(AgentPeerLabel.outermostAppBundle(in: "/opt/tool.app") == nil)
        #expect(AgentPeerLabel.outermostAppBundle(in: "/opt/.app/bin/x") == nil)
    }

    @Test("Live process table reads this process and its parent")
    func liveProcessTableReadsThisProcess() throws {
        let table = LiveProcessTable()
        #expect(table.parentPID(of: getpid()) == getppid())
        let path = try #require(table.executablePath(of: getpid()))
        #expect(path.hasPrefix("/"))
        #expect(table.parentPID(of: -5) == nil)
        #expect(table.executablePath(of: -5) == nil)
    }

    @Test("Live process table reads an app's display name")
    func liveProcessTableReadsAnAppsDisplayName() throws {
        let sandbox = try SocketSandbox()
        let bundle = sandbox.root + "/Sample.app"
        let contents = bundle + "/Contents"
        let plistPath = contents + "/Info.plist"
        try FileManager.default.createDirectory(atPath: contents, withIntermediateDirectories: true)
        let plist: [String: Any] = ["CFBundleName": "Sample", "CFBundleDisplayName": "Sample Display"]
        let data = try PropertyListSerialization.data(fromPropertyList: plist, format: .xml, options: 0)
        try #require(FileManager.default.createFile(atPath: plistPath, contents: data))
        defer {
            TestFileSystem.removeFile(atPath: plistPath)
            TestFileSystem.removeEmptyDirectory(atPath: contents)
            TestFileSystem.removeEmptyDirectory(atPath: bundle)
            sandbox.cleanUp()
        }

        #expect(LiveProcessTable().bundleName(atPath: bundle) == "Sample Display")
        #expect(LiveProcessTable(home: sandbox.root).bundleName(atPath: sandbox.root + "/Downloads/X.app") == nil)
        #expect(LiveProcessTable(home: "/Users/me").isProtected("/Users/me/Documents/Tool.app"))
        #expect(LiveProcessTable(home: "/Users/me").isProtected("/Volumes/Stick/Tool.app"))
        #expect(!LiveProcessTable(home: "/Users/me").isProtected("/Users/me/Library/Application Support/Claude/claude.app"))
    }

    @Test("Info.plist reads refuse FIFOs, symlinks and oversize files", .timeLimit(.minutes(1)))
    func infoPlistReadsRefuseSpecialFiles() throws {
        let sandbox = try SocketSandbox()
        defer { sandbox.cleanUp() }
        let regular = sandbox.root + "/regular.plist"
        let fifo = sandbox.root + "/fifo.plist"
        let link = sandbox.root + "/link.plist"
        let large = sandbox.root + "/large.plist"
        [regular, fifo, link, large].forEach(sandbox.track)
        try #require(FileManager.default.createFile(atPath: regular, contents: Data("<plist/>".utf8)))
        try #require(mkfifo(fifo, 0o600) == 0)
        try #require(symlink(regular, link) == 0)
        try #require(FileManager.default.createFile(atPath: large, contents: Data(count: LiveProcessTable.maxInfoPlistBytes + 1)))

        #expect(LiveProcessTable.readRegularFile(regular) == Data("<plist/>".utf8))
        #expect(LiveProcessTable.readRegularFile(fifo) == nil)
        #expect(LiveProcessTable.readRegularFile(link) == nil)
        #expect(LiveProcessTable.readRegularFile(large) == nil)
        #expect(LiveProcessTable.readRegularFile(sandbox.root + "/missing.plist") == nil)
    }

    @Test("Protected areas match the home's resolved spelling too")
    func protectedAreasMatchTheResolvedHome() throws {
        let sandbox = try SocketSandbox()
        defer { sandbox.cleanUp() }
        let table = LiveProcessTable(home: sandbox.root)
        let resolved = "/private" + sandbox.root

        #expect(table.isProtected(sandbox.root + "/Downloads/Tool.app"))
        #expect(table.isProtected(resolved + "/Downloads/Tool.app"))
        #expect(!table.isProtected(resolved + "/Library/Tool.app"))
    }
}
