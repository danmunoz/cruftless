import CruftlessAgentProtocol
import Darwin
import Dispatch
import Foundation

/// The app's Unix socket listener, with all state on one serial queue so nothing blocks the cooperative pool.
public final class AgentSocketServer: @unchecked Sendable {
    private enum State {
        case idle
        case running
        case stopped
    }

    static let acceptRetryDelay = DispatchTimeInterval.milliseconds(100)
    private static let queueKey = DispatchSpecificKey<UUID>()

    public let configuration: AgentServerConfiguration
    private let handler: any AgentRequestHandling
    private let queue = DispatchQueue(label: "com.danmunoz.Cruftless.agent-server")
    private let queueToken = UUID()
    private var state = State.idle
    private var listener: (any DispatchSourceRead)?
    private var isListenerSuspended = false
    private var socketIdentity: AgentSocketFile.Identity?
    private var lockDescriptor: Int32 = -1
    private var connections: [ObjectIdentifier: AgentServerConnection] = [:]

    public init(configuration: AgentServerConfiguration, handler: any AgentRequestHandling) {
        self.configuration = configuration
        self.handler = handler
        queue.setSpecific(key: Self.queueKey, value: queueToken)
    }

    deinit {
        if DispatchQueue.getSpecific(key: Self.queueKey) == queueToken {
            tearDown()
        } else {
            queue.sync { tearDown() }
        }
    }

    /// Prepares the 0700 folder, takes the lock, claims the path, and starts accepting.
    public func start() throws {
        dispatchPrecondition(condition: .notOnQueue(queue))
        try queue.sync {
            guard case .idle = state else { throw AgentSocketServerError.alreadyStarted }
            let path = configuration.socketPath
            let uid = configuration.expectedUID
            _ = try AgentSocketFile.address(for: path)
            try AgentSocketFile.prepareDirectory((path as NSString).deletingLastPathComponent, uid: uid)
            let lock = try AgentSocketFile.lock(path, uid: uid)
            let bound: (descriptor: Int32, identity: AgentSocketFile.Identity)
            do {
                try AgentSocketFile.claim(path, uid: uid)
                bound = try AgentSocketFile.bind(path)
            } catch {
                AgentSocketFile.unlock(lock)
                throw error
            }
            let descriptor = bound.descriptor
            let source = DispatchSource.makeReadSource(fileDescriptor: descriptor, queue: queue)
            source.setEventHandler { [weak self] in self?.acceptPending(on: descriptor) }
            source.setCancelHandler { Darwin.close(descriptor) }
            source.resume()
            listener = source
            socketIdentity = bound.identity
            lockDescriptor = lock
            state = .running
        }
    }

    /// Closes every connection and the listener, removes the socket it bound, and does nothing on a second call.
    public func stop() {
        dispatchPrecondition(condition: .notOnQueue(queue))
        queue.sync { tearDown() }
    }

    var connectionCount: Int {
        queue.sync { connections.count }
    }

    private func tearDown() {
        guard case .running = state else {
            state = .stopped
            return
        }
        state = .stopped
        if let listener {
            if isListenerSuspended { listener.resume() }
            listener.cancel()
        }
        listener = nil
        let open = connections.values
        connections.removeAll()
        for connection in open {
            connection.close()
        }
        if let socketIdentity {
            AgentSocketFile.release(configuration.socketPath, identity: socketIdentity)
        }
        AgentSocketFile.unlock(lockDescriptor)
        lockDescriptor = -1
    }

    private func acceptPending(on descriptor: Int32) {
        while case .running = state, !isListenerSuspended {
            let accepted = accept(descriptor, nil, nil)
            if accepted >= 0 {
                admit(accepted)
                continue
            }
            switch errno {
            case EINTR: continue
            case EMFILE, ENFILE, ENOBUFS, ENOMEM: return pauseAccepting()
            default: return
            }
        }
    }

    /// Stops accepting briefly when descriptors run out, instead of spinning on a listener that stays readable.
    private func pauseAccepting() {
        guard let listener, !isListenerSuspended else { return }
        listener.suspend()
        isListenerSuspended = true
        queue.asyncAfter(deadline: .now() + Self.acceptRetryDelay) { [weak self] in self?.resumeAccepting() }
    }

    private func resumeAccepting() {
        guard case .running = state, let listener, isListenerSuspended else { return }
        isListenerSuspended = false
        listener.resume()
    }

    private func admit(_ descriptor: Int32) {
        _ = fcntl(descriptor, F_SETFD, FD_CLOEXEC)
        _ = fcntl(descriptor, F_SETFL, fcntl(descriptor, F_GETFL) | O_NONBLOCK)
        var enable: Int32 = 1
        setsockopt(descriptor, SOL_SOCKET, SO_NOSIGPIPE, &enable, socklen_t(MemoryLayout<Int32>.size))
        guard let credentials = configuration.credentialReader.credentials(of: descriptor),
              credentials.uid == configuration.expectedUID,
              let role = nextRole() else {
            Darwin.close(descriptor)
            return
        }
        let connection = AgentServerConnection(
            descriptor: descriptor,
            role: role,
            queue: queue,
            environment: environment(for: credentials),
            onClose: { [weak self] in self?.connections[ObjectIdentifier($0)] = nil }
        )
        connections[ObjectIdentifier(connection)] = connection
        connection.start()
        if role == .serving {
            connection.prefetchPeerLabel()
        }
    }

    private func nextRole() -> AgentServerConnection.Role? {
        let serving = connections.values.count { $0.role == .serving }
        if serving < configuration.maxConnections { return .serving }
        if connections.count - serving < configuration.maxConnections { return .busy }
        return nil
    }

    private func environment(for credentials: AgentPeerCredentials) -> AgentServerConnection.Environment {
        let ownBundlePath = configuration.ownBundlePath
        let processTable = configuration.processTable
        let pid = credentials.pid
        let context = AgentPeerContext(uid: credentials.uid, pid: pid) {
            guard let pid else { return AgentPeerLabel(tool: nil, app: nil) }
            return AgentPeerLabel.resolve(peerPID: pid, ownBundlePath: ownBundlePath, processTable: processTable)
        }
        return AgentServerConnection.Environment(
            handler: handler,
            appVersion: configuration.appVersion,
            idleTimeout: Self.dispatchInterval(configuration.idleTimeout),
            context: context
        )
    }

    private static func dispatchInterval(_ duration: Duration) -> DispatchTimeInterval {
        let (seconds, attoseconds) = duration.components
        let nanoseconds = seconds.multipliedReportingOverflow(by: 1_000_000_000)
        guard !nanoseconds.overflow else { return .never }
        return .nanoseconds(Int(nanoseconds.partialValue + attoseconds / 1_000_000_000))
    }
}
