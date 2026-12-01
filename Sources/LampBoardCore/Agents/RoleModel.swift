import Foundation

/// A role's model (E-N6): the person's word, kept by lampd, or the agent's own default.
/// What a picker offers is the agent's list in Paperclip's order (`choices`); a name it does not
/// list is passed as it is, as the CLI takes it.
public struct RoleModel: Codable, Equatable, Sendable {
    /// Nil: no word of the person's, and the run takes what its team or agent says.
    public var model: String?
    public var explicit: Bool { model != nil }

    public init(model: String?) { self.model = model }

    /// The models an agent is known to have; none for one with no list.
    public static func choices(agent: String) -> [String] {
        switch agent {
        case "claude", "consult": return ClaudeModels.sorted(ClaudeModels.known)
        case "codex": return CodexModels.known
        default: return []
        }
    }

    /// A name a command line can be given: no space, no option, not too long.
    public static func isName(_ id: String) -> Bool {
        id.range(of: #"^[A-Za-z0-9][A-Za-z0-9._:/\[\]-]{0,99}$"#, options: .regularExpression) != nil
    }
}
