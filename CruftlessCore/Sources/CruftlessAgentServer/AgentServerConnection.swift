import CruftlessAgentProtocol
import Darwin
import Dispatch
import Foundation
import Synchronization

/// One accepted peer, confined to the server queue: a handshake, then requests one at a time.
final class AgentServerConnection: @unchecked Sendable {
    enum Role {
        case serving
        /// Answers the handshake, then refuses its first request as busy.
        case busy
    }

    private enum Phase {
        case awaitingHello
        case awaitingRequest
        case handling(id: String, generation: UInt64)
        case closing
        case closed
    }

    struct Environment {
        let handler: any AgentRequestHandling
        let appVersion: String?
        let idleTimeout: DispatchTimeInterval
        let context: AgentPeerContext
    }

    static let maxPendingLines = 8
    static let maxOutboundBytes = 8 * AgentLineCodec.maxLineBytes

    let role: Role
    private let descriptor: Int32
    private let queue: DispatchQueue
    private let environment: Environment
    private let onClose: (AgentServerConnection) -> Void
    private let codec = AgentLineCodec()
    private let readSource: any DispatchSourceRead
    private let writeSource: any DispatchSourceWrite
    private let idleTimer: any DispatchSourceTimer
    private var phase = Phase.awaitingHello
    private var buffer = AgentLineBuffer()
    private var pendingLines: [Data] = []
    private var outbound = Data()
    private var isWriteSourceResumed = false
    private var handlerTask: Task<Void, Never>?
    private var generation: UInt64 = 0

    init(
        descriptor: Int32,
        role: Role,
        queue: DispatchQueue,
        environment: Environment,
        onClose: @escaping (AgentServerConnection) -> Void
    ) {
        self.descriptor = descriptor
        self.role = role
        self.queue = queue
        self.environment = environment
        self.onClose = onClose
        readSource = DispatchSource.makeReadSource(fileDescriptor: descriptor, queue: queue)
        writeSource = DispatchSource.makeWriteSource(fileDescriptor: descriptor, queue: queue)
        idleTimer = DispatchSource.makeTimerSource(queue: queue)
    }

    deinit {
        if case .closed = phase { return }
        handlerTask?.cancel()
        cancelSources()
    }

    var isHandling: Bool {
        if case .handling = phase { return true }
        return false
    }

    func start() {
        let closer = DescriptorCloser(descriptor: descriptor, holders: 2)
        let cancelled: @Sendable () -> Void = { closer.release() }
        readSource.setEventHandler { [weak self] in self?.readAvailable() }
        readSource.setCancelHandler(handler: cancelled)
        writeSource.setEventHandler { [weak self] in self?.flush() }
        writeSource.setCancelHandler(handler: cancelled)
        idleTimer.setEventHandler { [weak self] in self?.idleTimeoutFired() }
        idleTimer.schedule(deadline: .now() + environment.idleTimeout)
        idleTimer.resume()
        readSource.resume()
    }

    func close() {
        if case .closed = phase { return }
        phase = .closed
        handlerTask?.cancel()
        handlerTask = nil
        cancelSources()
        onClose(self)
    }

    func prefetchPeerLabel() {
        environment.context.prefetchPeerLabel()
    }

    /// Resumes the write source if needed, since a suspended source must never be released.
    private func cancelSources() {
        idleTimer.cancel()
        if !isWriteSourceResumed {
            writeSource.resume()
            isWriteSourceResumed = true
        }
        writeSource.cancel()
        readSource.cancel()
    }

    // MARK: Reading

    private func readAvailable() {
        var chunk = [UInt8](repeating: 0, count: 65536)
        let count = Darwin.read(descriptor, &chunk, chunk.count)
        if count == 0 { return close() }
        if count < 0 {
            if errno == EAGAIN || errno == EINTR { return }
            return close()
        }
        switch phase {
        case .closing, .closed: return
        case .awaitingHello, .awaitingRequest: rearmIdleTimer()
        case .handling: break
        }
        do {
            pendingLines += try buffer.append(Data(chunk[0 ..< count]))
        } catch {
            return refuseAndClose(.protocolFailure("A message is over the 1 MiB limit."), id: currentRequestID ?? "")
        }
        guard pendingLines.count <= Self.maxPendingLines else {
            return refuseAndClose(.protocolFailure("Too many requests queued on one connection."), id: currentRequestID ?? "")
        }
        processPendingLines()
    }

    private func processPendingLines() {
        while !pendingLines.isEmpty {
            switch phase {
            case .awaitingHello: receiveHello(pendingLines.removeFirst())
            case .awaitingRequest: receiveRequest(pendingLines.removeFirst())
            case .handling, .closing, .closed: return
            }
        }
    }

    private func receiveHello(_ line: Data) {
        guard let hello = try? codec.decode(AgentHello.self, from: line) else {
            return send(AgentResponseEnvelope(id: "", response: .error(.protocolFailure("Expected a handshake line."))))
        }
        enqueue(encodedOrNil(AgentWelcome(appVersion: environment.appVersion)))
        if isClosed { return }
        guard AgentProtocolVersion.current.isCompatible(with: hello.protocolVersion) else {
            let message = "Cruftless speaks protocol \(AgentProtocolVersion.current), this client \(hello.protocolVersion). "
                + "Restart Cruftless."
            return refuseAndClose(.unavailable(.versionMismatch, message), id: "")
        }
        phase = .awaitingRequest
    }

