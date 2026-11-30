// Ported from Paperclip (github.com/paperclipai/paperclip) at dadbc495:
// server/src/services/recovery/run-liveness-continuations.ts
// `decideRunLivenessContinuation`, `buildRunLivenessContinuationIdempotencyKey`;
// server/src/services/heartbeat/run-lifecycle.ts, the missing-comment retry;
// server/src/services/heartbeat/stale-comment-continuation.ts and queue.ts, the
// continuation that became pointless. MIT, Copyright (c) 2025 Paperclip AI. Changed: a
// word is an item, a note or an answer of the Registro. See Ported/PAPERCLIP.md.
import Foundation

/// A run that promised and did nothing, or said nothing, is continued at most twice (E-R15).
public enum LivenessContinuation {

    public static let most = 2
    static let actionable: Set<String> = ["plan_only", "empty_response"]
    public static let instruction = "The previous run ended without concrete progress. Take the first concrete action now or mark the item blocked with a specific unblock request."

    public struct Facts: Sendable, Equatable {
        public var item: String?
        public var run: String
        public var state: String?
        public var why: String?
        /// What the run itself said it would do next.
        public var nextAction: String?
        /// Which continuation the run itself was; 0 for none.
        public var attempt = 0
        public var rolePresent = true
        public var sameRole = true
        public var status: WorkState = .inProgress
        /// A review or an approval of its own decides first.
        public var staged = false
        /// Why the role takes no work; nil when it does.
        public var notInvokable: String?
        public var budgetStop = false
        public var wakeExists = false
        public init(item: String?, run: String, state: String?, attempt: Int = 0) { self.item = item; self.run = run; self.state = state; self.attempt = attempt }
    }

    public enum Verdict: Equatable, Sendable {
        case enqueue(attempt: Int, key: String, instruction: String)
        case exhausted(attempts: Int, note: String)
        case skip(String)
    }

    // theirs: server/src/services/recovery/run-liveness-continuations.ts#buildRunLivenessContinuationIdempotencyKey at dadbc495
    public static func key(item: String, run: String, state: String, attempt: Int) -> String { "run_liveness_continuation:\(item):\(run):\(state):\(attempt)" }

    // theirs: server/src/services/recovery/run-liveness-continuations.ts#decideRunLivenessContinuation at dadbc495
    public static func decide(_ f: Facts) -> Verdict {
        guard let state = f.state, actionable.contains(state) else { return .skip("liveness state is not actionable for continuation") }
        guard let item = f.item else { return .skip("item not found") }
        if !f.rolePresent { return .skip("role not found") }
        if !f.sameRole { return .skip("the item is no longer the source run's role's") }
        guard f.status == .todo || f.status == .inProgress else { return .skip("item status \(f.status.rawValue) is not continuable") }
        if f.staged { return .skip("the item is held by its review or its approval") }
        if let why = f.notInvokable { return .skip("the role may not run: \(why)") }
        if f.budgetStop { return .skip("budget hard stop blocks continuation") }
        if f.attempt >= most {
            return .exhausted(attempts: f.attempt, note: """
            Bounded liveness continuation exhausted

            - Last liveness state: `\(state)`
            - Attempts used: \(f.attempt)/\(most)
            - Reason: \(f.why ?? "Run ended without concrete progress")
            - Next action: a human or manager should inspect the run and either clarify the task, mark it blocked, or assign a concrete follow-up.
            """)
        }
        let next = f.attempt + 1
        let key = key(item: item, run: f.run, state: state, attempt: next)
        if f.wakeExists { return .skip("continuation wake already exists for this source run and attempt") }
        return .enqueue(attempt: next, key: key, instruction: f.nextAction ?? instruction)
    }
}

/// A run that should leave a word and left none is asked once, and then no more (E-R17).
public enum MissingWord {

    /// The causes after which somebody waits for a word.
    // theirs: server/src/services/heartbeat/run-lifecycle.ts#issueCommentRequired at dadbc495
    public static func owed(_ reason: WakeReason) -> Bool {
        switch reason {
        case .assigned, .itemGiven, .reviewRequested, .approvalRequested, .changesRequested, .personAnswered, .personMessage: return true
        default: return false
        }
    }

    public enum Verdict: Equatable, Sendable { case none, ask(key: String), exhausted }

    /// - Parameters:
    ///   - left: it left something anybody can read.
    ///   - wasAsking: the run was itself the one that asked.
    public static func decide(run: String, reasons: [WakeReason], succeeded: Bool, left: Bool, wasAsking: Bool) -> Verdict {
        guard succeeded, !left else { return .none }
        if wasAsking { return .exhausted }
        guard reasons.contains(where: owed) else { return .none }
        return .ask(key: "missing_issue_comment:\(run)")
    }

    public static let instruction = "Your last run of this ended and left no word that anybody else can read. Say now, in the Registro, what you did and where it stands; do not do the work again."
}

/// A continuation that became pointless while it waited (E-W24).
public enum PointlessContinuation {

    public struct Facts: Equatable, Sendable {
        /// It is lampd's own, of the kinds that take work up again.
        public var isContinuation = true
        public var itemClosed = false
        /// A newer run of the item started after it was asked.
        public var newerRun = false
        /// Somebody else has it now.
        public var reassigned = false
        /// A person's words, or an answer, ride on it.
        public var carriesPerson = false
        public init() {}
    }

    public enum Verdict: Equatable, Sendable { case keep, drop(String), deliverWordsOnly }

    // theirs: server/src/services/heartbeat/stale-comment-continuation.ts#deferUndeliveredCommentsOfStaleRun at dadbc495
    public static func decide(_ f: Facts) -> Verdict {
        guard f.isContinuation else { return .keep }
        let why = f.itemClosed ? "item closed" : f.reassigned ? "somebody else has it" : f.newerRun ? "a newer run continued it" : nil
        guard let why else { return .keep }
        // Words said meanwhile are read all the same, and may open it again.
        return f.carriesPerson ? .deliverWordsOnly : .drop(why)
    }

    public static func isContinuation(_ reason: WakeReason) -> Bool {
        switch reason {
        case .continuationNeeded, .assignmentRecovery, .livenessContinuation, .missingComment, .successHandoff, .transientRetry, .maxTurnsRetry,
             .providerLimitRetry, .workspaceBusyRetry, .processLostRetry, .graphBackstop, .recoveryRestored: return true
        default: return false
        }
    }
}
