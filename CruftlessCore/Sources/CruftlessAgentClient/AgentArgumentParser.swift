import CruftlessAgentProtocol

public struct AgentUsageError: Error, Sendable, Hashable {
    public let message: String

    public init(_ message: String) {
        self.message = message
    }
}

public struct AgentInvocation: Sendable, Hashable {
    public let command: AgentCommand?
    public let json: Bool
    public let help: Bool
}

/// Parses the arguments after the executable name.
public enum AgentArgumentParser {
    public static let defaultWaitSeconds = 60
    public static let maxWaitSeconds = 3600

    public static let usage = """
    usage: cruftless [--json] <command>

    commands:
      status                                  Reachability, versions and requests in flight
      scan [--refresh]                        One row per tracked location
      list <location> [--select <selector>] [--limit N]
                                              Items in one location, largest first
      request <location> (--items <id>... | --select <selector> | --all) [--wait <s>] [--wait-for-slot <s>]
                                              Ask the user to approve a cleanup (default wait 60 s);
                                              --wait-for-slot waits, in turn, while Cruftless is busy
      request-status <request-id> [--wait <s>]
      cancel <request-id>
      skill                                   Print the agent skill

    selectors: orphaned, unavailable
    options: --json prints one JSON document on stdout; --help prints this text
    request and request-status print each state change (staged, reviewing,
    executing) to stderr as it happens, one JSON object per line with --json.

    exit codes:
      0 ok            4 declined      7 ran, some items not done
      1 internal      5 expired, cancelled or unknown request id
      2 usage         6 app unavailable   8 waiting for the user, or scan queued
      3 refused at planning   9 busy  10 approved, still deleting
    """

    private static let optionNames: Set<String> = [
        "--items", "--select", "--all", "--wait", "--wait-for-slot", "--limit", "--refresh", "--json", "--help"
    ]

    public static func parse(_ arguments: [String]) throws -> AgentInvocation {
        var json = false
        var help = false
        var rest: [String] = []
        for argument in arguments {
            switch argument {
            case "--json": json = true
            case "--help", "-h": help = true
            default: rest.append(argument)
            }
        }
        guard let name = rest.first else {
            if help { return AgentInvocation(command: nil, json: json, help: true) }
            throw AgentUsageError("missing command")
        }
        if help { return AgentInvocation(command: nil, json: json, help: true) }
        var reader = ArgumentReader(Array(rest.dropFirst()))
        let command = try parseCommand(name, &reader)
        return AgentInvocation(command: command, json: json, help: false)
    }

    private static func parseCommand(_ name: String, _ reader: inout ArgumentReader) throws -> AgentCommand {
        switch name {
        case "status":
            try reader.finish()
            return .status
        case "skill":
            try reader.finish()
            return .skill
        case "scan":
            let refresh = reader.flag("--refresh")
            try reader.finish()
            return .scan(refresh: refresh)
        case "list":
            let selector = try reader.selector()
            let limit = try reader.integer("--limit", minimum: 1, maximum: Int(Int32.max))
            let location = try reader.positional("location")
            try reader.finish()
            return .list(location: location, selector: selector, limit: limit)
        case "request":
            return try parseRequest(&reader)
        case "request-status":
            let wait = try reader.integer("--wait", minimum: 0, maximum: maxWaitSeconds)
            let id = try reader.positional("request-id")
            try reader.finish()
            return .requestStatus(id: id, wait: wait)
        case "cancel":
            let id = try reader.positional("request-id")
            try reader.finish()
            return .cancel(id: id)
        default:
            throw AgentUsageError("unknown command '\(name)'")
        }
    }

    private static func parseRequest(_ reader: inout ArgumentReader) throws -> AgentCommand {
        let items = try reader.items()
        let selector = try reader.selector()
        let all = reader.flag("--all")
        let wait = try reader.integer("--wait", minimum: 0, maximum: maxWaitSeconds) ?? defaultWaitSeconds
        let waitForSlot = try reader.integer("--wait-for-slot", minimum: 0, maximum: maxWaitSeconds) ?? 0
        let location = try reader.positional("location")
        try reader.finish()
        let chosen = [items != nil, selector != nil, all].count(where: { $0 })
        guard chosen == 1 else {
            throw AgentUsageError("request needs exactly one of --items, --select, --all")
        }
        let target: AgentStageTarget =
            if let items { .items(items) } else if let selector { .selector(selector) } else { .all }
        return .request(location: location, target: target, wait: wait, waitForSlot: waitForSlot)
    }

    private struct ArgumentReader {
        var remaining: [String]

        init(_ remaining: [String]) {
            self.remaining = remaining
        }

        mutating func flag(_ name: String) -> Bool {
            guard let index = remaining.firstIndex(of: name) else { return false }
            remaining.remove(at: index)
            return true
        }

        mutating func value(_ name: String) throws -> String? {
            guard let index = remaining.firstIndex(of: name) else { return nil }
            guard index + 1 < remaining.count else { throw AgentUsageError("\(name) needs a value") }
            let value = remaining[index + 1]
            remaining.removeSubrange(index ... (index + 1))
            return value
        }

        mutating func integer(_ name: String, minimum: Int, maximum: Int) throws -> Int? {
            guard let text = try value(name) else { return nil }
            guard let number = Int(text), (minimum ... maximum).contains(number) else {
                throw AgentUsageError("\(name) needs a whole number from \(minimum) to \(maximum)")
            }
            return number
        }

        mutating func selector() throws -> AgentSelector? {
            guard let text = try value("--select") else { return nil }
            guard let selector = AgentSelector(rawValue: text), AgentSelector.userSelectable.contains(selector) else {
                let known = AgentSelector.userSelectable.map(\.rawValue).joined(separator: ", ")
                throw AgentUsageError("unknown selector '\(text)' (known: \(known))")
            }
            return selector
        }

        /// Collects the ids after `--items` verbatim, up to the next option.
        mutating func items() throws -> [String]? {
            guard let index = remaining.firstIndex(of: "--items") else { return nil }
            var end = index + 1
            while end < remaining.count, !AgentArgumentParser.optionNames.contains(remaining[end]) {
                end += 1
            }
            let ids = Array(remaining[(index + 1) ..< end])
            guard !ids.isEmpty else { throw AgentUsageError("--items needs at least one id") }
            remaining.removeSubrange(index ..< end)
            return ids
        }

        mutating func positional(_ label: String) throws -> String {
            guard let first = remaining.first else {
                throw AgentUsageError("missing <\(label)>")
            }
            guard !first.hasPrefix("--") else {
                throw AgentUsageError("unexpected option '\(first)'")
            }
            return remaining.removeFirst()
        }

        func finish() throws {
            if let extra = remaining.first {
                throw AgentUsageError("unexpected argument '\(extra)'")
            }
        }
    }
}
