// Ported from Paperclip (github.com/paperclipai/paperclip) at dadbc495:
// server/src/services/heartbeat/retries.ts `computeBoundedTransientHeartbeatRetrySchedule`,
// `computeInterruptedPreparationRetrySchedule` and the choices of
// `scheduleBoundedRetryForRun`; server/src/services/system-recovery-state.ts
// `infrastructureRetryDelayMs`; server/src/services/execution-recovery-attempt.ts
// `executionRetryAccounting`, its lanes and its restart window. MIT, Copyright (c) 2025
// Paperclip AI. Changed: the counters are read from the chain's own rows instead of a
// saved object; the lanes are LampBoard's; a retry's time is a verdict, nothing is
// scheduled here; a start refused again in the same words waits as assigned-work-sweep.ts's
// unchanged refusal (E-R7). See Ported/PAPERCLIP.md.
import Foundation

/// Whether a run that did not end well is tried again, when, and in which lane
/// (E-T1). Pure: the chain behind it, how it ended and the clock in; a verdict out.
/// Nothing acts on the verdict while retries are off (`RetrySwitch`).
public enum RetryPlan {

    public static let transientDelays: [TimeInterval] = [30, 60]
    public static let jitter: ClosedRange<Double> = 0.8...1.2
    public static let maxTurnsDefault = 2
    public static let maxTurnsCap = 10
    public static let maxTurnsDelay: TimeInterval = 1
    public static let preparationMax = 12
    public static let restartMax = 6
    public static let restartWindow: TimeInterval = 3600
    public static let quotaMax = 3
    /// A full or read-only disk (E-T18): looked at again every five minutes, six times, and
    /// none of it a failure.
    public static let storageMax = 6
    public static let storageDelay: TimeInterval = 300
    /// A reset further off than this is not a window's.
    public static let quotaHorizon: TimeInterval = 8 * 24 * 3600

    /// One run of the chain, oldest first: the lane it was started in.
    public struct Link: Equatable, Sendable {
        public var lane: Engine.RetryLane?
        public var attempt: Int
        public var at: Date
        /// What it ended with, in its own words: a start refused the same way is a state that did not change.
        public var refusal: String?
        public init(lane: Engine.RetryLane?, attempt: Int, at: Date, refusal: String? = nil) {
            self.lane = lane
            self.attempt = attempt
            self.at = at
            self.refusal = refusal
        }
    }

    /// How the last run of the chain ended, in the words a plan depends on.
    public enum Ending: Equatable, Sendable {
        /// The provider was too busy, or could not be reached.
        case transient
        /// A limit, with the reset the provider said.
        case quota(resetsAt: Date?)
        case maxTurns
        /// Its process is proven dead: the machine, or a kill from outside.
        case processLost
        /// Nothing of it ran: the launch was refused, or never happened.
        case neverStarted
        /// The folder was somebody else's.
        case workspaceBusy
        /// The disk was full, or could not be written (E-T18): nothing of the run's own.
        case storage
        /// Asked for by a person, or by a rule: never tried again by itself.
        case stopped
        /// Wants a hand first: a login, a model, a full disk, a payload.
        case needsAction(String)
        /// Anything else: its own fault, or not understood.
        case other(String)
    }

    /// How far a chain has gone in each lane. Waits spend no failure and reset none.
    // theirs: server/src/services/execution-recovery-attempt.ts#executionRetryAccounting at dadbc495
    public struct Accounting: Equatable, Sendable {
        public var failures = 0
        public var maxTurns = 0
        public var preparations = 0
        public var waits = 0
        public var quota = 0
        public var storage = 0
        /// Restart continuations in the window that is open.
        public var restarts = 0
        public init() {}

        public static func read(_ chain: [Link], now: Date) -> Accounting {
            var a = Accounting()
            var windowFrom: Date?
            for link in chain {
                switch link.lane {
                case .transient: a.failures = max(a.failures, link.attempt)
                case .maxTurns: a.maxTurns = max(a.maxTurns, link.attempt)
                case .preparation: a.preparations = max(a.preparations, link.attempt)
                case .workspaceBusy: a.waits = max(a.waits, link.attempt)
                case .quota: a.quota = max(a.quota, link.attempt)
                case .storage: a.storage = max(a.storage, link.attempt)
                case .restart:
                    // The first of a window opens it; one past its end opens another.
                    if link.attempt <= 1 || windowFrom == nil { windowFrom = link.at }
                    a.restarts = link.attempt
                case .monitor, nil: break
                }
            }
            if let windowFrom, now.timeIntervalSince(windowFrom) >= restartWindow { a.restarts = 0 }
            return a
        }
    }

    public enum Verdict: Equatable, Sendable {
        case retry(lane: Engine.RetryLane, attempt: Int, max: Int, at: Date)
        /// Its lane's budget is spent: one event, one item, no more.
        case exhausted(lane: Engine.RetryLane, attempts: Int, max: Int)
        case never(String)

        public var retries: Bool { if case .retry = self { return true }; return false }
    }

    /// The delay of a lane's n-th try: 30 s and 60 s, each within a fifth of it.
    /// - Parameter sample: 0…1, from a dice of the caller's.
    // theirs: server/src/services/heartbeat/retries.ts#computeBoundedTransientHeartbeatRetrySchedule at dadbc495
    public static func transientDelay(_ attempt: Int, sample: Double) -> TimeInterval? {
        guard attempt > 0, attempt <= transientDelays.count else { return nil }
        return delay(attempt, sample: sample)
    }

