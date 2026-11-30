// Ported from Paperclip (github.com/paperclipai/paperclip),
// server/src/services/recovery/assigned-work-invariant.ts at dadbc495:
// `evaluateAssignedWork`, `pendingIntent`, `settlingUntil`, `waitingReason` and their
// bounds. MIT, Copyright (c) 2025 Paperclip AI. Changed: one person's machine in place of
// a company; what the Registro keeps of its own (a probe, a snooze, a deadline) is an
// intent; no native runner, no session goal, no saved work of a remote sandbox. See
// Ported/PAPERCLIP.md.
import Foundation

extension AssignedWork {

    /// What will start a run, or come back, with nobody acting (E-R1, clause 2).
    // theirs: server/src/services/recovery/assigned-work-invariant.ts#PENDING_INTENTS at dadbc495
    public enum Intent: String, Sendable, Equatable, CaseIterable {
        case queuedWake = "queued_wake"
        case scheduledRetry = "scheduled_retry"
        case scheduledMonitor = "scheduled_monitor"
        case pendingHandoff = "pending_handoff"
        case systemRecovery = "system_recovery_working"
        /// A problem with a probe of its own: the probe says when it is back.
        case scheduledProbe = "scheduled_probe"
        /// The person parked it to a date; it comes back by itself.
        case snoozed
        /// A question with a deadline still ahead.
        case deadline
    }

    /// The closed list of waits that are somebody else's move (E-R2). What is not here is no
    /// reason to wait; what is here is true of something that was looked at.
    // theirs: server/src/services/recovery/assigned-work-invariant.ts#WAITING_REASONS at dadbc495
    public enum Wait: String, Sendable, Equatable, CaseIterable {
        case question, approval, dependency, review
        case providerLimit = "provider_limit"
        case budget, credential
        case rolePaused = "role_paused"
        case userStop = "user_stop"
        case declaredBlock = "declared_block"
        case confirmation
    }

    // theirs: server/src/services/recovery/assigned-work-invariant.ts#VIOLATION_REASONS at dadbc495
    public enum Violation: String, Sendable, Equatable, CaseIterable {
        /// A run says it is going and its process is proven gone.
        case runOwnerGone = "run_owner_gone"
        /// Open, owned by a role, nothing running, nothing pending, nobody else's move.
        case noPendingPath = "no_pending_path"
        /// What is shown offers a Retry that only lampd can act on.
        case retryOffered = "retry_offered"
        /// Blocked by what lampd itself did, not by somebody.
        case recoveryBlock = "recovery_block"
        /// Blocked, and nothing that can be looked at says why.
        case unknownBlock = "unknown_block"
        case blockedWithLiveRun = "blocked_with_live_run"
        case queuedRunStalled = "queued_run_stalled"
        /// Delivered, not verified, and nothing will check it.
        case inReviewWithoutActionPath = "in_review_without_action_path"
        /// Waiting on a role that waits, down its chain, on the first.
        case waitingOnEachOther = "waiting_on_each_other"
    }

    /// Whether the process of a run is there. Not provable is there (fails closed).
    public enum Owner: String, Sendable, Equatable { case alive, gone, unprovable }

    /// A run of the item that has not ended.
    public struct OpenRun: Sendable, Equatable {
        public enum Standing: String, Sendable, Equatable { case queued, running, scheduled }
        /// Passed over for longer than the line allows (E-Q14).
        public struct Stall: Sendable, Equatable {
            public var personWork: Bool
            /// It took the place of one that had stalled.
            public var replacement: Bool
            public var since: Date
            public init(personWork: Bool, replacement: Bool, since: Date) { self.personWork = personWork; self.replacement = replacement; self.since = since }
        }
        public var id: String
        public var standing: Standing
        public var owner: Owner
        public var stall: Stall?
        public init(_ id: String, _ standing: Standing, owner: Owner = .alive, stall: Stall? = nil) { self.id = id; self.standing = standing; self.owner = owner; self.stall = stall }
    }

