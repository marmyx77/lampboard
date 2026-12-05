// Ported from Paperclip (github.com/paperclipai/paperclip),
// packages/adapters/claude-local/src/server/parse.ts at dadbc495,
// `createClaudeStreamParser`. MIT, Copyright (c) 2025 Paperclip AI. Changed: the
// cache written kept apart, the API error and the rate limit the run ended on
// kept, the files written read from the tool calls, what is kept is bounded. See
// Ported/PAPERCLIP.md.
import Foundation

/// A headless run's stream read line by line, once, with nothing kept that grows
/// with it: a run that prints 500 MB is read in what its answer takes.
///
/// A line ends at a newline (`\n`, with a `\r` before it or not) and at nothing
/// else: U+2028 and U+0085 are characters of a JSON string (E22).
// theirs: packages/adapters/claude-local/src/server/parse.ts#createClaudeStreamParser at dadbc495
public struct ClaudeStreamReader {

    /// The assistant's words kept for a run that writes no result.
    static let textLimit = 1 << 20
    /// Plain lines kept for the diagnosis, the last ones.
    static let modelLimit = 1 << 18
    static let plainLimit = 200
    static let plainLineLimit = 2000
    /// Tools that move nothing.
    static let readingTools: Set<String> = ["Read", "Glob", "Grep", "LS", "NotebookRead", "WebFetch", "WebSearch", "TodoWrite", "TodoRead", "ToolSearch",
                                            "BashOutput", "TaskOutput", "Skill", "AskUserQuestion", "ExitPlanMode", "EnterPlanMode", "Monitor", "Sleep"]
    static let writingTools = ["Write", "Edit", "MultiEdit", "NotebookEdit"]

    public private(set) var session: String?
    public private(set) var model: String?
    /// What Claude Code said it signs its requests with.
    public private(set) var keySource: String?
    public private(set) var result: [String: Any]?
    public private(set) var lastMessageId: String?
    /// The API error the main line ended on: cleared by an answer after it.
    public private(set) var error: ClaudeErrorEvidence?
    /// The window that refused, when one does; else the last one spoken of. One
    /// of another kind that only warns takes nothing back.
    public var limit: ClaudeRateLimit? { limits.last(where: \.rejected) ?? limits.last }
    /// The last word on each kind of window, the latest last.
    private var limits: [ClaudeRateLimit] = []
    /// The words of a model on the main line, the last of them: they are the model's,
    /// wherever they are said again.
    public private(set) var modelText: String?
    public private(set) var plain: [String] = []
    /// A model answered, or a tool was asked for: the run did something.
    public private(set) var worked = false
    /// Any line came, record or not.
    public private(set) var lines = 0

    /// The run went on from a conversation: its result's ledger counts the earlier runs too.
    public var resumed = false
    /// What that conversation had spent before (`SessionCarry`); nil, on a resumed run, is not known.
    public var carry: SessionCarry?

    private var texts: [String] = []
    private var textBytes = 0
    private var counter = TranscriptTokens.Counter()
    private var writes: [(id: String, path: String)] = []
    /// The tools asked for that are not only for reading, by id.
    private var acts: [String] = []
    private var failedTools = Set<String>()
    /// The tools asked for and not answered yet.
    private var open: [(id: String, name: String, at: Date)] = []
    private let folder: String
    private let now: @Sendable () -> Date

    public init(folder: String, now: @escaping @Sendable () -> Date = { Date() }) {
        self.folder = folder
        self.now = now
    }

    /// What it waited for at a moment: the tools there were by then, the oldest first.
    public func pending(at stop: Date) -> [PendingTool] {
        open.filter { $0.at <= stop }.map { PendingTool(name: String($0.name.prefix(80)), seconds: Int(stop.timeIntervalSince($0.at).rounded(.down))) }
    }

    /// A whole output, fed line by line.
    // theirs: packages/adapters/claude-local/src/server/parse.ts#parseClaudeStreamJson at dadbc495
    public static func read(_ stdout: String, folder: String) -> ClaudeStreamReader {
        var reader = ClaudeStreamReader(folder: folder)
        for line in lines(of: stdout) { reader.feed(line) }
        return reader
    }

    /// Split at `\n` by bytes: Swift reads `\r\n` as one character.
    public static func lines(of text: String) -> [String] {
        text.utf8.split(separator: 0x0A).map { String(decoding: $0.last == 0x0D ? $0.dropLast() : $0, as: UTF8.self) }
    }

