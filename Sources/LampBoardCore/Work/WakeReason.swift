// Ported from Paperclip (github.com/paperclipai/paperclip) at dadbc495, its sets of wake
// reasons: server/src/services/heartbeat/queue.ts `RUNNING_ISSUE_WAKE_REASONS_REQUIRING_FOLLOWUP`,
// server/src/services/issue-rewake-throttle.ts `THROTTLED_ISSUE_REWAKE_REASONS`,
// server/src/services/heartbeat/queued-run-dispatch-order.ts `RECOVERY_WAKE_REASONS` and
// `PERSON_WAKE_REASONS`, server/src/services/heartbeat/run-state.ts
// `shouldResetTaskSessionForWake`. MIT, Copyright (c) 2025 Paperclip AI. Changed: one enum
// with a flag each, LampBoard's own causes added. See Ported/PAPERCLIP.md.
import Foundation

/// Why a role is woken (E-W2): a closed vocabulary. A rule depends on the reason's
/// flags, never on its words.
public enum WakeReason: String, Codable, Sendable, CaseIterable {

    // The causes lampd writes by itself, from the Registro.
    case itemBlocked = "item_blocked"
    case problemBroken = "problem_broken"
    case problemBack = "problem_back"
    case itemPassedOn = "item_passed_on"
    case itemGiven = "item_given"
    case itemDelivered = "item_delivered"
    case deadlineFell = "deadline_fell"
    case personAnswered = "person_answered"

    // Asked for.
    case personMessage = "person_message"
    /// A role that asks for itself: whatever it calls it, it is not the person.
    case roleAsked = "role_asked"
    case digest
    case timer = "heartbeat_timer"
    case taskResumed = "task_resumed"

    // Paperclip's, whose causes other rows bring.
    case assigned = "issue_assigned"
    case commented = "issue_commented"
    case blockersResolved = "issue_blockers_resolved"
    case childrenCompleted = "issue_children_completed"
    case blockerStalled = "issue_blocker_stalled"
    case approvalApproved = "approval_approved"
    case reviewRequested = "execution_review_requested"
    case approvalRequested = "execution_approval_requested"
    case changesRequested = "execution_changes_requested"
    case continuationNeeded = "issue_continuation_needed"
    case assignmentRecovery = "issue_assignment_recovery"
    case reviewParticipantRecovery = "execution_review_participant_recovery"
    case graphBackstop = "issue_graph_liveness_backstop"
    case recoveryRestored = "issue_recovery_action_restored"
    case transientRetry = "transient_failure_retry"
    case maxTurnsRetry = "max_turns_continuation_retry"
    case providerLimitRetry = "provider_limit_retry"
    case workspaceBusyRetry = "workspace_busy_retry"
    case processLostRetry = "process_lost_retry"
    case missingComment = "missing_issue_comment"
    case successHandoff = "finish_successful_run_handoff"
    case livenessContinuation = "run_liveness_continuation"
    case monitorDue = "issue_monitor_due"
    case taskRetry = "task_retry"
    case retryFailedRun = "retry_failed_run"
    case decisionResolved = "decision_resolved"
    /// A routine's run, carried out (R03): what it says is in the wake's words.
    case routine = "routine_run"
    /// A request addressed to this role, waiting for its answer (A-I21).
    case interactionPending = "interaction_pending"
    /// A request this role made was settled, and its continuation says to go on (A-I23).
    case interactionResolved = "interaction_resolved"
    /// A piece of work a watchdog watches has stopped, in a way nobody looked at yet (A-M12).
    case watchdogReview = "task_watchdog_review"

    /// It brings something a running turn has not read: it is never folded into
    /// that turn, it runs behind it (E-W7).
    public var carriesNewInput: Bool {
        switch self {
        case .approvalApproved, .blockersResolved, .recoveryRestored: return true
        // Each a cause of its own, with an item the turn may already have passed over.
        case .itemBlocked, .problemBroken, .problemBack, .itemPassedOn, .itemGiven, .itemDelivered, .deadlineFell,
             .personAnswered, .personMessage, .taskResumed, .decisionResolved, .routine, .interactionPending, .interactionResolved, .watchdogReview: return true
        default: return false
        }
    }

