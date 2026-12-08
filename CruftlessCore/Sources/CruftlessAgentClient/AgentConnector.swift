import CruftlessAgentProtocol
import Foundation

/// Connects to the app, launching it first when the command allows.
public struct AgentConnector: Sendable {
    public let socketPath: String
    public let launcher: any AppLaunching
    public let welcome: any WelcomeStateReading
    public let pollInterval: Duration
    public let launchTimeout: Duration
    public let connectFunction: @Sendable (String) throws -> AgentConnection

    public init(
        socketPath: String,
        launcher: any AppLaunching,
        welcome: any WelcomeStateReading,
        pollInterval: Duration = .milliseconds(20),
        launchTimeout: Duration = .seconds(10),
        connect: @escaping @Sendable (String) throws -> AgentConnection = { try AgentConnection.connect(path: $0) }
    ) {
        self.socketPath = socketPath
        self.launcher = launcher
        self.welcome = welcome
        self.pollInterval = pollInterval
        self.launchTimeout = launchTimeout
        connectFunction = connect
    }

    public func connect(launchIfNeeded: Bool) async throws -> AgentConnection {
        do {
            return try connectFunction(socketPath)
        } catch let error as AgentError where error.reason == .notRunning {
            guard launchIfNeeded else { throw error }
        }
        guard welcome.isWelcomeCompleted() else {
            throw AgentError.unavailable(.setupNotFinished, "Open Cruftless once to finish setup.")
        }
        try await launcher.launch()
        return try await waitForSocket()
    }

    private func waitForSocket() async throws -> AgentConnection {
        let clock = ContinuousClock()
        let deadline = clock.now.advanced(by: launchTimeout)
        while true {
            do {
                return try connectFunction(socketPath)
            } catch let error as AgentError where error.reason == .notRunning {
                guard clock.now < deadline else {
                    throw AgentError.unavailable(.willNotLaunch, "Cruftless did not start listening within \(launchSeconds) seconds.")
                }
                try await Task.sleep(for: pollInterval)
            }
        }
    }

    private var launchSeconds: String {
        let parts = launchTimeout.components
        let seconds = Double(parts.seconds) + Double(parts.attoseconds) / 1e18
        return String(format: "%g", seconds)
    }
}
