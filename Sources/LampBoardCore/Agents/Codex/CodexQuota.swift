// Ported from Paperclip (github.com/paperclipai/paperclip),
// packages/adapters/codex-local/src/server/quota.ts at dadbc495
// (`mapCodexRpcQuota`, `normalizeCodexUsedPercent`, `secondsToWindowLabel`, the
// frames of `CodexRpcClient`). MIT, Copyright (c) 2025 Paperclip AI. Changed: the
// account's address is not read; the reply of the app-server alone, never the web
// address that wants the sign-in's own token. See Ported/PAPERCLIP.md.
import Foundation

/// What Codex's account has left, as `codex app-server` says it: no turn is started.
public struct CodexQuota: Equatable, Sendable {

    public struct Window: Equatable, Sendable {
        public var label: String
        /// Percentage points, 0 to 100; nil when it was not said.
        public var usedPercent: Double?
        public var resetsAt: Date?
        /// A value that is no percentage: the credits left.
        public var value: String?
        public init(label: String, usedPercent: Double? = nil, resetsAt: Date? = nil, value: String? = nil) {
            self.label = label
            self.usedPercent = usedPercent
            self.resetsAt = resetsAt
            self.value = value
        }
    }

    public var windows: [Window]
    public var plan: String?

    static let root = "codex"
    static let session = "5h limit", week = "Weekly limit"

    // theirs: packages/adapters/codex-local/src/server/quota.ts#mapCodexRpcQuota at dadbc495
    /// The result of `account/rateLimits/read`, and of `account/read` for the plan.
    public init(_ result: [String: Engine.JSON], account: [String: Engine.JSON] = [:]) {
        let first = result.object("rateLimits"), others = result.object("rateLimitsByLimitId")
        var all: [String: [String: Engine.JSON]] = [:]
        if !first.text("limitId").isEmpty { all[first.text("limitId")] = first }
        for (id, limit) in others { if case .object(let limit) = limit { all[id] = limit } }
        if all[Self.root] == nil, !first.isEmpty { all[Self.root] = first }
        windows = []
        for id in [Self.root] + others.keys.sorted() where id != Self.root || windows.isEmpty {
            guard let limit = all[id] else { continue }
            let prefix = id == Self.root ? "" : (limit.text("limitName").isEmpty ? id : limit.text("limitName")) + " · "
            if let w = Self.window(prefix, Self.session, limit["primary"]) { windows.append(w) }
            if let w = Self.window(prefix, Self.week, limit["secondary"]) { windows.append(w) }
            if id == Self.root, let credits = Self.credits(limit["credits"]) { windows.append(credits) }
        }
        let said = account.object("account").text("planType").trimmingCharacters(in: .whitespacesAndNewlines)
        let own = first.text("planType").trimmingCharacters(in: .whitespacesAndNewlines)
        plan = said.isEmpty ? (own.isEmpty ? nil : own) : said
    }

    // theirs: packages/adapters/codex-local/src/server/quota.ts#normalizeCodexUsedPercent at dadbc495
    /// Both are percentage points, a fraction of one too; past a hundred it is a hundred.
    static func percent(_ value: Engine.JSON?) -> Double? {
        guard case .number(let n)? = value, n.isFinite else { return nil }
        return min(100, max(0, n))
    }

    // theirs: packages/adapters/codex-local/src/server/quota.ts#secondsToWindowLabel at dadbc495
    /// A window by how long it is; by its place when it does not say.
    static func label(seconds: Double?, else fallback: String) -> String {
        guard let seconds, seconds.isFinite else { return fallback }
        let hours = seconds / 3600
        if hours < 6 { return "5h" }
        if hours <= 24 { return "24h" }
        if hours <= 168 { return "7d" }
        return "\(Int((hours / 24).rounded()))d"
    }

    private static func window(_ prefix: String, _ place: String, _ value: Engine.JSON?) -> Window? {
        guard case .object(let window)? = value else { return nil }
        var minutes: Double?
        if case .number(let n)? = window["windowDurationMins"], n > 0 { minutes = n }
        // Theirs takes the first for five hours and the second for a week, whatever they say.
        let said = label(seconds: minutes.map { $0 * 60 }, else: "")
        let names = ["5h": session, "7d": week]
        let label = prefix + (said.isEmpty ? place : names[said] ?? "\(said) limit")
        var resets: Date?
        if case .number(let at)? = window["resetsAt"], at.isFinite { resets = Date(timeIntervalSince1970: at) }
        return Window(label: label, usedPercent: percent(window["usedPercent"]), resetsAt: resets)
    }

    // theirs: packages/adapters/codex-local/src/server/quota.ts#parseCreditBalance at dadbc495
    private static func credits(_ value: Engine.JSON?) -> Window? {
        guard case .object(let credits)? = value, credits["unlimited"] != .bool(true) else { return nil }
        func dollars(_ n: Double) -> String { String(format: "$%.2f remaining", n) }
        switch credits["balance"] {
        case .number(let n)? where n.isFinite: return Window(label: "Credits", value: dollars(n))
        case .string(let text)? where !text.trimmingCharacters(in: .whitespaces).isEmpty:
            let trimmed = text.trimmingCharacters(in: .whitespaces)
            return Window(label: "Credits", value: Double(trimmed).map(dollars) ?? trimmed)
        default: return Window(label: "Credits", value: "N/A")
        }
    }

    /// The executor's two, of the account's own limit.
    public var caps: ExecutorCaps.Windows {
        func window(_ label: String) -> ExecutorCaps.Window? {
            windows.first { $0.label == label }.flatMap { w in w.usedPercent.map { ExecutorCaps.Window(percent: Int($0.rounded(.down)), resetsAt: w.resetsAt) } }
        }
        // The short one and the long one, by how long they are.
        let session = window(Self.session) ?? window("24h limit"), week = window(Self.week)
        return session == nil && week == nil ? .unknown : .read(session: session, week: week)
    }

    // MARK: the app-server's frames

    /// A frame longer than this is not read: what is asked answers in little.
    public static let frameLimit = 64 * 1024
    public static let errorLimit = 4_000

    public enum Reply: Equatable, Sendable {
        case result(id: Int, [String: Engine.JSON]), error(id: Int, String)
    }

    // theirs: packages/adapters/codex-local/src/server/quota.ts#CodexRpcClient (onStdout) at dadbc495
    /// A reply of the app-server's, or nil for a line that is none.
    public static func reply(_ line: String) -> Reply? {
        guard case .object(let frame)? = try? JSONDecoder().decode(Engine.JSON.self, from: Data(line.trimmingCharacters(in: .whitespacesAndNewlines).utf8)),
              case .number(let n)? = frame["id"], n == n.rounded(), abs(n) < 1e9 else { return nil }
        let id = Int(n)
        if let error = frame["error"], error != .null {
            var said = ""
            if case .object(let object) = error { said = object.text("message") }
            return .error(id: id, said.isEmpty ? "codex app-server rejected the quota request" : String(said.prefix(errorLimit)))
        }
        guard case .object(let result)? = frame["result"] else { return .error(id: id, "codex app-server returned an invalid quota response") }
        return .result(id: id, result)
    }
}
