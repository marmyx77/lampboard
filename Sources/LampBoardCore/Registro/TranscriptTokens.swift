// Ported from Paperclip (github.com/paperclipai/paperclip),
// packages/adapters/claude-local/src/server/parse.ts at dadbc495,
// `createClaudeStreamParser` (its per-message usage ledger). MIT, Copyright (c)
// 2025 Paperclip AI. Changed: a transcript's records instead of a stream, four
// counters kept apart, calls and context per call. See Ported/PAPERCLIP.md.
import Foundation

/// What a conversation cost, read from its transcript (§9 budgets, P15): each
/// assistant message counted once, by its id, at the largest usage any of its
/// records reported — Claude Code writes one record per content block, each
/// repeating the message's usage, so summing records counts it twice or more.
/// Four counters kept apart, since a cache read and a cache write are priced
/// twelve and a half times apart (r5.1).
public struct TranscriptTokens: Sendable, Equatable {
    public var input = 0
    public var cacheWrite = 0
    public var cacheRead = 0
    public var output = 0
    /// Assistant messages: one call each.
    public var calls = 0
    /// Of which in sub-agents.
    public var sidechainCalls = 0

    /// What the model read on the latest main-line call: where the conversation stands.
    public var lastContext = 0
    /// When the latest main-line call was made.
    public var lastAt: Date?
    /// Whether the latest record is the assistant's own: the turn is over, or
    /// at least not waiting on a tool.
    public var betweenTurns = false

    /// What the model read per call, on average: input, cache written and cache read.
    public var contextPerCall: Int { calls == 0 ? 0 : (input + cacheWrite + cacheRead) / calls }

    public init() {}

    struct Usage { var input = 0, cacheWrite = 0, cacheRead = 0, output = 0 }

    /// - Parameter since: only messages at or after it.
    public static func read(lines: [String], since: Date? = nil) -> TranscriptTokens {
        var counter = Counter(since: since)
        for line in lines { counter.feed(line) }
        return counter.result
    }

    /// The same count fed a line at a time, so that a transcript of hundreds of
    /// megabytes is never held whole.
    public struct Counter {
        private let since: Date?
        private var byMessage: [String: (usage: Usage, side: Bool)] = [:]
        private var order: [String] = []
        private var anonymous = 0
        /// A counter was there and was no number: the count is not the whole.
        public private(set) var malformed = false
        private var last: (context: Int, at: Date?)?
        private var lastEndsTurn = false
        private let iso: ISO8601DateFormatter
        private let plain = ISO8601DateFormatter()

        public init(since: Date? = nil) {
            self.since = since
            iso = ISO8601DateFormatter()
            iso.formatOptions = [.withInternetDateTime, .withFractionalSeconds]
        }

        public mutating func feed(_ line: String) {
            guard let record = (try? JSONSerialization.jsonObject(with: Data(line.utf8))) as? [String: Any] else { return }
            // Claude Code's own records for an API error or a spent quota
            // («You've hit your session limit…»): model "<synthetic>", usage all
            // zero. They end the turn and are not calls: counting them would
            // read the context as 0 and the turn as unfinished.
            let synthetic = (record["message"] as? [String: Any])?["model"] as? String == "<synthetic>"
                || record["isApiErrorMessage"] as? Bool == true
            if record["isSidechain"] as? Bool != true, let type = record["type"] as? String, type == "user" || type == "assistant" {
                let stop = (record["message"] as? [String: Any])?["stop_reason"] as? String
                lastEndsTurn = type == "assistant" && (stop == "end_turn" || synthetic)
            }
            guard !synthetic, record["type"] as? String == "assistant",
                  let message = record["message"] as? [String: Any],
                  let usage = message["usage"] as? [String: Any] else { return }
            if let since, let stamp = record["timestamp"] as? String,
               let at = iso.date(from: stamp) ?? plain.date(from: stamp), at < since { return }
            func n(_ key: String) -> Int {
                guard let value = usage[key], !(value is NSNull) else { return 0 }
                guard let number = value as? NSNumber else { malformed = true; return 0 }
                return number.intValue
            }
            let key = (message["id"] as? String).flatMap { $0.isEmpty ? nil : $0 } ?? { anonymous += 1; return "anonymous:\(anonymous)" }()
            var entry = byMessage[key] ?? (Usage(), record["isSidechain"] as? Bool == true)
            if byMessage[key] == nil { order.append(key) }
            entry.usage.input = max(entry.usage.input, n("input_tokens"))
            entry.usage.cacheWrite = max(entry.usage.cacheWrite, n("cache_creation_input_tokens"))
            entry.usage.cacheRead = max(entry.usage.cacheRead, n("cache_read_input_tokens"))
            entry.usage.output = max(entry.usage.output, n("output_tokens"))
            byMessage[key] = entry
            if !entry.side {
                let at = (record["timestamp"] as? String).flatMap { iso.date(from: $0) ?? plain.date(from: $0) }
                last = (entry.usage.input + entry.usage.cacheWrite + entry.usage.cacheRead, at)
            }
        }

        public var result: TranscriptTokens {
            var out = TranscriptTokens()
            out.lastContext = last?.context ?? 0
            out.lastAt = last?.at
            out.betweenTurns = lastEndsTurn
            for key in order {
                guard let entry = byMessage[key] else { continue }
                out.input += entry.usage.input
                out.cacheWrite += entry.usage.cacheWrite
                out.cacheRead += entry.usage.cacheRead
                out.output += entry.usage.output
                out.calls += 1
                if entry.side { out.sidechainCalls += 1 }
            }
            return out
        }
    }
}
