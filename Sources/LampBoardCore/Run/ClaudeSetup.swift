import Foundation

/// How much of the person's own Claude Code a run of lampd's loads (row 37).
///
/// WHY LEAN
/// Run as the person's sessions run, each call of an agent carried the person's
/// whole setup: every skill's listing, the user's CLAUDE.md and rules, 26 agent
/// types, 41 MCP servers' instructions, 16 plugins. Measured on 4 December 2026,
/// Claude Code 2.1.337, the same three-turn probe: the first call's context was
/// 52,091 tokens with all of it and 16,152 lean, the run $0.330 and $0.063. A
/// first task that wrote one line to a file was shown 1.6 M tokens.
///
/// WHAT LEAN KEEPS
/// The project's own settings and CLAUDE.md (`project`, `local`): a project's
/// guard hook (`lampd guard`, P10) is installed there and still runs; the
/// lampboard skill and a role's skills, which come by `--add-dir`; the account's
/// sign-in, which is no setting; the MCP servers a role's grant names
/// (`RunGrant.mcp`), and no other; the tools the role's grant lists.
///
/// WHAT IT DROPS
/// The user's settings: their plugins, skills, agents, CLAUDE.md, rules, hooks,
/// default model and permissions — `Bash` allowed for everything among them on
/// this machine, which no role was granted. Sub-agents and workflows, unless a
/// role's grant names them. `full` is the run as it was, said for a team
/// (`settings.setup`).
public enum ClaudeSetup: String, Codable, Sendable, CaseIterable {
    case lean, full

    /// The setting of a spec, and of a team, that says it.
    public static let setting = "setup"

    /// What a spec asks: lean unless it says full.
    public static func of(_ spec: TaskSpec) -> ClaudeSetup {
        spec.text(setting).flatMap { ClaudeSetup(rawValue: $0.trimmingCharacters(in: .whitespaces).lowercased()) } ?? .lean
    }

    /// The setting sources a lean run loads.
    public static let sources = ["project", "local"]
    /// The tools that start other agents: none for a lean run, unless its grant names them.
    public static let spawning = ["Task", "Agent", "Workflow"]

    /// The words a lean run adds to Claude Code's command line.
    public static let arguments = ["--setting-sources", sources.joined(separator: ","), "--strict-mcp-config",
                                   "--disallowedTools", spawning.joined(separator: ",")]
}
