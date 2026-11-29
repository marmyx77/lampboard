// Ported from Paperclip (github.com/paperclipai/paperclip),
// server/src/modules/active-run-watchdog/domain/policy.ts and
// application/use-cases.ts at dadbc495. MIT, Copyright (c) 2025 Paperclip AI.
// Changed: five and fifteen minutes instead of one and four hours; a wait given
// in the past is refused instead of kept; the person's decisions only. See
// Ported/PAPERCLIP.md.
import Foundation

/// How long a run has written nothing (E-M1), from what it wrote and from
/// nothing else: the clock is the machine's that runs it.
public enum RunSilence {

    public static let suspicion: TimeInterval = 5 * 60
    public static let critical: TimeInterval = 15 * 60
    /// «Wait 30 min».
    public static let rearm: TimeInterval = 30 * 60

    public enum Level: String, Codable, Sendable, CaseIterable {
        case notApplicable = "not_applicable"
        case ok, snoozed, suspicious, critical

        /// A level a newer `lampd` adds is one nobody is told of here.
        public init(from decoder: Decoder) throws { self = Level(rawValue: try decoder.singleValueContainer().decode(String.self)) ?? .notApplicable }
    }

    public struct Moments: Equatable, Sendable {
        public var lastOutput, processStarted, started, created: Date?

        public init(lastOutput: Date? = nil, processStarted: Date? = nil, started: Date? = nil, created: Date? = nil) {
            self.lastOutput = lastOutput
            self.processStarted = processStarted
            self.started = started
            self.created = created
        }

        /// Where the silence began.
        public var since: Date? { lastOutput ?? processStarted ?? started ?? created }

        public func age(at now: Date) -> TimeInterval? { since.map { max(0, now.timeIntervalSince($0)) } }
    }

    public static func level(running: Bool, age: TimeInterval?, dismissed: Bool = false, snoozed: Bool = false,
                             suspicion: TimeInterval = suspicion, critical: TimeInterval = critical) -> Level {
        guard running, !dismissed else { return .notApplicable }
        if snoozed { return .snoozed }
        let age = age ?? 0
        if age >= critical { return .critical }
        return age >= suspicion ? .suspicious : .ok
    }

    // MARK: what keeps it from being looked into

    public enum Suppression: String, Codable, Sendable, CaseIterable {
        case snoozed
        case recoveryOrigin = "recovery_origin_source"
        case blocked = "blocked_source"
        case dismissed = "dismissed_false_positive"
    }

    /// The first that holds, in this order. What was not looked at is nil.
    public static func suppression(snoozed: Bool? = nil, recoveryOrigin: Bool? = nil, blocked: Bool? = nil, dismissed: Bool? = nil) -> Suppression? {
        if snoozed == true { return .snoozed }
        if recoveryOrigin == true { return .recoveryOrigin }
        if blocked == true { return .blocked }
        return dismissed == true ? .dismissed : nil
    }

    // MARK: a run whose work it closed itself (E-M3)

    public static func isEnded(_ work: WorkState?) -> Bool { work == .done || work == .cancelled }

    /// That the work is closed is not enough: another run, or the person, may
    /// have closed it.
    public static func folds(work: WorkState?, closedByThisRun: Bool) -> Bool { isEnded(work) && closedByThisRun }

    // MARK: what the person decided (E-M2)

    public enum Decision: String, Codable, Sendable, CaseIterable {
        /// Until a moment.
        case snooze
        /// Looked at again after `rearm`.
        case goOn = "continue"
        /// Not raised again for this run.
        case dismissed = "dismissed_false_positive"
    }

    public struct Decided: Equatable, Sendable {
        public var decision: Decision
        public var at: Date
        public var until: Date?
        public var by: String

        public init(decision: Decision, at: Date, until: Date? = nil, by: String) {
            self.decision = decision
            self.at = at
            self.until = until
            self.by = by
        }
    }

    public enum Refusal: String, Error, Equatable, Sendable {
        case runNotFound = "run_not_found"
        case notRunning = "not_running"
        case notAuthorized = "not_authorized"
        case untilPassed = "until_passed"
    }

    /// Until when, for a decision made now.
    public static func until(_ decision: Decision, asked: Date?, at now: Date) -> Result<Date?, Refusal> {
        switch decision {
        case .dismissed: return .success(nil)
        case .snooze:
            guard let asked, asked > now else { return .failure(.untilPassed) }
            return .success(asked)
        case .goOn:
            if let asked, asked > now { return .success(asked) }
            return .success(now.addingTimeInterval(rearm))
        }
    }

    /// What the decisions of one run come to now.
    public struct Standing: Equatable, Sendable {
        public var dismissed = false
        public var snoozedUntil: Date?
        public init(dismissed: Bool = false, snoozedUntil: Date? = nil) {
            self.dismissed = dismissed
            self.snoozedUntil = snoozedUntil
        }
    }

    /// Dismissed is for good; of the waits the last one counts, while it lasts.
    public static func standing(_ decisions: [Decided], at now: Date) -> Standing {
        let wait = decisions.last { $0.decision != .dismissed }
        return Standing(dismissed: decisions.contains { $0.decision == .dismissed },
                        snoozedUntil: wait?.until.flatMap { $0 > now ? $0 : nil })
    }

    // MARK: what is told of a run

    public struct Summary: Codable, Equatable, Sendable {
        public var level: Level
        public var lastOutputAt: Date?
        public var since: Date?
        /// Of the machine's own clock, when it answered: never counted by who reads.
        public var seconds: Int?
        public var snoozedUntil: Date?
        public var suspicionSeconds: Int
        public var criticalSeconds: Int
        /// Why it is not raised, when something else than its level says so.
        public var held: String?

        public init(level: Level, lastOutputAt: Date? = nil, since: Date? = nil, seconds: Int? = nil, snoozedUntil: Date? = nil,
                    suspicionSeconds: Int = Int(RunSilence.suspicion), criticalSeconds: Int = Int(RunSilence.critical), held: String? = nil) {
            self.level = level
            self.lastOutputAt = lastOutputAt
            self.since = since
            self.seconds = seconds
            self.snoozedUntil = snoozedUntil
            self.suspicionSeconds = suspicionSeconds
            self.criticalSeconds = criticalSeconds
            self.held = held
        }
    }

    public static func summary(running: Bool, _ moments: Moments, standing: Standing = Standing(), recoveryOrigin: Bool? = nil, blocked: Bool? = nil,
                               at now: Date) -> Summary {
        let age = running ? moments.age(at: now) : nil
        let held = suppression(recoveryOrigin: recoveryOrigin, blocked: blocked)
        let level = held != nil && running ? .notApplicable
            : Self.level(running: running, age: age, dismissed: standing.dismissed, snoozed: standing.snoozedUntil != nil)
        return Summary(level: level, lastOutputAt: moments.lastOutput, since: moments.since, seconds: age.map { Int($0) },
                       snoozedUntil: standing.dismissed ? nil : standing.snoozedUntil, held: held?.rawValue)
    }
}
