// Ported from Paperclip (github.com/paperclipai/paperclip),
// server/src/modules/agent-lifecycle/adapters/postgres.ts at dadbc495
// (`changeLockedAgent`, `applyAgentPolicyHoldsInTransaction`). MIT, Copyright (c)
// 2025 Paperclip AI. Changed: a value changed into another, the database's
// conditions as the caller's; STOP and a project's stop are read where they are,
// never stored as holds (D230). See Ported/PAPERCLIP.md.
import Foundation

/// Why a role is kept still (T-L02). Several at once: each is lifted by whoever put
/// it, and the role goes on only when none is left. `stop` and `project_stop` are read
/// from the switches themselves and never stored (D230); `setup` is nobody's yet.
public typealias RoleHold = Engine.RoleHold

extension Engine.RoleHold {
    public static let stored: [Engine.RoleHold] = [.manual, .budget]
    public static let switches: Set<Engine.RoleHold> = [.stop, .projectStop]

    public var words: String {
        switch self {
        case .manual: return "you"
        case .budget: return "its budget"
        case .stop: return "STOP"
        case .projectStop: return "the project's stop"
        case .setup: return "its setup"
        }
    }

    /// «Paused: you + its budget».
    public static func sentence(_ holds: [Engine.RoleHold]) -> String? {
        holds.isEmpty ? nil : "Paused: " + holds.map(\.words).joined(separator: " + ")
    }
}

/// The work of one change of state: who holds it, what is done, when it is tried again.
public struct RoleOperation: Codable, Equatable, Sendable {
    public var id: String
    /// The phase's own step is done: a restart does not repeat it.
    public var hostComplete = false
    public var completedSteps: [String] = []
    public var attempts = 0
    /// Where a resume goes.
    public var resumeState: RoleLifecycle.State?
    /// The holds a pause began with, kept even when one is lifted meanwhile.
    public var pauseCause: [RoleHold]?
    public var leaseOwner: String?
    public var leaseUntil: Date?
    public var leaseHolder: LeaseHolder?
    public var retryAt: Date?
    /// Parked: nothing tries again until the person does, or its settings change.
    public var retryRequired = false
    public var verificationFailures = 0
    public var waitingForSignal = false
    public var recheckRequested = false
    public var pendingReason: String?
    public var pendingPasses = 0

    public init(id: String, resumeState: RoleLifecycle.State? = nil, pauseCause: [RoleHold]? = nil) {
        self.id = id
        self.resumeState = resumeState
        self.pauseCause = pauseCause
    }

    /// The process that took the work, so that its death gives it back at once.
    public struct LeaseHolder: Codable, Equatable, Sendable {
        public var bootId: String
        public var pid: Int32
        public init(bootId: String, pid: Int32) {
            self.bootId = bootId
            self.pid = pid
        }
    }
}

/// One role as it stands: `project/role`, its state, what holds it.
public struct RoleStanding: Codable, Equatable, Sendable {
    public var id: String
    public var state: RoleLifecycle.State
    public var work: RoleLifecycle.Work
    /// The stored holds, the first one the reason shown.
    public var holds: [RoleHold]
    /// Grows at every change of state: a word of an older one is not heard.
    public var version: Int
    /// The required steps of its phases, chosen once.
    public var requiredSteps: [String]?
    /// Fixed words (`RoleFailure`), never a provider's.
    public var error: String?
    public var operation: RoleOperation?
    public var pausedAt: Date?
    public var updatedAt: Date

    public init(id: String, state: RoleLifecycle.State, work: RoleLifecycle.Work = .idle, holds: [RoleHold] = [], version: Int = 1,
                operation: RoleOperation? = nil, updatedAt: Date) {
        self.id = id
        self.state = state
        self.work = work
        self.holds = holds
        self.version = version
        self.operation = operation
        self.updatedAt = updatedAt
    }

    /// A role that was working before anything kept its life: ready, never tried,
    /// nothing started for it.
    public static func legacy(_ id: String, at now: Date) -> RoleStanding { RoleStanding(id: id, state: .ready, updatedAt: now) }

    public var project: String { String(id.split(separator: "/", maxSplits: 1).first ?? "") }
    public var role: String { id.split(separator: "/", maxSplits: 1).dropFirst().first.map(String.init) ?? "" }

    public var status: RoleLifecycle.Status { RoleLifecycle.status(state, work: work) }

    /// Every hold there is now: the stored ones and the switches', read where they are.
    public func holds(with switches: Set<RoleHold>) -> [RoleHold] {
        holds + [.stop, .projectStop].filter { switches.contains($0) && !holds.contains($0) }
    }

    /// Whether it may be started now.
    public func isInvokable(with switches: Set<RoleHold>) -> Bool { state == .ready && holds(with: switches).isEmpty }

