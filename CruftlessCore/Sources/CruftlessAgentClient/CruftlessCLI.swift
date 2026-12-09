import CruftlessAgentProtocol
import Foundation

/// Everything the command-line client touches outside its own process.
public struct CLIEnvironment: Sendable {
    public var socketPath: @Sendable () throws -> String
    public var launcher: any AppLaunching
    public var welcome: any WelcomeStateReading
    public var skill: any SkillSource
    public var writeOut: @Sendable (String) -> Void
    public var writeErr: @Sendable (String) -> Void
    public var pollInterval: Duration
    public var launchTimeout: Duration
    public var clientVersion: String?
    public var connect: @Sendable (String) throws -> AgentConnection
    /// Upper bound in seconds on any response wait; nil keeps each command's own limit.
    public var responseTimeoutCap: TimeInterval?

    public init(
        socketPath: @escaping @Sendable () throws -> String,
        launcher: any AppLaunching,
        welcome: any WelcomeStateReading,
        skill: any SkillSource,
        writeOut: @escaping @Sendable (String) -> Void,
        writeErr: @escaping @Sendable (String) -> Void,
        pollInterval: Duration = .milliseconds(20),
        launchTimeout: Duration = .seconds(10),
        clientVersion: String? = nil,
        connect: @escaping @Sendable (String) throws -> AgentConnection = { try AgentConnection.connect(path: $0) },
        responseTimeoutCap: TimeInterval? = nil
    ) {
        self.socketPath = socketPath
        self.launcher = launcher
        self.welcome = welcome
        self.skill = skill
        self.writeOut = writeOut
        self.writeErr = writeErr
        self.pollInterval = pollInterval
        self.launchTimeout = launchTimeout
        self.clientVersion = clientVersion
        self.connect = connect
        self.responseTimeoutCap = responseTimeoutCap
    }

    public static func live(
        variant: AgentSocketVariant = .release,
        welcomeDomain: String = PreferencesWelcomeReader.defaultDomain,
        skill: any SkillSource = MissingSkillSource(),
        clientVersion: String? = nil
    ) -> CLIEnvironment {
        CLIEnvironment(
            socketPath: { try AgentSocketPath.current(variant: variant) },
            launcher: WorkspaceAppLauncher(),
            welcome: PreferencesWelcomeReader(domain: welcomeDomain),
            skill: skill,
            writeOut: bestEffortWriter(to: .standardOutput),
            writeErr: bestEffortWriter(to: .standardError),
            clientVersion: clientVersion
        )
    }

    /// Writes to a handle and ignores a closed reader, so a watcher that stops reading cannot abort the command.
    public static func bestEffortWriter(to handle: FileHandle) -> @Sendable (String) -> Void {
        { text in try? handle.write(contentsOf: Data(text.utf8)) }
    }
}

public enum CruftlessCLI {
    /// Runs one invocation; `arguments` excludes the executable name. Returns the process exit code.
    public static func run(arguments: [String], environment: CLIEnvironment = .live()) async -> Int32 {
        let invocation: AgentInvocation
        do {
            invocation = try AgentArgumentParser.parse(arguments)
        } catch let error as AgentUsageError {
            environment.writeErr("cruftless: \(error.message)\n\n\(AgentArgumentParser.usage)\n")
            return AgentExitCode.usage.rawValue
        } catch {
            return AgentExitCode.internalError.rawValue
        }
        guard let command = invocation.command else {
            environment.writeOut(AgentArgumentParser.usage + "\n")
            return AgentExitCode.success.rawValue
        }
        if case .skill = command {
            return runSkill(environment)
        }
        return await runRemote(command, json: invocation.json, environment)
    }

    private static func runSkill(_ environment: CLIEnvironment) -> Int32 {
        do {
            let text = try environment.skill.skillText()
            environment.writeOut(text.hasSuffix("\n") ? text : text + "\n")
            return AgentExitCode.success.rawValue
        } catch {
            environment.writeErr("cruftless: \(describe(error))\n")
            return AgentExitCode.internalError.rawValue
        }
    }

    private static func runRemote(_ command: AgentCommand, json: Bool, _ environment: CLIEnvironment) async -> Int32 {
        guard let request = command.wireRequest else { return AgentExitCode.internalError.rawValue }
        do {
            let path = try environment.socketPath()
            let connector = AgentConnector(
                socketPath: path,
                launcher: environment.launcher,
                welcome: environment.welcome,
                pollInterval: environment.pollInterval,
                launchTimeout: environment.launchTimeout,
                connect: environment.connect
            )
            let connection = try await connector.connect(launchIfNeeded: command.launchesApp)
            let client = AgentClient(clientVersion: environment.clientVersion)
            let timeout = min(TimeInterval(command.responseTimeout), environment.responseTimeoutCap ?? .infinity)
            let writeErr = environment.writeErr
            let response = try await runBlocking {
                defer { connection.close() }
                let welcome = try client.handshake(connection)
                guard welcome.protocolVersion.minor >= request.minimumMinorVersion else {
                    throw AgentError.protocolFailure(olderAppMessage)
                }
                return try client.perform(request, over: connection, timeout: timeout) { update in
                    if let line = AgentRenderer.stateLine(update, json: json) { writeErr(line) }
                }
            }
            emit(AgentRenderer.render(response, json: json), environment)
            return AgentExitMapping.exitCode(for: response, command: command).rawValue
        } catch is AgentLineCodecError {
            environment.writeErr("cruftless: the request is larger than 1 MiB; name fewer items.\n")
            return AgentExitCode.usage.rawValue
        } catch {
            let failure = error as? AgentError ?? .protocolFailure(describe(error))
            emit(AgentRenderer.render(.error(failure), json: json), environment)
            return AgentExitMapping.exitCode(for: failure).rawValue
        }
    }

    static let olderAppMessage = "The running Cruftless is older than this command and does not support that option. Restart Cruftless."

    private static func emit(_ output: RenderedOutput, _ environment: CLIEnvironment) {
        if !output.stdout.isEmpty { environment.writeOut(output.stdout) }
        if !output.stderr.isEmpty { environment.writeErr(output.stderr) }
    }

    private static func describe(_ error: any Error) -> String {
        if let agent = error as? AgentError { return agent.message }
        return String(describing: error)
    }

    /// Runs blocking socket I/O on its own queue so it never parks a cooperative-pool thread.
    private static func runBlocking<T: Sendable>(_ work: @escaping @Sendable () throws -> T) async throws -> T {
        try await withCheckedThrowingContinuation { continuation in
            DispatchQueue(label: "cruftless.cli.io").async {
                continuation.resume(with: Result { try work() })
            }
        }
    }
}
