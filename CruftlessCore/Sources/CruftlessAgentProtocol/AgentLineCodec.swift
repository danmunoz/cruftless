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
        let (lines, consumed) = try pending.withUnsafeBytes { raw in try Self.split(raw) }
        if consumed > 0 {
            pending = Data(pending.dropFirst(consumed))
        }
        guard pending.count <= AgentLineCodec.maxLineBytes else {
            throw AgentLineCodecError.lineTooLong(pending.count)
        }
        return lines
    }

    /// Returns the non-empty complete lines and how many bytes they used, skipping empty lines without copying.
    private static func split(_ raw: UnsafeRawBufferPointer) throws -> ([Data], Int) {
        guard let base = raw.baseAddress else { return ([], 0) }
        var lines: [Data] = []
        var start = 0
        while start < raw.count, let found = memchr(base + start, 0x0A, raw.count - start) {
            let newline = base.distance(to: UnsafeRawPointer(found))
            let length = newline - start
            guard length <= AgentLineCodec.maxLineBytes else {
                throw AgentLineCodecError.lineTooLong(length)
            }
            if length > 0 {
                lines.append(Data(bytes: base + start, count: length))
            }
            start = newline + 1
        }
        return (lines, start)
    }
}
