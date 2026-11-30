// Ported from Paperclip (github.com/paperclipai/paperclip),
// packages/adapters/claude-local/src/ui/parse-stdout.ts at dadbc495,
// `parseClaudeStdoutLine`. MIT, Copyright (c) 2025 Paperclip AI. Changed: one
// shape of entry for every record, the tool's argument in a few words, a record
// nobody reads (a status, a partial message) is nothing; a text is cut and says
// by how much. See Ported/PAPERCLIP.md.
import Foundation

/// One thing a person reads in a run's log. A record of the stream is none, one
/// or several.
public struct RunLogEntry: Codable, Equatable, Sendable {

    public enum Kind: String, Codable, Sendable, CaseIterable {
        /// The agent's words, and its thinking.
        case say, thinking
        /// What the agent was given: the task, a message.
        case given
        /// A tool asked for, and what it gave back.
        case tool, output
        /// A tool that failed, a run that ended badly, the machine's own trouble.
        case error
        case stderr
        /// A line of the process's that is no record.
        case out
        /// The session's beginning, and the run's result.
        case start, result
        /// `lampd`'s own.
        case note
    }

    /// The record's number in the log, and which of its entries this is.
    public var seq: Int
    public var part: Int
    public var at: Date
    public var kind: Kind
    public var text: String
    /// The tool's name; the argument is in `text`.
    public var tool: String?
    /// Characters of it that are not here.
    public var cut: Int?
    /// The process has not ended the line; the stream's next entry has it whole.
    public var open: Bool?

    public init(seq: Int, part: Int = 0, at: Date, kind: Kind, text: String, tool: String? = nil, cut: Int? = nil, open: Bool? = nil) {
        self.seq = seq
        self.part = part
        self.at = at
        self.kind = kind
        self.text = text
        self.tool = tool
        self.cut = cut
        self.open = open
    }

    /// A kind a newer `lampd` adds is a note here, never a page that cannot be read.
    public init(from decoder: Decoder) throws {
        let c = try decoder.container(keyedBy: CodingKeys.self)
        seq = try c.decode(Int.self, forKey: .seq)
        part = try c.decodeIfPresent(Int.self, forKey: .part) ?? 0
        at = try c.decode(Date.self, forKey: .at)
        kind = Kind(rawValue: try c.decode(String.self, forKey: .kind)) ?? .note
        text = try c.decode(String.self, forKey: .text)
        tool = try c.decodeIfPresent(String.self, forKey: .tool)
        cut = try c.decodeIfPresent(Int.self, forKey: .cut)
        open = try c.decodeIfPresent(Bool.self, forKey: .open)
    }

    /// Characters of one entry a page carries.
    public static let textLimit = 4000
    /// Entries of one record.
    public static let partLimit = 200

    // MARK: a record's entries

    /// Whole texts: what is searched. `clipped` is what is sent.
    public static func entries(_ record: RunLogRecord) -> [RunLogEntry] {
        var out = raw(record)
        if out.count > partLimit {
            let more = out.count - partLimit
            out = Array(out.prefix(partLimit))
            out.append(RunLogEntry(seq: record.seq, at: record.at, kind: .note, text: "\(more) more parts of this record are in the log"))
        }
        if record.omitted > 0 {
            out.append(RunLogEntry(seq: record.seq, at: record.at, kind: .note, text: "\(record.omitted) bytes of this line were too many to keep"))
        }
        return out.enumerated().map { index, entry in
            var entry = entry
            entry.part = index
            if record.open { entry.open = true }
            return entry
        }
    }

    public func clipped(_ limit: Int = RunLogEntry.textLimit) -> RunLogEntry {
        // Bytes first: counting characters of megabytes is not free.
        guard text.utf8.count > limit, text.count > limit else { return self }
        var out = self
        out.text = String(text.prefix(limit))
        out.cut = text.count - limit
        return out
    }

