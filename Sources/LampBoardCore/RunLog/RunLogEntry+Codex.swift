// Ported from Paperclip (github.com/paperclipai/paperclip),
// packages/adapters/codex-local/src/ui/parse-stdout.ts at dadbc495
// (`parseCodexStdoutLine`). MIT, Copyright (c) 2025 Paperclip AI. Changed: one shape
// of entry; what a command answers without the command, which its call said; a turn's
// beginning and end say nothing. See Ported/PAPERCLIP.md.
import Foundation

/// A record of `codex exec --json` as a person reads it.
extension RunLogEntry {

    // theirs: packages/adapters/codex-local/src/ui/parse-stdout.ts#parseCodexStdoutLine at dadbc495
    /// Nil when the record is not Codex's.
    static func codex(_ type: String, _ object: [String: Any], line: String, _ one: (Kind, String, String?) -> RunLogEntry) -> [RunLogEntry]? {
        switch type {
        case "thread.started": return [one(.start, "Codex started (model \(text(object["model"], "codex")))", nil)]
        case "turn.started", "turn.completed", "item.updated": return []
        case "turn.failed":
            let why = errorText(object["error"] ?? object["message"] ?? "")
            return [one(.error, why.isEmpty ? "turn failed" : why, nil)]
        case "error":
            let why = errorText(object["message"] ?? object["error"] ?? object)
            return [one(.stderr, why.isEmpty ? line : why, nil)]
        case "item.started", "item.completed":
            guard let item = object["item"] as? [String: Any] else { return [] }
            return codexItem(item, done: type == "item.completed", one)
        default: return nil
        }
    }

    private static func text(_ value: Any?, _ fallback: String = "") -> String {
        guard let text = value as? String, !text.isEmpty else { return fallback }
        return text
    }

    // theirs: packages/adapters/codex-local/src/ui/parse-stdout.ts#parseCodexItem at dadbc495
    private static func codexItem(_ item: [String: Any], done: Bool, _ one: (Kind, String, String?) -> RunLogEntry) -> [RunLogEntry] {
        let type = text(item["type"]), bad = isBad(item)
        switch type {
        case "agent_message": return words(.say, item, one)
        case "reasoning": return words(.thinking, item, one)
        case "command_execution":
            guard done else { return [one(.tool, flat(text(item["command"])), type)] }
            let code = (item["exit_code"] as? NSNumber)?.intValue
            let output = text(item["aggregated_output"]).replacingOccurrences(of: #"\s+$"#, with: "", options: .regularExpression)
            let failed = bad || (code ?? 0) != 0
            let said = [failed ? code.map { "exit \($0)" } : nil, output.isEmpty ? nil : output].compactMap { $0 }.joined(separator: "\n")
            return [one(failed ? .error : .output, said.isEmpty ? text(item["status"], "completed") : said, nil)]
        case "file_change":
            guard done else { return [] }
            let changes = (item["changes"] as? [Any] ?? []).compactMap { $0 as? [String: Any] }.map { "\(text($0["kind"], "update")) \(text($0["path"], "unknown"))" }
            if changes.isEmpty { return [one(bad ? .error : .note, bad ? "file changes failed" : "file changes applied", nil)] }
            let more = changes.count > 6 ? " (+\(changes.count - 6) more)" : ""
            return [one(bad ? .error : .tool, changes.prefix(6).joined(separator: ", ") + more, type)]
        case "error":
            guard done else { return [] }
            let why = errorText(item["message"] ?? item["error"] ?? item)
            return [one(.stderr, why.isEmpty ? "error" : why, nil)]
        default:
            return tool(item, type, done: done, bad: bad, one)
        }
    }

    private static func words(_ kind: Kind, _ item: [String: Any], _ one: (Kind, String, String?) -> RunLogEntry) -> [RunLogEntry] {
        let said = text(item["text"])
        return said.isEmpty ? [] : [one(kind, said, nil)]
    }

    private static func isBad(_ item: [String: Any]) -> Bool {
        item["is_error"] as? Bool == true || ["failed", "errored", "error", "cancelled"].contains(text(item["status"]))
    }

    // theirs: packages/adapters/codex-local/src/ui/parse-stdout.ts#parseToolUseItem at dadbc495
    /// A tool of a server's, or an item of a kind nobody here knows.
    private static func tool(_ item: [String: Any], _ type: String, done: Bool, bad: Bool, _ one: (Kind, String, String?) -> RunLogEntry) -> [RunLogEntry] {
        let known = ["tool_use", "tool_result", "mcp_tool_call", "web_search"].contains(type)
        let name = text(item["name"], text(item["tool"], type.isEmpty ? "unknown" : type))
        guard known else { return done ? [one(.note, "\(type.isEmpty ? "unknown" : type) \(text(item["status"], "completed"))", nil)] : [] }
        guard done else { return [one(.tool, argument(item["input"] ?? item["arguments"] ?? item["query"]), name)] }
        let raw = item["content"] ?? item["output"] ?? item["result"] ?? item["error"] ?? item["message"]
        let said = raw.map { errorText($0) } ?? ""
        return [one(bad ? .error : .output, said.isEmpty ? "\(name) \(bad ? "failed" : "completed")" : said, nil)]
    }
}
