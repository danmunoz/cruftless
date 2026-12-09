import CruftlessAgentProtocol
import Foundation

/// Output text for one response.
public struct RenderedOutput: Sendable, Hashable {
    public let stdout: String
    public let stderr: String
}

public enum AgentRenderer {
    public static func render(_ response: AgentResponse, json: Bool) -> RenderedOutput {
        if json {
            return RenderedOutput(stdout: jsonText(response), stderr: "")
        }
        switch response {
        case let .error(error):
            return RenderedOutput(stdout: "", stderr: "cruftless: \(visible(error.message))\n")
        case let .status(info):
            return RenderedOutput(stdout: status(info), stderr: "")
        case let .scan(result):
            return RenderedOutput(stdout: scan(result), stderr: "")
        case let .list(result):
            return RenderedOutput(stdout: list(result), stderr: "")
        case let .request(snapshot):
            return RenderedOutput(stdout: request(snapshot), stderr: "")
        case let .unknown(kind):
            return RenderedOutput(stdout: "", stderr: "cruftless: unrecognized response '\(visible(kind))'; update cruftless.\n")
        }
    }

    /// The `--json` document: the response object with a top-level `protocol` field (`major.minor`).
    public static func jsonText(_ response: AgentResponse) -> String {
        let options: JSONSerialization.WritingOptions = [.prettyPrinted, .sortedKeys, .withoutEscapingSlashes]
        guard let data = try? JSONEncoder().encode(response),
              var object = (try? JSONSerialization.jsonObject(with: data)) as? [String: Any]
        else { return "{}\n" }
        object["protocol"] = AgentProtocolVersion.current.description
        guard let out = try? JSONSerialization.data(withJSONObject: object, options: options),
              let text = String(data: out, encoding: .utf8)
        else { return "{}\n" }
        return text + "\n"
    }

    /// One stderr line for an interim request state, or nil for any other response.
    public static func stateLine(_ response: AgentResponse, json: Bool) -> String? {
        guard case let .request(snapshot) = response else { return nil }
        guard json else { return "request \(visible(snapshot.requestID)): \(snapshot.state.rawValue)\n" }
        let object: [String: Any] = [
            "kind": "progress",
            "protocol": AgentProtocolVersion.current.description,
            "request": ["requestID": snapshot.requestID, "state": snapshot.state.rawValue]
        ]
        guard let data = try? JSONSerialization.data(withJSONObject: object, options: [.sortedKeys, .withoutEscapingSlashes]),
              let text = String(data: data, encoding: .utf8)
        else { return nil }
        return text + "\n"
    }

    /// Replaces control characters, newlines and escapes included, so text from the app cannot move the cursor.
    public static func visible(_ text: String) -> String {
        String(String.UnicodeScalarView(text.unicodeScalars.map {
            $0.properties.generalCategory == .control ? "\u{FFFD}" : $0
        }))
    }

    public static func bytes(_ count: Int64) -> String {
        ByteCountFormatter.string(fromByteCount: count, countStyle: .file)
    }

    private static func status(_ info: AgentStatusInfo) -> String {
        var lines = ["Cruftless is running."]
        lines.append("app version:  \(visible(info.appVersion ?? "unknown"))")
        lines.append("protocol:     \(info.protocolVersion)")
        lines.append("last scan:    \(visible(info.lastScanAt ?? "none yet"))")
        if info.scanning { lines.append("a scan is running") }
        if info.cleanupInFlight { lines.append("a cleanup is running") }
        if info.requestInFlight { lines.append("a cleanup request is open") }
        return lines.joined(separator: "\n") + "\n"
    }

    private static func scan(_ result: AgentScanResult) -> String {
        var rows: [[String]] = [["LOCATION", "FREEABLE", "TIER", "ITEMS", "REQUESTABLE", "NOTE"]]
        for row in result.locations {
            rows.append([
                visible(row.id),
                row.measured ? bytes(row.freeableBytes) : "~\(bytes(row.freeableBytes))",
                row.tier.rawValue,
                row.itemCount.map(String.init) ?? "-",
                requestForms(row),
                visible(row.needsAccess ?? row.unavailable ?? row.notRequestableReason ?? "")
            ])
        }
        var text = table(rows)
        if let scannedAt = result.scannedAt { text += "scanned \(visible(scannedAt))\n" }
        if result.queued { text += "A scan is queued; try again shortly.\n" }
        return text
    }

    private static func requestForms(_ row: AgentLocationRow) -> String {
        switch (row.allowsItems, row.allowsAll) {
        case (true, true): "items,all"
        case (true, false): "items"
        case (false, true): "all"
        case (false, false): "none"
        }
    }

    private static func list(_ result: AgentListResult) -> String {
        var rows: [[String]] = [["SIZE", "TIER", "ACTION", "NAME", "ID"]]
        for item in result.items {
            let name = item.selectable ? item.name : "\(item.name) (\(item.disabledReason ?? "not selectable"))"
            rows.append([bytes(item.freeableBytes), item.tier.rawValue, item.action.rawValue, visible(name), visible(item.id)])
        }
        var text = table(rows)
        text += result.truncated ? "showing \(result.items.count) of \(result.total)\n" : "\(result.total) items\n"
        return text
    }

    private static func request(_ snapshot: AgentRequestSnapshot) -> String {
        var lines = ["request \(visible(snapshot.requestID)): \(snapshot.state.rawValue)"]
        if let refusal = snapshot.refusal { lines.append(visible(refusal.message)) }
        switch snapshot.state {
        case .staged, .reviewing:
            lines.append("Waiting for the user to approve it in the Cruftless menu bar.")
        case .executing:
            let poll = "cruftless request-status '\(visible(snapshot.requestID))' --wait 60"
            lines.append("Approved. Cruftless is deleting now. Run `\(poll)` for the result.")
        default:
            break
        }
        for outcome in snapshot.outcomes {
            var line = "  \(outcome.status.rawValue): \(visible(outcome.itemID))"
            if let freed = outcome.freedBytes { line += " (\(bytes(freed)) freed)" }
            if let reason = outcome.reason { line += " - \(visible(reason))" }
            lines.append(line)
        }
        if snapshot.userAddedCount > 0 {
            lines.append("The user added \(snapshot.userAddedCount) more items (\(bytes(snapshot.userAddedBytes))).")
        }
        if let freed = snapshot.freedBytes { lines.append("freed: \(bytes(freed))") }
        if let delta = snapshot.freeSpaceDeltaBytes { lines.append("free space change: \(bytes(delta))") }
        return lines.joined(separator: "\n") + "\n"
    }

    /// Aligns columns; the last column stays unpadded when it holds free text.
    static func table(_ rows: [[String]]) -> String {
        guard let columns = rows.first?.count else { return "" }
        var widths = [Int](repeating: 0, count: columns)
        for row in rows {
            for (index, cell) in row.enumerated() {
                widths[index] = max(widths[index], cell.count)
            }
        }
        return rows.map { row in
            row.enumerated().map { index, cell in
                if index == columns - 1 { return cell }
                return cell.padding(toLength: widths[index], withPad: " ", startingAt: 0)
            }.joined(separator: "  ")
        }.joined(separator: "\n") + "\n"
    }
}