    private static func raw(_ record: RunLogRecord) -> [RunLogEntry] {
        func one(_ kind: Kind, _ text: String, tool: String? = nil) -> RunLogEntry {
            RunLogEntry(seq: record.seq, at: record.at, kind: kind, text: text, tool: tool)
        }
        switch record.stream {
        case .sys: return record.end ? [] : [one(record.lost > 0 ? .error : .note, record.text)]
        case .err: return record.text.isEmpty ? [] : [one(.stderr, record.text)]
        case .out: break
        }
        let line = record.text.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !line.isEmpty else { return [] }
        guard line.hasPrefix("{"), let object = (try? JSONSerialization.jsonObject(with: Data(line.utf8))) as? [String: Any],
              let type = object["type"] as? String else { return [one(.out, record.text)] }
        switch type {
        case "system":
            guard object["subtype"] as? String == "init" else { return [] }
            let model = object["model"] as? String ?? "unknown"
            return [one(.start, "Claude started (model \(model))")]
        case "assistant": return said(object, one) ?? [one(.out, record.text)]
        case "user": return given(object, one) ?? [one(.out, record.text)]
        case "result": return result(object, one)
        case "rate_limit_event", "stream_event", "control_request", "control_response", "keep_alive": return []
        default: return codex(type, object, line: line, one) ?? [one(.out, record.text)]
        }
    }

    private typealias Make = (Kind, String, String?) -> RunLogEntry

    private static func blocks(_ object: [String: Any]) -> [[String: Any]] {
        ((object["message"] as? [String: Any])?["content"] as? [Any] ?? []).compactMap { $0 as? [String: Any] }
    }

    private static func said(_ object: [String: Any], _ one: Make) -> [RunLogEntry]? {
        var out: [RunLogEntry] = []
        // What Claude Code says in the agent's place when the provider refused.
        let refused = object["isApiErrorMessage"] as? Bool == true || object["error"] is String
        for block in blocks(object) {
            switch block["type"] as? String {
            case "text": if let text = block["text"] as? String, !text.isEmpty { out.append(one(refused ? .error : .say, text, nil)) }
            case "thinking": if let text = block["thinking"] as? String, !text.isEmpty { out.append(one(.thinking, text, nil)) }
            case "tool_use":
                let name = (block["name"] as? String) ?? "unknown"
                out.append(one(.tool, argument(block["input"]), name))
            default: continue
            }
        }
        return out.isEmpty ? nil : out
    }

    private static func given(_ object: [String: Any], _ one: Make) -> [RunLogEntry]? {
        var out: [RunLogEntry] = []
        if let text = (object["message"] as? [String: Any])?["content"] as? String, !text.isEmpty { out.append(one(.given, text, nil)) }
        for block in blocks(object) {
            switch block["type"] as? String {
            case "text": if let text = block["text"] as? String, !text.isEmpty { out.append(one(.given, text, nil)) }
            case "tool_result":
                let text: String
                if let whole = block["content"] as? String { text = whole } else {
                    text = (block["content"] as? [Any] ?? []).compactMap { ($0 as? [String: Any])?["text"] as? String }.joined(separator: "\n")
                }
                out.append(one(block["is_error"] as? Bool == true ? .error : .output, text, nil))
            default: continue
            }
        }
        return out.isEmpty ? nil : out
    }

    private static func result(_ object: [String: Any], _ one: Make) -> [RunLogEntry] {
        let text = object["result"] as? String ?? ""
        let errors = (object["errors"] as? [Any] ?? []).map(errorText).filter { !$0.isEmpty }
        let bad = object["is_error"] as? Bool == true || (object["subtype"] as? String)?.hasPrefix("error") == true
        let words = ([text] + errors).filter { !$0.isEmpty }.joined(separator: "\n")
        return [one(bad ? .error : .result, words.isEmpty ? (object["subtype"] as? String ?? "ended") : words, nil)]
    }

    static func errorText(_ value: Any) -> String {
        if let text = value as? String { return text }
        guard let object = value as? [String: Any] else { return "" }
        for key in ["message", "error", "code"] { if let text = object[key] as? String, !text.isEmpty { return text } }
        return (try? JSONSerialization.data(withJSONObject: object, options: [.sortedKeys])).map { String(decoding: $0, as: UTF8.self) } ?? ""
    }

    /// What a tool was asked, in one line: the command, the file, the address;
    /// never a file's content.
    static func argument(_ input: Any?) -> String {
        if let text = input as? String { return flat(text) }
        guard let object = input as? [String: Any] else { return "" }
        for key in ["command", "file_path", "notebook_path", "path", "pattern", "url", "query", "skill", "description", "subject"] {
            if let text = object[key] as? String, !text.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty { return flat(text) }
        }
        return ""
    }

    static func flat(_ text: String) -> String { text.split(whereSeparator: \.isWhitespace).joined(separator: " ") }
}
