import CruftlessAgentProtocol
import Darwin

/// The peer's credentials as the kernel reports them.
public struct AgentPeerCredentials: Sendable, Hashable {
    public let uid: uid_t
    public let pid: pid_t?

    public init(uid: uid_t, pid: pid_t?) {
        self.uid = uid
        self.pid = pid
    }
}

public protocol AgentPeerCredentialReading: Sendable {
    /// Returns nil when the kernel cannot say who the peer is.
    func credentials(of descriptor: Int32) -> AgentPeerCredentials?
}

/// Reads `getpeereid` for the uid and `LOCAL_PEERPID` for the pid.
public struct SocketPeerCredentialReader: AgentPeerCredentialReading {
    public init() {}

    public func credentials(of descriptor: Int32) -> AgentPeerCredentials? {
        var uid: uid_t = 0
        var gid: gid_t = 0
        guard getpeereid(descriptor, &uid, &gid) == 0 else { return nil }
        var pid: pid_t = 0
        var length = socklen_t(MemoryLayout<pid_t>.size)
        let pidRead = getsockopt(descriptor, SOL_LOCAL, LOCAL_PEERPID, &pid, &length) == 0
        return AgentPeerCredentials(uid: uid, pid: pidRead && pid > 0 ? pid : nil)
    }
}

public struct AgentServerConfiguration: Sendable {
    public var socketPath: String
    /// Sent in the handshake welcome.
    public var appVersion: String?
    /// The running app's bundle, skipped when naming the requester.
    public var ownBundlePath: String?
    /// Connections served at once, with as many again answered `busy` and the rest closed unanswered.
    public var maxConnections: Int
    /// How long a connection may wait on its peer between lines, never applied while a request is being handled.
    public var idleTimeout: Duration
    public var expectedUID: uid_t
    public var credentialReader: any AgentPeerCredentialReading
    public var processTable: any AgentProcessTableReading

    public init(
        socketPath: String,
        appVersion: String? = nil,
        ownBundlePath: String? = nil,
        maxConnections: Int = 4,
        idleTimeout: Duration = .seconds(30),
        expectedUID: uid_t = getuid(),
        credentialReader: any AgentPeerCredentialReading = SocketPeerCredentialReader(),
        processTable: any AgentProcessTableReading = LiveProcessTable()
    ) {
        self.socketPath = socketPath
        self.appVersion = appVersion
        self.ownBundlePath = ownBundlePath
        self.maxConnections = maxConnections
        self.idleTimeout = idleTimeout
        self.expectedUID = expectedUID
        self.credentialReader = credentialReader
        self.processTable = processTable
    }
}

public enum AgentSocketServerError: Error, Sendable, Hashable {
    case alreadyStarted
    case pathTooLong(String)
    /// The socket's folder is not a directory owned by this account.
    case directoryUnusable(path: String, reason: String)
    /// Another instance holds the lock or listens at the path.
    case anotherInstanceOwnsSocket(String)
    /// Something that is not this account's stale socket sits at the path.
    case pathOccupied(path: String, reason: String)
    case systemCall(name: String, code: Int32)
}
