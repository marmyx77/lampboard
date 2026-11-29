// Ported from Paperclip (github.com/paperclipai/paperclip),
// server/src/services/budget-resume-continuation.ts and
// heartbeat/budget-cancellation.ts at dadbc495. MIT, Copyright (c) 2025 Paperclip
// AI. Changed: one row for a stop and for its going on, pure decisions.
// See Ported/PAPERCLIP.md.
import Foundation

/// A run a cap stopped, or work it did not let start: from the stop being asked
/// to its going on once, after a raise.
public struct BudgetStop: Codable, Sendable, Equatable {
    public enum State: String, Codable, Sendable {
        /// Asked: the process is still to be stopped.
        case asked
        /// Its process was told.
        case delivered
        /// It ended because of it, or it never started.
        case settled
        /// It ended otherwise, or the cap no longer holds: nothing is owed.
        case void
    }

    public enum Claim: String, Codable, Sendable {
        case none
        /// The person raised the cap: it goes on once.
        case pending
        case filed
        case abandoned
    }

    /// What it was when the raise was asked to let it go on.
    public struct Facts: Sendable, Equatable {
        /// Nil for work that never started.
        public var run: RunState?
        /// Asked to stop by somebody who is not the budget.
        public var byPerson: Bool
        /// The execution still waits where the cap left it.
        public var parkedHere: Bool
        public var laterRun: Bool
        /// A run after it that is not proven to have started, nor not to: a start of ours whose process was killed, maybe.
        public var laterStarting = false
        /// The person's pause, STOP: what holds it besides.
        public var holds: [Engine.RoleHold]
        /// A cap that holds it still.
        public var capped: Bool
        /// Where its role stands; nil for one that keeps no life.
        public var role: RoleState?
        /// Nothing holds it but a cap.
        public var isCappedAlone: Bool { !byPerson && !laterRun && !laterStarting && parkedHere && holds.allSatisfy { $0 == .budget } && (role == nil || role == .ready) && run.map { $0.isEnded } ?? true && run != .succeeded }

        public init(run: RunState?, byPerson: Bool = false, parkedHere: Bool = true, laterRun: Bool = false, holds: [Engine.RoleHold] = [], capped: Bool = false, role: RoleState? = nil) {
            self.run = run; self.byPerson = byPerson; self.parkedHere = parkedHere
            self.laterRun = laterRun; self.holds = holds; self.capped = capped; self.role = role
        }
    }

    public enum Next: Equatable, Sendable {
        case resume
        /// It is still being stopped, or something else holds it: looked at again.
        case wait(String)
        case abandon(String)
    }

    /// A dispatcher that claimed it and said nothing more is taken for dead.
    public static let claimStale: TimeInterval = 60

    // theirs: server/src/services/budget-resume-continuation.ts#deliverBudgetResumeContinuations at dadbc495
    public static func next(_ f: Facts) -> Next {
        if f.byPerson { return .abandon("stopped_by_person") }
        if f.laterRun { return .abandon("work_continued_or_task_changed") }
        if f.laterStarting { return .wait("a start of it is under way") }
        if let run = f.run {
            if run.isLive || run == .queued || run == .scheduled { return .wait("its stop is being delivered") }
            if run == .succeeded { return .abandon("run_not_stopped") }
            if run == .unknown { return .wait("nothing says it ended") }
        }
        if !f.parkedHere { return .abandon("work_continued_or_task_changed") }
        // A person's pause is not lifted by a raise: what it holds waits for it.
        if let hold = f.holds.first(where: { $0 != .budget }) { return .wait("held: \(hold.rawValue)") }
        // Its hold lifted, a role stands again in steps: what it stopped waits for the last.
        if let role = f.role, role != .ready {
            return role.isTerminal || role == .terminating || role == .cleaningUp ? .abandon("the role is gone") : .wait("the role is \(role.rawValue)")
        }
        if f.capped { return .wait("another cap holds it") }
        return .resume
    }
}
