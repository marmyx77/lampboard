import Foundation
@testable import LampBoardCore
import TestKit

/// Codex's windows (E-C8) and the order of Claude's models (E-N6). The cases are Paperclip's at
/// dadbc495 (server/src/__tests__/quota-windows.test.ts, packages/adapters/codex-local/src/server/
/// quota-spawn-error.test.ts, packages/adapters/claude-local/src/server/model-order.test.ts), named
/// in each. Those that read the sign-in's file (:386, :437, :487) and the web address it opens
/// (:669 to :735) have no counterpart: here no file of a sign-in is opened.
enum CodexQuotaSuite {

    static func quota(_ json: String, account: String = "{}") -> CodexQuota {
        func object(_ text: String) -> [String: Engine.JSON] {
            if case .object(let o)? = try? JSONDecoder().decode(Engine.JSON.self, from: Data(text.utf8)) { return o }
            return [:]
        }
        return CodexQuota(object(json), account: object(account))
    }
    static func primary(_ used: String) -> Double? { quota(#"{"rateLimits":{"primary":{"usedPercent":\#(used)}}}"#).windows.first?.usedPercent }

    static let suite = TestSuite("Codex: what its account has left", [
        TestCase("quota-windows.test.ts:745 the account's limits first, then each model's; the plan; the address of the person is not read") { t in
            let q = quota(#"{"rateLimits":{"limitId":"codex","primary":{"usedPercent":1,"windowDurationMins":300,"resetsAt":1763500000},"secondary":{"usedPercent":27,"windowDurationMins":10080},"planType":"pro"},"rateLimitsByLimitId":{"codex_bengalfox":{"limitId":"codex_bengalfox","limitName":"GPT-5.3-Codex-Spark","primary":{"usedPercent":8},"secondary":{"usedPercent":20}}}}"#,
                          account: #"{"account":{"email":"codex@example.com","planType":"plus"}}"#)
            t.expectEqual(q.windows, [.init(label: "5h limit", usedPercent: 1, resetsAt: Date(timeIntervalSince1970: 1_763_500_000)), .init(label: "Weekly limit", usedPercent: 27),
                                      .init(label: "GPT-5.3-Codex-Spark · 5h limit", usedPercent: 8), .init(label: "GPT-5.3-Codex-Spark · Weekly limit", usedPercent: 20)])
            t.expectEqual(q.plan, "plus", "the account's word over the limit's")
            t.expectEqual(quota(#"{"rateLimits":{"planType":" pro "}}"#).plan, "pro")
            t.expect(!"\(q)".contains("example.com"))
            t.expectEqual(quota(#"{"rateLimitsByLimitId":{"b":{"primary":{"usedPercent":2}},"codex":{"primary":{"usedPercent":3}}}}"#).windows.map(\.label), ["5h limit", "b · 5h limit"])
            t.expectEqual(quota(#"{"rateLimits":{"limitId":"other","primary":{"usedPercent":3}}}"#).windows.map(\.label), ["5h limit"], "the first one is the account's, whatever its name")
        },
        TestCase("quota-windows.test.ts:168 percentage points, a fraction of one too; at the edges; what is no number is none") { t in
            for (used, want) in [("0", 0.0), ("0.5", 0.5), ("1", 1), ("50", 50), ("99.5", 99.5), ("100", 100), ("100.1", 100), ("-1", 0)] { t.expectEqual(primary(used), want, used) }
            for used in ["null", "\"5\"", "true"] { t.expectNil(primary(used), used) }
            t.expectEqual(quota(#"{"rateLimits":{"primary":{}}}"#).windows, [.init(label: "5h limit")])
        },
        TestCase("quota-windows.test.ts:627, :805 credits in dollars, as they were said when they are no number; none when there is no end to them") { t in
            func credits(_ json: String) -> String? { quota(#"{"rateLimits":{"limitId":"codex","credits":\#(json)}}"#).windows.first?.value }
            t.expectEqual(credits(#"{"unlimited":false,"balance":"12.34"}"#), "$12.34 remaining")
            t.expectEqual(credits(#"{"balance":5}"#), "$5.00 remaining")
            t.expectEqual(credits(#"{"balance":"a lot"}"#), "a lot")
            t.expectEqual(credits(#"{"balance":null}"#), "N/A")
            t.expectEqual(credits(#"{"balance":" "}"#), "N/A")
            t.expectNil(credits(#"{"unlimited":true,"balance":"1"}"#))
        },
        TestCase("the executor's two windows are the account's own, never a model's") { t in
            let q = quota(#"{"rateLimits":{"limitId":"codex","primary":{"usedPercent":99.9,"resetsAt":100}},"rateLimitsByLimitId":{"m":{"primary":{"usedPercent":1},"secondary":{"usedPercent":2}}}}"#)
            t.expectEqual(q.caps, .read(session: .init(percent: 99, resetsAt: Date(timeIntervalSince1970: 100)), week: nil))
            t.expectEqual(quota(#"{"rateLimitsByLimitId":{"m":{"primary":{"usedPercent":1}}}}"#).caps, .unknown)
            t.expectEqual(quota("{}").caps, .unknown)
        },
        TestCase("quota-spawn-error.test.ts:119, :131, :137 a reply, an error with its words, an answer that is none, a line that is no reply") { t in
            t.expectEqual(CodexQuota.reply(#"{"id":2,"result":{"a":1}}"#), .result(id: 2, ["a": .number(1)]))
            t.expectEqual(CodexQuota.reply(#"{"id":2,"error":{"code":-32000,"message":"OAuth failed: refresh token has expired"}}"#), .error(id: 2, "OAuth failed: refresh token has expired"))
            t.expectEqual(CodexQuota.reply(#"{"id":2,"error":null,"result":{}}"#), .result(id: 2, [:]))
            t.expectEqual(CodexQuota.reply(#"{"id":2,"error":"x"}"#), .error(id: 2, "codex app-server rejected the quota request"))
            t.expectEqual(CodexQuota.reply(#"{"id":2,"error":{"message":"\#(String(repeating: "x", count: 5000))"}}"#).map { if case .error(_, let w) = $0 { return w.count } else { return 0 } }, 4000)
            for result in ["null", "[]", #""invalid""#, "17"] { t.expectEqual(CodexQuota.reply(#"{"id":1,"result":\#(result)}"#), .error(id: 1, "codex app-server returned an invalid quota response")) }
            t.expectEqual(CodexQuota.reply(#"{"id":1}"#), .error(id: 1, "codex app-server returned an invalid quota response"))
            for line in ["null", "[]", "not-json", "", #"{"method":"x"}"#, #"{"id":"1","result":{}}"#, #"{"id":1.5,"result":{}}"#] { t.expectNil(CodexQuota.reply(line), line) }
        },
    ])

    static let models = TestSuite("Claude's models, in their order", [
        TestCase("model-order.test.ts:8 the list is in the order it is declared") { t in
            t.expectEqual(ClaudeModels.sorted(ClaudeModels.known), ClaudeModels.known)
            t.expectEqual(ClaudeModels.sorted(ClaudeModels.known.reversed()), ClaudeModels.known)
        },
        TestCase("model-order.test.ts:13 the newest of each family first, then the older ones by family") { t in
            t.expectEqual(ClaudeModels.sorted(["claude-opus-4-8-20260529", "claude-sonnet-4-20250514", "claude-3-7-sonnet-20250219", "claude-haiku-4-5-20251001", "claude-3-5-haiku-20241022",
                                               "claude-opus-5-5", "claude-opus-4-8", "claude-fable-5-1"]),
                          ["claude-fable-5-1", "claude-opus-5-5", "claude-sonnet-4-20250514", "claude-haiku-4-5-20251001", "claude-opus-4-8", "claude-opus-4-8-20260529",
                           "claude-3-7-sonnet-20250219", "claude-3-5-haiku-20241022"])
        },
        TestCase("model-order.test.ts:40, :54, :70 a release's snapshots newest first after its bare name; Bedrock's names; what is no Claude model last, as it came") { t in
            t.expectEqual(ClaudeModels.sorted(["claude-sonnet-4-5-20250929", "claude-sonnet-4-5-20251115", "claude-sonnet-4-5"]),
                          ["claude-sonnet-4-5", "claude-sonnet-4-5-20251115", "claude-sonnet-4-5-20250929"])
            t.expectEqual(ClaudeModels.sorted(["us.anthropic.claude-sonnet-4-5-20250929-v2:0", "us.anthropic.claude-opus-4-6-v1", "us.anthropic.claude-fable-5-1"]),
                          ["us.anthropic.claude-fable-5-1", "us.anthropic.claude-opus-4-6-v1", "us.anthropic.claude-sonnet-4-5-20250929-v2:0"])
            t.expectEqual(ClaudeModels.sorted(["proxy/custom-model", "claude-opus-5", "another-custom"]), ["claude-opus-5", "proxy/custom-model", "another-custom"])
        },
        TestCase("model-order.test.ts:83, :92 an id read by its old scheme and its new; what is none") { t in
            func key(_ id: String) -> [Int]? { ClaudeModels.key(id).map { [$0.family, $0.major, $0.minor, $0.pinned ? 1 : 0, $0.snapshot] } }
            t.expectEqual(key("claude-opus-4-8"), [2, 4, 8, 0, 0])
            t.expectEqual(key("claude-opus-5"), [2, 5, 0, 0, 0])
            t.expectEqual(key("claude-3-7-sonnet-20250219"), [3, 3, 7, 1, 20_250_219])
            t.expectEqual(key("claude-3-5-sonnet-latest"), [3, 3, 5, 0, 0])
            t.expectEqual(key("claude-sonnet-5[1m]"), [3, 5, 0, 0, 0])
            t.expectEqual(key("us.anthropic.claude-opus-4-6-v1"), [2, 4, 6, 1, 0])
            t.expectEqual(key(" CLAUDE-MYTHOS-5 "), [1, 5, 0, 0, 0])
            for id in ["gpt-6-astra", "claude-instant-1.2", "arn:aws:bedrock:us-east-1:123:inference-profile/x", "xclaude-opus-5", "claude-opus-5x"] { t.expectNil(key(id), id) }
            t.expectEqual(AgentRegistry.claude.models, ClaudeModels.known, "and they are what a sheet is told")
        },
    ])
}
