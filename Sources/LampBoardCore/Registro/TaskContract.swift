// Ported from Paperclip (github.com/paperclipai/paperclip),
// packages/adapters/claude-local/src/server/parse.ts at dadbc495,
// `createClaudeStreamParser` (the session id from `system`/`init`, the
// assistant's records and the result; the text from `result.result`, else the
// assistant's text blocks; the cost from `total_cost_usd`) and
// `claudeModelUsageTotals` (the result's per-model ledger). MIT, Copyright (c)
// 2025 Paperclip AI. Changed: one pure reading of a finished run into
// LampBoard's task contract, the cache written kept apart from the input, the
// per-message ledger read by `TranscriptTokens` when there is no per-model one,
// failures named by `RunFailure`, the files written read from the tool calls.
// See Ported/PAPERCLIP.md.
import Foundation

// MARK: - The contract

/// The executor's contract (§13 step 7): what a task asks of an adapter, and
/// what every adapter answers, in the same JSON whichever agent ran it. Two
/// adapters: Claude Code headless, built in, and `command` — any executable that
/// reads the spec on standard input and writes its answer on standard output
/// (`CommandTaskRun`). The field names are shared by both: keep them exactly.
public enum TaskAdapter: String, Codable, Sendable, CaseIterable {
    case claude, command
}

/// What a task asks.
public struct TaskSpec: Codable, Sendable, Equatable {
    public var id: String
    public var adapter: TaskAdapter
    /// The folder the agent works in: an absolute path.
    public var folder: String
    public var instructions: String
    /// A session to resume, or nil for a fresh one.
    public var session: String?
    public var maxTurns: Int?
    /// Tokens the run may spend: input, cache written, cache read and output
    /// together, each message counted once. Past it the run is stopped.
    public var tokenBudget: Int?
    /// The account's configuration folder (`CLAUDE_CONFIG_DIR` for Claude Code).
    public var configDir: String?
    /// For the `command` adapter, and only for it: the absolute path of the
    /// executable that runs the task.
    public var command: String?

    public init(id: String, adapter: TaskAdapter, folder: String, instructions: String, session: String? = nil,
                maxTurns: Int? = nil, tokenBudget: Int? = nil, configDir: String? = nil, command: String? = nil) {
        self.id = id
        self.adapter = adapter
        self.folder = folder
        self.instructions = instructions
        self.session = session
        self.maxTurns = maxTurns
        self.tokenBudget = tokenBudget
        self.configDir = configDir
        self.command = command
    }

    enum CodingKeys: String, CodingKey {
        case id, adapter, folder, instructions, session, maxTurns, tokenBudget, configDir, command
    }

    /// Every field written, a missing value as `null`: the other adapters read
    /// the same keys.
    public func encode(to encoder: Encoder) throws {
        var c = encoder.container(keyedBy: CodingKeys.self)
        try c.encode(id, forKey: .id)
        try c.encode(adapter, forKey: .adapter)
        try c.encode(folder, forKey: .folder)
        try c.encode(instructions, forKey: .instructions)
        try c.encodeOrNull(session, forKey: .session)
        try c.encodeOrNull(maxTurns, forKey: .maxTurns)
        try c.encodeOrNull(tokenBudget, forKey: .tokenBudget)
        try c.encodeOrNull(configDir, forKey: .configDir)
        try c.encodeOrNull(command, forKey: .command)
    }

    /// Why this task cannot run, or nil.
    public var problem: String? {
        if id.trimmingCharacters(in: .whitespaces).isEmpty { return "a task needs an id" }
        if !folder.hasPrefix("/") { return "folder must be an absolute path" }
        if instructions.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty { return "a task needs instructions" }
        if let maxTurns, maxTurns < 1 { return "maxTurns must be at least 1" }
        if let tokenBudget, tokenBudget < 1 { return "tokenBudget must be at least 1" }
        if let configDir, !configDir.hasPrefix("/") { return "configDir must be an absolute path" }
        if let session, session.trimmingCharacters(in: .whitespaces).isEmpty { return "session is a session id or null" }
        switch adapter {
        case .command:
            guard let command, command.hasPrefix("/") else { return "the command adapter needs command, an absolute path" }
        case .claude:
            if command != nil { return "command is for the command adapter only" }
        }
        return nil
    }
}

