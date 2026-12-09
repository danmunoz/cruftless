import CruftlessAgentClient
import CruftlessAgentProtocol
import Darwin
import Foundation
import Synchronization
import Testing

@Suite("Launch Flow Tests")
struct LaunchFlowTests {
    private func environment(
        path: String,
        launcher: FakeLauncher,
        welcomeCompleted: Bool = true,
        capture: OutputCapture,
        timeout: Duration = .seconds(2)
    ) -> CLIEnvironment {
        CLIEnvironment(
            socketPath: { path },
            launcher: launcher,
            welcome: FakeWelcome(completed: welcomeCompleted),
            skill: StaticSkillSource(""),
            writeOut: capture.writeOut,
            writeErr: capture.writeErr,
            pollInterval: .milliseconds(5),
            launchTimeout: timeout
        )
    }

    private final class ServerBox: @unchecked Sendable {
        var server: FakeAgentServer?
    }

    @Test("Status never launches")
    func statusNeverLaunches() async {
        let launcher = FakeLauncher()
        let capture = OutputCapture()
        let code = await CruftlessCLI.run(
            arguments: ["status"], environment: environment(path: FakeAgentServer.shortPath(), launcher: launcher, capture: capture)
        )
        #expect(code == 6)
        #expect(launcher.launchCount == 0)
        #expect(capture.stderr.contains("not running"))
    }

    @Test("Incomplete welcome exits six without launching")
    func incompleteWelcomeExitsSixWithoutLaunching() async {
        let launcher = FakeLauncher()
        let capture = OutputCapture()
        let code = await CruftlessCLI.run(
            arguments: ["scan"],
            environment: environment(path: FakeAgentServer.shortPath(), launcher: launcher, welcomeCompleted: false, capture: capture)
        )
        #expect(code == 6)
        #expect(launcher.launchCount == 0)
        #expect(capture.stderr.contains("Open Cruftless once to finish setup"))
    }

    @Test("Launches then connects when socket appears")
    func launchesThenConnectsWhenSocketAppears() async {
        let path = FakeAgentServer.shortPath()
        let box = ServerBox()
        let launcher = FakeLauncher {
            try await Task.sleep(for: .milliseconds(60))
            box.server = try FakeAgentServer(path: path) { envelope in
                FakeAgentServer.lines([
                    AgentResponseEnvelope(id: envelope.id, response: .scan(AgentScanResult(locations: [])))
                ])
            }
        }
        defer { box.server?.stop() }
        let capture = OutputCapture()
        let code = await CruftlessCLI.run(arguments: ["scan"], environment: environment(path: path, launcher: launcher, capture: capture))
        #expect(code == 0)
        #expect(launcher.launchCount == 1)
    }

    @Test("Every launching command launches")
    func everyLaunchingCommandLaunches() async {
        for arguments in [["scan"], ["list", "l"], ["request", "l", "--all"]] {
            let launcher = FakeLauncher()
            let code = await CruftlessCLI.run(
                arguments: arguments,
                environment: environment(
                    path: FakeAgentServer.shortPath(), launcher: launcher, capture: OutputCapture(), timeout: .milliseconds(50)
                )
            )
            #expect(code == 6)
            #expect(launcher.launchCount == 1, "\(arguments)")
        }
    }

    @Test("Socket never appearing times out")
    func socketNeverAppearingTimesOut() async {
        let launcher = FakeLauncher()
        let capture = OutputCapture()
        let code = await CruftlessCLI.run(
            arguments: ["scan"],
            environment: environment(path: FakeAgentServer.shortPath(), launcher: launcher, capture: capture, timeout: .milliseconds(100))
        )
        #expect(code == 6)
        #expect(capture.stderr.contains("did not start listening"))
    }

    @Test("Launch errors map to exit six")
    func launchErrorsMapToExitSix() async {
        let capture = OutputCapture()
        let launcher = FakeLauncher { throw AgentError.unavailable(.cannotLaunchFromSandbox, "Cannot launch Cruftless from this sandbox.") }
        let code = await CruftlessCLI.run(
            arguments: ["--json", "scan"], environment: environment(path: FakeAgentServer.shortPath(), launcher: launcher, capture: capture)
        )
        #expect(code == 6)
        #expect(capture.stdout.contains("cannotLaunchFromSandbox"))
    }

    @Test("Launch error mapper recognizes sandbox denials")
    func launchErrorMapperRecognizesSandboxDenials() {
        let denial = NSError(
            domain: NSCocoaErrorDomain, code: 259,
            userInfo: [NSUnderlyingErrorKey: NSError(domain: NSOSStatusErrorDomain, code: -10827)]
        )
        let mappedDenial = LaunchErrorMapper.map(denial)
        #expect(mappedDenial.reason == .cannotLaunchFromSandbox)
        #expect(mappedDenial.message == "Cannot launch Cruftless from this sandbox. Open Cruftless yourself, then retry.")
        #expect(LaunchErrorMapper.map(NSError(domain: NSCocoaErrorDomain, code: 259)).reason == .willNotLaunch)
        #expect(LaunchErrorMapper.map(NSError(domain: NSOSStatusErrorDomain, code: -10827)).reason == .willNotLaunch)
        let other = NSError(domain: NSCocoaErrorDomain, code: 4, userInfo: [NSLocalizedDescriptionKey: "gone"])
        let mapped = LaunchErrorMapper.map(other)
        #expect(mapped.reason == .willNotLaunch)
        #expect(mapped.message.contains("gone"))
    }

