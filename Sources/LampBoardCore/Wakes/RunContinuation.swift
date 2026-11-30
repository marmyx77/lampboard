// Ported from Paperclip (github.com/paperclipai/paperclip),
// server/src/services/recovery/run-liveness-continuations.ts at dadbc495,
// `decideRunLivenessContinuation`. MIT, Copyright (c) 2025 Paperclip AI. Changed: a role
// instead of an agent, no companies; LampBoard's words. See Ported/PAPERCLIP.md.
import Foundation

/// A run that only planned, or said nothing: taken up again at most twice, then said to
/// the person (A-M09). A decision only: nothing here starts anything.
public enum RunContinuation {

    public static let maxAttempts = 2

    public enum Liveness: String, Sendable, CaseIterable {
        case planOnly = "plan_only"
        case emptyResponse = "empty_response"
        /// It did something: what is left of it is somebody else's rule.
        case advanced, completed, blocked, failed
        var isActionable: Bool { self == .planOnly || self == .emptyResponse }
    }

    public struct Situation: Sendable {
        public var run: String
        public var task: String
        public var role: String
        public var attempt: Int
        public var liveness: Liveness?
        public var reason: String?
        public var nextAction: String?
        /// The work as it stands now; nil when it is gone.
        public var work: WorkState?
        public var assignee: String?
        /// Held by a review or an approval.
        public var held = false
        public var roleRuns = true
        public var budgetBlocked = false
        public var alreadyQueued = false

        public init(run: String, task: String, role: String, attempt: Int = 0, liveness: Liveness?, reason: String? = nil, nextAction: String? = nil,
                    work: WorkState?, assignee: String?) {
            self.run = run
            self.task = task
            self.role = role
            self.attempt = attempt
            self.liveness = liveness
            self.reason = reason
            self.nextAction = nextAction
            self.work = work
            self.assignee = assignee
        }
    }

    public enum Decision: Sendable, Equatable {
        case go(attempt: Int, key: String, instruction: String)
        case exhausted(comment: String)
        case skip(String)
    }

    public static func decide(_ s: Situation, maxAttempts: Int = maxAttempts) -> Decision {
        guard let liveness = s.liveness, liveness.isActionable else { return .skip("what it did is not for this to continue") }
        guard let work = s.work else { return .skip("its work is not there") }
        guard s.assignee == s.role else { return .skip("the work is no longer its role's") }
        guard work == .todo || work == .inProgress else { return .skip("a \(work.rawValue) work is not continued") }
        if s.held { return .skip("the work is held") }
        if !s.roleRuns { return .skip("its role does not run") }
        if s.budgetBlocked { return .skip("its budget is spent") }
        let attempt = max(0, s.attempt)
        if attempt >= maxAttempts { return .exhausted(comment: comment(s, liveness, attempt, maxAttempts)) }
        if s.alreadyQueued { return .skip("it is queued already") }
        let next = attempt + 1
        return .go(attempt: next, key: key(s, liveness, next), instruction: s.nextAction?.trimmed.nilIfEmpty ?? instruction(liveness))
    }

    public static func key(_ s: Situation, _ liveness: Liveness, _ attempt: Int) -> String {
        ["run_liveness_continuation", s.task, s.run, liveness.rawValue, String(attempt)].joined(separator: ":")
    }

    static func instruction(_ liveness: Liveness) -> String {
        liveness == .planOnly ? "You wrote a plan and did none of it. Take its first concrete step now."
            : "Your last turn left nothing. Do the first useful thing the task asks, or say what stops you and who can remove it."
    }

    private static func comment(_ s: Situation, _ liveness: Liveness, _ attempt: Int, _ most: Int) -> String {
        ["It was taken up again as often as it may be, and did not move.", "", "- How it ended: \(liveness.rawValue)",
         "- Why: \(s.reason?.trimmed.nilIfEmpty ?? "it did not say")", "- Attempts used: \(attempt)/\(most)"].joined(separator: "\n")
    }
}
