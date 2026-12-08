import CruftlessAgentProtocol

public protocol SkillSource: Sendable {
    func skillText() throws -> String
}

public struct StaticSkillSource: SkillSource {
    public let text: String

    public init(_ text: String) {
        self.text = text
    }

    public func skillText() throws -> String {
        text
    }
}

/// A source for builds that bundle no skill text; `cruftless skill` then exits 1.
public struct MissingSkillSource: SkillSource {
    public init() {}

    public func skillText() throws -> String {
        throw AgentError.protocolFailure("This build does not bundle the skill.")
    }
}