    // theirs: server/src/services/system-recovery-state.ts#infrastructureRetryDelayMs at dadbc495
    static func delay(_ attempt: Int, sample: Double) -> TimeInterval {
        let base = transientDelays[min(attempt, transientDelays.count) - 1]
        let clipped = min(1, max(0, sample.isNaN ? 0.5 : sample))
        return (base * (jitter.lowerBound + clipped * (jitter.upperBound - jitter.lowerBound)) * 1000).rounded() / 1000
    }

    /// A preparation, or a restart: at once the first time, then as a transient
    /// failure, its longest delay from then on.
    static func slowing(_ attempt: Int, sample: Double) -> TimeInterval {
        attempt <= 1 ? 0 : delay(attempt - 1, sample: sample)
    }

    /// The runs just before the one that ended whose start was refused in the same words: the
    /// times the state was found unchanged (E-R7).
    /// - Parameter chain: ends with the run that ended, whose words are `refusal`.
    public static func unchanged(_ chain: [Link], refusal: String?) -> Int {
        guard let refusal = refusal?.trimmingCharacters(in: .whitespacesAndNewlines), !refusal.isEmpty else { return 0 }
        return chain.dropLast().reversed().prefix { $0.refusal?.trimmingCharacters(in: .whitespacesAndNewlines) == refusal }.count
    }

    /// - Parameters:
    ///   - chain: the run that ended and those it follows, oldest first.
    ///   - notBefore: a moment the provider named; a retry is never sooner.
    ///   - maxTurns: the continuations a role may have.
    ///   - refusal: the words a start that never began was refused with.
    // theirs: server/src/services/heartbeat/retries.ts#scheduleBoundedRetryForRun at dadbc495
    public static func after(_ ending: Ending, chain: [Link], now: Date, sample: Double, notBefore: Date? = nil,
                             maxTurns: Int = maxTurnsDefault, refusal: String? = nil) -> Verdict {
        let spent = Accounting.read(chain, now: now)
        func at(_ delay: TimeInterval) -> Date { max(now.addingTimeInterval(delay), notBefore ?? .distantPast) }
        func next(_ lane: Engine.RetryLane, _ done: Int, _ most: Int, _ delay: (Int) -> TimeInterval) -> Verdict {
            done < most ? .retry(lane: lane, attempt: done + 1, max: most, at: at(delay(done + 1))) : .exhausted(lane: lane, attempts: done, max: most)
        }
        switch ending {
        case .transient:
            return next(.transient, spent.failures, transientDelays.count) { delay($0, sample: sample) }
        case .maxTurns:
            return next(.maxTurns, spent.maxTurns, min(max(0, maxTurns), maxTurnsCap)) { _ in maxTurnsDelay }
        case .neverStarted:
            // It spent nothing, and it does not revive a chain whose failures are spent.
            guard spent.failures < transientDelays.count else {
                return .exhausted(lane: .preparation, attempts: spent.preparations, max: preparationMax)
            }
            // Refused again in the same words: nothing about it changed, so it is not tried at a
            // preparation's pace but at an unchanged refusal's, two minutes and twice that each time (E-R7).
            let same = unchanged(chain, refusal: refusal)
            if same > 0 { return next(.preparation, spent.preparations, preparationMax) { _ in RecoveryPace.delay(same) } }
            return next(.preparation, spent.preparations, preparationMax) { slowing($0, sample: sample) }
        case .processLost:
            return next(.restart, spent.restarts, restartMax) { slowing($0, sample: sample) }
        case .storage:
            return next(.storage, spent.storage, storageMax) { _ in storageDelay }
        case .workspaceBusy:
            return .retry(lane: .workspaceBusy, attempt: spent.waits + 1, max: Int.max, at: at(60 + 60 * min(1, max(0, sample))))
        case .quota(let reset):
            guard let reset else { return .never("the provider named no reset: the account needs looking at") }
            guard reset.timeIntervalSince(now) <= quotaHorizon else { return .never("the reset is further off than a window's") }
            guard spent.quota < quotaMax else { return .exhausted(lane: .quota, attempts: spent.quota, max: quotaMax) }
            return .retry(lane: .quota, attempt: spent.quota + 1, max: quotaMax, at: max(reset, at(0)))
        case .stopped:
            return .never("somebody stopped it")
        case .needsAction(let why), .other(let why):
            return .never(why)
        }
    }
}

/// Whether anything is tried again by itself. Off as it comes; on only where every brake is
/// built, and by the person's word in lampd's own store (`lampd retries on`, D410), which no
/// agent, no socket and no configuration writes.
public enum RetrySwitch {
    /// What must be there first (E-T1's condition).
    public enum Brake: String, CaseIterable, Sendable {
        /// E-T9: at most six automatic starts an hour for one piece of work.
        case itemCap
        /// E-R19: the machine's own brake.
        case machine
        /// E-Q3: how many at once.
        case concurrency
        /// E-B1: the budget, before every start.
        case budget
        /// Stop, proven.
        case stop
    }

    /// The brakes this lampd has. A lane adds its own when its cases are green: the hour of a
    /// piece of work (E-T9) and the machine's minute (E-R19) at every automatic start
    /// (`TaskExecutor.startHeld`), how many at once (E-Q3, `Concurrency.full`), the budget before
    /// every start (E-B1, `budgetBlocks`), and STOP, which holds every start (D410).
    public static let built: Set<Brake> = Set(Brake.allCases)

    /// The word in the store.
    public static let name = "automaticRetries"
    public static let on = "on"

    public static func isOn(word: String?, built: Set<Brake> = built) -> Bool {
        word == on && Set(Brake.allCases).isSubset(of: built)
    }
}