public enum TaskOutcome: String, Codable, Sendable {
    case pass, fail, cantTell

    /// `lampd task run`'s exit code.
    public var exitCode: Int32 {
        switch self {
        case .pass: return 0
        case .fail: return 1
        case .cantTell: return 3
        }
    }
}

/// What a run cost: four counters apart, and the calls (the assistant messages
/// the stream showed: a sub-agent's are not all in it).
public struct TaskTokens: Codable, Sendable, Equatable {
    public var input = 0
    public var cacheWrite = 0
    public var cacheRead = 0
    public var output = 0
    public var calls = 0

    public init(input: Int = 0, cacheWrite: Int = 0, cacheRead: Int = 0, output: Int = 0, calls: Int = 0) {
        self.input = input
        self.cacheWrite = cacheWrite
        self.cacheRead = cacheRead
        self.output = output
        self.calls = calls
    }

    public init(_ t: TranscriptTokens) {
        self.init(input: t.input, cacheWrite: t.cacheWrite, cacheRead: t.cacheRead, output: t.output, calls: t.calls)
    }

    /// What a `tokenBudget` is held against.
    public var total: Int { input + cacheWrite + cacheRead + output }
}

/// Why a run did not pass.
public struct TaskFailure: Codable, Sendable, Equatable {
    public enum Category: String, Codable, Sendable, CaseIterable {
        case loginRequired, quotaExhausted, transient, modelNotFound, maxTurns, refusal, unknownSession, imageProcessing, other
    }

    public var category: Category
    public var detail: String
    /// When an exhausted quota comes back, when the provider said.
    public var resetsAt: Date?

    public init(category: Category, detail: String, resetsAt: Date? = nil) {
        self.category = category
        self.detail = detail
        self.resetsAt = resetsAt
    }

    enum CodingKeys: String, CodingKey { case category, detail, resetsAt }

    public func encode(to encoder: Encoder) throws {
        var c = encoder.container(keyedBy: CodingKeys.self)
        try c.encode(category, forKey: .category)
        try c.encode(detail, forKey: .detail)
        try c.encodeOrNull(resetsAt, forKey: .resetsAt)
    }
}

/// What every adapter answers.
public struct TaskResult: Codable, Sendable, Equatable {
    public var id: String
    public var adapter: TaskAdapter
    public var outcome: TaskOutcome
    public var text: String
    /// The session the run used: the one to resume next time.
    public var session: String?
    public var tokens: TaskTokens
    public var failure: TaskFailure?
    /// What the run cost in dollars, as Claude Code said it; nil when it did not.
    public var costUsd: Double?
    /// The Registro items the run raised, as `TurnCapture` makes them from the
    /// blocks in its final text.
    public var items: [RegistroItem]
    /// The files it wrote, absolute, in the order it first wrote them.
    public var products: [String]
    public var startedAt: Date
    public var endedAt: Date

    public init(id: String, adapter: TaskAdapter, outcome: TaskOutcome, text: String, session: String?, tokens: TaskTokens,
                failure: TaskFailure?, costUsd: Double? = nil, items: [RegistroItem], products: [String],
                startedAt: Date, endedAt: Date) {
        self.id = id
        self.adapter = adapter
        self.outcome = outcome
        self.text = text
        self.session = session
        self.tokens = tokens
        self.failure = failure
        self.costUsd = costUsd
        self.items = items
        self.products = products
        self.startedAt = startedAt
        self.endedAt = endedAt
    }

    enum CodingKeys: String, CodingKey {
        case id, adapter, outcome, text, session, tokens, failure, costUsd, items, products, startedAt, endedAt
    }

    public func encode(to encoder: Encoder) throws {
        var c = encoder.container(keyedBy: CodingKeys.self)
        try c.encode(id, forKey: .id)
        try c.encode(adapter, forKey: .adapter)
        try c.encode(outcome, forKey: .outcome)
        try c.encode(text, forKey: .text)
        try c.encodeOrNull(session, forKey: .session)
        try c.encode(tokens, forKey: .tokens)
        try c.encodeOrNull(failure, forKey: .failure)
        try c.encodeOrNull(costUsd, forKey: .costUsd)
        try c.encode(items, forKey: .items)
        try c.encode(products, forKey: .products)
        try c.encode(startedAt, forKey: .startedAt)
        try c.encode(endedAt, forKey: .endedAt)
    }
}

