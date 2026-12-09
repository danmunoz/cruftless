import CruftlessAgentClient
import CruftlessCore
import Testing

@Suite("Agent client welcome key")
struct AgentWelcomeKeyTests {
    @Test("The client reads the same defaults key the app writes")
    func keysMatch() {
        #expect(PreferencesWelcomeReader.key == WelcomePolicy.completedKey)
    }
}