    /// It says how things stand and brings no event: slowed after runs that moved nothing (E-W20).
    public var isThrottled: Bool {
        switch self {
        case .assigned, .continuationNeeded, .assignmentRecovery, .graphBackstop: return true
        // An unqualified «look at it» is Paperclip's wake with no reason.
        case .digest, .roleAsked: return true
        default: return false
        }
    }

    /// Work taken up again after something went wrong.
    public var isRecovery: Bool { self == .recoveryRestored || self == .continuationNeeded }

    /// The person asked for it: never held behind what lampd does by itself.
    public var isPerson: Bool { self == .taskRetry || self == .personMessage || self == .taskResumed }

    /// The person's answer, carried by lampd: never spaced, gathered or capped as a start by itself (D329).
    public var isPersonsAnswer: Bool { self == .personAnswered || self == .decisionResolved }

    /// The run starts a conversation of its own.
    /// - Parameter scoped: it is about one item; a timer of nothing in particular is not.
    // theirs: server/src/services/heartbeat/run-state.ts#shouldResetTaskSessionForWake at dadbc495
    public func needsFreshSession(scoped: Bool) -> Bool {
        switch self {
        case .assigned, .approvalRequested, .reviewParticipantRecovery: return true
        case .timer: return !scoped
        default: return false
        }
    }

    /// lampd writes it by itself, from what stands in the Registro: it goes when its cause does.
    public var isDerived: Bool {
        switch self {
        case .itemBlocked, .problemBroken, .problemBack, .itemPassedOn, .itemGiven, .itemDelivered, .deadlineFell, .personAnswered: return true
        default: return false
        }
    }

    /// What `lampd team wake --trigger` asks for.
    public init(trigger: WakeBrake.Trigger?) {
        switch trigger {
        case .message: self = .personMessage
        case .timer: self = .timer
        // The item itself is the cause, and is a wake of its own.
        case .blocked, .digest, nil: self = .digest
        }
    }
}

/// The key under which one cause is one wake (E-W3): two rounds, or the Mac and
/// the phone, that see the same thing write the same key.
public enum WakeKey {
    static func stamp(_ date: Date) -> String { String(Int((date.timeIntervalSince1970 * 1000).rounded())) }

    /// A cause in the Registro: the item, what happened to it, and which time.
    public static func item(_ reason: WakeReason, _ item: String, _ occurrence: String) -> String { "\(reason.rawValue):\(item):\(occurrence)" }
    public static func item(_ reason: WakeReason, _ item: String, at date: Date) -> String { self.item(reason, item, stamp(date)) }

    /// A request answered: one wake for each standing (A-I23).
    public static func interaction(_ id: String, status: String) -> String { "interaction:\(id):\(status)" }
    public static func decision(_ id: String, outcome: String) -> String { "decision:\(id):\(outcome)" }
    public static func dependency(_ item: String, state: String) -> String { "dependency:\(item):\(state)" }
    public static func handoff(run: String) -> String { "handoff:\(run)" }
    public static func monitor(_ id: String, due: Date) -> String { "monitor:\(id):\(stamp(due))" }
    public static func quotaReset(account: String, at: Date) -> String { "quota:\(account):\(stamp(at))" }
    public static func retry(of run: String, attempt: Int) -> String { "retry:\(run):\(attempt)" }
    public static func livenessContinuation(run: String, attempt: Int) -> String { "liveness:\(run):\(attempt)" }
    public static func comment(_ id: String) -> String { "comment:\(id)" }
    /// One of the wakes of before the store.
    public static func before(_ scope: String, _ trigger: String, at: Date) -> String { "team-wakes:\(scope):\(trigger):\(stamp(at))" }
}
