// Ported from Paperclip (github.com/paperclipai/paperclip),
// packages/adapters/codex-local/src/server/parse.ts at dadbc495
// (`createCodexJsonlParser`, `isCodexHarnessCrash`). MIT, Copyright (c) 2025
// Paperclip AI. Changed: fed a line at a time, the files written kept, what is
// plain text kept apart from the events, the last terminal event remembered. See
// Ported/PAPERCLIP.md.
import Foundation

// theirs: packages/adapters/codex-local/src/server/parse.ts#createCodexJsonlParser at dadbc495
/// A `codex exec --json` stream read line by line, with nothing kept that grows with it.
public struct CodexStreamReader: Sendable {

    public enum Terminal: String, Sendable { case error, completed = "turn.completed", failed = "turn.failed" }

    static let plainLimit = 200
    static let plainLineLimit = 2000

    /// The thread: what is resumed.
    public private(set) var session: String?
    /// The last message the agent wrote.
    public private(set) var summary = ""
    public private(set) var errorMessage: String?
    public private(set) var sawEvent = false
    public private(set) var terminal: Terminal?
    public private(set) var usageReported = false
    /// The counters are the last turn's, whole.
    public private(set) var usageComplete = false
    public private(set) var turns = 0
    /// Lines that are no event, the last ones.
    public private(set) var plain: [String] = []
    public private(set) var lines = 0
    private var input = 0, cached = 0, output = 0
    private var written: [String] = []

    public init() {}

    public static func read(_ stdout: String) -> CodexStreamReader {
        var reader = CodexStreamReader()
        for line in ClaudeStreamReader.lines(of: stdout) { reader.feed(line) }
        return reader
    }

    public mutating func feed(_ raw: String) {
        let line = raw.trimmingCharacters(in: CharacterSet(charactersIn: " \t\r\n"))
        guard !line.isEmpty else { return }
        lines += 1
        guard line.hasPrefix("{"), case .object(let event)? = try? JSONDecoder().decode(Engine.JSON.self, from: Data(line.utf8)) else {
            guard !line.hasPrefix("{") else { return }
            plain.append(String(line.prefix(Self.plainLineLimit)))
            if plain.count > Self.plainLimit { plain.removeFirst(plain.count - Self.plainLimit) }
            return
        }
        take(event)
    }

    private mutating func take(_ event: [String: Engine.JSON]) {
        let type = event.text("type")
        guard !type.isEmpty else { return }
        sawEvent = true
        if let ended = Terminal(rawValue: type) {
            terminal = ended
            count(event.object("usage"))
        }
        switch type {
        case "thread.started": if case let id = event.text("thread_id"), !id.isEmpty { session = id }
        case "turn.started":
            usageComplete = false
            // What an earlier turn ended on says nothing of this one.
            terminal = nil
        case "error": say(event.text("message"))
        case "turn.failed": say(event.object("error").text("message"))
        case "turn.completed": turns += 1
        case "item.completed": item(event.object("item"))
        default: break
        }
    }

    private mutating func say(_ message: String) {
        let message = message.trimmingCharacters(in: .whitespacesAndNewlines)
        if !message.isEmpty { errorMessage = message }
    }

    private mutating func item(_ item: [String: Engine.JSON]) {
        switch item.text("type") {
        case "agent_message": if case let text = item.text("text"), !text.isEmpty { summary = text.trimmingCharacters(in: .whitespacesAndNewlines) }
        case "file_change":
            guard item.text("status") != "failed", case .array(let changes)? = item["changes"] else { return }
            for case .object(let change) in changes where change.text("kind") != "delete" {
                let path = change.text("path")
                if !path.isEmpty, !written.contains(path) { written.append(path) }
            }
        default: break
        }
    }

    /// Only a whole and possible count is one: what is missing is no zero.
    private mutating func count(_ usage: [String: Engine.JSON]) {
        let cachedSaid = usage["cached_input_tokens"].map(Self.number) ?? 0
        guard let read = usage["input_tokens"].flatMap(Self.number), let wrote = usage["output_tokens"].flatMap(Self.number),
              let hit = cachedSaid, hit <= read else {
            usageComplete = false
            return
        }
        usageComplete = true
        usageReported = true
        (input, cached, output) = (read, hit, wrote)
    }

    /// A whole number a double keeps exactly, and no negative one.
    private static func number(_ value: Engine.JSON) -> Int? {
        if case .null = value { return 0 }
        guard case .number(let n) = value, n >= 0, n <= 9_007_199_254_740_991, n == n.rounded() else { return nil }
        return Int(n)
    }

    // MARK: what it read

    /// Codex counts what was cached inside the input; here they are apart.
    public var tokens: TaskTokens { TaskTokens(input: max(0, input - cached), cacheRead: cached, output: output, calls: turns) }
    public var products: [String] { written }

    /// The turn ended well, and the agent wrote something.
    public var completed: Bool { terminal == .completed && !summary.isEmpty }

    // theirs: packages/adapters/codex-local/src/server/parse.ts#isCodexHarnessCrash at dadbc495
    /// The protocol began and nothing ended it: the process died under the agent (a
    /// crash of its tools' transport, a kill), whatever words are in its output.
    public func crashed(exitCode: Int32) -> Bool { exitCode != 0 && sawEvent && terminal == nil }
}

extension [String: Engine.JSON] {
    func text(_ key: String) -> String { if case .string(let v)? = self[key] { return v } else { return "" } }
    func object(_ key: String) -> [String: Engine.JSON] { if case .object(let v)? = self[key] { return v } else { return [:] } }
}