    @Test("Status like commands never launch")
    func statusLikeCommandsNeverLaunch() async {
        for arguments in [["request-status", "r"], ["cancel", "r"], ["status"]] {
            let launcher = FakeLauncher()
            let welcome = FakeWelcome(completed: true)
            let capture = OutputCapture()
            var env = environment(path: FakeAgentServer.shortPath(), launcher: launcher, capture: capture)
            env.welcome = welcome
            let code = await CruftlessCLI.run(arguments: arguments, environment: env)
            #expect(code == 6, "\(arguments)")
            #expect(launcher.launchCount == 0, "\(arguments)")
            #expect(welcome.readCount == 0, "\(arguments)")
        }
    }

    @Test("Sandbox denial after launch does not relaunch")
    func sandboxDenialAfterLaunchDoesNotRelaunch() async {
        let attempts = Mutex(0)
        let launcher = FakeLauncher()
        let capture = OutputCapture()
        var env = environment(path: "/unused", launcher: launcher, capture: capture)
        env.connect = { path in
            let attempt = attempts.withLock { count -> Int in
                count += 1
                return count
            }
            throw AgentConnection.mapConnectError(attempt == 1 ? ENOENT : EPERM, path: path)
        }
        let code = await CruftlessCLI.run(arguments: ["scan"], environment: env)
        #expect(code == 6)
        #expect(launcher.launchCount == 1)
        #expect(attempts.withLock { $0 } == 2)
        #expect(capture.stderr.contains("sandbox.network.allowUnixSockets"))
    }

    @Test("Welcome is not consulted when the app is running")
    func welcomeIsNotConsultedWhenTheAppIsRunning() async throws {
        let server = try FakeAgentServer { envelope in
            FakeAgentServer.lines([AgentResponseEnvelope(id: envelope.id, response: .scan(AgentScanResult(locations: [])))])
        }
        defer { server.stop() }
        let welcome = FakeWelcome(completed: false)
        let launcher = FakeLauncher()
        var env = environment(path: server.path, launcher: launcher, capture: OutputCapture())
        env.welcome = welcome
        #expect(await CruftlessCLI.run(arguments: ["scan"], environment: env) == 0)
        #expect(welcome.readCount == 0)
        #expect(launcher.launchCount == 0)
    }

    @Test("Welcome reader accepts the flag or a saved inventory")
    func welcomeReaderAcceptsTheFlagOrASavedInventory() throws {
        let neither = PreferencesWelcomeReader(flagIsSet: { false }, inventoryPath: { FakeAgentServer.shortPath() })
        #expect(!neither.isWelcomeCompleted())
        let noHome = PreferencesWelcomeReader(flagIsSet: { false }, inventoryPath: { nil })
        #expect(!noHome.isWelcomeCompleted())
        let flag = PreferencesWelcomeReader(flagIsSet: { true }, inventoryPath: { nil })
        #expect(flag.isWelcomeCompleted())

        let inventory = FakeAgentServer.shortPath()
        defer { TestFileSystem.removeFile(atPath: inventory) }
        try #require(FileManager.default.createFile(atPath: inventory, contents: Data("{}".utf8)))
        let saved = PreferencesWelcomeReader(flagIsSet: { false }, inventoryPath: { inventory })
        #expect(saved.isWelcomeCompleted())
        #expect(PreferencesWelcomeReader.inventoryRelativePath == "Library/Application Support/Cruftless/inventory.json")
    }

    @Test("Bundle identifier is verified before launch")
    func bundleIdentifierIsVerifiedBeforeLaunch() throws {
        let app = URL(fileURLWithPath: "/Applications/Other.app")
        #expect(try AppBundleLocator.verified(app, identifier: { _ in "com.danmunoz.Cruftless" }) == app)
        let error = #expect(throws: AgentError.self) {
            try AppBundleLocator.verified(app, identifier: { _ in "com.example.Other" })
        }
        #expect(error?.reason == .notInstalled)
        #expect(throws: AgentError.self) { try AppBundleLocator.verified(app, identifier: { _ in nil }) }
        #expect(try AppBundleLocator.verified(app, expectedIdentifier: "x.Debug", identifier: { _ in "x.Debug" }) == app)
    }

    @Test("Enclosing app is found from the helper path")
    func enclosingAppIsFoundFromTheHelperPath() {
        let app = AppBundleLocator.enclosingApp(ofResolvedPath: "/Applications/Cruftless.app/Contents/Helpers/cruftless")
        #expect(app?.path == "/Applications/Cruftless.app")
        #expect(AppBundleLocator.enclosingApp(ofResolvedPath: "/usr/local/bin/cruftless") == nil)
    }
}
