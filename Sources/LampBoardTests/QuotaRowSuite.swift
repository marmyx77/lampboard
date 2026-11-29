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
            func p(_ json: String) -> Double? { claude(#"{"five_hour":{"utilization":\#(json)}}"#).first?.percent }
            t.expectNil(p("null"))
            t.expectNil(p("\"34\""))
            t.expectEqual([p("0"), p("0.5"), p("34.0"), p("91.0"), p("1.0"), p("105"), p("101"), p("0.333"), p("0.666"), p("48.52"), p("23.4")], [0, 50, 34, 91, 1, 100, 100, 33, 67, 49, 23])
            t.expectNil(claude(#"{"five_hour":{"resets_at":null}}"#).first?.percent, ":583")
            t.expectEqual(claude(#"{"five_hour":{"resets_at":null}}"#).count, 1)
        },
        TestCase("quota-windows :533 to :608 Claude's windows, each only when it was said") { t in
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
            t.expectEqual(claude(#"{"extra_usage":{"is_enabled":false,"utilization":null}}"#), [QuotaRow(label: "Extra usage", percent: nil, value: "Not enabled", detail: "Extra usage not enabled")])
            t.expectEqual(claude(#"{"extra_usage":{"is_enabled":true,"monthly_limit":14000,"used_credits":6793,"utilization":48.52}}"#),
                          [QuotaRow(label: "Extra usage", percent: 49, value: "$67.93 / $140.00", detail: "Monthly extra usage pool")])
            t.expectNil(claude(#"{"extra_usage":{"is_enabled":true,"utilization":5}}"#).first?.value, "no amount is made up")
        },
        TestCase("quota-windows :77 to :100 a window's name by its length") { t in
            t.expectEqual(QuotaRow.windowLabel(seconds: nil, fallback: "Primary"), "Primary")
            t.expectEqual([3600, 18_000, 21_600, 86_400, 86_401, 604_800, 1_209_600, 2_592_000].map { QuotaRow.windowLabel(seconds: $0, fallback: "f") },
                          ["5h", "5h", "24h", "24h", "7d", "7d", "14d", "30d"])
        },
        TestCase("quota-windows :126 to :206 :688 to :735 Codex's web answer: percent points, resets, credits") { t in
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
