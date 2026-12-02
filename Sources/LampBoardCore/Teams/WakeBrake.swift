// Ported from Paperclip (github.com/paperclipai/paperclip),
// server/src/services/heartbeat/timer-policy.ts at dadbc495, `skipTimerWhenNoActionableWork`
// as a rule. MIT, Copyright (c) 2025 Paperclip AI. Changed: a director's wakes, gathered,
// with a minimum interval; the throttle is `RewakeThrottle`. See Ported/PAPERCLIP.md.
import Foundation

/// When a director's (or a manager's) wakes become a run (§9, «the manager
/// without waste»). A wake costs a whole model call, a large context read from the
/// cache. Each wake is a receipt of its own (docs/11): the brake says when they go,
/// together, and never which are dropped.
///
/// The order of the rules:
/// 1. STOP, a pause, a budget hold every wake; they wait for what ends it.
/// 2. A run going now: what came since waits for the one behind it.
/// 3. The person's own passes at once.
/// 4. The others are gathered for a short window, and go in one run.
/// 5. Not sooner than the minimum interval after the last run.
/// 6. One that only says how things stand is slowed after runs that moved nothing
///    (`RewakeThrottle`); one that brings something is not.
public enum WakeBrake {

    /// What `lampd team wake` is asked with.
    public enum Trigger: String, Codable, Sendable, CaseIterable {
        /// The person wrote to the director: always passes.
        case message
        /// A role wrote a `blocked` item for the director.
        case blocked
        /// The digest changed of class.
        case digest
        /// A status wake on a timer.
        case timer
    }

    public struct Wake: Codable, Sendable, Equatable {
        public var trigger: Trigger
        public var at: Date
        public init(_ trigger: Trigger, at: Date) {
            self.trigger = trigger
            self.at = at
        }
    }

    public struct Run: Codable, Sendable, Equatable {
        public var startedAt: Date
        public var finishedAt: Date?
        public var succeeded: Bool
        /// It left something visible behind: a note, an item written or resolved.
        public var progress: Bool
        /// The digest it was woken with; empty since the wakes are receipts.
        public var fingerprint: String
        /// The wakes folded into it, past the first.
        public var coalesced: Int

        public init(startedAt: Date, finishedAt: Date? = nil, succeeded: Bool = false, progress: Bool = false,
                    fingerprint: String, coalesced: Int = 0) {
            self.startedAt = startedAt
            self.finishedAt = finishedAt
            self.succeeded = succeeded
            self.progress = progress
            self.fingerprint = fingerprint
            self.coalesced = coalesced
        }
    }

    /// A skip or a hold, written down: «a wake without work is skipped, and the
    /// skip is recorded».
    public struct Skip: Codable, Sendable, Equatable {
        public var at: Date
        /// `skip no_work`, `hold min_interval`…
        public var reason: String
        public var wakes: Int
        public init(at: Date, reason: String, wakes: Int) {
            self.at = at
            self.reason = reason
            self.wakes = wakes
        }
    }

    /// A role's wakes as they are shown, and as `team-wakes.json` kept them before
    /// the store: the ones waiting, the run going, the last runs, the skips.
    public struct Ledger: Codable, Sendable, Equatable {
        public var pending: [Wake] = []
        public var running: Run?
        /// Finished runs, newest first.
        public var runs: [Run] = []
        public var lastFingerprint: String?
        /// Newest first.
        public var skips: [Skip] = []
        public init() {}
    }

    /// Wakes closer than this to the first one waiting go with it.
    public static let gather: TimeInterval = 60
    /// Never two runs closer than this, the person's own apart.
    public static let minInterval: TimeInterval = 2 * 60
    public static let runSample = RewakeThrottle.sample
    public static let skipsKept = 50

    /// A wake that waits.
    public struct Pending: Sendable, Equatable {
        public var id: String
        public var reason: WakeReason
        public var at: Date
        /// It brings somebody's words.
        public var comment: Bool
        public var actor: RewakeThrottle.Actor
        /// What holds it already, from before.
        public var held: WakeAdmission.Hold?

