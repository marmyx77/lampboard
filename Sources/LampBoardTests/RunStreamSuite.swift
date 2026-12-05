import Foundation
import LampBoardCore
import TestKit

/// A run's stream read once, line by line (E-E22, E-E16): Paperclip's cases,
/// packages/adapters/claude-local/src/server/parse.test.ts and
/// packages/adapter-utils/src/server-utils.test.ts at dadbc495. Their input
/// counts the cache written in; ours keeps it apart (stated difference).
enum RunStreamSuite {

    static func read(_ lines: [String]) -> ClaudeStreamReader {
        ClaudeStreamReader.read(lines.joined(separator: "\n") + "\n", folder: "/w")
    }

    static func event(_ more: [String: Any] = [:]) -> String {
        var object: [String: Any] = ["type": "result", "subtype": "success", "session_id": "sess-1", "result": "done", "total_cost_usd": 1.25,
                                     "usage": ["input_tokens": 10, "output_tokens": 1800, "cache_read_input_tokens": 20]]
        object.merge(more) { $1 }
        return RunErrorCorpus.json(object)
    }

    static let suite = TestSuite("Run stream", [

        TestCase("E-E22: usage (parse.test.ts:496-572)") { t in
            // theirs: packages/adapters/claude-local/src/server/parse.test.ts › claudeModelUsageTotals › sums per-model usage across models and counts cache writes as input
            // theirs: packages/adapters/claude-local/src/server/parse.test.ts › claudeModelUsageTotals › returns null for missing or empty modelUsage
            // theirs: packages/adapters/claude-local/src/server/parse.test.ts › parseClaudeStreamJson usage extraction › prefers modelUsage totals over the main-loop usage block and marks them per-run
            // theirs: packages/adapters/claude-local/src/server/parse.test.ts › parseClaudeStreamJson usage extraction › falls back to the result usage block when modelUsage is absent
            // theirs: packages/adapters/claude-local/src/server/parse.test.ts › interrupted Claude accounting › retains partial usage and replaces repeated message snapshots
            let two: [String: Any] = ["claude-fable-5": ["inputTokens": 100, "outputTokens": 70_000, "cacheReadInputTokens": 250_000, "cacheCreationInputTokens": 4_000, "costUSD": 1.2],
                                      "claude-haiku-4-5": ["inputTokens": 50, "outputTokens": 7_000, "cacheReadInputTokens": 10_000, "cacheCreationInputTokens": 500, "costUSD": 0.05]]
            t.expectEqual(read([event(["modelUsage": two])]).tokens, TaskTokens(input: 150, cacheWrite: 4_500, cacheRead: 260_000, output: 77_000), ":496 — 4,650 of theirs is 150 + 4,500")
            t.expectEqual(read([event(["modelUsage": [String: Any]()])]).tokens.output, 1_800, ":520 — an empty ledger is none")
            let one = read([event(["modelUsage": ["claude-fable-5": ["inputTokens": 90, "outputTokens": 77_000, "cacheReadInputTokens": 300_000, "cacheCreationInputTokens": 2_000]]])])
            t.expectEqual(one.tokens, TaskTokens(input: 90, cacheWrite: 2_000, cacheRead: 300_000, output: 77_000), ":538")
            t.expectEqual(one.costUsd, 1.25, ":538")
            t.expectEqual(read([event()]).tokens, TaskTokens(input: 10, cacheRead: 20, output: 1_800), ":560 — the result's own usage when there is no ledger")
            // A result whose own count is less than what was seen is not the count.
            let seen = #"{"type":"assistant","message":{"id":"m1","usage":{"input_tokens":500,"output_tokens":9000}}}"#
            t.expectEqual(read([seen, event()]).tokens, TaskTokens(input: 500, output: 9_000, calls: 1))
            t.expectEqual(read([seen, event(["usage": ["input_tokens": 500, "output_tokens": 9_001]])]).tokens.output, 9_001)
            for cost in [-1.0, -0.0001] { t.expectNil(read([event(["total_cost_usd": cost])]).costUsd, "a negative cost is none said") }
            t.expectEqual(read([event(["total_cost_usd": 0])]).costUsd, 0, "zero is said")
            t.expectNil(read([event(["total_cost_usd": "free"])]).costUsd)
            let partial = read([
                #"{"type":"assistant","message":{"id":"m1","usage":{"input_tokens":10,"cache_creation_input_tokens":20,"cache_read_input_tokens":40,"output_tokens":3}}}"#,
                #"{"type":"assistant","message":{"id":"m1","usage":{"input_tokens":10,"cache_creation_input_tokens":20,"cache_read_input_tokens":40,"output_tokens":7}}}"#,
                #"{"type":"assistant","message":{"id":"m2","usage":{"input_tokens":5,"output_tokens":2}}}"#])
            t.expectEqual(partial.tokens, TaskTokens(input: 15, cacheWrite: 20, cacheRead: 40, output: 9, calls: 2), ":572")
            t.expectNil(partial.costUsd, ":572")
            t.expect(!partial.complete, ":572")
        },

        TestCase("E-E22: a line ends at a newline and at nothing else; a torn one costs itself alone") { t in
            let separators = "one\u{2028}two\u{2029}three\u{85}four\u{0B}five\u{0C}six"
            // As a program that does not escape them writes it.
            let raw = #"{"type":"result","subtype":"success","is_error":false,"session_id":"s-1","total_cost_usd":0.5,"result":""# + "one\u{2028}two\u{2029}three\u{85}four" + #""}"#
            let r = ClaudeStreamReader.read(RunErrorCorpus.opening + "\n" + raw + "\n", folder: "/w")
            t.expectEqual(r.text, "one\u{2028}two\u{2029}three\u{85}four")
            t.expectEqual(r.costUsd, 0.5, "the cost is kept")
            t.expectEqual(ClaudeStreamReader.lines(of: separators + "\r\nnext\r\n").count, 2)
            t.expectEqual(ClaudeStreamReader.lines(of: "a\r\nb\n"), ["a", "b"])
            let torn = read([RunErrorCorpus.opening, #"{"type":"assistant","message":{"id":"m1","usa"#, event()])
            t.expectEqual(torn.text, "done")
            t.expectEqual(torn.model, "claude-opus-4-5", "the model, from init")
            t.expectEqual(torn.session, "sess-1")
            t.expectEqual(read(["not json", RunErrorCorpus.opening]).plain, ["not json"])
            // The session is the run's own: a hook's system record names another.
            let hook = #"{"type":"system","subtype":"hook_response","session_id":"another"}"#
            t.expectEqual(read([RunErrorCorpus.opening, hook]).session, "s-1", "a system record that is not init")
            t.expectNil(read([hook]).session)
            t.expectNil(read([#"{"type":"user","session_id":"another","message":{"content":[]}}"#]).session)
            t.expectEqual(read([RunErrorCorpus.opening, #"{"type":"system","subtype":"init","session_id":"","model":""}"#]).session, "s-1", "an empty one changes nothing")
            t.expectEqual(read([RunErrorCorpus.opening, #"{"type":"assistant","session_id":"s-2","message":{}}"#]).session, "s-2")
        },

        TestCase("E-E22: the summary is the result's text, or the assistant's words joined; what is kept is bounded") { t in
            let words = (1...3).map { #"{"type":"assistant","session_id":"s-1","message":{"id":"m\#($0)","content":[{"type":"text","text":"part \#($0)"}]}}"# }
            t.expectEqual(read(words).text, "part 1\n\npart 2\n\npart 3")
            t.expectEqual(read(words + [event()]).text, "done")
            let long = String(repeating: "x", count: 10_000)
            let many = (1...300).map { #"{"type":"assistant","message":{"id":"m\#($0)","content":[{"type":"text","text":"\#(long)\#($0)"}]}}"# }
            let kept = read(many).text
            t.expect(kept.utf8.count <= 1 << 20 + 10_100, "\(kept.utf8.count)")
            t.expect(kept.hasSuffix("300"), "the last words")
        },

        TestCase("E-E16: the tail of a stream, never cut inside a character (server-utils.test.ts:4122)") { t in
            // theirs: packages/adapter-utils/src/server-utils.test.ts › appendWithByteCap › keeps valid UTF-8 when trimming through multibyte text
            // appendWithByteCap — keeps valid UTF-8 when trimming through multibyte text
            var tail = OutputTail(cap: 7)
            tail.append(ArraySlice("prefix ".utf8))
            tail.append(ArraySlice("hello — world".utf8))
            t.expect(!tail.text.contains("\u{FFFD}"), tail.text)
            t.expect(tail.text.utf8.count <= 7 && "prefix hello — world".hasSuffix(tail.text), tail.text)
            for cap in 1...24 {
                var each = OutputTail(cap: cap)
                for byte in "prefix hello — wörld 🙂!".utf8 { each.append([byte]) }
                t.expect(!each.text.contains("\u{FFFD}") && each.text.utf8.count <= cap, "\(cap): \(each.text)")
                t.expect("prefix hello — wörld 🙂!".hasSuffix(each.text), "\(cap)")
            }
            t.expect(tail.truncated, "it says it is cut")
        },

        TestCase("E-E16: lines from bytes in any pieces; one over the limit is dropped whole and the next is read") { t in
            let text = "first — line\n\n{\"a\":1}\r\nlast"
            for size in 1...12 {
                var splitter = LineSplitter(limit: 1000), lines: [String] = []
                let bytes = Array(text.utf8)
                for start in stride(from: 0, to: bytes.count, by: size) { splitter.feed(bytes[start..<min(start + size, bytes.count)]) { lines.append($0) } }
                splitter.finish { lines.append($0) }
                t.expectEqual(lines, ["first — line", "", "{\"a\":1}\r", "last"], "\(size)")
            }
            var small = LineSplitter(limit: 5), lines: [String] = []
            small.feed(ArraySlice("abcdefgh".utf8)) { lines.append($0) }
            small.feed(ArraySlice("ijk\nnext\n".utf8)) { lines.append($0) }
            t.expectEqual(lines, ["next"])
            t.expectEqual(small.dropped, 1)
        },

        TestCase("E-E23: a receipt for each model, all or none, summing to the run's total (parse.ts, claudeModelReceipts)") { t in
            let two: [String: Any] = ["claude-opus-4-5": ["inputTokens": 40, "outputTokens": 21_000, "cacheReadInputTokens": 1_500_000, "cacheCreationInputTokens": 60_000, "costUSD": 6.9],
                                      "claude-haiku-4-5": ["inputTokens": 2, "outputTokens": 8_269, "cacheReadInputTokens": 223_913, "cacheCreationInputTokens": 5_000, "costUSD": 0.5]]
            let r = read([RunErrorCorpus.opening, event(["modelUsage": two, "total_cost_usd": 7.4])])
            t.expectEqual(r.receipts?.map(\.model), ["claude-haiku-4-5", "claude-opus-4-5"])
            t.expectEqual(r.receipts?.reduce(0) { $0 + $1.tokens.total }, r.tokens.total)
            t.expectEqual(r.receipts?.reduce(0) { $0 + $1.costUsd }, r.costUsd)
            t.expectEqual(r.modelName, "mixed")
            t.expectEqual(read([RunErrorCorpus.opening, event()]).modelName, "claude-opus-4-5")
            for broken in [["inputTokens": 1, "outputTokens": 2] as [String: Any], ["inputTokens": 1, "costUSD": -1], ["inputTokens": "many", "costUSD": 1], ["costUSD": "free"]] {
                var usage = two
                usage["claude-x"] = broken
                t.expectNil(read([event(["modelUsage": usage])]).receipts, "\(broken)")
            }
            t.expectNil(read([event()]).receipts)
        },

        TestCase("Row 37: a resumed run is charged its own share, not the conversation's (lista-spesa, 4 December 2026)") { t in
            // Run 3 of three on one session, as Claude Code said it: the ledger and the dollars are the
            // conversation's; its `usage` and its own messages are the run's (743,580 cache reads).
            let cumulative: [String: Any] = [
                "claude-haiku-5-5": ["inputTokens": 1643, "outputTokens": 18, "cacheReadInputTokens": 0, "cacheCreationInputTokens": 0, "costUSD": 0.0001733],
                "claude-opus-5-5": ["inputTokens": 38, "outputTokens": 8560, "cacheReadInputTokens": 1_316_415, "cacheCreationInputTokens": 88146, "costUSD": 1.139803]]
            let line = event(["modelUsage": cumulative, "total_cost_usd": 1.1399763,
                              "usage": ["input_tokens": 18, "cache_creation_input_tokens": 15167, "cache_read_input_tokens": 743_580, "output_tokens": 4844]])
            // The transcript's last `cost-state` before it: what runs 1 and 2 had spent.
            let before = RunErrorCorpus.json(["type": "cost-state", "sessionId": "sess-1", "totalCostUSD": 0.7729723, "modelUsage": [
                "claude-haiku-5-5": ["inputTokens": 1643, "outputTokens": 18, "cacheReadInputTokens": 0, "cacheCreationInputTokens": 0, "costUSD": 0.0001733],
                "claude-opus-5-5": ["inputTokens": 20, "outputTokens": 3716, "cacheReadInputTokens": 572_835, "cacheCreationInputTokens": 72979, "costUSD": 0.772799]]])
            let transcript = Data((#"{"type":"user","sessionId":"sess-1"}"# + "\n" + before + "\n" + #"{"type":"assistant","sessionId":"sess-1"}"# + "\n").utf8)
            guard let carry = SessionCarry.read(transcript: transcript, session: "sess-1") else { return t.fail("no cost-state read") }
            t.expectNil(SessionCarry.read(transcript: transcript, session: "another"))

            var resumed = read([line])
            resumed.resumed = true
            resumed.carry = carry
            t.expectEqual(resumed.tokens, TaskTokens(input: 18, cacheWrite: 15167, cacheRead: 743_580, output: 4844))
            t.expectEqual(resumed.receipts?.map(\.model), ["claude-opus-5-5"], "the model it did not use again is not on its bill")
            t.expect(abs((resumed.costUsd ?? -1) - 0.367004) < 1e-6, "its own dollars: \(String(describing: resumed.costUsd))")

            // Resumed, and what came before is not known: the run's own `usage`, a lower bound, and no dollars of the conversation's.
            var blind = read([line])
            blind.resumed = true
            t.expectEqual(blind.tokens, TaskTokens(input: 18, cacheWrite: 15167, cacheRead: 743_580, output: 4844))
            t.expectNil(blind.costUsd)
            t.expectNil(blind.receipts)

            // A fresh run is what Claude Code says, as before.
            t.expectEqual(read([line]).tokens.cacheRead, 1_316_415)
            // A ledger smaller than what was carried was not carried: it stands as it is.
            var smaller = read([event(["modelUsage": ["claude-opus-5-5": ["inputTokens": 5, "outputTokens": 10, "costUSD": 0.01]], "total_cost_usd": 0.01])])
            smaller.resumed = true
            smaller.carry = carry
            t.expectEqual(smaller.tokens.output, 10)
            t.expect(abs((smaller.costUsd ?? -1) - 0.01) < 1e-9)
        },

        TestCase("Row 37, item 89: a one-line task and its one resume make a week of 59k, not 870k (prova97, 5 December 2026)") { t in
            // The Hub said «870k tokens this week»: 297,530 + 573,113, each run charged the whole
            // conversation so far, its cache read again among it. Its two `cost-state`s, as written.
            let haiku: [String: Any] = ["inputTokens": 1657, "outputTokens": 19, "cacheReadInputTokens": 0, "cacheCreationInputTokens": 0, "costUSD": 0.0001]
            let first: [String: Any] = ["claude-haiku-5-5": haiku,
                                        "claude-opus-5-5": ["inputTokens": 10, "outputTokens": 997, "cacheReadInputTokens": 245_959, "cacheCreationInputTokens": 48888, "costUSD": 0.460351]]
            let second: [String: Any] = ["claude-haiku-5-5": haiku,
                                         "claude-opus-5-5": ["inputTokens": 18, "outputTokens": 1682, "cacheReadInputTokens": 513_762, "cacheCreationInputTokens": 55975, "costUSD": 0.5843396]]
            let one = read([event(["modelUsage": first, "total_cost_usd": 0.460451])])
            var two = read([event(["modelUsage": second, "total_cost_usd": 0.5844396])])
            two.resumed = true
            two.carry = SessionCarry.read(transcript: Data((RunErrorCorpus.json(["type": "cost-state", "sessionId": "s97", "totalCostUSD": 0.460451, "modelUsage": first]) + "\n").utf8), session: "s97")
            t.expectEqual(one.tokens.total + two.tokens.total, 59_351, "the week: 51,571 and its resume's own 7,780")
            t.expectEqual(one.tokens.cacheRead + two.tokens.cacheRead, 513_762, "read again from the cache, apart")
            t.expect(abs((two.costUsd ?? -1) - 0.1239886) < 1e-6, "the resume's own dollars: \(String(describing: two.costUsd))")
        },

        TestCase("E-E23: who the dollars are owed to (api-billing-type.test.ts:5-17; execute.ts, resolveClaudeBillingType)") { t in
            // theirs: packages/adapter-utils/src/api-billing-type.test.ts › verified API billing › classifies %s with its matching credential
            // theirs: packages/adapter-utils/src/api-billing-type.test.ts › verified API billing › does not infer billing for %s
            for said in ["1", "true"] { t.expectEqual(RunBilling.claude(["CLAUDE_CODE_USE_BEDROCK": said] as [String: String]).biller, "aws_bedrock", said) }
            t.expectEqual(RunBilling.claude(["CLAUDE_CODE_USE_BEDROCK": "0"]).biller, "anthropic")
            // :5 for anthropic; the other providers of theirs (openai, openrouter, deepseek, Codex's alias :11,
            // and billing.test.ts's nine) are adapters this repository does not have.
            t.expectEqual(RunBilling.claude(["ANTHROPIC_API_KEY": "fixture-key"]).kind, .api, ":5")
            t.expectEqual(RunBilling.claude([:]).kind, .subscription)
            t.expectEqual(RunBilling.claude(["ANTHROPIC_API_KEY": "  ", "OPENAI_API_KEY": "unrelated-key"]).kind, .subscription, ":17")
            t.expectEqual(RunBilling.claude(["CLAUDE_CODE_USE_BEDROCK": "1", "ANTHROPIC_API_KEY": "k"]), RunBilling(provider: "anthropic", biller: "aws_bedrock", kind: .meteredApi))
            t.expectEqual(RunBilling.claude(["ANTHROPIC_BEDROCK_BASE_URL": "https://bedrock.example.com"]).biller, "aws_bedrock")
            t.expectEqual(RunBilling.claude(["CLAUDE_CODE_USE_BEDROCK": "0"]).biller, "anthropic")
            // What Claude Code says it signs with wins over what is around it.
            t.expectEqual(RunBilling.claude(["ANTHROPIC_API_KEY": "k"], keySource: "none").kind, .subscription)
            t.expectEqual(RunBilling.claude([:], keySource: "ANTHROPIC_API_KEY").kind, .api)
            t.expectEqual(read([#"{"type":"system","subtype":"init","session_id":"s","apiKeySource":"none"}"#]).keySource, "none")
        },

        TestCase("E-E21: a checkpoint is due on each new total at its pace, and on the last; a partial is never complete (usage-checkpoint.test.ts)") { t in
            // theirs: packages/adapter-utils/src/usage-checkpoint.test.ts › usage checkpoint stream › redacts malformed counter text without making the counter absent
            // theirs: packages/adapter-utils/src/usage-checkpoint.test.ts › usage checkpoint stream › persists reported zero usage on confirmed completion (newline=%s)
            // theirs: packages/adapter-utils/src/usage-checkpoint.test.ts › usage checkpoint stream › propagates a zero-receipt persistence failure before cleanup and never invents absent usage
            // theirs: packages/adapter-utils/src/usage-checkpoint.test.ts › usage checkpoint stream › bounds large content strings before buffering and preserves usage on either side
            // theirs: packages/adapter-utils/src/usage-checkpoint.test.ts › usage checkpoint stream › does not promote partial usage to complete merely because the stream was flushed
            // theirs: packages/adapter-utils/src/usage-checkpoint.test.ts › usage checkpoint stream › persists each changed total and the final receipt before publishing its chunk
            // theirs: packages/adapter-utils/src/usage-checkpoint.test.ts › usage checkpoint stream › saves every new receipt before logging with linear parsing work
            func line(_ i: Int, _ out: Int) -> String { #"{"type":"assistant","session_id":"s-1","message":{"id":"m\#(i)","usage":{"input_tokens":2,"output_tokens":\#(out)}}}"# }
            let t0 = Date(timeIntervalSince1970: 1_800_000_000)
            var reader = ClaudeStreamReader(folder: "/w"), pace = CheckpointPace(every: 10)
            t.expectNil(pace.due(reader, now: t0), ":43 — absent usage is never invented")
            reader.feed(line(1, 5))
            let first = pace.due(reader, now: t0)
            t.expectEqual(first?.tokens.total, 7, ":109")
            t.expectEqual(first?.complete, false, ":103 — partial, however it is read")
            t.expectEqual(first?.session, "s-1")
            t.expectNil(pace.due(reader, now: t0 + 60), "nothing new")
            reader.feed(line(2, 5))
            t.expectNil(pace.due(reader, now: t0 + 5), "not yet")
            t.expectEqual(pace.due(reader, now: t0 + 10)?.tokens.total, 14)
            reader.feed(event(["usage": ["input_tokens": 4, "output_tokens": 10]]))
            let last = pace.due(reader, now: t0 + 11)
            t.expectEqual(last?.complete, true, ":109 — the final one at once")
            t.expectNil(pace.due(reader, now: t0 + 30), "once")
            // :31 — persists reported zero usage on confirmed completion
            var zero = ClaudeStreamReader(folder: "/w"), other = CheckpointPace()
            zero.feed(event(["usage": ["input_tokens": 0, "output_tokens": 0], "modelUsage": [String: Any]()]))
            t.expectEqual(other.due(zero, now: t0)?.tokens, TaskTokens(), ":31")
            // :17 — a malformed counter is not an absent one, and not a zero that is whole
            var bad = ClaudeStreamReader(folder: "/w"), third = CheckpointPace()
            bad.feed(#"{"type":"assistant","session_id":"s","message":{"id":"m1","usage":{"input_tokens":2,"output_tokens":"private malformed counter"}}}"#)
            bad.feed(event(["usage": ["input_tokens": 2, "output_tokens": "x"]]))
            t.expectEqual(third.due(bad, now: t0)?.complete, false, ":17")
            t.expect(!String(decoding: (try? TaskContract.encoder.encode(third.due(bad, now: t0 + 60))) ?? Data(), as: UTF8.self).contains("private"), ":17")
            // :119 — linear work: each record is read once, so a thousand of them take no time
            var many = ClaudeStreamReader(folder: "/w")
            let began = Date()
            for i in 0..<1024 { many.feed(line(i, 1)) }
            t.expectEqual(many.running.calls, 1024, ":119")
            t.expect(Date().timeIntervalSince(began) < 5, ":119")
            // :68, :80 — large content is bounded by the line, escapes and Unicode are JSON's own
            var large = ClaudeStreamReader(folder: "/w")
            let content = String(repeating: "\"\\\n\u{1234}", count: 100_000)
            large.feed(RunErrorCorpus.json(["type": "assistant", "message": ["id": "m", "content": [["type": "text", "text": content]], "usage": ["input_tokens": 2, "output_tokens": 3]] as [String: Any]]))
            t.expectEqual(large.running.total, 5, ":68, :80")
        },

        TestCase("E-M7: work is output's other side: time of the processor, bytes of the disk, other processes") { t in
            func worked(_ a: RunActivity.Sample?, _ b: RunActivity.Sample?, every: TimeInterval = 15) -> Bool {
                var activity = RunActivity(every: every)
                let baseline = activity.worked(a)
                t.expect(!baseline, "the first is the baseline")
                return activity.worked(b)
            }
            let idle = RunActivity.Sample(ticks: 100, bytes: 500, pids: [7, 8])
            t.expect(!worked(idle, idle), "nothing")
            t.expect(!worked(idle, .init(ticks: 114, bytes: 500, pids: [7, 8])), "less than a tick a second")
            t.expect(worked(idle, .init(ticks: 115, bytes: 500, pids: [7, 8])), "the processor")
            t.expect(worked(idle, .init(ticks: 101, bytes: 500, pids: [7, 8]), every: 0.2), "one tick of a quick sample")
            t.expect(worked(idle, .init(ticks: 100, bytes: 501, pids: [7, 8])), "the disk")
            t.expect(worked(idle, .init(ticks: 100, bytes: 500, pids: [7, 9])), "another process")
            t.expect(worked(idle, .init(ticks: 100, bytes: 500, pids: [7])), "one that ended")
            t.expect(!worked(idle, .init(ticks: 90, bytes: 400, pids: [7, 8])), "less than before is none")
            t.expect(!worked(idle, nil) && !worked(nil, idle), "what cannot be taken says nothing")
        },
    ])
}
