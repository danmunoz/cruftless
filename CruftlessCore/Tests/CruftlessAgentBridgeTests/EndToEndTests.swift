import CruftlessAgentBridge
import CruftlessAgentClient
import CruftlessAgentProtocol
import CruftlessAgentServer
import CruftlessCore
import Darwin
import Foundation
import Synchronization
import Testing

/// The real CLI against the real socket server and the bridge, with only the app replaced by `FakeHost`.
@MainActor
@Suite("End to end through the socket", .serialized)
struct EndToEndTests {
    @Test("status, a staged request, a busy request, a refused request and an unknown id give the design's exit codes")
    func exitCodes() async throws {
        let sandbox = try ShortSocketDirectory()
        defer { sandbox.cleanUp() }
        let host = FakeHost()
        let controller = AgentServerController()
        let failure = controller.start(
            host: host,
            variant: .debug,
            appVersion: "9.9",
            ownBundlePath: nil,
            socketPath: sandbox.socketPath,
            timing: BridgeHarness.fastTiming
        )
        #expect(failure == nil)
        defer { controller.stop() }
        let output = CapturedOutput()
        let environment = output.environment(socketPath: sandbox.socketPath)

        #expect(await CruftlessCLI.run(arguments: ["status"], environment: environment) == AgentExitCode.success.rawValue)
        #expect(output.stdout.contains("app version:  9.9"))

        let small = BridgeSnapshot.small.id
        let staged = await CruftlessCLI.run(
            arguments: ["request", "derivedData", "--items", small, "--wait", "0"],
            environment: environment
        )
        #expect(staged == AgentExitCode.pending.rawValue)
        let id = try #require(host.currentID)
        #expect(output.stdout.contains("request \(id.uuidString): staged"))
        let label = try #require(host.staged.first).requester.text
        #expect(!label.isEmpty && label.count <= AgentRequesterLabel.maximumLength)

        let busy = await CruftlessCLI.run(arguments: ["request", "derivedData", "--all", "--wait", "0"], environment: environment)
        #expect(busy == AgentExitCode.busy.rawValue)

        #expect(await CruftlessCLI.run(arguments: ["cancel", id.uuidString], environment: environment) == AgentExitCode.success.rawValue)
        host.stageRefusal = .unknownItem(id: "derivedData-/gone", locationTitle: "Derived Data")
        let refused = await CruftlessCLI.run(
            arguments: ["request", "derivedData", "--items", "derivedData-/gone", "--wait", "0"],
            environment: environment
        )
        #expect(refused == AgentExitCode.refused.rawValue)
        #expect(output.stderr.contains("One requested item is not in the latest scan of Derived Data."))

        let unknown = await CruftlessCLI.run(arguments: ["request-status", UUID().uuidString], environment: environment)
        #expect(unknown == AgentExitCode.expiredOrCancelled.rawValue)
        #expect(host.currentAgentRequest?.state == .cancelled)
    }

    @Test("scan --refresh and list reach the bridge and exit 0, and a scan still running exits 8")
    func scanAndList() async throws {
        let sandbox = try ShortSocketDirectory()
        defer { sandbox.cleanUp() }
        let host = FakeHost()
        let controller = AgentServerController()
        controller.start(
            host: host,
            variant: .debug,
            appVersion: nil,
            ownBundlePath: nil,
            socketPath: sandbox.socketPath,
            timing: BridgeHarness.fastTiming
        )
        defer { controller.stop() }
        let output = CapturedOutput()
        let environment = output.environment(socketPath: sandbox.socketPath)

        #expect(await CruftlessCLI.run(arguments: ["scan", "--refresh"], environment: environment) == AgentExitCode.success.rawValue)
        #expect(output.stdout.contains("derivedData"))
        let list = await CruftlessCLI.run(arguments: ["list", "derivedData", "--limit", "2"], environment: environment)
        #expect(list == AgentExitCode.success.rawValue)
        #expect(output.stdout.contains("showing 2 of 4"))

        host.scanDecision = .awaitRunningScan
        host.agentScanConditions.pendingScanScope = .everything
        #expect(await CruftlessCLI.run(arguments: ["scan", "--refresh"], environment: environment) == AgentExitCode.pending.rawValue)
        #expect(host.scanRequests == 2)
    }