        public init(id: String, reason: WakeReason, at: Date, comment: Bool = false, actor: RewakeThrottle.Actor = .lampd, held: WakeAdmission.Hold? = nil) {
            self.id = id
            self.reason = reason
            self.at = at
            self.comment = comment
            self.actor = actor
            self.held = held
        }

        /// The person's: what they asked or wrote, or their answer, whoever wrote its wake (D329).
        var isPerson: Bool { (actor == .person && (reason.isPerson || comment)) || reason.isPersonsAnswer }
        var isThrottled: Bool { RewakeThrottle.applies(reason: reason, comment: comment, by: actor) }
    }

    /// What is true now, outside the wakes.
    public struct Situation: Sendable {
        public var now: Date
        /// When the role's last run was given to systemd.
        public var lastStart: Date?
        /// Its runs that ended, newest end first.
        public var runs: [RewakeThrottle.Sample]
        /// Something came since the last run ended, from anyone but the role.
        public var newInput: Bool
        public var stopped: Bool
        /// A task of no team takes its wakes up as they come.
        public var gathers: Bool

        public init(now: Date, lastStart: Date? = nil, runs: [RewakeThrottle.Sample] = [], newInput: Bool = false, stopped: Bool = false, gathers: Bool = true) {
            self.gathers = gathers
            self.now = now
            self.lastStart = lastStart
            self.runs = runs
            self.newInput = newInput
            self.stopped = stopped
        }
    }

    public enum Verdict: Sendable, Equatable {
        /// A run, with these wakes: the ones that asked for it, and the ones that
        /// waited for another to take them up.
        case run(WakeReason, wakes: [String])
        /// Nothing here asks for a run.
        case nothing
        case hold(WakeAdmission.Hold, until: Date?)

        public var runs: Bool { if case .run = self { return true }; return false }

        /// `run item_blocked`, `hold cooldown until …`.
        public var line: String {
            switch self {
            case .run(let reason, let wakes): return "run \(reason.rawValue)" + (wakes.count > 1 ? " (\(wakes.count) wakes in one)" : "")
            case .nothing: return "skip no_work"
            case .hold(let reason, let until):
                return "hold \(reason.rawValue)" + (until.map { " until \(ISO8601DateFormatter().string(from: $0))" } ?? "")
            }
        }
    }

    /// When the waiting wakes of a role with no run open go. The earliest decides;
    /// one of the person's decides before any other.
    public static func decide(_ pending: [Pending], _ s: Situation) -> Verdict {
        let asking = pending.filter { $0.held?.waitsForAnother != true }
        guard !asking.isEmpty else { return .nothing }
        if s.stopped { return .hold(.stopped, until: nil) }
        if let person = asking.first(where: { $0.isPerson }) { return .run(person.reason, wakes: pending.map(\.id)) }
        // A routine's moment is the person's word, to the minute: it is neither gathered nor
        // spaced (R03); what one of it does while another works is its own policy's (R05).
        let timed = asking.contains { $0.reason == .routine }
        if s.gathers, !timed, let first = asking.map(\.at).min(), s.now < first.addingTimeInterval(gather) {
            return .hold(.gathering, until: first.addingTimeInterval(gather))
        }
        if !timed, let last = s.lastStart, s.now < last.addingTimeInterval(minInterval) {
            return .hold(.minInterval, until: last.addingTimeInterval(minInterval))
        }
        // One that brings something takes the slow ones with it.
        let eager = asking.filter { !$0.isThrottled }
        if eager.isEmpty, case .wait(_, _, let until) = RewakeThrottle.decide(s.runs, newInput: s.newInput, now: s.now) {
            return .hold(.cooldown, until: until)
        }
        return .run((eager.first ?? asking[0]).reason, wakes: pending.map(\.id))
    }

    /// Whether something new came for the project since `since`, from anyone
    /// but `wakee`: an item written, an item answered by the person.
    public static func newInput(_ state: RegistroState, project: String, since: Date?, wakee: String?) -> Bool {
        guard let since else { return true }
        return state.all.contains { entry in
            guard entry.item.owner.project == project else { return false }
            if entry.openedAt > since, entry.item.author != wakee { return true }
            if let closed = entry.closed, closed.reason == .answered, closed.at > since { return true }
            return false
        }
    }
}
