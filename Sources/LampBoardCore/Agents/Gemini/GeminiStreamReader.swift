// Ported from Paperclip (github.com/paperclipai/paperclip),
// packages/adapters/gemini-local/src/server/parse.ts at dadbc495
// (`createGeminiJsonlParser`, `isGeminiSessionUnrecoverableError`,
// `isGeminiTransientNetworkError`, `describeGeminiFailure`,
// `detectGeminiAuthRequired`, `detectGeminiQuotaExhausted`,
// `isGeminiTurnLimitResult`). MIT, Copyright (c) 2025 Paperclip AI. Changed: fed a
// line at a time; the result event kept as the few fields that are read of it. See
// Ported/PAPERCLIP.md.
// T-L10.
import Foundation

// theirs: packages/adapters/gemini-local/src/server/parse.ts#createGeminiJsonlParser at dadbc495
/// A `gemini --output-format stream-json` stream, read line by line.
public struct GeminiStreamReader: Sendable {

    public struct Question: Equatable, Sendable {
        public struct Choice: Equatable, Sendable {
            public var key: String, label: String, description: String?
        }
        public var prompt: String
        public var choices: [Choice]
    }

    public private(set) var session: String?
    private var messages: [String] = []
    public private(set) var errorMessage: String?
    /// The last price it said; nil once usage came with no price after it.
    public private(set) var costUsd: Double?
    /// The `result` event, when there was one.
    public private(set) var result: [String: Engine.JSON]?
    public private(set) var question: Question?
    public private(set) var lines = 0
    private(set) var input = 0, cached = 0, output = 0

    public init() {}

    public static func read(_ stdout: String) -> GeminiStreamReader {
        var reader = GeminiStreamReader()
        for line in stdout.split(whereSeparator: \.isNewline) { reader.feed(String(line)) }
        return reader
    }

    public var summary: String { messages.joined(separator: "\n\n").trimmingCharacters(in: .whitespacesAndNewlines) }
    public var tokens: TaskTokens { TaskTokens(input: input, cacheRead: cached, output: output, calls: result == nil ? 0 : 1) }
    public var usage: (input: Int, cached: Int, output: Int) { (input, cached, output) }

    public mutating func feed(_ raw: String) {
        let line = raw.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !line.isEmpty, line.hasPrefix("{"),
              case .object(let event)? = try? JSONDecoder().decode(Engine.JSON.self, from: Data(line.utf8)) else { return }
        lines += 1
        take(event)
    }

    private mutating func take(_ event: [String: Engine.JSON]) {
        if let found = Self.session(event) { session = found }
        let type = event.text("type").trimmingCharacters(in: .whitespaces)
        switch type {
        case "assistant":
            messages += Self.texts(event["message"] ?? .null)
            if case .array(let content)? = event.object("message")["content"] {
                for part in content {
                    guard case .object(let p) = part, p.text("type").trimmingCharacters(in: .whitespaces) == "question" else { continue }
                    var choices: [Question.Choice] = []
                    if case .array(let all)? = p["choices"] {
                        for raw in all {
                            guard case .object(let c) = raw else { continue }
                            let about = c.text("description").trimmingCharacters(in: .whitespaces)
                            choices.append(.init(key: c.text("key").trimmingCharacters(in: .whitespaces), label: c.text("label").trimmingCharacters(in: .whitespaces),
                                                 description: about.isEmpty ? nil : about))
                        }
                    }
                    question = Question(prompt: p.text("prompt").trimmingCharacters(in: .whitespaces), choices: choices)
                    break
                }
            }
        case "message":
            // v0.38+: one assistant turn a line, never a running total.
            if event.text("role").trimmingCharacters(in: .whitespaces).lowercased() == "assistant" { messages += Self.texts(event["content"] ?? .null) }
        case "result":
            result = event
            account(event, event["usage"] ?? event["usageMetadata"] ?? event["stats"] ?? .null)
            let said = [event.text("result"), event.text("text"), event.text("response")].map { $0.trimmingCharacters(in: .whitespacesAndNewlines) }.first { !$0.isEmpty }
            if let said, messages.isEmpty { messages.append(said) }
            let status = event.text("status").lowercased()
            if event["is_error"] == .bool(true) || event.text("subtype").lowercased() == "error" || status == "error" || status == "failed" {
                let text = Self.errorText(event["error"] ?? event["message"] ?? event["result"] ?? .null).trimmingCharacters(in: .whitespacesAndNewlines)
                if !text.isEmpty { errorMessage = text }
            }
        case "error":
            let text = Self.errorText(event["error"] ?? event["message"] ?? event["detail"] ?? .null).trimmingCharacters(in: .whitespacesAndNewlines)
            if !text.isEmpty { errorMessage = text }
        case "system":
            if event.text("subtype").trimmingCharacters(in: .whitespaces).lowercased() == "error" {
                let text = Self.errorText(event["error"] ?? event["message"] ?? event["detail"] ?? .null).trimmingCharacters(in: .whitespacesAndNewlines)
                if !text.isEmpty { errorMessage = text }
            }
        case "text":
            let text = event.object("part").text("text").trimmingCharacters(in: .whitespacesAndNewlines)
            if !text.isEmpty { messages.append(text) }
        default:
            if type == "step_finish" || event["usage"] != nil || event["usageMetadata"] != nil {
                account(event, event["usage"] ?? event["usageMetadata"] ?? .null)
            }
        }
    }

