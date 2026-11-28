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

    /// What the model read per call, on average: input, cache written and cache read.
    public var contextPerCall: Int { calls == 0 ? 0 : (input + cacheWrite + cacheRead) / calls }

    public init() {}

    struct Usage { var input = 0, cacheWrite = 0, cacheRead = 0, output = 0 }

    /// - Parameter since: only messages at or after it.
    public static func read(lines: [String], since: Date? = nil) -> TranscriptTokens {
        var byMessage: [String: (usage: Usage, side: Bool)] = [:]
        var order: [String] = []
        var anonymous = 0
        let iso = ISO8601DateFormatter()
        iso.formatOptions = [.withInternetDateTime, .withFractionalSeconds]
        let plain = ISO8601DateFormatter()
        for line in lines {
            guard let record = (try? JSONSerialization.jsonObject(with: Data(line.utf8))) as? [String: Any],
                  record["type"] as? String == "assistant",
                  let message = record["message"] as? [String: Any],
                  let usage = message["usage"] as? [String: Any] else { continue }
            if let since, let stamp = record["timestamp"] as? String,
               let at = iso.date(from: stamp) ?? plain.date(from: stamp), at < since { continue }
            func n(_ key: String) -> Int { (usage[key] as? NSNumber)?.intValue ?? 0 }
            let key = (message["id"] as? String).flatMap { $0.isEmpty ? nil : $0 } ?? { anonymous += 1; return "anonymous:\(anonymous)" }()
            var entry = byMessage[key] ?? (Usage(), record["isSidechain"] as? Bool == true)
            if byMessage[key] == nil { order.append(key) }
            entry.usage.input = max(entry.usage.input, n("input_tokens"))
            entry.usage.cacheWrite = max(entry.usage.cacheWrite, n("cache_creation_input_tokens"))
            entry.usage.cacheRead = max(entry.usage.cacheRead, n("cache_read_input_tokens"))
            entry.usage.output = max(entry.usage.output, n("output_tokens"))
            byMessage[key] = entry
        }
        var out = TranscriptTokens()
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