    /// The records of a short output, whoever printed them.
    static func records(_ text: String) -> [[String: Any]] {
        lines(of: text).compactMap { line in
            let line = line.trimmingCharacters(in: .whitespaces)
            return line.hasPrefix("{") ? (try? JSONSerialization.jsonObject(with: Data(line.utf8))) as? [String: Any] : nil
        }
    }

    public mutating func feed(_ raw: String) {
        let line = raw.trimmingCharacters(in: CharacterSet(charactersIn: " \t\r\n"))
        guard !line.isEmpty else { return }
        lines += 1
        guard line.hasPrefix("{"), let record = (try? JSONSerialization.jsonObject(with: Data(line.utf8))) as? [String: Any] else {
            if !line.hasPrefix("{") {
                plain.append(String(line.prefix(Self.plainLineLimit)))
                if plain.count > Self.plainLimit { plain.removeFirst(plain.count - Self.plainLimit) }
            }
            return
        }
        take(record, line: line)
    }

    private mutating func take(_ record: [String: Any], line: String) {
        let type = record["type"] as? String ?? ""
        // The latest non-empty id wins: init, then each record, then the result.
        // Not another system record's: a hook's names a session of its own.
        let ours = type == "system" ? record["subtype"] as? String == "init" : type == "assistant" || type == "result"
        if ours, let id = record["session_id"] as? String, !id.isEmpty { session = id }
        switch type {
        case "system":
            if record["subtype"] as? String == "init", let said = record["model"] as? String, !said.isEmpty { model = said }
            if record["subtype"] as? String == "init", let said = record["apiKeySource"] as? String { keySource = said }
        case "assistant":
            counter.feed(line)
            assistant(record)
        case "user":
            // A write the tool refused wrote nothing.
            let content = (record["message"] as? [String: Any])?["content"] as? [Any] ?? []
            for case let block as [String: Any] in content where block["type"] as? String == "tool_result" && block["is_error"] as? Bool == true {
                if let id = block["tool_use_id"] as? String { failedTools.insert(id) }
            }
            for case let block as [String: Any] in content where block["type"] as? String == "tool_result" {
                if let id = block["tool_use_id"] as? String { open.removeAll { $0.id == id } }
            }
        case "rate_limit_event":
            if let said = ClaudeRateLimit.read(record["rate_limit_info"]) { limits = limits.filter { $0.type != said.type } + [said] }
        case "result":
            result = record
        default: break
        }
    }

    private mutating func assistant(_ record: [String: Any]) {
        guard let message = record["message"] as? [String: Any] else { return }
        let side = (record["parent_tool_use_id"] as? String)?.isEmpty == false || record["isSidechain"] as? Bool == true
        // Claude Code's own words, flagged or not, are no model's.
        let failure = ClaudeErrorEvidence.read(record)
            ?? (message["model"] as? String == "<synthetic>" ? ClaudeErrorEvidence(text: ClaudeErrorEvidence.texts(record)) : nil)
        if !side {
            error = failure
            if failure == nil {
                let text = ClaudeErrorEvidence.texts(record).trimmingCharacters(in: .whitespacesAndNewlines)
                if !text.isEmpty { modelText = String(((modelText.map { $0 + "\n" } ?? "") + text).suffix(Self.modelLimit)) }
            }
        }
        // A sub-agent's message is not the conversation's last word.
        if let id = message["id"] as? String, !id.isEmpty, !side { lastMessageId = id }
        if failure == nil { worked = true }
        for case let block as [String: Any] in message["content"] as? [Any] ?? [] {
            switch block["type"] as? String {
            case "text":
                if let text = block["text"] as? String, !text.isEmpty { keep(text) }
            case "tool_use":
                if let name = block["name"] as? String, let id = block["id"] as? String, !open.contains(where: { $0.id == id }) { open.append((id, name, now())) }
                if let name = block["name"] as? String, !Self.readingTools.contains(name) { acts.append(block["id"] as? String ?? "") }
                guard let name = block["name"] as? String, Self.writingTools.contains(name),
                      let input = block["input"] as? [String: Any],
                      let path = (input["file_path"] as? String) ?? (input["notebook_path"] as? String), !path.isEmpty else { continue }
                let absolute = path.hasPrefix("/") ? path : (folder as NSString).appendingPathComponent(path)
                writes.append((block["id"] as? String ?? "", (absolute as NSString).standardizingPath))
            default: break
            }
        }
    }