/// The contract's JSON: ISO 8601 dates, keys sorted.
public enum TaskContract {
    public static let encoder: JSONEncoder = {
        let encoder = JSONEncoder()
        encoder.dateEncodingStrategy = .iso8601
        encoder.outputFormatting = [.sortedKeys, .withoutEscapingSlashes]
        return encoder
    }()

    public static let decoder: JSONDecoder = {
        let decoder = JSONDecoder()
        decoder.dateDecodingStrategy = .iso8601
        return decoder
    }()

    /// A spec from its JSON, or why not.
    public static func spec(_ data: Data) -> Result<TaskSpec, TaskSpecError> {
        let spec: TaskSpec
        do { spec = try decoder.decode(TaskSpec.self, from: data) } catch {
            return .failure(TaskSpecError(message: "the spec is not a task: \(describe(error))"))
        }
        if let problem = spec.problem { return .failure(TaskSpecError(message: problem)) }
        return .success(spec)
    }

    public static func json(_ result: TaskResult) -> String {
        (try? encoder.encode(result)).map { String(decoding: $0, as: UTF8.self) } ?? "{}"
    }

    static func describe(_ error: Error) -> String {
        switch error {
        case DecodingError.keyNotFound(let key, _): return "\(key.stringValue) is missing"
        case DecodingError.typeMismatch(_, let context), DecodingError.valueNotFound(_, let context):
            return "\(context.codingPath.map(\.stringValue).joined(separator: ".")) has the wrong type"
        case DecodingError.dataCorrupted(let context):
            let path = context.codingPath.map(\.stringValue).joined(separator: ".")
            return path.isEmpty ? "not JSON" : "\(path) is not one of the values it takes"
        default: return "\(error)"
        }
    }
}

public struct TaskSpecError: Error, Equatable, Sendable {
    public var message: String
}

extension KeyedEncodingContainer {
    mutating func encodeOrNull<T: Encodable>(_ value: T?, forKey key: Key) throws {
        if let value { try encode(value, forKey: key) } else { try encodeNil(forKey: key) }
    }
}

// MARK: - Claude Code headless

/// A finished `claude -p --output-format stream-json --verbose` run read into
/// the contract. Pure: the runner hands in what the process left.
public enum ClaudeTaskRun {

    /// Why the runner stopped the run, or could not start it.
    public enum Interruption: Equatable, Sendable {
        case couldNotStart(String)
        case timedOut(seconds: Int)
        case overBudget
    }

    /// The tools whose `file_path` is a file the run wrote.
    static let writingTools = ["Write", "Edit", "MultiEdit", "NotebookEdit"]

    /// What the stream says, record by record.
    struct Stream {
        var session: String?
        var result: [String: Any]?
        var assistantTexts: [String] = []
        var lastMessageId: String?
        var products: [String] = []
    }

    static func records(_ stdout: String) -> [[String: Any]] {
        stdout.split(whereSeparator: \.isNewline).compactMap { line in
            let trimmed = line.trimmingCharacters(in: .whitespaces)
            guard trimmed.hasPrefix("{") else { return nil }
            return (try? JSONSerialization.jsonObject(with: Data(trimmed.utf8))) as? [String: Any]
        }
    }

    static func read(_ stdout: String, folder: String) -> Stream {
        var stream = Stream()
        var writes: [(id: String, path: String)] = []
        var failedTools = Set<String>()
        for record in records(stdout) {
            let type = record["type"] as? String ?? ""
            // The latest non-empty id wins: init, then each record, then the result.
            if let id = record["session_id"] as? String, !id.isEmpty,
               type == "system" || type == "assistant" || type == "result" {
                stream.session = id
            }
            switch type {
            case "assistant":
                guard let message = record["message"] as? [String: Any] else { continue }
                // A sub-agent's message is not the conversation's last word.
                if let id = message["id"] as? String, !id.isEmpty, !(record["parent_tool_use_id"] is String) { stream.lastMessageId = id }
                for block in message["content"] as? [[String: Any]] ?? [] {
                    switch block["type"] as? String {
                    case "text":
                        if let text = block["text"] as? String, !text.isEmpty { stream.assistantTexts.append(text) }
                    case "tool_use":
                        guard let name = block["name"] as? String, writingTools.contains(name),
                              let input = block["input"] as? [String: Any],
                              let path = (input["file_path"] as? String) ?? (input["notebook_path"] as? String),
                              !path.isEmpty else { continue }
                        let absolute = path.hasPrefix("/") ? path : (folder as NSString).appendingPathComponent(path)
                        writes.append((block["id"] as? String ?? "", (absolute as NSString).standardizingPath))
                    default: break
                    }
                }
            case "user":
                // A write the tool refused wrote nothing.
                let content = (record["message"] as? [String: Any])?["content"] as? [[String: Any]] ?? []
                for block in content where block["type"] as? String == "tool_result" && block["is_error"] as? Bool == true {
                    if let id = block["tool_use_id"] as? String { failedTools.insert(id) }
                }
            case "result":
                stream.result = record
            default: break
            }
        }
        var seen = Set<String>()
        for write in writes where write.id.isEmpty || !failedTools.contains(write.id) {
            if seen.insert(write.path).inserted { stream.products.append(write.path) }
        }
        return stream
    }

