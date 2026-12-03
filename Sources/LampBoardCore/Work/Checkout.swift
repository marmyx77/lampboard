// Ported from Paperclip (github.com/paperclipai/paperclip) at dadbc495: `checkout` and its
// stale adoptions in server/src/services/issues.ts, `shouldAutoCheckoutIssueForWake` and
// `resolvedInteractionCheckoutExpectedStatuses` of server/src/services/heartbeat.ts. MIT,
// Copyright (c) 2025 Paperclip AI. Changed: their two locks (checkout and execution) are one
// run on the item's row; one pure answer over what was read in the write's own transaction,
// so there is no second look after a lost update; `resumes`: an execution_changes_requested
// wake on work in progress of its role takes it at the claim, where theirs' returnAssignee
// adopts its own stale lock. See Ported/PAPERCLIP.md.
import Foundation

/// Who may have an item in hand (E-Q15): one run at a time, its role the item's own.
public enum Checkout {

    /// The run on the item's row.
    public enum Holder: Equatable, Sendable {
        case nobody
        /// The one that asks.
        case mine
        /// It may still be working.
        case live(String)
        /// It has ended, or there is no such run: nobody's hold any more.
        case over(String)
    }

    public struct Found: Equatable, Sendable {
        public var state: WorkState
        public var role: String?
        public var holder: Holder
        /// Why its work is kept still.
        public var paused: String?
        /// What it waits for, not ended.
        public var blockers: [String]
        public init(state: WorkState, role: String? = nil, holder: Holder = .nobody, paused: String? = nil, blockers: [String] = []) {
            self.state = state; self.role = role; self.holder = holder; self.paused = paused; self.blockers = blockers
        }
    }

    public enum Refusal: Equatable, Sendable {
        case noItem
        case paused(String)
        case blocked([String])
        /// Somebody else's, or in another state: never asked again by the agent as it is.
        case conflict(state: WorkState, role: String?, run: String?)

        public var code: String {
            switch self {
            case .noItem: return "item_not_found"
            case .paused: return "item_paused"
            case .blocked: return "item_dependencies_blocked"
            case .conflict: return "item_checkout_conflict"
            }
        }

        /// Told to whoever asked.
        public func words(_ item: String) -> String {
            switch self {
            case .noItem: return "\(item) is no piece of work here"
            case .paused(let why): return "\(item) is kept still: \(why)"
            case .blocked(let others): return "\(item) waits for \(others.joined(separator: ", "))"
            case .conflict(let state, let role, let run):
                let who = [role, run.map { "in its run \($0)" }].compactMap { $0 }.joined(separator: ", ")
                if state.isOver || state == .backlog { return "\(item) is \(state.rawValue): it cannot be taken as it is" }
                return who.isEmpty ? "\(item) is \(state.rawValue): it cannot be taken as it is" : "\(item) is \(state.rawValue), in the hands of \(who): do not ask again, work on something else"
            }
        }
    }

    public enum Answer: Equatable, Sendable {
        /// - Parameter from: the run whose hold was over.
        case take(from: String?)
        /// It had it already.
        case mine
        case refused(Refusal)
    }

    // theirs: server/src/services/issues.ts#checkout at dadbc495
    public static func decide(_ found: Found?, role: String, expected: [WorkState]) -> Answer {
        guard let found else { return .refused(.noItem) }
        if let why = found.paused { return .refused(.paused(why)) }
        if !found.blockers.isEmpty { return .refused(.blocked(found.blockers)) }
        let unowned = found.role == nil, own = found.role == role
        switch found.holder {
        case .mine where own && found.state == .inProgress: return .mine
        case .nobody, .mine:
            if own, found.state == .inProgress { return .take(from: nil) }
            if expected.contains(found.state), unowned || own { return .take(from: nil) }
        case .over(let run):
            if own, found.state == .inProgress { return .take(from: run) }
            if expected.contains(found.state), unowned || own { return .take(from: run) }
        case .live: break
        }
        return .refused(.conflict(state: found.state, role: found.role, run: found.holder.run))
    }

    /// What an agent that names no state expects.
    public static let expected: [WorkState] = [.todo, .backlog, .blocked, .inProgress]

    /// Changes asked on its work leave it in progress, its role's (ReviewVerdict): the run woken for
    /// them goes on with it in hand, as upstream's returnAssignee takes over its own stale lock.
    // theirs: server/src/services/issue-execution-policy.ts (changes requested: in_progress for the returnAssignee) at dadbc495
    public static func resumes(reason: String?, state: WorkState?, owner: String?, role: String) -> Bool {
        reason == WakeReason.changesRequested.rawValue && state == .inProgress && owner == role
    }

    // theirs: server/src/services/heartbeat.ts#resolvedInteractionCheckoutExpectedStatuses at dadbc495
    public static let expectedOfAnswer: [WorkState] = [.inProgress, .inReview]

    /// Whether the engine takes it for the run that wakes for it, before the agent speaks.
    /// - Parameter reason: the wake's, as it is written; a wake with none takes nothing.
    // theirs: server/src/services/heartbeat.ts#shouldAutoCheckoutIssueForWake at dadbc495
    public static func auto(reason: String?, state: WorkState?, owner: String?, role: String, ready: Bool, reviewPending: Bool = false) -> Bool {
        guard owner == role, ready, !reviewPending, let state, expected.contains(state) else { return false }
        guard let reason = reason?.trimmed.nilIfEmpty else { return false }
        if reason == "context_compaction" || reason == "issue_comment_mentioned" || reason == "source_scoped_recovery_action" { return false }
        return !reason.hasPrefix("execution_")
    }
}

extension Checkout.Holder {
    public var run: String? {
        switch self {
        case .live(let run), .over(let run): return run
        case .nobody, .mine: return nil
        }
    }
}

extension WorkState {
    public var isOver: Bool { self == .done || self == .cancelled }
}
