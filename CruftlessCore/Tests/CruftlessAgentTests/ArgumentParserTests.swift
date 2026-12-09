import CruftlessAgentClient
import CruftlessAgentProtocol
import Testing

@Suite("Argument Parser Tests")
struct ArgumentParserTests {
    private func parse(_ arguments: String...) throws -> AgentInvocation {
        try AgentArgumentParser.parse(arguments)
    }

    private func expectUsageError(_ arguments: [String], sourceLocation: SourceLocation = #_sourceLocation) {
        #expect(throws: AgentUsageError.self, sourceLocation: sourceLocation) {
            try AgentArgumentParser.parse(arguments)
        }
    }

    @Test("Simple commands")
    func simpleCommands() throws {
        #expect(try parse("status").command == .status)
        #expect(try parse("skill").command == .skill)
        #expect(try parse("scan").command == .scan(refresh: false))
        #expect(try parse("scan", "--refresh").command == .scan(refresh: true))
        #expect(try parse("cancel", "req-1").command == .cancel(id: "req-1"))
        #expect(try parse("request-status", "req-1").command == .requestStatus(id: "req-1", wait: nil))
        #expect(try parse("request-status", "req-1", "--wait", "5").command == .requestStatus(id: "req-1", wait: 5))
    }

    @Test("Global flags appear anywhere")
    func globalFlagsAppearAnywhere() throws {
        #expect(try parse("--json", "status").json)
        #expect(try parse("scan", "--json").json)
        #expect(try parse("status").json == false)
        let help = try parse("--help")
        #expect(help.help && help.command == nil)
        #expect(try parse("list", "x", "--help").help)
        for code in AgentExitCode.allCases where code != .success {
            #expect(AgentArgumentParser.usage.contains("\(code.rawValue) "))
        }
    }

    @Test("List arguments")
    func listArguments() throws {
        #expect(try parse("list", "derivedData").command == .list(location: "derivedData", selector: nil, limit: nil))
        #expect(
            try parse("list", "simulators", "--select", "unavailable", "--limit", "5").command
                == .list(location: "simulators", selector: .unavailable, limit: 5)
        )
        #expect(
            try parse("list", "--limit", "3", "derivedData", "--select", "orphaned").command
                == .list(location: "derivedData", selector: .orphaned, limit: 3)
        )
    }

    @Test("Request items are taken verbatim")
    func requestItemsAreTakenVerbatim() throws {
        let ids = ["derivedData-/Users/me/Library/Developer/Xcode/DerivedData/My App-abc", "/set:UDID-1", "runtime#21A5", "a b"]
        let parsed = try AgentArgumentParser.parse(["request", "xcode", "--items"] + ids + ["--wait", "7"])
        #expect(parsed.command == .request(location: "xcode", target: .items(ids), wait: 7))
        let leading = try AgentArgumentParser.parse(["request", "loc", "--items", "x#1", "y:2"])
        #expect(leading.command == .request(location: "loc", target: .items(["x#1", "y:2"]), wait: 60))
    }

    @Test("Request selector and all")
    func requestSelectorAndAll() throws {
        #expect(try parse("request", "l", "--select", "orphaned").command == .request(
            location: "l",
            target: .selector(.orphaned),
            wait: 60
        ))
        #expect(try parse("request", "l", "--all", "--wait", "0").command == .request(location: "l", target: .all, wait: 0))
    }

    @Test("Request takes --wait-for-slot, defaulting to 0, and waits for both in the response timeout")
    func requestWaitForSlot() throws {
        let parsed = try parse("request", "l", "--all", "--wait-for-slot", "45", "--wait", "30").command
        #expect(parsed == .request(location: "l", target: .all, wait: 30, waitForSlot: 45))
        #expect(parsed?.responseTimeout == 45 + 30 + 15)
        #expect(try parse("request", "l", "--all").command == .request(location: "l", target: .all, wait: 60, waitForSlot: 0))
        #expect(throws: AgentUsageError.self) { try parse("request", "l", "--all", "--wait-for-slot", "-1") }
        #expect(throws: AgentUsageError.self) { try parse("request-status", "r", "--wait-for-slot", "5") }
        #expect(AgentArgumentParser.usage.contains("--wait-for-slot"))
    }

    @Test("Wait accepts the cap")
    func waitAcceptsTheCap() throws {
        #expect(try parse("request-status", "r", "--wait", "3600").command == .requestStatus(id: "r", wait: 3600))
    }

    @Test("Usage errors")
    func usageErrors() {
        expectUsageError([])
        expectUsageError(["frobnicate"])
        expectUsageError(["status", "extra"])
        expectUsageError(["scan", "--bogus"])
        expectUsageError(["list"])
        expectUsageError(["list", "loc", "--limit", "0"])
        expectUsageError(["list", "loc", "--limit", "x"])
        expectUsageError(["list", "loc", "--limit"])
        expectUsageError(["list", "loc", "--select", "stale"])
        expectUsageError(["list", "loc", "--select", "unknown"])
        expectUsageError(["request", "loc"])
        expectUsageError(["request", "loc", "--all", "--select", "orphaned"])
        expectUsageError(["request", "loc", "--items", "a", "--all"])
        expectUsageError(["request", "loc", "--items"])
        expectUsageError(["request", "loc", "--items", "--all"])
        expectUsageError(["request", "--all"])
        expectUsageError(["request", "loc", "--all", "--wait", "-1"])
        expectUsageError(["request", "loc", "--all", "--wait", "3601"])
        expectUsageError(["request", "loc", "--all", "--wait", "99999999999999999999"])
        expectUsageError(["request-status", "r", "--wait", "9223372036854775807"])
        expectUsageError(["list", "loc", "--limit", "99999999999999999999"])
        expectUsageError(["request-status"])
        expectUsageError(["cancel"])
        expectUsageError(["cancel", "a", "b"])
    }
}
