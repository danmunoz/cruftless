import CruftlessAgentProtocol
import CruftlessAgentServer
import Darwin
import Foundation
import os

/// Starts and stops the app's agent socket server, and a failed start leaves the app running without one.
@MainActor
public final class AgentServerController {
    /// Why the server is not running after `start`, for the log only.
    public enum StartFailure: Sendable, Equatable {
        case anotherInstanceOwnsSocket
        case pathTooLong
        case other(String)
    }

    private static let logger = Logger(subsystem: "com.danmunoz.Cruftless", category: "AgentServer")

    private var server: AgentSocketServer?
    private var handler: AgentBridgeHandler?

    public init() {}

    public var isRunning: Bool {
        server != nil
    }

    /// Binds the socket and starts answering, or logs and returns why it did not.
    @discardableResult
    public func start(
        host: any AgentRequestHost,
        variant: AgentSocketVariant,
        appVersion: String?,
        ownBundlePath: String?,
        socketPath: String? = nil,
        timing: AgentBridgeHandler.Timing = .init()
    ) -> StartFailure? {
        guard server == nil else { return nil }
        let handler = AgentBridgeHandler(host: host, appVersion: appVersion, timing: timing)
        do {
            let path = try socketPath ?? AgentSocketPath.current(variant: variant)
            let configuration = AgentServerConfiguration(
                socketPath: path,
                appVersion: appVersion,
                ownBundlePath: ownBundlePath,
                expectedUID: getuid()
            )
            let server = AgentSocketServer(configuration: configuration, handler: handler)
            try server.start()
            self.server = server
            self.handler = handler
            Self.logger.info("Agent server listening")
            return nil
        } catch {
            let failure = Self.failure(for: error)
            switch failure {
            case .anotherInstanceOwnsSocket:
                Self.logger.notice("Agent server not started: another Cruftless instance owns the socket")
            case .pathTooLong:
                Self.logger.error("Agent server not started: the socket path is too long")
            case let .other(description):
                Self.logger.error("Agent server not started: \(description, privacy: .private)")
            }
            return failure
        }
    }

    /// Ends open waits as lost, closes every connection and removes the socket, once.
    public func stop() {
        handler?.shutDown()
        server?.stop()
        server = nil
        handler = nil
    }

    static func failure(for error: any Error) -> StartFailure {
        switch error as? AgentSocketServerError {
        case .anotherInstanceOwnsSocket: return .anotherInstanceOwnsSocket
        case .pathTooLong: return .pathTooLong
        default: break
        }
        if let agent = error as? AgentError, agent.reason == .socketPathTooLong { return .pathTooLong }
        return .other(String(describing: error))
    }
}
