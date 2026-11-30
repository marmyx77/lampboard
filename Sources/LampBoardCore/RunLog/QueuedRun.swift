// Ported from Paperclip (github.com/paperclipai/paperclip),
// server/src/modules/run-dispatch/domain/policy.ts at dadbc495,
// `decideQueuedRunStaleness`. MIT, Copyright (c) 2025 Paperclip AI. Changed: an
// item's work, a role and a run instead of an issue, an agent and a heartbeat;
// what only a connection service or an onboarding hand-off has is left out of
// the words and kept in the rules. See Ported/PAPERCLIP.md.
import Foundation

/// Whether a run that waited is still wanted when its turn comes (E-Q8): asked
/// with the item read again, before anything is spent.
public enum QueuedRun {

    public enum Stale: String, Codable, Sendable, CaseIterable {
        case waitingForResponse = "item_waiting_for_response"
        /// A run whose end is not known must be settled first.
        case reconciliation = "execution_reconciliation_required"
        case dependenciesBlocked = "item_dependencies_blocked"
        case notFound = "item_not_found"
        case ownerChanged = "item_owner_changed"
        case terminal = "item_terminal_status"
        case notInProgress = "item_not_in_progress"
        case lockChanged = "item_execution_lock_changed"
        case blocked = "item_blocked"
        case reviewerChanged = "item_review_participant_changed"
        case waitingOnReview = "item_continuation_waiting_on_review"
        case inBacklog = "item_in_backlog"
    }

    /// Why the run was queued again, when it was.
    public enum Again: String, Sendable { case maxTurns, safeReplacement, accountWait, other }

    public struct Reviewer: Equatable, Sendable {
        public var inReview = false
        public var exists = false
        public var isRole = false
        public var role: String?
        public init(inReview: Bool = false, exists: Bool = false, isRole: Bool = false, role: String? = nil) {
            self.inReview = inReview
            self.exists = exists
            self.isRole = isRole
            self.role = role
        }
    }

    public struct Facts: Equatable, Sendable {
        public var run: String
        public var role: String
        public var again: Again = .other
        public var found = true
        public var state: WorkState?
        public var owner: String?
        /// The run that holds the item, and the one that checked it out.
        public var lock: String?
        public var checkout: String?
        /// The run goes on from something the person resolved, or from an account that works again.
        public var afterResolution = false
        public var afterConnection = false
        /// An answer to a question no run asked, on work that never began.
        public var answersUnstarted = false
        /// A verified answer to what blocks the item.
        public var answersDependency = false
        /// An answer to the question its own agent blocked it on.
        public var answersOwnBlock = false
        public var interactionWake = false
        public var recovery = false
        /// Somebody else's item it was recorded to wait for; it never had its lock.
        public var recordedWait = false
        public var resume = false
        /// A person's message on it.
        public var message = false
        /// Every part of it ended, and this is the report.
        public var childrenReport = false
        public var assignedWake = false
        public var pendingResponse = false
        public var dependenciesBlocked = false
        public var continuesNoWork = false
        public var parkApplies = false
        public var parks = false
        public var reconciliation = false
        public var reviewer = Reviewer()

        public init(run: String, role: String) {
            self.run = run
            self.role = role
        }
    }

    /// Nil when the run is still wanted.
    public static func stale(_ f: Facts) -> Stale? {
        guard f.found else { return .notFound }
        if f.afterResolution || f.afterConnection {
            // Work that never began has nothing parked to protect.
            let begins = f.state == .todo && f.answersUnstarted
            let unblocks = f.state == .blocked && (f.answersDependency || f.answersOwnBlock)
            if f.state != .inReview, !begins, !unblocks, f.state != .inProgress { return .notInProgress }
            // Bound to its owner, whatever else would excuse it.
            if f.owner != f.role { return .ownerChanged }
        }
        if f.pendingResponse { return .waitingForResponse }
        if f.parkApplies, f.parks { return .waitingOnReview }
        if !owns(f) { return .ownerChanged }
        if f.assignedWake, f.state == .backlog { return .inBacklog }
        if f.reconciliation { return .reconciliation }
        if f.again == .safeReplacement, !f.continuesNoWork {
            if f.dependenciesBlocked { return .dependenciesBlocked }
            if f.state == .blocked { return .blocked }
        }
        if f.again == .safeReplacement, [f.lock, f.checkout].contains(where: { $0 != nil && $0 != f.run }) { return .lockChanged }
        let excused = f.resume || f.message || (f.childrenReport && f.state == .done)
        if RunSilence.isEnded(f.state), !excused { return .terminal }
        if f.again == .maxTurns, f.state != .inProgress { return .notInProgress }
        if f.again == .maxTurns || (f.again == .accountWait && !f.recordedWait), f.lock != f.run { return .lockChanged }
        if f.reviewer.inReview, f.reviewer.exists, !(f.reviewer.isRole && f.reviewer.role == f.role), !f.message { return .reviewerChanged }
        return nil
    }

    private static func owns(_ f: Facts) -> Bool {
        if f.owner == f.role || f.recordedWait || f.interactionWake || f.recovery { return true }
        return f.reviewer.inReview && f.reviewer.isRole && f.reviewer.role == f.role
    }
}