    // MARK: what it costs

    // theirs: packages/adapters/gemini-local/src/server/parse.ts#accumulateUsage at dadbc495
    private mutating func account(_ event: [String: Engine.JSON], _ raw: Engine.JSON) {
        let before = (input, cached, output)
        if case .object(let usage) = raw {
            let metadata = usage.object("usageMetadata")
            let source = metadata.isEmpty ? usage : metadata
            func n(_ keys: String...) -> Double? { keys.lazy.compactMap { Self.number(source[$0]) }.first }
            // Gemini CLI's input_tokens is the whole prompt; `input` is what was not cached.
            let hit = n("cached_input_tokens", "cachedInputTokens", "cachedContentTokenCount", "cached") ?? 0
            let prompt = n("input_tokens", "inputTokens", "promptTokenCount") ?? 0
            let tool = n("toolUsePromptTokenCount") ?? 0
            input += Int(max(0, Self.number(source["input"]) ?? prompt - hit) + tool)
            cached += Int(hit)
            // The stream counts its thoughts only in the total.
            let response = n("output_tokens", "outputTokens", "candidatesTokenCount") ?? 0
            let total = n("total_tokens", "totalTokenCount") ?? 0
            output += Int(max(response + (n("thoughtsTokenCount") ?? 0), total - prompt - tool))
        }
        if let price = ["total_cost_usd", "cost_usd", "cost"].lazy.compactMap({ Self.number(event[$0]) }).first(where: { $0 >= 0 }) {
            costUsd = price
        } else if before != (input, cached, output) {
            // A price said before, even zero, does not cover usage that came after it.
            costUsd = nil
        }
    }

    static func number(_ value: Engine.JSON?) -> Double? {
        guard case .number(let n)? = value, n.isFinite else { return nil }
        return n
    }

    // MARK: its words

    static func session(_ event: [String: Engine.JSON]) -> String? {
        ["session_id", "sessionId", "sessionID", "checkpoint_id", "thread_id"].lazy
            .map { event.text($0).trimmingCharacters(in: .whitespacesAndNewlines) }.first { !$0.isEmpty }
    }

    // theirs: packages/adapters/gemini-local/src/server/parse.ts#collectMessageText at dadbc495
    static func texts(_ message: Engine.JSON) -> [String] {
        if case .string(let text) = message {
            let trimmed = text.trimmingCharacters(in: .whitespacesAndNewlines)
            return trimmed.isEmpty ? [] : [trimmed]
        }
        guard case .object(let record) = message else { return [] }
        let direct = record.text("text").trimmingCharacters(in: .whitespacesAndNewlines)
        var out = direct.isEmpty ? [] : [direct]
        if case .array(let content)? = record["content"] {
            for raw in content {
                guard case .object(let part) = raw, ["output_text", "text", "content"].contains(part.text("type").trimmingCharacters(in: .whitespaces)) else { continue }
                let text = [part.text("text"), part.text("content")].map { $0.trimmingCharacters(in: .whitespacesAndNewlines) }.first { !$0.isEmpty }
                if let text { out.append(text) }
            }
        }
        return out
    }

    // theirs: packages/adapters/gemini-local/src/server/parse.ts#asErrorText at dadbc495
    static func errorText(_ value: Engine.JSON) -> String {
        if case .string(let text) = value { return text }
        guard case .object(let record) = value else { return "" }
        if let found = ["message", "error", "code", "detail"].lazy.map({ record.text($0) }).first(where: { !$0.isEmpty }) { return found }
        let encoder = JSONEncoder()
        encoder.outputFormatting = .sortedKeys
        return (try? encoder.encode(value)).map { String(decoding: $0, as: UTF8.self) } ?? ""
    }
}

/// What a Gemini run's words say went wrong.
public enum GeminiFailure {

    static func haystack(_ stdout: String, _ stderr: String) -> String {
        (stdout + "\n" + stderr).split(whereSeparator: \.isNewline).map { $0.trimmingCharacters(in: .whitespaces) }.filter { !$0.isEmpty }.joined(separator: "\n")
    }

