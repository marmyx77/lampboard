// Ported from Paperclip (github.com/paperclipai/paperclip) at dadbc495,
// server/src/modules/run-dispatch/domain/policy.ts `decideScheduledRetryGate`, the rules
// it is made of, and `decideQueuedRunStaleness` where a replacement asks the same. MIT,
// Copyright (c) 2025 Paperclip AI. Changed: one closed list of facts with the kinds of
// retry LampBoard has; a hold that passes leaves the retry where it is, a fact that does
// not cancels it, where theirs cancels both. See Ported/PAPERCLIP.md.
import Foundation

/// Whether a retry whose time came still may go (E-T5). Pure: what is true now in, the
/// first rule that stops it out.
public enum RetryGate {

    public enum Kind: String, Sendable, CaseIterable { case maxTurns, repair, replacement, accountWait, other }

    public enum Code: String, Sendable, CaseIterable {
        case budgetBlocked = "budget_blocked"
        case notInvokable = "agent_not_invokable"
        case wakesOff = "heartbeat_wake_on_demand_disabled"
        case itemNotFound = "issue_not_found"
        case repairSuperseded = "issue_disposition_repair_superseded"
        case reassigned = "issue_reassigned"
        case blocked = "issue_blocked"
        case cancelled = "issue_cancelled"
        case terminal = "issue_terminal_status"
        case notInProgress = "issue_not_in_progress"
        case lockChanged = "issue_execution_lock_changed"
        case participantChanged = "issue_review_participant_changed"
        case paused = "issue_paused"
        case dependencies = "issue_dependencies_blocked"
        case waitingForResponse = "issue_waiting_for_response"

        /// It passes by itself, or by a word of the person's: the retry waits.
        public var passes: Bool { self == .budgetBlocked || self == .paused || self == .dependencies || self == .wakesOff }
    }

    public struct Repair: Equatable, Sendable {
        public var expected = true, matches = true, active = false, waiting = false
        public init() {}
    }

    public struct Facts: Equatable, Sendable {
        public var run: String
        public var role: String
        public var item: String?
        public var kind: Kind = .other
        public var enforceLock = true
        public var budget: String?
        public var invokable = true
        public var wakesOn = true
        public var itemFound = true
        public var status: String? = "in_progress"
        public var owner: String?
        public var lockRun: String?
        public var checkoutRun: String?
        /// It waited for a folder that was never its role's to own the item for.
        public var notOwnersWait = false
        public var inReview = false
        /// Who the review waits for; nil for nobody, and whether that is a role.
        public var participant: String?
        public var participantIsRole = true
        public var paused: String?
        public var dependencies: [String] = []
        public var repair: Repair?
        public var pendingResponse: String?
        public var continuesNoWork = false
        public init(run: String, role: String, item: String?) {
            self.run = run; self.role = role; self.item = item
            owner = role
            lockRun = run
        }
    }

    public enum Answer: Equatable, Sendable {
        case allowed
        case refused(Code, String)
        public var code: Code? { if case .refused(let code, _) = self { return code }; return nil }
    }

    // theirs: server/src/modules/run-dispatch/domain/policy.ts#decideScheduledRetryGate at dadbc495
    public static func decide(_ f: Facts) -> Answer {
        if let why = f.budget { return .refused(.budgetBlocked, why) }
        if !f.invokable { return .refused(.notInvokable, "the role may not be run") }
        if !f.wakesOn { return .refused(.wakesOff, "the role is not woken") }
        guard f.item != nil else { return .allowed }
        if !f.itemFound { return .refused(.itemNotFound, "what it was for is no more") }
        if f.kind == .repair, let repair = f.repair, !repair.expected || !repair.matches || repair.active || repair.waiting {
            return .refused(.repairSuperseded, "what it was to repair changed, or has another way on")
        }
        if let refused = ownership(f) { return refused }
        if f.kind == .replacement, f.status == "blocked", !f.continuesNoWork { return .refused(.blocked, "the item was blocked meanwhile") }
        if f.kind == .replacement, [f.lockRun, f.checkoutRun].contains(where: { $0 != nil && $0 != f.run }) {
            return .refused(.lockChanged, "another run has the item")
        }
        if f.status == "cancelled" { return .refused(.cancelled, "the item was withdrawn") }
        if f.status == "done" { return .refused(.terminal, "the item is done") }
        if f.kind == .maxTurns, f.status != "in_progress" { return .refused(.notInProgress, "the item is no longer in progress (\(f.status ?? "no status"))") }
        let needsLock = f.kind == .maxTurns || (f.kind == .accountWait && !f.notOwnersWait)
        if needsLock, f.enforceLock, f.lockRun != f.run { return .refused(.lockChanged, "another run has the item") }
        if f.inReview, let who = f.participant, !(f.participantIsRole && who == f.role) { return .refused(.participantChanged, "the review waits for \(who)") }
        if let hold = f.paused { return .refused(.paused, hold) }
        if !f.dependencies.isEmpty { return .refused(.dependencies, "it waits for \(f.dependencies.joined(separator: ", "))") }
        if let wait = f.pendingResponse { return .refused(.waitingForResponse, wait) }
        return .allowed
    }

    // theirs: server/src/modules/run-dispatch/domain/policy.ts#decideIssueOwnership at dadbc495
    private static func ownership(_ f: Facts) -> Answer? {
        if f.owner == f.role || f.notOwnersWait { return nil }
        if f.inReview, f.participantIsRole, f.participant == f.role { return nil }
        return .refused(.reassigned, "the item is another's now")
    }
}
