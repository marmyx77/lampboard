import Foundation
import LampBoardCore
import TestKit

/// The providers' quota answers, read (Paperclip's quota-windows.test.ts, by line).
enum QuotaRowSuite {
    static func object(_ json: String) -> [String: Any] { ((try? JSONSerialization.jsonObject(with: Data(json.utf8))) as? [String: Any]) ?? [:] }
    static func claude(_ json: String) -> [QuotaRow] { QuotaRow.claude(object(json)) }
    static func web(_ json: String) -> [QuotaRow] { QuotaRow.codexWeb(object(json)) }
    static func at(_ s: String) -> Date? { ISO8601DateFormatter().date(from: s) }

    static let suite = TestSuite("quota rows", [
        TestCase("quota-windows :30 to :66 Claude's percent: a fraction below one, a percent from one, at most a hundred") { t in
            // theirs: server/src/__tests__/quota-windows.test.ts › toPercent › returns null for null input
            // theirs: server/src/__tests__/quota-windows.test.ts › toPercent › returns null for undefined input
            // theirs: server/src/__tests__/quota-windows.test.ts › toPercent › converts 0 to 0
            // theirs: server/src/__tests__/quota-windows.test.ts › toPercent › treats values < 1 as fraction and multiplies by 100 (0.5 → 50%)
            // theirs: server/src/__tests__/quota-windows.test.ts › toPercent › treats values >= 1 as already-percentage (34 → 34%)
            // theirs: server/src/__tests__/quota-windows.test.ts › toPercent › treats value exactly 1.0 as 1% (not 100%) — the < 1 heuristic boundary
            // theirs: server/src/__tests__/quota-windows.test.ts › toPercent › clamps overshoot to 100
            // theirs: server/src/__tests__/quota-windows.test.ts › toPercent › rounds to nearest integer for fractions
            // theirs: server/src/__tests__/quota-windows.test.ts › toPercent › rounds to nearest integer for percentages
            // theirs: server/src/__tests__/quota-windows.test.ts › fetchClaudeQuota › sets usedPercent to null when utilization is absent
            func p(_ json: String) -> Double? { claude(#"{"five_hour":{"utilization":\#(json)}}"#).first?.percent }
            t.expectNil(p("null"))
            t.expectNil(p("\"34\""))
            t.expectEqual([p("0"), p("0.5"), p("34.0"), p("91.0"), p("1.0"), p("105"), p("101"), p("0.333"), p("0.666"), p("48.52"), p("23.4")], [0, 50, 34, 91, 1, 100, 100, 33, 67, 49, 23])
            t.expectNil(claude(#"{"five_hour":{"resets_at":null}}"#).first?.percent, ":583")
            t.expectEqual(claude(#"{"five_hour":{"resets_at":null}}"#).count, 1)
        },
        TestCase("quota-windows :533 to :608 Claude's windows, each only when it was said") { t in
            // theirs: server/src/__tests__/quota-windows.test.ts › fetchClaudeQuota › returns an empty array when all window fields are absent
            // theirs: server/src/__tests__/quota-windows.test.ts › fetchClaudeQuota › parses five_hour window with percentage-range utilization
            // theirs: server/src/__tests__/quota-windows.test.ts › fetchClaudeQuota › parses seven_day window with percentage-range utilization
            // theirs: server/src/__tests__/quota-windows.test.ts › fetchClaudeQuota › still handles legacy 0-1 fraction utilization
            // theirs: server/src/__tests__/quota-windows.test.ts › fetchClaudeQuota › parses seven_day_sonnet and seven_day_opus windows
            // theirs: server/src/__tests__/quota-windows.test.ts › fetchClaudeQuota › sets usedPercent to null when utilization is absent
            // theirs: server/src/__tests__/quota-windows.test.ts › fetchClaudeQuota › includes all four windows when all are present
            // theirs: server/src/__tests__/quota-windows.test.ts › fetchClaudeQuota › parses extra usage when the OAuth response includes it
            t.expectEqual(claude("{}"), [])
            t.expectEqual(claude(#"{"five_hour":{"utilization":34.0,"resets_at":"2026-01-01T00:00:00Z"}}"#), [QuotaRow(label: "Current session", percent: 34, resetsAt: at("2026-01-01T00:00:00Z"))])
            t.expectEqual(claude(#"{"seven_day":{"utilization":91.0,"resets_at":null}}"#), [QuotaRow(label: "Current week (all models)", percent: 91)])
            t.expectEqual(claude(#"{"five_hour":{"utilization":0.4,"resets_at":null}}"#).first?.percent, 40)
            t.expectEqual(claude(#"{"seven_day_sonnet":{"utilization":23.0},"seven_day_opus":{"utilization":85.0}}"#),
                          [QuotaRow(label: "Current week (Sonnet only)", percent: 23), QuotaRow(label: "Current week (Opus only)", percent: 85)])
            let all = claude(#"{"seven_day_opus":{"utilization":40.0},"five_hour":{"utilization":10.0},"seven_day":{"utilization":20.0},"seven_day_sonnet":{"utilization":30.0}}"#)
            t.expectEqual(all.map(\.label), ["Current session", "Current week (all models)", "Current week (Sonnet only)", "Current week (Opus only)"])
            t.expectEqual(all.map(\.percent), [10, 20, 30, 40])
        },
        TestCase("quota-windows :608 :627 extra usage: not enabled, or cents as dollars") { t in
            // theirs: server/src/__tests__/quota-windows.test.ts › fetchClaudeQuota › parses extra usage when the OAuth response includes it
            // theirs: server/src/__tests__/quota-windows.test.ts › fetchClaudeQuota › formats extra usage credits from cents to dollars
            t.expectEqual(claude(#"{"extra_usage":{"is_enabled":false,"utilization":null}}"#), [QuotaRow(label: "Extra usage", percent: nil, value: "Not enabled", detail: "Extra usage not enabled")])
            t.expectEqual(claude(#"{"extra_usage":{"is_enabled":true,"monthly_limit":14000,"used_credits":6793,"utilization":48.52}}"#),
                          [QuotaRow(label: "Extra usage", percent: 49, value: "$67.93 / $140.00", detail: "Monthly extra usage pool")])
            t.expectNil(claude(#"{"extra_usage":{"is_enabled":true,"utilization":5}}"#).first?.value, "no amount is made up")
        },
        TestCase("quota-windows :77 to :100 a window's name by its length") { t in
            // theirs: server/src/__tests__/quota-windows.test.ts › secondsToWindowLabel › returns fallback for null seconds
            // theirs: server/src/__tests__/quota-windows.test.ts › secondsToWindowLabel › returns fallback for undefined seconds
            // theirs: server/src/__tests__/quota-windows.test.ts › secondsToWindowLabel › labels windows under 6 hours as '5h'
            // theirs: server/src/__tests__/quota-windows.test.ts › secondsToWindowLabel › labels windows up to 24 hours as '24h'
            // theirs: server/src/__tests__/quota-windows.test.ts › secondsToWindowLabel › labels windows up to 7 days as '7d'
            // theirs: server/src/__tests__/quota-windows.test.ts › secondsToWindowLabel › labels windows beyond 7 days with actual day count
            t.expectEqual(QuotaRow.windowLabel(seconds: nil, fallback: "Primary"), "Primary")
            t.expectEqual([3600, 18_000, 21_600, 86_400, 86_401, 604_800, 1_209_600, 2_592_000].map { QuotaRow.windowLabel(seconds: $0, fallback: "f") },
                          ["5h", "5h", "24h", "24h", "7d", "7d", "14d", "30d"])
        },
        TestCase("quota-windows :126 to :206 :688 to :735 Codex's web answer: percent points, resets, credits") { t in
            // theirs: server/src/__tests__/quota-windows.test.ts › WHAM used_percent normalization via fetchCodexQuota › treats values >= 1 as already-percentage (50 → 50%)
            // theirs: server/src/__tests__/quota-windows.test.ts › WHAM used_percent normalization via fetchCodexQuota › preserves fractional percentage points (0.5 → 0.5%)
            // theirs: server/src/__tests__/quota-windows.test.ts › WHAM used_percent normalization via fetchCodexQuota › treats value exactly 1.0 as 1%
            // theirs: server/src/__tests__/quota-windows.test.ts › WHAM used_percent normalization via fetchCodexQuota › handles percentage boundary %s consistently in RPC and WHAM
            // theirs: server/src/__tests__/quota-windows.test.ts › WHAM used_percent normalization via fetchCodexQuota › treats value 0 as 0%
            // theirs: server/src/__tests__/quota-windows.test.ts › WHAM used_percent normalization via fetchCodexQuota › clamps 100% to 100 (no overshoot)
            // theirs: server/src/__tests__/quota-windows.test.ts › WHAM used_percent normalization via fetchCodexQuota › sets usedPercent to null when used_percent is absent
            // theirs: server/src/__tests__/quota-windows.test.ts › fetchCodexQuota › returns empty array when response body is empty
            // theirs: server/src/__tests__/quota-windows.test.ts › fetchCodexQuota › normalizes numeric reset timestamps from WHAM
            // theirs: server/src/__tests__/quota-windows.test.ts › fetchCodexQuota › parses secondary_window alongside primary_window
            // theirs: server/src/__tests__/quota-windows.test.ts › fetchCodexQuota › includes Credits window when credits present and not unlimited
            // theirs: server/src/__tests__/quota-windows.test.ts › fetchCodexQuota › omits Credits window when unlimited is true
            // theirs: server/src/__tests__/quota-windows.test.ts › fetchCodexQuota › shows 'N/A' valueLabel when credits balance is null
            func p(_ json: String) -> Double? { web(#"{"rate_limit":{"primary_window":{"used_percent":\#(json)}}}"#).first?.percent }
            t.expectEqual([p("50"), p("0.5"), p("1.0"), p("0"), p("100"), p("105"), p("-3")], [50, 0.5, 1, 0, 100, 100, 0])
            t.expectNil(web(#"{"rate_limit":{"primary_window":{"limit_window_seconds":18000}}}"#).first?.percent)
            t.expectEqual(web("{}"), [])
            t.expectEqual(web(#"{"rate_limit":{"primary_window":{"used_percent":30,"limit_window_seconds":86400,"reset_at":1767312000}}}"#),
                          [QuotaRow(label: "5h limit", percent: 30, resetsAt: at("2026-01-02T00:00:00Z"))])
            t.expectEqual(web(#"{"rate_limit":{"primary_window":{"used_percent":10},"secondary_window":{"used_percent":60}}}"#).map(\.label), ["5h limit", "Weekly limit"])
            t.expectEqual(web(#"{"credits":{"balance":420,"unlimited":false}}"#), [QuotaRow(label: "Credits", percent: nil, value: "$4.20 remaining")])
            t.expectEqual(web(#"{"credits":{"balance":9999,"unlimited":true}}"#), [])
            t.expectEqual(web(#"{"credits":{"balance":null,"unlimited":false}}"#).first?.value, "N/A")
        },
        TestCase("quota-windows :745 :805 :168 Codex's app server: the account's, each model's, the credits; the same percent as the web") { t in
            // theirs: server/src/__tests__/quota-windows.test.ts › mapCodexRpcQuota › maps account and model-specific Codex limits into quota windows
            // theirs: server/src/__tests__/quota-windows.test.ts › mapCodexRpcQuota › includes a credits row when the root Codex limit reports finite credits
            // theirs: server/src/__tests__/quota-windows.test.ts › WHAM used_percent normalization via fetchCodexQuota › handles percentage boundary %s consistently in RPC and WHAM
            let rows = QuotaRow.codexRPC(object(#"""
            {"rateLimits":{"limitId":"codex","primary":{"usedPercent":1,"windowDurationMins":300,"resetsAt":1763500000},"secondary":{"usedPercent":27,"windowDurationMins":10080}},
             "rateLimitsByLimitId":{"codex":{"primary":{"usedPercent":99}},"codex_bengalfox":{"limitId":"codex_bengalfox","limitName":"GPT-5.3-Codex-Spark","primary":{"usedPercent":8},"secondary":{"usedPercent":20}}}}
            """#))
            t.expectEqual(rows, [QuotaRow(label: "5h limit", percent: 1, resetsAt: at("2025-11-18T21:06:40Z")), QuotaRow(label: "Weekly limit", percent: 27),
                                 QuotaRow(label: "GPT-5.3-Codex-Spark · 5h limit", percent: 8), QuotaRow(label: "GPT-5.3-Codex-Spark · Weekly limit", percent: 20)])
            t.expectEqual(QuotaRow.codexRPC(object(#"{"rateLimits":{"limitId":"codex","credits":{"unlimited":false,"balance":"12.34"}}}"#)), [QuotaRow(label: "Credits", percent: nil, value: "$12.34 remaining")])
            for n in ["0", "0.5", "1", "99.9", "100", "101"] {
                t.expectEqual(QuotaRow.codexRPC(object(#"{"rateLimits":{"primary":{"usedPercent":\#(n)}}}"#)).first?.percent, web(#"{"rate_limit":{"primary_window":{"used_percent":\#(n)}}}"#).first?.percent, n)
            }
        },
    ])
}
