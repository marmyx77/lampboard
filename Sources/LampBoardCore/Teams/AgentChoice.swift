import Foundation

/// The agents a role can run (§9, §21): one list for every sheet that asks.
/// Each is offered only when the machine has its program; Codex only when it
/// is installed. A role's lamp reads working, waiting and ready only for the
/// agents whose transcripts LampBoard reads; the others show open or closed.
public enum AgentChoice: String, CaseIterable, Sendable, Codable {
    case claude, antigravity, opencode, command, codex, gemini

    public init(_ agent: RoleSettings.Agent) {
        switch agent {
        case .claude, .consult: self = .claude
        case .codex: self = .codex
        case .gemini: self = .gemini
        case .antigravity: self = .antigravity
        case .opencode: self = .opencode
        case .command: self = .command
        }
    }

    /// What the sidecar writes for it.
    public var agent: RoleSettings.Agent {
        switch self {
        case .claude: return .claude
        case .antigravity: return .antigravity
        case .opencode: return .opencode
        case .command: return .command
        case .codex: return .codex
        case .gemini: return .gemini
        }
    }

    public var label: String {
        switch self {
        case .claude: return "Claude Code"
        case .antigravity: return "Antigravity"
        case .opencode: return "opencode"
        case .command: return "Your command"
        case .codex: return "Codex"
        case .gemini: return "Gemini CLI"
        }
    }

    /// The program looked for on the machine; nil for the person's own command.
    public var program: String? {
        switch self {
        case .claude: return "claude"
        case .antigravity: return "agy"
        case .opencode: return "opencode"
        case .command: return nil
        case .codex: return "codex"
        case .gemini: return "gemini"
        }
    }

    /// The same agent in New session's list (`SessionAgent`, r5.3 §21); the
    /// person's command has no single one: a role names it by `command`.
    public var session: SessionAgent? {
        switch self {
        case .claude: return .claudeCode
        case .antigravity: return .antigravity
        case .opencode: return .opencode
        case .codex: return .codex
        // New session does not start it yet: a role does.
        case .command, .gemini: return nil
        }
    }

    /// The programs of `AgentRoster` installed on a machine, as `offered` takes them.
    public static func installed(folders: [String], home: String, fileManager: FileManager = .default) -> Set<String> {
        Set(allCases.compactMap(\.program).filter { AgentRoster.isInstalled($0, folders: folders, home: home, fileManager: fileManager) })
    }

    /// Its name in a sheet of a machine with these programs: one that was chosen and is
    /// no more there says so (E-P4). An empty set is a machine nobody looked at.
    public func title(installed: Set<String>) -> String {
        guard let program, !installed.isEmpty, !installed.contains(program) else { return label }
        return label + " (not installed)"
    }

    /// Whether its lamp can say more than open or closed.
    public var readsState: Bool { self == .claude || self == .codex }

    /// The choices for a machine with these programs. Claude Code and the
    /// person's command are always there; Codex only when it is installed.
    /// `current` stays in the list, so a team written elsewhere still reads.
    public static func offered(installed: Set<String>, current: AgentChoice? = nil) -> [AgentChoice] {
        allCases.filter { choice in
            choice == current || choice == .claude || choice == .command || choice.program.map(installed.contains) == true
                || (choice != .codex && installed.isEmpty)
        }
    }
}