    /// The last run that had the item.
    public struct Latest: Sendable, Equatable {
        public var id: String
        public var endedAt: Date?
        /// Something still has its end to write, until then.
        public var settlingUntil: Date?
        /// The person stopped it.
        public var stoppedByPerson: Bool
        public init(id: String, endedAt: Date? = nil, settlingUntil: Date? = nil, stoppedByPerson: Bool = false) {
            self.id = id; self.endedAt = endedAt; self.settlingUntil = settlingUntil; self.stoppedByPerson = stoppedByPerson
        }
    }

    /// What lampd did about the item after something went wrong, while it stands (E-R21).
    public struct Standing: Sendable, Equatable {
        public var cause: RecoveryAction.Cause
        /// Whose move it is.
        public var ownerIsPerson: Bool
        public var resumeAt: Date?
        /// lampd is trying again, since then.
        public var workingSince: Date?
        public var offersRetry: Bool
        public init(cause: RecoveryAction.Cause, ownerIsPerson: Bool = false, resumeAt: Date? = nil, workingSince: Date? = nil, offersRetry: Bool = false) {
            self.cause = cause; self.ownerIsPerson = ownerIsPerson; self.resumeAt = resumeAt; self.workingSince = workingSince; self.offersRetry = offersRetry
        }
    }

    public enum BlockedBy: String, Sendable, Equatable { case person, assignee, system }

    /// One item, as everything that can be looked at says it stands.
    // theirs: server/src/services/recovery/assigned-work-invariant.ts#AssignedWorkFacts at dadbc495
    public struct ItemFacts: Sendable, Equatable {
        public var status: WorkState = .inProgress
        /// Whose it is; nil when it is the person's, or nobody's of a team.
        public var role: String?
        public var runs: [OpenRun] = []
        public var latest: Latest?
        /// Wakes about it that go by themselves.
        public var pendingWakes = 0
        public var pendingHandoff = false
        public var monitorAt: Date?
        public var probed = false
        public var snoozedUntil: Date?
        public var deadlineAt: Date?
        public var questions = 0
        public var approvals = 0
        public var blockers = 0
        public var children = 0
        public var reviewPending = false
        public var blockerResolvedAt: Date?
        public var budgetStop = false
        public var projectStopped = false
        public var paused = false
        public var invokable = true
        /// The account's window opens again then.
        public var limitUntil: Date?
        public var action: Standing?
        /// The block names something only the person has.
        public var credential = false
        public var blockedBy: BlockedBy?
        /// The assignee's own declared unblock action is somebody else's.
        public var declaredForAnother = false
        public var createdAt: Date?
        public var blockedAt: Date?
        public init() {}
    }

    public enum Verdict: Sendable, Equatable {
        case notApplicable
        case liveRun(String)
        case intent(Intent)
        case waiting(Wait)
        /// Its owner may be writing what follows: looked at again then.
        case settling(until: Date)
        /// - Parameter stale: an old block: said, never started again by itself (E-R9).
        case violation(Violation, run: String? = nil, stale: Bool = false)

        public var isViolation: Bool { if case .violation = self { return true }; return false }
        public var why: Violation? { if case .violation(let why, _, _) = self { return why }; return nil }
    }

    /// How long a run that just ended, an item just written, or a blocker just gone may go
    /// before it is judged (E-R3).
    public static let settling: TimeInterval = 90
    public static let settlingMost: TimeInterval = 5 * 60
    public static let recoveryWorking: TimeInterval = 17 * 60
    public static let staleBlock: TimeInterval = 7 * 86_400

