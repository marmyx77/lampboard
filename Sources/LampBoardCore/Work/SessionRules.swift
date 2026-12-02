// Ported from Paperclip (github.com/paperclipai/paperclip) at dadbc495:
// server/src/services/heartbeat/run-state.ts (`deriveTaskKeyWithHeartbeatFallback`,
// `shouldResetTaskSessionForWake`, `describeSessionResetReason`, `normalizeAdapterRunUsage`,
// `evaluateSessionCompaction`), packages/adapter-utils/src/session-compaction.ts and
// server/src/services/session-workspace-cwd.ts. MIT, Copyright (c) 2025 Paperclip AI.
// Changed: a wake's reason and its piece of work instead of a context of any shape; Claude
// Code rotates by `SessionRotation` (plan, §9), so its policy here has no thresholds, as
// theirs; the words of a rotation name lampd's own commands; a session's runs are counted
// along the ids it went by, for an agent that hands back a new id when it is taken up
// (lampd's `use(of:)`). See Ported/PAPERCLIP.md.
import Foundation

/// Which session a run goes on with, and when it begins a fresh one.
public enum SessionRules {

    // MARK: E-S1, the key

    /// A look at the clock that is about nothing has a session of its own.
    public static let heartbeat = "__heartbeat__"

    /// The piece of work a session is of: the explicit one, else the clock's, else none.
    // theirs: server/src/services/heartbeat/run-state.ts#deriveTaskKeyWithHeartbeatFallback at dadbc495
    public static func key(task: String?, item: String? = nil, timer: Bool) -> String? {
        task?.trimmed.nilIfEmpty ?? item?.trimmed.nilIfEmpty ?? (timer ? heartbeat : nil)
    }

    // MARK: E-S2, reset by the wake

    /// Why the wake begins a fresh session; nil when it goes on. A reason's own words are
    /// what the run's log says.
    /// - Parameter scoped: it is about one piece of work.
    // theirs: server/src/services/heartbeat/run-state.ts#describeSessionResetReason at dadbc495
    public static func reset(reason: String?, scoped: Bool, forced: Bool = false) -> String? {
        if forced { return "a fresh session was asked for" }
        guard let reason = reason?.trimmed.nilIfEmpty, let known = WakeReason(rawValue: reason), known.needsFreshSession(scoped: scoped) else { return nil }
        return known == .timer ? "woken by its timer, for nothing in particular" : "woken by \(reason)"
    }

    // MARK: E-S7, how long a session goes on

    public struct Policy: Codable, Equatable, Sendable {
        public var enabled: Bool
        /// Zero is no limit, in each of them.
        public var maxRuns: Int
        public var maxInput: Int
        public var maxHours: Int
        public init(enabled: Bool = true, maxRuns: Int = 200, maxInput: Int = 2_000_000, maxHours: Int = 72) {
            self.enabled = enabled; self.maxRuns = maxRuns; self.maxInput = maxInput; self.maxHours = maxHours
        }
        public static let conservative = Policy()
        /// The program keeps its own context: nothing is rotated by a number from here.
        public static let itsOwn = Policy(maxRuns: 0, maxInput: 0, maxHours: 0)
        // theirs: packages/adapter-utils/src/session-compaction.ts#hasSessionCompactionThresholds at dadbc495
        public var hasLimits: Bool { maxRuns > 0 || maxInput > 0 || maxHours > 0 }
    }

    /// What the person says of one role over its adapter's own.
    public struct Override: Codable, Equatable, Sendable {
        public var enabled: Bool?
        public var maxRuns: Int?
        public var maxInput: Int?
        public var maxHours: Int?
        public init(enabled: Bool? = nil, maxRuns: Int? = nil, maxInput: Int? = nil, maxHours: Int? = nil) {
            self.enabled = enabled; self.maxRuns = maxRuns; self.maxInput = maxInput; self.maxHours = maxHours
        }
    }

    /// The programs that keep their own context, as theirs say.
    static let native: Set<String> = ["claude", "codex"]

    // theirs: packages/adapter-utils/src/session-compaction.ts#resolveSessionCompactionPolicy at dadbc495
    public static func policy(adapter: String, _ over: Override = .init()) -> Policy {
        let base: Policy = native.contains(adapter) ? .itsOwn : .conservative
        func least(_ n: Int?) -> Int? { n.map { max(0, $0) } }
        return Policy(enabled: over.enabled ?? base.enabled, maxRuns: least(over.maxRuns) ?? base.maxRuns,
                      maxInput: least(over.maxInput) ?? base.maxInput, maxHours: least(over.maxHours) ?? base.maxHours)
    }

