import CruftlessAgentClient
import CruftlessAgentProtocol
import Foundation
import Testing

@Suite("Bundle Skill Source Tests")
struct BundleSkillSourceTests {
    private static let app = URL(fileURLWithPath: "/Applications/Cruftless.app")

    private func source(
        app: URL? = BundleSkillSourceTests.app,
        identifier: String? = AppBundleLocator.expectedBundleIdentifier,
        read: @escaping @Sendable (URL) throws -> Data
    ) -> BundleSkillSource {
        BundleSkillSource(enclosingApp: { app }, readFile: read, bundleIdentifier: { _ in identifier })
    }

    private func failure(_ source: BundleSkillSource) -> AgentError? {
        do {
            _ = try source.skillText()
            return nil
        } catch {
            return error as? AgentError
        }
    }

    @Test("reads the skill from the enclosing app's Resources")
    func readsFromResources() throws {
        let source = source { url in
            #expect(url.path == "/Applications/Cruftless.app/Contents/Resources/skills/cruftless-xcode-android-cleanup/SKILL.md")
            return Data("# skill\n".utf8)
        }
        #expect(try source.skillText() == "# skill\n")
    }

    @Test("a binary outside an app reports not installed")
    func outsideApp() {
        let error = failure(source(app: nil) { _ in Data() })
        #expect(error?.kind == .appUnavailable)
        #expect(error?.reason == .notInstalled)
    }

    @Test("an app with another bundle identifier is refused")
    func wrongBundle() {
        let error = failure(source(identifier: "com.example.other") { _ in Data() })
        #expect(error?.kind == .appUnavailable)
        #expect(error?.reason == .notInstalled)
    }

    @Test("an unreadable file is a protocol failure naming the path")
    func unreadable() {
        struct Failure: Error {}
        let error = failure(source { _ in throw Failure() })
        #expect(error?.kind == .protocolError)
        let file = "/Applications/Cruftless.app/Contents/Resources/skills/cruftless-xcode-android-cleanup/SKILL.md"
        #expect(error?.message.contains(file) == true)
    }

    @Test("invalid UTF-8 is refused")
    func invalidUTF8() {
        let error = failure(source { _ in Data([0xFF, 0xFE, 0xFD]) })
        #expect(error?.kind == .protocolError)
        #expect(error?.message.contains("UTF-8") == true)
    }
}