    private mutating func keep(_ text: String) {
        texts.append(text)
        textBytes += text.utf8.count
        while textBytes > Self.textLimit, texts.count > 1 { textBytes -= texts.removeFirst().utf8.count }
    }

    // MARK: what it read

    /// The result's own words, else the assistant's: a result whose last block
    /// had no text says nothing, and the run said something.
    public var text: String {
        let said = (result?["result"] as? String ?? "").trimmingCharacters(in: .whitespacesAndNewlines)
        return said.isEmpty ? texts.joined(separator: "\n\n").trimmingCharacters(in: .whitespacesAndNewlines) : said
    }

    /// The files written, absolute, in the order they were first written.
    public var products: [String] {
        var seen = Set<String>()
        return writes.filter { $0.id.isEmpty || !failedTools.contains($0.id) }.map(\.path).filter { seen.insert($0).inserted }
    }

    /// How many tools it used that do something; one that was refused, or failed, did nothing.
    public var actions: Int { acts.filter { $0.isEmpty || !failedTools.contains($0) }.count }

    /// The result's per-model ledger, else its own usage, else the per-message
    /// ledger: the last is a run cut short, and partial.
    public var tokens: TaskTokens {
        let ledger = TaskTokens(counter.result)
        if let total = ClaudeTaskRun.modelUsageTotals(modelUsage, calls: ledger.calls) { return total }
        guard let usage = result?["usage"] as? [String: Any], !usage.isEmpty else { return ledger }
        func n(_ key: String) -> Int { (usage[key] as? NSNumber)?.intValue ?? 0 }
        let said = TaskTokens(input: n("input_tokens"), cacheWrite: n("cache_creation_input_tokens"), cacheRead: n("cache_read_input_tokens"),
                              output: n("output_tokens"), calls: ledger.calls)
        // The main line alone, or the messages counted: never less than was seen.
        return said.total >= ledger.total ? said : ledger
    }

    /// The tokens so far, while the run goes.
    public var running: TaskTokens { TaskTokens(counter.result) }

    /// The result came: the count is the run's whole.
    public var complete: Bool { result != nil }

    /// A counter was there and was no number, in a record or in the result.
    public var malformed: Bool {
        if counter.malformed { return true }
        let usage = result?["usage"] as? [String: Any] ?? [:]
        return ["input_tokens", "output_tokens", "cache_creation_input_tokens", "cache_read_input_tokens"].contains { key in
            guard let value = usage[key], !(value is NSNull) else { return false }
            return !(value is NSNumber)
        }
    }

    /// The result's per-model ledger, this run's own: on a resumed run, less what
    /// the conversation had spent before; nil when that is not known (`SessionCarry`).
    var modelUsage: Any? {
        guard resumed else { return result?["modelUsage"] }
        return carry?.own(result?["modelUsage"])
    }

    /// What each model took, when every one of them says it.
    public var receipts: [RunReceipt]? { RunReceipt.read(modelUsage) }

    /// The model, or «mixed» for more than one.
    public var modelName: String? { (receipts?.count ?? 0) > 1 ? "mixed" : model ?? receipts?.first?.model }

    /// Dollars, as Claude Code said them; nil when it did not.
    public var costUsd: Double? {
        let said = (result?["total_cost_usd"] as? NSNumber).map(\.doubleValue).flatMap { $0.isFinite && $0 >= 0 ? $0 : nil }
        guard resumed, let said else { return said }
        // The whole conversation's: this run's is it less what was carried, or not known.
        return carry.map { $0.own(costUsd: said, modelUsage: result?["modelUsage"]) }
    }

    public func trace(stderr: String, exitCode: Int32, signal: Int32?) -> RunTrace {
        RunTrace(result: result, error: error, limit: limit, plain: plain, stderr: stderr, exitCode: exitCode, signal: signal,
                 worked: worked, modelText: modelText)
    }

    /// Whether a line is the stream's last record: cheap, before any parse.
    public static func isTerminal(_ line: String) -> Bool { type(of: line, among: ["result"]) }

    /// Whether a line is the conversation going on.
    public static func isTurn(_ line: String) -> Bool { type(of: line, among: ["assistant", "user"]) }

    private static func type(of line: String, among names: [String]) -> Bool {
        guard names.contains(where: { line.contains("\"\($0)\"") }), line.contains("\"type\"") else { return false }
        let type = ((try? JSONSerialization.jsonObject(with: Data(line.utf8))) as? [String: Any])?["type"] as? String
        return type.map { names.contains($0) } ?? false
    }
}