    static let unrecoverable = RunFailure.rx(#"unknown\s+session|session\s+.*\s+not\s+found|resume\s+.*\s+not\s+found|checkpoint\s+.*\s+not\s+found|cannot\s+resume|failed\s+to\s+resume|exceeds\s+the\s+maximum\s+number\s+of\s+tokens|input\s+token\s+count\s+exceeds"#)
    static let network = RunFailure.rx(#"ENOTFOUND\s+oauth2\.googleapis\.com|ENOTFOUND\s+sts\.googleapis\.com|EAI_AGAIN|_GaxiosError.*ENOTFOUND|_UserRefreshClient.*ENOTFOUND"#)
    static let signIn = RunFailure.rx(#"(?:not\s+authenticated|please\s+authenticate|api[_ ]?key\s+(?:required|missing|invalid)|authentication\s+required|manual\s+authorization\s+is\s+required|unauthorized|invalid\s+credentials|not\s+logged\s+in|login\s+required|run\s+`?gemini\s+auth(?:\s+login)?`?\s+first|must\s+specify\s+the\s+GEMINI_API_KEY)"#)
    static let quota = RunFailure.rx(#"(?:resource_exhausted|quota|rate[-\s]?limit|too many requests|\b429\b|billing details)"#)

    // theirs: packages/adapters/gemini-local/src/server/parse.ts#isGeminiSessionUnrecoverableError at dadbc495
    public static func sessionGone(_ stdout: String, _ stderr: String) -> Bool { RunFailure.matches(unrecoverable, haystack(stdout, stderr)) }

    // theirs: packages/adapters/gemini-local/src/server/parse.ts#isGeminiTransientNetworkError at dadbc495
    public static func networkDown(_ stdout: String, _ stderr: String) -> Bool { RunFailure.matches(network, haystack(stdout, stderr)) }

    // theirs: packages/adapters/gemini-local/src/server/parse.ts#extractGeminiErrorMessages at dadbc495
    static func errors(_ result: [String: Engine.JSON]?) -> [String] {
        guard let result else { return [] }
        var out: [String] = []
        let error = result.text("error").trimmingCharacters(in: .whitespacesAndNewlines)
        if !error.isEmpty { out.append(error) }
        if case .array(let all)? = result["errors"] {
            for entry in all {
                switch entry {
                case .string(let text): if !text.trimmingCharacters(in: .whitespaces).isEmpty { out.append(text.trimmingCharacters(in: .whitespaces)) }
                case .object(let o):
                    let said = ["message", "error", "code"].lazy.map { o.text($0) }.first { !$0.isEmpty }
                    out.append(said ?? GeminiStreamReader.errorText(entry))
                default: continue
                }
            }
        }
        return out
    }

    // theirs: packages/adapters/gemini-local/src/server/parse.ts#describeGeminiFailure at dadbc495
    public static func describe(_ result: [String: Engine.JSON]) -> String? {
        let status = result.text("status")
        var parts = ["Gemini run failed"]
        if !status.isEmpty { parts.append("status=\(status)") }
        if let detail = errors(result).first, !detail.isEmpty { parts.append(detail) }
        return parts.count > 1 ? parts.joined(separator: ": ") : nil
    }

    static func lines(_ result: [String: Engine.JSON]?, _ stdout: String, _ stderr: String) -> [String] {
        (errors(result) + [stdout, stderr]).joined(separator: "\n").split(whereSeparator: \.isNewline)
            .map { $0.trimmingCharacters(in: .whitespaces) }.filter { !$0.isEmpty }
    }

    /// Gemini CLI's own exit for a sign-in it does not have (`FatalAuthenticationError`).
    static let signInExit: Int32 = 41

    // theirs: packages/adapters/gemini-local/src/server/parse.ts#detectGeminiAuthRequired at dadbc495
    /// Changed: its exit 41, and the words 0.71.1 says with no key («When using Gemini API, you
    /// must specify the GEMINI_API_KEY environment variable»), seen here signed out.
    public static func signInWanted(_ result: [String: Engine.JSON]?, stdout: String, stderr: String, exitCode: Int32? = nil) -> Bool {
        exitCode == signInExit || lines(result, stdout, stderr).contains { RunFailure.matches(signIn, $0) }
    }

    // theirs: packages/adapters/gemini-local/src/server/parse.ts#detectGeminiQuotaExhausted at dadbc495
    public static func quotaSpent(_ result: [String: Engine.JSON]?, stdout: String, stderr: String) -> Bool {
        lines(result, stdout, stderr).contains { RunFailure.matches(quota, $0) }
    }

    // theirs: packages/adapters/gemini-local/src/server/parse.ts#isGeminiTurnLimitResult at dadbc495
    public static func turnLimit(_ result: [String: Engine.JSON]?, exitCode: Int32? = nil) -> Bool {
        if exitCode == 53 { return true }
        guard let result else { return false }
        let said = ["status", "stopReason", "stop_reason", "errorCode", "error_code"].map { result.text($0).trimmingCharacters(in: .whitespaces).lowercased() }
        return said.contains { ["turn_limit", "max_turns", "max_turns_exhausted", "turn_limit_exhausted"].contains($0) }
    }
}