    /// The run as the contract says it.
    /// - Parameters:
    ///   - exitCode: the process's status.
    ///   - interruption: set when the runner stopped the run or never started it.
    ///   - account: the account the items belong to.
    public static func result(spec: TaskSpec, stdout: String, stderr: String, exitCode: Int32,
                              startedAt: Date, endedAt: Date, interruption: Interruption? = nil,
                              account: String = "default") -> TaskResult {
        let stream = read(stdout, folder: spec.folder)
        let ledger = TaskTokens(TranscriptTokens.read(lines: stdout.split(whereSeparator: \.isNewline).map(String.init)))
        let tokens = modelUsageTotals(stream.result?["modelUsage"], calls: ledger.calls) ?? ledger
        let cost = (stream.result?["total_cost_usd"] as? NSNumber).map(\.doubleValue).flatMap { $0.isFinite && $0 >= 0 ? $0 : nil }
        let text: String = {
            if let result = stream.result, let said = result["result"] as? String { return said }
            return stream.assistantTexts.joined(separator: "\n\n")
        }().trimmingCharacters(in: .whitespacesAndNewlines)

        let (outcome, failure) = judge(spec: spec, stream: stream, text: text, tokens: tokens, stderr: stderr,
                                       stdout: stdout, exitCode: exitCode, now: endedAt, interruption: interruption)
        let session = stream.session
        let items = Self.items(spec: spec, text: text, session: session, messageId: stream.lastMessageId,
                               account: account, at: endedAt)
        return TaskResult(id: spec.id, adapter: spec.adapter, outcome: outcome, text: text, session: session,
                          tokens: tokens, failure: failure, costUsd: cost, items: items, products: stream.products,
                          startedAt: startedAt, endedAt: endedAt)
    }

    /// The Registro items a final text raises, as the net makes them: the same
    /// for every adapter.
    static func items(spec: TaskSpec, text: String, session: String?, messageId: String?, account: String,
                      at: Date) -> [RegistroItem] {
        guard !text.isEmpty else { return [] }
        return TurnCapture.events(from: TurnCapture.Turn(
            session: session ?? spec.id, project: (spec.folder as NSString).lastPathComponent, account: account,
            messageId: messageId ?? "task:\(spec.id)", text: text, at: at, providerId: messageId)).compactMap {
            if case .created(let item) = $0.change { return item }
            return nil
        }
    }

    /// The result's per-model ledger, summed over its models: what backs
    /// Claude Code's `/cost`. The result's top-level `usage` is the main chain
    /// alone and undercounts a run with sub-agents (six times over, measured on
    /// a real run); the per-message ledger misses them too. Nil when absent.
    /// The cache written stays apart from the input (Paperclip adds it in).
    static func modelUsageTotals(_ modelUsage: Any?, calls: Int) -> TaskTokens? {
        guard let byModel = modelUsage as? [String: Any] else { return nil }
        var out = TaskTokens(calls: calls)
        var sawEntry = false
        for case let entry as [String: Any] in byModel.values where !entry.isEmpty {
            sawEntry = true
            func n(_ key: String) -> Int { (entry[key] as? NSNumber)?.intValue ?? 0 }
            out.input += n("inputTokens")
            out.cacheWrite += n("cacheCreationInputTokens")
            out.cacheRead += n("cacheReadInputTokens")
            out.output += n("outputTokens")
        }
        return sawEntry ? out : nil
    }

