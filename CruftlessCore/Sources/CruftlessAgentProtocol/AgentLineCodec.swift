import Foundation

public enum AgentLineCodecError: Error, Sendable, Hashable {
    case lineTooLong(Int)
    case invalidMessage(String)
}

/// Newline-delimited JSON: one message per line, at most `maxLineBytes` each.
public struct AgentLineCodec: Sendable {
    public static let maxLineBytes = 1_048_576

    public init() {}

    public func encode(_ message: some Encodable) throws -> Data {
        let encoder = JSONEncoder()
        encoder.outputFormatting = [.sortedKeys, .withoutEscapingSlashes]
        var data = try encoder.encode(message)
        guard data.count <= Self.maxLineBytes else {
            throw AgentLineCodecError.lineTooLong(data.count)
        }
        data.append(0x0A)
        return data
    }

    public func decode<T: Decodable>(_ type: T.Type, from line: Data) throws -> T {
        guard line.count <= Self.maxLineBytes else {
            throw AgentLineCodecError.lineTooLong(line.count)
        }
        do {
            return try JSONDecoder().decode(type, from: line)
        } catch {
            throw AgentLineCodecError.invalidMessage(String(describing: error))
        }
    }
}

/// Accumulates bytes and yields complete lines; throws when a line outgrows the cap.
public struct AgentLineBuffer: Sendable {
    private var pending = Data()

    public init() {}

    public mutating func append(_ data: Data) throws -> [Data] {
        pending.append(data)
        var lines: [Data] = []
        while let newline = pending.firstIndex(of: 0x0A) {
            let line = pending[pending.startIndex ..< newline]
            guard line.count <= AgentLineCodec.maxLineBytes else {
                throw AgentLineCodecError.lineTooLong(line.count)
            }
            if !line.isEmpty {
                lines.append(Data(line))
            }
            pending = Data(pending[pending.index(after: newline)...])
        }
        guard pending.count <= AgentLineCodec.maxLineBytes else {
            throw AgentLineCodecError.lineTooLong(pending.count)
        }
        return lines
    }
}
