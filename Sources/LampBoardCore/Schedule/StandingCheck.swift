// Ported from Paperclip (github.com/paperclipai/paperclip),
// server/src/services/routine-standing-checks.ts, `buildStandingCheckGuidance`, at dadbc495.
// MIT, Copyright (c) 2025 Paperclip AI.
// Changed: the report is a line of `lampd`. See Ported/PAPERCLIP.md.
import Foundation

/// A check with no clock: the role does it each time it wakes, and says what came of it.
public struct StandingCheck: Sendable, Equatable {
    public enum Outcome: String, Codable, Sendable, CaseIterable { case acted, nothingNeeded = "nothing_needed" }

    public struct Last: Sendable, Equatable {
        public var at: Date
        public var outcome: Outcome
        public var note: String?
        public init(at: Date, outcome: Outcome, note: String?) {
            self.at = at
            self.outcome = outcome
            self.note = note
        }
    }

    public var routine: String
    public var title: String
    public var instructions: String?
    public var last: Last?
    public init(routine: String, title: String, instructions: String?, last: Last?) {
        self.routine = routine
        self.title = title
        self.instructions = instructions
        self.last = last
    }

    /// What a role's wake tells it, or nil when it has none.
    // theirs: server/src/services/routine-standing-checks.ts#buildStandingCheckGuidance at dadbc495
    public static func guidance(_ checks: [StandingCheck], stamp: (Date) -> String) -> String? {
        guard !checks.isEmpty else { return nil }
        var lines = ["Standing checks:",
                     "You carry out \(checks.count == 1 ? "this standing check" : "these \(checks.count) standing checks") each time you wake. Do each one now, before anything else. "
                         + "A standing check never creates a task by itself: create or update one only when what you find needs work."]
        for (n, check) in checks.enumerated() {
            lines += ["", "\(n + 1). \(check.title) (\(check.routine))"]
            let text = check.instructions?.trimmingCharacters(in: .whitespacesAndNewlines) ?? ""
            if !text.isEmpty { lines += text.split(separator: "\n", omittingEmptySubsequences: false).map { "   \($0)" } }
            if let last = check.last {
                lines.append("   Last checked \(stamp(last.at)): " + (last.outcome == .acted ? "acted (\(last.note ?? "no note"))." : "nothing needed."))
            }
        }
        lines += ["", "After each check, say what you found: lampd routine report --routine <id> --outcome acted|nothing_needed [--note \"one plain sentence\"] (a note is required when you acted).",
                  "Report once per check per wake, even when nothing was needed. A refusal means the check was paused or put away: skip it."]
        return lines.joined(separator: "\n")
    }

    public static func problem(_ outcome: Outcome, note: String?) -> String? {
        let said = note?.trimmingCharacters(in: .whitespacesAndNewlines) ?? ""
        if outcome == .acted, said.isEmpty { return "a check that acted says what it did" }
        return said.count > 500 ? "a note is one plain sentence" : nil
    }
}