    /// Pass needs a clean exit, a text and no failure; what the run left
    /// unseen is can't tell, never a pass.
    static func judge(spec: TaskSpec, stream: Stream, text: String, tokens: TaskTokens, stderr: String, stdout: String,
                      exitCode: Int32, now: Date, interruption: Interruption?) -> (TaskOutcome, TaskFailure?) {
        switch interruption {
        case .couldNotStart(let why):
            return (.cantTell, TaskFailure(category: .other, detail: "the run could not start: \(why)"))
        case .timedOut(let seconds):
            return (.cantTell, TaskFailure(category: .other, detail: "no answer within \(seconds) s: stopped, its work unknown"))
        case .overBudget:
            return (.fail, overBudget(spec, tokens))
        case nil:
            break
        }
        if let failure = RunFailure.classify(result: stream.result, stdout: stdout, stderr: stderr,
                                             succeeded: exitCode == 0, now: now) {
            return (.fail, describe(failure, stream: stream, stderr: stderr, exitCode: exitCode))
        }
        if let budget = spec.tokenBudget, tokens.total > budget { return (.fail, overBudget(spec, tokens)) }
        // A clean exit with no result record: the stream was cut, or was not
        // stream-json. Nothing says the task was done.
        if stream.result == nil {
            return (.cantTell, TaskFailure(category: .other, detail: "no result record in the output"))
        }
        // P5: an adapter that exits 0 without a text did not do the task.
        if text.isEmpty { return (.fail, TaskFailure(category: .other, detail: "empty result")) }
        return (.pass, nil)
    }

    static func overBudget(_ spec: TaskSpec, _ tokens: TaskTokens) -> TaskFailure {
        TaskFailure(category: .other, detail: "token budget of \(spec.tokenBudget ?? 0) exceeded: \(tokens.total) spent")
    }

    static func describe(_ failure: RunFailure, stream: Stream, stderr: String, exitCode: Int32) -> TaskFailure {
        let said = ((stream.result?["result"] as? String) ?? "").trimmingCharacters(in: .whitespacesAndNewlines)
        let lastError = stderr.split(whereSeparator: \.isNewline).map { $0.trimmingCharacters(in: .whitespaces) }
            .last { !$0.isEmpty } ?? ""
        let evidence = String((said.isEmpty ? lastError : said).prefix(300))
        func with(_ sentence: String) -> String { evidence.isEmpty ? sentence : "\(sentence): \(evidence)" }
        switch failure {
        case .loginRequired: return TaskFailure(category: .loginRequired, detail: with("the account is not logged in"))
        case .quotaExhausted(let at): return TaskFailure(category: .quotaExhausted, detail: with("the account's quota is spent"), resetsAt: at)
        case .transient: return TaskFailure(category: .transient, detail: with("the provider is busy or limiting; try again"))
        case .modelNotFound: return TaskFailure(category: .modelNotFound, detail: with("the model was not found"))
        case .maxTurns: return TaskFailure(category: .maxTurns, detail: with("the run reached its turn limit"))
        case .refusal: return TaskFailure(category: .refusal, detail: with("the model refused"))
        case .unknownSession: return TaskFailure(category: .unknownSession, detail: with("the session to resume does not exist"))
        case .imageProcessing: return TaskFailure(category: .imageProcessing, detail: with("an image could not be processed"))
        case .other(let why):
            // RunFailure names the result's words; with none, the exit and stderr.
            let bare = why == "Claude run failed"
            return TaskFailure(category: .other, detail: bare ? with("Claude run failed (exit \(exitCode))") : why)
        }
    }
}

/// The tokens of a run while it runs, for the budget: the stream's assistant
/// records, counted as `TranscriptTokens` counts them, one message once.
public struct TaskTokenMeter: Sendable {
    var assistantLines: [String] = []
    public private(set) var tokens = TaskTokens()

    public init() {}

    /// Takes one line of the stream; the tokens so far.
    @discardableResult
    public mutating func add(_ line: String) -> TaskTokens {
        guard line.contains("\"assistant\""), line.contains("\"usage\"") else { return tokens }
        assistantLines.append(line)
        tokens = TaskTokens(TranscriptTokens.read(lines: assistantLines))
        return tokens
    }
}