    /// A change asked for.
    public struct Change: Sendable {
        public var version: Int?
        public var owner: String?
        /// `pause`: the hold it adds. `resume`: the hold it lifts; nil for the
        /// person's, which lifts every one that is theirs to lift.
        public var hold: RoleHold?
        /// The new operation's name.
        public var operationId: String
        public init(version: Int? = nil, owner: String? = nil, hold: RoleHold? = nil, operationId: String) {
            self.version = version
            self.owner = owner
            self.hold = hold
            self.operationId = operationId
        }
    }

    public enum Outcome: Equatable, Sendable {
        case changed(RoleStanding)
        case unchanged
        /// The word of another moment: an older version, a lease that is not its own.
        case stale
        case refused(RoleLifecycle.Conflict)

        public var standing: RoleStanding? { if case .changed(let s) = self { return s }; return nil }
    }

    // theirs: server/src/modules/agent-lifecycle/adapters/postgres.ts#changeLockedAgent at dadbc495
    /// The role after the command. Pure: the caller writes it, under the store's lock.
    /// - Parameter policy: the stored holds as a policy found them (`reconcile`).
    public func changed(_ command: RoleLifecycle.Command, _ change: Change, policy: [RoleHold]? = nil, now: Date) -> Outcome {
        if let wanted = change.version, wanted != version { return .stale }
        if command == .complete, !mayComplete(change.owner, now: now) { return .stale }
        if command == .retry { return retried(now: now) }
        var held = policy ?? holds
        if command == .resume, ![.ready, .paused, .pausing, .resuming].contains(state) {
            if case .failure(let conflict) = RoleLifecycle.transition(state, .resume) { return .refused(conflict) }
        }
        if command == .reconcile, state == .pendingApproval || state.isEnding { return .unchanged }
        switch command {
        case .pause:
            guard let hold = change.hold, RoleHold.stored.contains(hold) else { return .refused(.init("a pause says why")) }
            if !held.contains(hold) { held.append(hold) }
        case .resume:
            held = held.filter { hold in
                if let lifted = change.hold { return hold != lifted }
                return hold.outlivesResume
            }
        default: break
        }
        var next = state
        switch command {
        case .reconcile:
            if !held.isEmpty, ![.pausing, .paused].contains(state) { next = .pausing }
            if held.isEmpty, state == .paused { next = .resuming }
        case .resume where !held.isEmpty || state == .pausing: next = state
        default:
            switch RoleLifecycle.transition(state, command, back: operation?.resumeState ?? .ready) {
            case .failure(let conflict): return .refused(conflict)
            case .success(let found): next = found
            }
        }
        if command == .complete, next == .ready, !held.isEmpty { next = .pausing }
        if command == .complete, next == .paused, held.isEmpty { next = .resuming }
        if next == state {
            guard held != holds else { return .unchanged }
            var out = self
            out.holds = held
            out.updatedAt = now
            return .changed(out)
        }
        return .changed(moved(to: next, holds: held, operationId: change.operationId, now: now))
    }

    /// Only the live owner of the work, with every part of it done, ends a phase.
    func mayComplete(_ owner: String?, now: Date) -> Bool {
        guard let owner, let op = operation, op.leaseOwner == owner, let until = op.leaseUntil, until > now,
              op.hostComplete, let steps = requiredSteps else { return false }
        return steps.allSatisfy(op.completedSteps.contains)
    }

    /// The person tries again: while somebody holds the work it is only asked to look again.
    func retried(now: Date) -> Outcome {
        if case .failure(let conflict) = RoleLifecycle.transition(state, .retry) { return .refused(conflict) }
        var out = self
        out.updatedAt = now
        if let until = operation?.leaseUntil, until > now {
            out.operation?.recheckRequested = true
        } else {
            out.error = nil
            out.operation = out.operation?.cleared(retry: true, parking: true)
        }
        return .changed(out)
    }

    func moved(to next: RoleLifecycle.State, holds held: [RoleHold], operationId: String, now: Date) -> RoleStanding {
        var op = RoleOperation(id: operationId)
        op.resumeState = next == .pausing
            ? ([.preparing, .verifying].contains(state) ? state : operation?.resumeState ?? .ready)
            : operation?.resumeState
        if next == .ready { op.resumeState = .ready }
        if next == .pausing { op.pauseCause = held }
        var out = self
        out.holds = held
        out.state = next
        out.version = version + 1
        out.error = nil
        out.operation = op
        // A role still or over has no error of its work to show.
        if next.isEnding || next == .pausing { out.work = .idle }
        out.pausedAt = next == .pausing ? now : next == .ready ? nil : pausedAt
        out.updatedAt = now
        return out
    }
}

extension RoleOperation {
    /// Without its lease, and, when asked, without what waits or what is parked.
    func cleared(retry: Bool = false, parking: Bool = false) -> RoleOperation {
        var out = self
        out.leaseOwner = nil
        out.leaseUntil = nil
        out.leaseHolder = nil
        if retry { out.retryAt = nil; out.waitingForSignal = false; out.recheckRequested = false }
        if parking { out.retryRequired = false; out.verificationFailures = 0 }
        return out
    }
}