    @Test("Stopping the server under a waiting client answers it 6 at once, and the request is not cancelled")
    func stopUnderWaitingClient() async throws {
        let sandbox = try ShortSocketDirectory()
        defer { sandbox.cleanUp() }
        let host = FakeHost()
        let controller = AgentServerController()
        controller.start(
            host: host,
            variant: .debug,
            appVersion: nil,
            ownBundlePath: nil,
            socketPath: sandbox.socketPath,
            timing: .init(pollInterval: .milliseconds(5))
        )
        let environment = CapturedOutput().environment(socketPath: sandbox.socketPath)
        let started = ContinuousClock.now
        let client = Task.detached {
            await CruftlessCLI.run(arguments: ["request", "derivedData", "--all", "--wait", "100"], environment: environment)
        }
        for _ in 0 ..< 600 where host.currentID == nil {
            try await Task.sleep(for: .milliseconds(5))
        }
        let id = try #require(host.currentID)

        controller.stop()

        #expect(await client.value == AgentExitCode.appUnavailable.rawValue)
        #expect(ContinuousClock.now - started < .seconds(5))
        #expect(host.agentRequestStatus(id)?.state == .staged)
    }

    @Test("After the server stops, the CLI reports the app unavailable, exit 6")
    func stoppedServer() async throws {
        let sandbox = try ShortSocketDirectory()
        defer { sandbox.cleanUp() }
        let controller = AgentServerController()
        controller.start(host: FakeHost(), variant: .debug, appVersion: nil, ownBundlePath: nil, socketPath: sandbox.socketPath)
        controller.stop()
        #expect(!controller.isRunning)

        let code = await CruftlessCLI.run(arguments: ["status"], environment: CapturedOutput().environment(socketPath: sandbox.socketPath))
        #expect(code == AgentExitCode.appUnavailable.rawValue)
    }

    @Test("A second server on a live socket does not start and leaves the first serving")
    func secondInstance() async throws {
        let sandbox = try ShortSocketDirectory()
        defer { sandbox.cleanUp() }
        let first = AgentServerController()
        first.start(host: FakeHost(), variant: .debug, appVersion: nil, ownBundlePath: nil, socketPath: sandbox.socketPath)
        defer { first.stop() }

        let second = AgentServerController()
        let failure = second.start(host: FakeHost(), variant: .debug, appVersion: nil, ownBundlePath: nil, socketPath: sandbox.socketPath)

        #expect(failure == .anotherInstanceOwnsSocket)
        #expect(!second.isRunning)
        let code = await CruftlessCLI.run(arguments: ["status"], environment: CapturedOutput().environment(socketPath: sandbox.socketPath))
        #expect(code == AgentExitCode.success.rawValue)
    }
}

/// A per-test folder short enough for `sun_path`.
private struct ShortSocketDirectory {
    let root: String
    let socketPath: String

    init() throws {
        var template = Array("/tmp/cfb.XXXXXX".utf8CString)
        let created = template.withUnsafeMutableBufferPointer { mkdtemp($0.baseAddress!) }
        try #require(created != nil)
        root = try #require(String(bytes: template.prefix { $0 != 0 }.map { UInt8(bitPattern: $0) }, encoding: .utf8))
        socketPath = root + "/Agent/agent.sock"
    }

    func cleanUp() {
        TestFileSystem.removeFile(atPath: socketPath)
        TestFileSystem.removeFile(atPath: socketPath + ".lock")
        TestFileSystem.removeEmptyDirectory(atPath: root + "/Agent")
        TestFileSystem.removeEmptyDirectory(atPath: root)
    }
}

private final class CapturedOutput: Sendable {
    private let out = Mutex("")
    private let err = Mutex("")

    var stdout: String {
        out.withLock { $0 }
    }

    var stderr: String {
        err.withLock { $0 }
    }

    func environment(socketPath: String) -> CLIEnvironment {
        CLIEnvironment(
            socketPath: { socketPath },
            launcher: RefusingLauncher(),
            welcome: PreferencesWelcomeReader(flagIsSet: { true }, inventoryPath: { nil }),
            skill: MissingSkillSource(),
            writeOut: { [self] text in out.withLock { $0 += text } },
            writeErr: { [self] text in err.withLock { $0 += text } },
            launchTimeout: .milliseconds(100),
            clientVersion: "test",
            responseTimeoutCap: 10
        )
    }
}

/// Fails the test path that would launch an app.
private struct RefusingLauncher: AppLaunching {
    func launch() async throws {
        throw AgentError.unavailable(.willNotLaunch, "Tests never launch Cruftless.")
    }
}
