// Ported from Paperclip (github.com/paperclipai/paperclip),
// packages/adapters/claude-local/src/index.ts and packages/adapters/codex-local/src/index.ts at
// dadbc495 (each model's reasoning efforts). MIT, Copyright (c) 2025 Paperclip AI. Changed: one
// role's effort kept by lampd beside its model, the team's when none is said; see Ported/PAPERCLIP.md.
import Foundation

/// A role's effort (T-L29): the person's word, kept by lampd; nil takes the team's.
public struct RoleEffort: Codable, Equatable, Sendable {
    public var effort: String?
    public var explicit: Bool { effort != nil }
    public init(effort: String?) { self.effort = effort }
}

/// How hard an agent may be told to think, by its model (T-L29).
public enum RoleEfforts {

    // theirs: packages/adapters/claude-local/src/index.ts#claudeLocalReasoningEffortsForModel at dadbc495
    public static func claude(_ model: String) -> [String] {
        var id = model.trimmed.lowercased()
        if id.hasSuffix("[1m]") { id = String(id.dropLast(4)) }
        for prefix in ["us.", "eu.", "apac.", "global.", "jp.", "au."] where id.hasPrefix(prefix + "anthropic.") { id = String(id.dropFirst(prefix.count)) }
        if id.hasPrefix("anthropic.") { id = String(id.dropFirst("anthropic.".count)) }
        func matches(_ pattern: String) -> Bool { id.range(of: pattern, options: .regularExpression) != nil }
        if matches("^claude-haiku-") { return [] }
        if matches("^claude-(opus-5(-5)?|opus-4-[78]|sonnet-5(-5)?|fable-5(-[12])?)$") { return ["low", "medium", "high", "xhigh", "max"] }
        if matches("^claude-(opus|sonnet)-4-6(-v1)?$") { return ["low", "medium", "high", "max"] }
        return ["low", "medium", "high"]
    }

    // theirs: packages/adapters/codex-local/src/index.ts#codexLocalReasoningEffortsForModel at dadbc495
    public static func codex(_ model: String) -> [String] {
        switch model.trimmed.lowercased() {
        case "gpt-6.2-sol", "gpt-6.2-astra", "gpt-6-astra", "gpt-6.1-sol", "gpt-6-sol", "gpt-5.6-sol", "gpt-5.6-terra": return ["low", "medium", "high", "xhigh", "max", "ultra"]
        case "gpt-6-luna", "gpt-5.6-luna": return ["low", "medium", "high", "xhigh", "max"]
        default: return ["minimal", "low", "medium", "high", "xhigh"]
        }
    }

    /// Why this effort is not one of the model's; nil when it is, when none is said, or when
    /// which model runs is not said.
    public static func refusal(_ config: ProbeConfig) -> String? {
        let effort = config.effort.trimmed, model = config.model.trimmed
        guard !effort.isEmpty else { return nil }
        let known: [String]
        switch config.agent {
        case .claude: known = model.isEmpty ? ["low", "medium", "high", "xhigh", "max"] : claude(model)
        case .codex: known = codex(model)
        default: return "\(config.agent.label) takes no effort"
        }
        if known.isEmpty { return "\(model) takes no effort" }
        return known.contains(effort) ? nil : "\(effort) is not an effort of \(model.isEmpty ? config.agent.label : model): \(known.joined(separator: ", "))"
    }
}

extension RoleEfforts {
    /// What a role's Settings offer for its agent and the model it runs; none where its runs take none.
    public static func choices(agent: String, model: String?) -> [String] {
        switch agent {
        // Only Claude Code's runs are given an effort (`--effort`): the others' would be a word that does nothing.
        case "claude": return claude(model ?? "")
        default: return []
        }
    }

    /// A word that may be an effort: lower-case letters, short.
    public static func isWord(_ text: String) -> Bool {
        !text.isEmpty && text.count <= 16 && text.allSatisfy { $0.isASCII && $0.isLowercase }
    }
}

extension CrewRolePage {
    /// Its Settings speak of Claude Code's engine and effort only when its runs start on Claude Code (T-L29).
    public func runsClaudeCode(agent: RoleSettings.Agent) -> Bool { (adapter.map { $0 == "claude" } ?? true) && [.claude, .consult].contains(agent) }
}
