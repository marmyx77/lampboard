// Ported from Paperclip (github.com/paperclipai/paperclip) at dadbc495,
// server/src/services/attention-provider-limits.ts `attentionRunHistoryQuery`,
// `attentionRunHistory`. MIT, Copyright (c) 2025 Paperclip AI. Changed: over runs in memory,
// the outcomes LampBoard's runs have. See Ported/PAPERCLIP.md.
import Foundation

/// The runs that went wrong, a page at a time, with why and what came of it (A-A30).
public enum RunHistory {

    public static let pageMost = 100

    public struct Run: Equatable, Sendable {
        public var id: String
        public var task: String
        public var state: RunState
        public var errorFamily: String?
        public var errorCode: String?
        public var at: Date
        public init(id: String, task: String, state: RunState, errorFamily: String? = nil, errorCode: String? = nil, at: Date) {
            self.id = id; self.task = task; self.state = state; self.errorFamily = errorFamily; self.errorCode = errorCode; self.at = at
        }
    }

    public struct Line: Equatable, Sendable {
        public var run: String
        public var task: String
        public var at: Date
        public var reason: String
        public var outcome: String
    }

    /// Where a page ends: the moment and the id of its last line.
    public struct Cursor: Equatable, Sendable {
        public var at: Date
        public var id: String
        public init(at: Date, id: String) { self.at = at; self.id = id }
    }

    /// - Parameter tasks: how each task stands now: `done`, `cancelled`, or nil.
    // theirs: server/src/services/attention-provider-limits.ts#attentionRunHistory at dadbc495
    public static func page(_ runs: [Run], tasks: [String: String] = [:], before: Cursor? = nil, limit: Int = pageMost) -> (lines: [Line], next: Cursor?) {
        let wrong = runs.filter { $0.state == .failed || $0.state == .timedOut || $0.errorFamily == "provider_quota" }
            .filter { run in before.map { (run.at, run.id) < ($0.at, $0.id) } ?? true }
            .sorted { ($0.at, $0.id) > ($1.at, $1.id) }
        let taken = Array(wrong.prefix(max(1, min(limit, pageMost))))
        let lines = taken.map { run -> Line in
            let later = runs.contains { $0.task == run.task && $0.at > run.at && ($0.state == .succeeded || $0.state.isLive) }
            let outcome = tasks[run.task] == "done" ? "Task completed" : tasks[run.task] == "cancelled" ? "Task cancelled" : later ? "Work resumed" : "Run recorded"
            return Line(run: run.id, task: run.task, at: run.at, reason: run.errorFamily == "provider_quota" ? "Provider usage limit" : "Failed run", outcome: outcome)
        }
        return (lines, wrong.count > taken.count ? taken.last.map { Cursor(at: $0.at, id: $0.id) } : nil)
    }
}
