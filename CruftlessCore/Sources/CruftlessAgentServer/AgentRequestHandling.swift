import CruftlessAgentProtocol
import Darwin
import Dispatch
import Synchronization

/// Answers one request off the server queue, treating task cancellation as the requester gone: stop waiting, keep staged work.
public protocol AgentRequestHandling: Sendable {
    func handle(_ request: AgentRequest, context: AgentPeerContext, emit: AgentResponseEmitter) async -> AgentResponse
}

/// Streams non-final state lines for the request being handled; lines sent after the final response are dropped.
public struct AgentResponseEmitter: Sendable {
    private let send: @Sendable (AgentResponse) -> Void

    public init(_ send: @escaping @Sendable (AgentResponse) -> Void) {
        self.send = send
    }

    public func callAsFunction(_ response: AgentResponse) {
        send(response)
    }
}

/// Who is on the other end of a connection.
public struct AgentPeerContext: Sendable {
    public let uid: uid_t
    public let pid: pid_t?
    private let label: LazyPeerLabel

    public init(uid: uid_t, pid: pid_t?, peerLabel: @escaping @Sendable () -> AgentPeerLabel) {
        self.uid = uid
        self.pid = pid
        label = LazyPeerLabel(resolve: peerLabel)
    }

    /// The peer label, a hint resolved once per connection off the caller's thread.
    public func peerLabel() async -> AgentPeerLabel {
        await label.value()
    }

    /// Starts resolving the label in the background so the ancestor walk runs close to the connect.
    func prefetchPeerLabel() {
        label.prefetch()
    }
}

final class LazyPeerLabel: Sendable {
    private enum State {
        case idle
        case resolving([CheckedContinuation<AgentPeerLabel, Never>])
        case resolved(AgentPeerLabel)
    }

    private static let queue = DispatchQueue(label: "com.danmunoz.Cruftless.agent-server.label")
    private let resolve: @Sendable () -> AgentPeerLabel
    private let state = Mutex(State.idle)

    init(resolve: @escaping @Sendable () -> AgentPeerLabel) {
        self.resolve = resolve
    }

    func prefetch() {
        let shouldStart = state.withLock { state in
            guard case .idle = state else { return false }
            state = .resolving([])
            return true
        }
        if shouldStart { startResolving() }
    }

    func value() async -> AgentPeerLabel {
        await withCheckedContinuation { continuation in
            let action = state.withLock { state -> (resolved: AgentPeerLabel?, start: Bool) in
                switch state {
                case let .resolved(label):
                    return (label, false)
                case let .resolving(waiters):
                    state = .resolving(waiters + [continuation])
                    return (nil, false)
                case .idle:
                    state = .resolving([continuation])
                    return (nil, true)
                }
            }
            if let label = action.resolved { continuation.resume(returning: label) }
            if action.start { startResolving() }
        }
    }

    private func startResolving() {
        Self.queue.async { [self] in
            let label = resolve()
            let waiters = state.withLock { state in
                defer { state = .resolved(label) }
                if case let .resolving(waiters) = state { return waiters }
                return []
            }
            for waiter in waiters {
                waiter.resume(returning: label)
            }
        }
    }
}