    /// What is known of a session from its runs.
    public struct Use: Equatable, Sendable {
        public var runs: Int
        /// The last run's whole input, the cache with it where the writer keeps it apart.
        public var input: Int?
        public var first: Date
        public var last: Date
        public init(runs: Int, input: Int?, first: Date, last: Date) { self.runs = runs; self.input = input; self.first = first; self.last = last }
    }

    /// - Parameter includesCached: the counter of input has what was read from the cache in it.
    public static func input(_ input: Int, cached: Int, includesCached: Bool) -> Int { input + (includesCached ? 0 : cached) }

    /// Why the session is rotated; nil when it goes on.
    // theirs: server/src/services/heartbeat/run-state.ts#evaluateSessionCompaction at dadbc495
    public static func rotate(_ use: Use?, _ policy: Policy) -> String? {
        guard let use, policy.enabled, policy.hasLimits, use.runs > 0 else { return nil }
        if policy.maxRuns > 0, use.runs > policy.maxRuns { return "its session had more than \(policy.maxRuns) runs" }
        if policy.maxInput > 0, let input = use.input, input >= policy.maxInput { return "its session's input reached \(input) tokens of \(policy.maxInput)" }
        let hours = max(0, use.last.timeIntervalSince(use.first) / 3600)
        if policy.maxHours > 0, hours >= Double(policy.maxHours) { return "its session was \(Int(hours)) hours old" }
        return nil
    }

    // MARK: E-S8, the note

    public static let summaryChars = 1_500

    /// What a fresh session is told of the one it follows.
    public static func note(previous: String, item: String?, why: String, lastRun: String?, summary: String?) -> String {
        [
            "- Previous session: \(previous)",
            item.map { "- Piece of work: \($0)" },
            "- Why this one is fresh: \(why)",
            lastRun?.trimmed.nilIfEmpty.map { "- The last run: \($0)" },
            summary?.trimmed.nilIfEmpty.map { "- Where the work stands: \(String($0.prefix(summaryChars)))" },
            "Go on from where the work stands. Rebuild only the minimum context you need.",
        ].compactMap { $0 }.joined(separator: "\n")
    }

    // MARK: E-S11, the folder

    private static let systemRoots: Set<String> = ["/", "/tmp", "/var", "/var/tmp", "/var/run", "/usr", "/etc", "/proc", "/sys", "/dev", "/run", "/private", "/private/tmp"]

    /// A folder no session is kept for.
    // theirs: server/src/services/session-workspace-cwd.ts#isUnsafeSessionWorkspaceCwd at dadbc495
    public static func isUnsafe(folder: String?) -> Bool {
        guard let folder = folder?.trimmed.nilIfEmpty else { return false }
        return systemRoots.contains(normal(folder))
    }

    /// With no `.`, no `..` that has somewhere to go, and no slash at its end.
    static func normal(_ path: String) -> String {
        var out: [Substring] = []
        for part in path.split(separator: "/") where part != "." {
            if part == ".." { if !out.isEmpty { out.removeLast() } } else { out.append(part) }
        }
        return (path.hasPrefix("/") ? "/" : "") + out.joined(separator: "/")
    }

    /// Why a session saved in one folder is not taken up in another; nil when it is the same.
    public static func moved(saved: String?, now: String) -> String? {
        guard let saved = saved?.trimmed.nilIfEmpty else { return nil }
        if isUnsafe(folder: saved) || isUnsafe(folder: now) { return "its session has no folder of its own" }
        return normal(saved) == normal(now) ? nil : "its session was of another folder"
    }

    // MARK: E-S12, what a session that counts for itself has spent

    public enum UsageBasis: String, Codable, Sendable { case run = "per_run", session = "session_cumulative" }

    public struct Counters: Equatable, Sendable {
        public var input: Int
        public var cached: Int
        public var output: Int
        public init(_ input: Int, _ cached: Int, _ output: Int) { self.input = input; self.cached = cached; self.output = output }
    }

    /// A run's own part of what its session says in all; a counter that went back is a
    /// session begun again. What is said run by run is never taken apart.
    // theirs: server/src/services/heartbeat/run-state.ts#normalizeAdapterRunUsage at dadbc495
    public static func ofRun(_ now: Counters?, before: Counters?, basis: UsageBasis?) -> Counters? {
        guard let now else { return nil }
        guard let before, basis == .session else { return now }
        func part(_ a: Int, _ b: Int) -> Int { max(0, a >= b ? a - b : a) }
        return Counters(part(now.input, before.input), part(now.cached, before.cached), part(now.output, before.output))
    }
}
