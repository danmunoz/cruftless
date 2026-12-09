import CruftlessAgentProtocol
import Foundation
import Testing

@Suite("Skill scan row fields")
struct SkillScanFieldTests {
    @Test("Every scan row field the bundled skill's read step names is a key of the JSON row")
    func namedFieldsAreRowKeys() throws {
        let repository = URL(fileURLWithPath: #filePath)
            .deletingLastPathComponent().deletingLastPathComponent()
            .deletingLastPathComponent().deletingLastPathComponent()
        let skill = repository.appendingPathComponent("Cruftless/AgentSkill/cruftless-xcode-android-cleanup/SKILL.md")
        let text = try String(contentsOf: skill, encoding: .utf8)
        let step = try #require(text.split(separator: "\n").first { $0.hasPrefix("1. Read:") })
        let spans = step.split(separator: "`", omittingEmptySubsequences: false).enumerated()
            .filter { $0.offset % 2 == 1 }.map { String($0.element) }
        let named = Set(spans.filter { !$0.contains(" ") })

        let row = AgentLocationRow(
            id: "derivedData",
            title: "Derived Data",
            platform: "apple",
            tier: .regen,
            freeableBytes: 1,
            measured: true,
            needsAccess: "access",
            unavailable: "unavailable",
            itemCount: 1,
            allowsItems: true,
            allowsAll: true,
            notRequestableReason: "reason"
        )
        let object = try JSONSerialization.jsonObject(with: JSONEncoder().encode(row)) as? [String: Any]
        let keys = try Set(#require(object).keys)

        #expect(spans.contains { $0.hasPrefix("cruftless scan --refresh") })
        #expect(named.isSuperset(of: ["allowsItems", "allowsAll", "notRequestableReason", "measured"]))
        #expect(named.isSubset(of: keys), "not row keys: \(named.subtracting(keys).sorted())")
    }
}
