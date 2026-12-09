import CruftlessAgentProtocol
import Foundation
import Testing

@Suite("Skill exit table")
struct SkillExitTableTests {
    @Test("The bundled skill's exit table has a row for every exit code")
    func everyExitCodeHasARow() throws {
        let repository = URL(fileURLWithPath: #filePath)
            .deletingLastPathComponent().deletingLastPathComponent()
            .deletingLastPathComponent().deletingLastPathComponent()
        let skill = repository.appendingPathComponent("Cruftless/AgentSkill/cruftless-xcode-android-cleanup/SKILL.md")
        let rows = try String(contentsOf: skill, encoding: .utf8)
            .split(separator: "\n")
            .compactMap { line -> Int32? in
                let cells = line.split(separator: "|", omittingEmptySubsequences: true)
                return cells.first.flatMap { Int32($0.trimmingCharacters(in: .whitespaces)) }
            }
        #expect(rows == AgentExitCode.allCases.map(\.rawValue))
    }
}