    // theirs: server/src/services/recovery/assigned-work-invariant.ts#evaluateAssignedWork at dadbc495
    public static func evaluate(_ f: ItemFacts, now: Date) -> Verdict {
        guard [.todo, .inProgress, .blocked].contains(f.status), f.role != nil else { return .notApplicable }
        // 1. A run whose process is not proven gone.
        let stalled = f.status == .blocked ? nil : f.runs.first { $0.standing == .queued && $0.stall != nil }
        if let live = f.runs.first(where: { $0.standing != .scheduled && $0.owner != .gone && !(stalled != nil && $0.stall != nil) }) {
            if f.status == .blocked, waiting(f, now: now) == nil { return .violation(.blockedWithLiveRun, run: live.id) }
            return .liveRun(live.id)
        }
        // It holds the item: nothing else starts until it is settled.
        if let gone = f.runs.first(where: { $0.standing == .running && $0.owner == .gone }) { return .violation(.runOwnerGone, run: gone.id) }
        // 2. A durable intent.
        if let intent = intent(f, stalled: stalled != nil, now: now) { return .intent(intent) }
        if let until = settlingUntil(f, now: now) { return .settling(until: until) }
        // 3. Somebody else's move.
        if let wait = waiting(f, now: now) { return .waiting(wait) }
        if let stalled { return .violation(.queuedRunStalled, run: stalled.id) }
        if f.status == .blocked {
            let stale = f.blockedAt.map { now.timeIntervalSince($0) > staleBlock } ?? false
            return .violation(f.blockedBy == .system || f.action != nil ? .recoveryBlock : .unknownBlock, stale: stale)
        }
        if let action = f.action, !action.ownerIsPerson, action.offersRetry { return .violation(.retryOffered) }
        return .violation(.noPendingPath)
    }

    // theirs: server/src/services/recovery/assigned-work-invariant.ts#pendingIntent at dadbc495
    static func intent(_ f: ItemFacts, stalled: Bool, now: Date) -> Intent? {
        if f.pendingWakes > 0 { return .queuedWake }
        if f.runs.contains(where: { $0.standing == .scheduled }) { return .scheduledRetry }
        if f.pendingHandoff { return .pendingHandoff }
        if let at = f.monitorAt, at > now { return .scheduledMonitor }
        if f.probed { return .scheduledProbe }
        if let at = f.snoozedUntil, at > now { return .snoozed }
        if let at = f.deadlineAt, at > now { return .deadline }
        if let action = f.action, !action.ownerIsPerson {
            if let since = action.workingSince, !stalled, now.timeIntervalSince(max(since, f.latest?.endedAt ?? since)) <= recoveryWorking { return .systemRecovery }
            if let at = action.resumeAt, at > now { return .scheduledRetry }
        }
        return nil
    }

    /// Three events are acted on first by whoever owns them: a run's end, an assignment, a
    /// blocker resolved. A touch of any other kind never counts.
    // theirs: server/src/services/recovery/assigned-work-invariant.ts#settlingUntil at dadbc495
    static func settlingUntil(_ f: ItemFacts, now: Date) -> Date? {
        var out: [Date] = []
        if let ended = f.latest?.endedAt {
            out.append(ended.addingTimeInterval(settling))
            if let held = f.latest?.settlingUntil { out.append(min(held, ended.addingTimeInterval(settlingMost))) }
        }
        if f.latest == nil, let created = f.createdAt { out.append(created.addingTimeInterval(settling)) }
        if let resolved = f.blockerResolvedAt { out.append(resolved.addingTimeInterval(settling)) }
        guard let until = out.max(), until > now else { return nil }
        return until
    }

    // theirs: server/src/services/recovery/assigned-work-invariant.ts#waitingReason at dadbc495
    static func waiting(_ f: ItemFacts, now: Date) -> Wait? {
        if let action = f.action, action.ownerIsPerson, let wait = action.cause.personWait { return wait }
        if f.questions > 0 { return .question }
        if f.approvals > 0 { return .approval }
        if f.blockers > 0 || f.children > 0 { return .dependency }
        if f.reviewPending { return .review }
        if f.budgetStop { return .budget }
        // STOP, the machine's or the project's: the person's, and nobody else's.
        if f.projectStopped { return .userStop }
        if f.paused || !f.invokable { return .rolePaused }
        if f.latest?.stoppedByPerson == true { return .userStop }
        // A limit is a wait only while it is known when it ends.
        if let until = f.limitUntil, until > now { return .providerLimit }
        if let action = f.action, action.cause == .providerQuota, let at = action.resumeAt, at > now { return .providerLimit }
        guard f.status == .blocked else { return nil }
        if f.credential { return .credential }
        if f.blockedBy == .person { return .userStop }
        return f.declaredForAnother || f.blockedBy == .assignee ? .declaredBlock : nil
    }
}
