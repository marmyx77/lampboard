// Ported from Paperclip (github.com/paperclipai/paperclip),
// packages/adapters/claude-local/src/server/quota.ts (`toPercent`,
// `fetchClaudeQuota`) and packages/adapters/codex-local/src/server/quota.ts
// (`secondsToWindowLabel`, `fetchCodexQuota`, `mapCodexRpcQuota`) at dadbc495.
// MIT, Copyright (c) 2025 Paperclip AI. Changed: what is read of an answer
// already in hand; asking for it stays `LampDUsage`'s. See Ported/PAPERCLIP.md.
import Foundation

/// One row of a provider's quota, as the provider says it. A percent it did not
/// say is nil: neither zero nor full.
public struct QuotaRow: Codable, Sendable, Equatable {
    public var label: String
    public var percent: Double?
    public var resetsAt: Date?
    public var value: String?
    public var detail: String?

    public init(label: String, percent: Double?, resetsAt: Date? = nil, value: String? = nil, detail: String? = nil) {
        self.label = label; self.percent = percent; self.resetsAt = resetsAt; self.value = value; self.detail = detail
    }

    // MARK: Claude

    /// Claude's utilization: below one it is a fraction, from one a percent.
    // theirs: packages/adapters/claude-local/src/server/quota.ts#toPercent at dadbc495
    public static func claudePercent(_ value: Any?) -> Double? {
        guard let n = number(value) else { return nil }
        return min(100, (n < 1 ? n * 100 : n).rounded())
    }

    /// The flat answer: `five_hour`, `seven_day`, `seven_day_sonnet`, `seven_day_opus`, `extra_usage`.
    // theirs: packages/adapters/claude-local/src/server/quota.ts#fetchClaudeQuota at dadbc495
    public static func claude(_ object: [String: Any]) -> [QuotaRow] {
        var out: [QuotaRow] = []
        for (key, label) in [("five_hour", "Current session"), ("seven_day", "Current week (all models)"),
                             ("seven_day_sonnet", "Current week (Sonnet only)"), ("seven_day_opus", "Current week (Opus only)")] {
            guard let row = object[key] as? [String: Any] else { continue }
            out.append(QuotaRow(label: label, percent: claudePercent(row["utilization"]), resetsAt: date(row["resets_at"])))
        }
        if let extra = object["extra_usage"] as? [String: Any] {
            if extra["is_enabled"] as? Bool == false {
                out.append(QuotaRow(label: "Extra usage", percent: nil, value: "Not enabled", detail: "Extra usage not enabled"))
            } else {
                let used = number(extra["used_credits"]), limit = number(extra["monthly_limit"])
                let value = used.flatMap { u in limit.map { "\(dollars(u / 100)) / \(dollars($0 / 100))" } }
                out.append(QuotaRow(label: "Extra usage", percent: claudePercent(extra["utilization"]), value: value, detail: "Monthly extra usage pool"))
            }
        }
        return out
    }

    // MARK: Codex

    /// Codex says percent points, below one too.
    // theirs: packages/adapters/codex-local/src/server/quota.ts#normalizeCodexUsedPercent at dadbc495
    public static func codexPercent(_ value: Any?) -> Double? { number(value).map { max(0, min(100, $0)) } }

    // theirs: packages/adapters/codex-local/src/server/quota.ts#secondsToWindowLabel at dadbc495
    public static func windowLabel(seconds: Double?, fallback: String) -> String {
        guard let seconds else { return fallback }
        let hours = seconds / 3600
        if hours < 6 { return "5h" }
        if hours <= 24 { return "24h" }
        if hours <= 168 { return "7d" }
        return "\(Int((hours / 24).rounded()))d"
    }

    /// The web answer: `rate_limit` with two windows, and the credits.
    // theirs: packages/adapters/codex-local/src/server/quota.ts#fetchCodexQuota at dadbc495
    public static func codexWeb(_ object: [String: Any]) -> [QuotaRow] {
        var out: [QuotaRow] = []
        let limit = object["rate_limit"] as? [String: Any] ?? [:]
        for (key, label) in [("primary_window", "5h limit"), ("secondary_window", "Weekly limit")] {
            guard let row = limit[key] as? [String: Any] else { continue }
            out.append(QuotaRow(label: label, percent: codexPercent(row["used_percent"]), resetsAt: date(row["reset_at"])))
        }
        if let credits = object["credits"] as? [String: Any], credits["unlimited"] as? Bool != true {
            // Cents.
            out.append(QuotaRow(label: "Credits", percent: nil, value: number(credits["balance"]).map { "\(dollars($0 / 100)) remaining" } ?? "N/A"))
        }
        return out
    }

    /// The app server's answer: the account's limits, then each model's.
    // theirs: packages/adapters/codex-local/src/server/quota.ts#mapCodexRpcQuota at dadbc495
    public static func codexRPC(_ object: [String: Any]) -> [QuotaRow] {
        var out: [QuotaRow] = []
        let root = object["rateLimits"] as? [String: Any] ?? [:]
        func rows(_ limit: [String: Any], prefix: String) {
            for (key, label) in [("primary", "5h limit"), ("secondary", "Weekly limit")] {
                guard let row = limit[key] as? [String: Any] else { continue }
                out.append(QuotaRow(label: prefix + label, percent: codexPercent(row["usedPercent"]), resetsAt: date(row["resetsAt"])))
            }
        }
        rows(root, prefix: "")
        for (id, value) in (object["rateLimitsByLimitId"] as? [String: Any] ?? [:]).sorted(by: { $0.key < $1.key }) where id != root["limitId"] as? String {
            guard let limit = value as? [String: Any] else { continue }
            rows(limit, prefix: "\(limit["limitName"] as? String ?? id) · ")
        }
        if let credits = root["credits"] as? [String: Any], credits["unlimited"] as? Bool != true, let balance = number(credits["balance"]) ?? (credits["balance"] as? String).flatMap(Double.init) {
            // Dollars here.
            out.append(QuotaRow(label: "Credits", percent: nil, value: "\(dollars(balance)) remaining"))
        }
        return out
    }

    // MARK: -

    private static func number(_ value: Any?) -> Double? {
        guard let n = (value as? NSNumber)?.doubleValue, n.isFinite else { return nil }
        return n
    }

    private static func dollars(_ n: Double) -> String { String(format: "$%.2f", n) }

    private static func date(_ value: Any?) -> Date? {
        if let n = number(value) { return Date(timeIntervalSince1970: n) }
        guard let text = value as? String else { return nil }
        let iso = ISO8601DateFormatter()
        iso.formatOptions = [.withInternetDateTime, .withFractionalSeconds]
        if let found = iso.date(from: text) { return found }
        iso.formatOptions = [.withInternetDateTime]
        return iso.date(from: text)
    }
}
