import Foundation
import LampBoardCore

/// `lampd skill` with no verb, `--reference`, `path`, `hook` and `list --run`: the agents'
/// manual, as this `lampd` has it (D236). The rest of `lampd skill` is the skills kept (`SkillCommand`).
public enum ManualCommand {

    /// Whether `lampd skill …` asks for the manual: no verb, `path`, `hook`, `list --run`.
    public static func asks(_ arguments: [String]) -> Bool {
        let verb = arguments.dropFirst().first ?? ""
        return verb.isEmpty || verb.hasPrefix("--") || verb == "path" || verb == "hook" || (verb == "list" && arguments.contains("--run"))
    }

    /// What it prints, or why it cannot.
    public static func run(_ skill: AgentSkill, words: [String], reference: String?) -> Result<String, LampDError> {
        switch words.first {
        case nil:
            let path = reference.map { "references/\($0).md" } ?? "SKILL.md"
            guard let file = skill.files.first(where: { $0.path == path }) else {
                let names = skill.files.filter { $0.path.hasPrefix("references/") }.map { String($0.path.dropFirst(11).dropLast(3)) }
                return .failure(.invalid("skill: --reference is one of \(names.joined(separator: ", "))"))
            }
            return .success(file.text)
        case "path":
            return Result { try AgentSkill.inside(skill.materialise()) }.mapError { .io("\($0)") }
        case "list":
            let entries = SkillSelection.snapshot(nil, available: [AgentManual.name], host: skill.host, hostLocation: "~/.claude/skills")
            let encoder = JSONEncoder()
            encoder.outputFormatting = [.sortedKeys, .prettyPrinted, .withoutEscapingSlashes]
            return .success((try? encoder.encode(entries)).map { String(decoding: $0, as: UTF8.self) } ?? "[]")
        case "hook":
            return hook(skill)
        case let word?:
            return .failure(.invalid("skill: unknown argument \(word)"))
        }
    }

    /// For Claude Code's `SessionStart`, where a project installs it: one line with the
    /// manual's path. Nothing installs it by itself.
    static func hook(_ skill: AgentSkill) -> Result<String, LampDError> {
        Result {
            let path = try AgentSkill.inside(skill.materialise())
            let line = "To ask the person, hand them a step, report a problem or say what you decided, read \(path)/SKILL.md first."
            let output: [String: Any] = ["hookSpecificOutput": ["hookEventName": "SessionStart", "additionalContext": line]]
            return String(decoding: try JSONSerialization.data(withJSONObject: output, options: [.sortedKeys, .withoutEscapingSlashes]), as: UTF8.self)
        }.mapError { .io("\($0)") }
    }
}
