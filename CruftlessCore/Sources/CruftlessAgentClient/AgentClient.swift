import CruftlessAgentProtocol
import Foundation

/// Handshake and request exchange over an established connection.
public struct AgentClient: Sendable {
    public let clientVersion: String?

    public init(clientVersion: String? = nil) {
        self.clientVersion = clientVersion
    }

    /// Sends the hello and checks the welcome's major version.
    public func handshake(_ connection: AgentConnection) throws -> AgentWelcome {
        let codec = AgentLineCodec()
        let deadline = AgentDeadline(seconds: 10)
        try connection.send(codec.encode(AgentHello(clientVersion: clientVersion)), deadline: deadline)
        let line = try connection.readLine(deadline: deadline)
        let welcome: AgentWelcome
        do {
            welcome = try codec.decode(AgentWelcome.self, from: line)
        } catch {
            throw AgentError.protocolFailure("Cruftless sent an unreadable handshake.")
        }
        guard AgentProtocolVersion.current.isCompatible(with: welcome.protocolVersion) else {
            throw AgentError.unavailable(
                .versionMismatch,
                "Cruftless speaks protocol \(welcome.protocolVersion), this client \(AgentProtocolVersion.current). Restart Cruftless."
            )
        }
        return welcome
    }

    /// Sends one request and returns its final response; state updates reach `onUpdate`.
    /// Throws `AgentLineCodecError.lineTooLong` when the request does not fit in one line.
    public func perform(
        _ request: AgentRequest,
        over connection: AgentConnection,
        timeout: TimeInterval,
        requestID: String = UUID().uuidString,
        onUpdate: (AgentResponse) -> Void = { _ in }
    ) throws -> AgentResponse {
        let codec = AgentLineCodec()
        let deadline = AgentDeadline(seconds: timeout)
        try connection.send(codec.encode(AgentRequestEnvelope(id: requestID, request: request)), deadline: deadline)
        while true {
            let line = try connection.readLine(deadline: deadline)
            let envelope: AgentResponseEnvelope
            do {
                envelope = try codec.decode(AgentResponseEnvelope.self, from: line)
            } catch {
                throw AgentError.protocolFailure("Cruftless sent an unreadable response.")
            }
            guard envelope.id == requestID else {
                throw AgentError.protocolFailure("Cruftless answered a different request.")
            }
            if envelope.isFinal {
                return envelope.response
            }
            onUpdate(envelope.response)
        }
    }
}