    private func receiveRequest(_ line: Data) {
        let envelope: AgentRequestEnvelope
        do {
            envelope = try codec.decode(AgentRequestEnvelope.self, from: line)
        } catch {
            let id = (try? JSONDecoder().decode(EnvelopeID.self, from: line))?.id ?? ""
            return send(AgentResponseEnvelope(id: id, response: .error(.protocolFailure("Cruftless could not read the request."))))
        }
        guard role == .serving else {
            return refuseAndClose(.busy("Cruftless is answering other requests. Try again shortly."), id: envelope.id)
        }
        generation &+= 1
        phase = .handling(id: envelope.id, generation: generation)
        disarmIdleTimer()
        startHandler(envelope, generation: generation)
    }

    // MARK: Handling

    private func startHandler(_ envelope: AgentRequestEnvelope, generation: UInt64) {
        let id = envelope.id
        let handler = environment.handler
        let context = environment.context
        let reference = WeakConnection(self)
        let emitter = AgentResponseEmitter { [queue] response in
            queue.async { reference.value?.deliver(response, id: id, generation: generation, isFinal: false) }
        }
        handlerTask = Task { [queue] in
            let response = await handler.handle(envelope.request, context: context, emit: emitter)
            queue.async { reference.value?.deliver(response, id: id, generation: generation, isFinal: true) }
        }
    }

    private func deliver(_ response: AgentResponse, id: String, generation: UInt64, isFinal: Bool) {
        guard case let .handling(current, currentGeneration) = phase, current == id, currentGeneration == generation else { return }
        guard isFinal else {
            return enqueue(encodedOrNil(AgentResponseEnvelope(id: id, isFinal: false, response: response)))
        }
        handlerTask = nil
        phase = .awaitingRequest
        send(AgentResponseEnvelope(id: id, response: response))
        if isClosed { return }
        rearmIdleTimer()
        processPendingLines()
    }

    private var currentRequestID: String? {
        if case let .handling(id, _) = phase { return id }
        return nil
    }

    private var isClosed: Bool {
        if case .closed = phase { return true }
        return false
    }

    // MARK: Writing

    /// Writes a final envelope, replacing one too large for a line with an error.
    private func send(_ envelope: AgentResponseEnvelope) {
        let data = encodedOrNil(envelope) ?? encodedOrNil(
            AgentResponseEnvelope(id: envelope.id, response: .error(.protocolFailure("The response is over the 1 MiB limit.")))
        )
        enqueue(data)
    }

    private func refuseAndClose(_ error: AgentError, id: String) {
        send(AgentResponseEnvelope(id: id, response: .error(error)))
        handlerTask?.cancel()
        handlerTask = nil
        if isClosed { return }
        phase = .closing
        rearmIdleTimer()
        flush()
    }

    private func encodedOrNil(_ message: some Encodable) -> Data? {
        try? codec.encode(message)
    }

    private func enqueue(_ data: Data?) {
        guard let data else { return }
        if case .closed = phase { return }
        guard outbound.count + data.count <= Self.maxOutboundBytes else { return close() }
        outbound.append(data)
        flush()
    }

    private func flush() {
        if case .closed = phase { return }
        while !outbound.isEmpty {
            let written = outbound.withUnsafeBytes { raw in
                Darwin.send(descriptor, raw.baseAddress!, raw.count, MSG_DONTWAIT)
            }
            if written > 0 {
                outbound.removeFirst(written)
            } else if errno == EINTR {
                continue
            } else if errno == EAGAIN {
                return setWriteSourceResumed(true)
            } else {
                return close()
            }
        }
        setWriteSourceResumed(false)
        if case .closing = phase { close() }
    }

    private func setWriteSourceResumed(_ resumed: Bool) {
        guard resumed != isWriteSourceResumed else { return }
        isWriteSourceResumed = resumed
        if resumed { writeSource.resume() } else { writeSource.suspend() }
    }

    // MARK: Lifetime

    private func rearmIdleTimer() {
        idleTimer.schedule(deadline: .now() + environment.idleTimeout)
    }

    private func disarmIdleTimer() {
        idleTimer.schedule(deadline: .distantFuture)
    }

    private func idleTimeoutFired() {
        if isHandling { return }
        close()
    }
}

/// Closes a descriptor once every dispatch source reading or writing it has been cancelled.
private final class DescriptorCloser: Sendable {
    private let descriptor: Int32
    private let holders: Mutex<Int>

    init(descriptor: Int32, holders: Int) {
        self.descriptor = descriptor
        self.holders = Mutex(holders)
    }

    func release() {
        let remaining = holders.withLock { count in
            count -= 1
            return count
        }
        if remaining == 0 {
            Darwin.close(descriptor)
        }
    }
}

private final class WeakConnection: Sendable {
    weak let value: AgentServerConnection?

    init(_ value: AgentServerConnection) {
        self.value = value
    }
}

private struct EnvelopeID: Decodable {
    let id: String?
}
