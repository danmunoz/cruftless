// Request and response unions encode as a flat object with a `kind` tag, so a newer peer can add fields
// and kinds without breaking an older decoder.

private struct RequestWire: Codable {
    var kind: String
    var refresh: Bool?
    var location: String?
    var selector: AgentSelector?
    var limit: Int?
    var items: [String]?
    var all: Bool?
    var wait: Int?
    var waitForSlot: Int?
    var requestID: String?
}

extension AgentRequest: Codable {
    public init(from decoder: any Decoder) throws {
        let wire = try RequestWire(from: decoder)
        switch wire.kind {
        case "status":
            self = .status
        case "scan":
            self = .scan(refresh: wire.refresh ?? false)
        case "list":
            guard let location = wire.location else { throw Self.missing("location", wire.kind, decoder) }
            self = .list(location: location, selector: wire.selector, limit: wire.limit)
        default:
            self = try Self.decodeRequestLifecycle(wire, decoder)
        }
    }

    public func encode(to encoder: any Encoder) throws {
        var wire = RequestWire(kind: "")
        switch self {
        case .status:
            wire.kind = "status"
        case let .scan(refresh):
            wire.kind = "scan"
            wire.refresh = refresh
        case let .list(location, selector, limit):
            wire.kind = "list"
            wire.location = location
            wire.selector = selector
            wire.limit = limit
        default:
            fillRequestLifecycle(&wire)
        }
        try wire.encode(to: encoder)
    }

    private static func decodeRequestLifecycle(_ wire: RequestWire, _ decoder: any Decoder) throws -> AgentRequest {
        switch wire.kind {
        case "stage":
            guard let location = wire.location else { throw missing("location", wire.kind, decoder) }
            let target = try stageTarget(wire, decoder)
            return .stage(AgentStageRequest(
                location: location,
                target: target,
                waitSeconds: wire.wait ?? 0,
                waitForSlotSeconds: wire.waitForSlot ?? 0
            ))
        case "requestStatus":
            guard let id = wire.requestID else { throw missing("requestID", wire.kind, decoder) }
            return .requestStatus(id: id, wait: wire.wait)
        case "cancel":
            guard let id = wire.requestID else { throw missing("requestID", wire.kind, decoder) }
            return .cancel(id: id)
        default:
            return .unknown(wire.kind)
        }
    }

    private static func stageTarget(_ wire: RequestWire, _ decoder: any Decoder) throws -> AgentStageTarget {
        guard [wire.items != nil, wire.selector != nil, wire.all == true].count(where: { $0 }) <= 1 else {
            throw DecodingError.dataCorrupted(
                .init(codingPath: decoder.codingPath, debugDescription: "stage names more than one target")
            )
        }
        if let items = wire.items { return .items(items) }
        if let selector = wire.selector { return .selector(selector) }
        return wire.all == true ? .all : .unknown
    }

    private func fillRequestLifecycle(_ wire: inout RequestWire) {
        switch self {
        case let .stage(stage):
            wire.kind = "stage"
            wire.location = stage.location
            wire.wait = stage.waitSeconds
            wire.waitForSlot = stage.waitForSlotSeconds > 0 ? stage.waitForSlotSeconds : nil
            switch stage.target {
            case let .items(items): wire.items = items
            case let .selector(selector): wire.selector = selector
            case .all: wire.all = true
            case .unknown: break
            }
        case let .requestStatus(id, wait):
            wire.kind = "requestStatus"
            wire.requestID = id
            wire.wait = wait
        case let .cancel(id):
            wire.kind = "cancel"
            wire.requestID = id
        case let .unknown(kind):
            wire.kind = kind
        case .status, .scan, .list:
            break
        }
    }

    private static func missing(_ field: String, _ kind: String, _ decoder: any Decoder) -> DecodingError {
        .dataCorrupted(.init(codingPath: decoder.codingPath, debugDescription: "\(kind) request lacks \(field)"))
    }
}

private struct ResponseWire: Codable {
    var kind: String
    var status: AgentStatusInfo?
    var scan: AgentScanResult?
    var list: AgentListResult?
    var request: AgentRequestSnapshot?
    var error: AgentError?
}

extension AgentResponse: Codable {
    public init(from decoder: any Decoder) throws {
        let wire = try ResponseWire(from: decoder)
        switch (wire.kind, wire.status, wire.scan, wire.list, wire.request, wire.error) {
        case let ("status", value?, _, _, _, _): self = .status(value)
        case let ("scan", _, value?, _, _, _): self = .scan(value)
        case let ("list", _, _, value?, _, _): self = .list(value)
        case let ("request", _, _, _, value?, _): self = .request(value)
        case let ("error", _, _, _, _, value?): self = .error(value)
        default: self = .unknown(wire.kind)
        }
    }

    public func encode(to encoder: any Encoder) throws {
        var wire = ResponseWire(kind: "")
        switch self {
        case let .status(value):
            wire.kind = "status"
            wire.status = value
        case let .scan(value):
            wire.kind = "scan"
            wire.scan = value
        case let .list(value):
            wire.kind = "list"
            wire.list = value
        case let .request(value):
            wire.kind = "request"
            wire.request = value
        case let .error(value):
            wire.kind = "error"
            wire.error = value
        case let .unknown(kind):
            wire.kind = kind
        }
        try wire.encode(to: encoder)
    }
}
