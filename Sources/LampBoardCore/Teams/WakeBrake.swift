// Ported from Paperclip (github.com/paperclipai/paperclip),
// server/src/services/issue-rewake-throttle.ts at dadbc495, `computeIssueRewakeCooldownMs`
// and `evaluateIssueRewakeThrottle`, with its constants. MIT, Copyright (c) 2025 Paperclip AI.
// Changed: a director's wakes in place of an issue's re-wakes; «no actionable work»
// (`skipTimerWhenNoActionableWork`, heartbeat/timer-policy.ts) is an empty digest or the
// same fingerprint; wakes coalesced and gathered in a ledger; a minimum interval; every
// skip kept with its reason. See Ported/PAPERCLIP.md.
import Foundation

/// Whether a director's (or a manager's) wake should run now (§9, «the manager
/// without waste»). A wake costs a whole model call, a large context read from
/// the cache: one with nothing new is skipped before any model is called, and
/// the skip is written down with its reason.
///
/// The order of the rules:
/// 1. STOP holds every wake; they wait for the resume.
/// 2. A run going now: the new wakes fold into the next one.
/// 3. The person's message always passes, at once.
/// 4. Nothing of class in the digest: skipped, no work. The same fingerprint as
///    the last run read: skipped, nothing new.
/// 5. The other wakes are gathered for a short window, and fold into one.
/// 6. Not sooner than the minimum interval after the last run.
/// 7. After two runs that moved nothing, status wakes slow down from 2 to 30
///    minutes, unless something new came from outside (Paperclip's throttle).
public enum WakeBrake {

    /// What asks for the wake.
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
        /// The digest it was woken with.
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

    public enum RunReason: String, Codable, Sendable { case message, digest }

    public enum SkipReason: String, Codable, Sendable {
        /// Nothing of class in the digest: no work.
        case noWork = "no_work"
        /// The digest the last run already read.
        case sameDigest = "same_digest"
    }

    public enum HoldReason: String, Codable, Sendable {
        case stopped
        /// A run is going: the wake folds into the next.
        case running
        /// Gathered with the wakes that arrive close to it.
        case gathering
        /// Too soon after the last run.
        case minInterval = "min_interval"
        /// Runs that moved nothing: status wakes slow down.
        case cooldown
    }

    public enum Verdict: Sendable, Equatable {
        case run(RunReason, coalesced: Int, fingerprint: String)
        /// Dropped: there is nothing to do.
        case skip(SkipReason)
        /// Kept: it folds into a later run.
        case hold(HoldReason, until: Date?)

        public var runs: Bool { if case .run = self { return true }; return false }

        /// `run digest`, `skip same_digest`, `hold cooldown until …`.
        public var line: String {
            switch self {
            case .run(let reason, let coalesced, _):
                return "run \(reason.rawValue)" + (coalesced > 0 ? " (\(coalesced + 1) wakes in one)" : "")
            case .skip(let reason): return "skip \(reason.rawValue)"
            case .hold(let reason, let until):
                return "hold \(reason.rawValue)" + (until.map { " until \(ISO8601DateFormatter().string(from: $0))" } ?? "")
            }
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

    /// What a director's wakes leave behind: the ones waiting, the run going,
    /// the last runs, the last fingerprint read, the skips.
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

    /// What is true now, outside the ledger.
    public struct Situation: Sendable {
        public var now: Date
        /// The project's digest since the last run started (`RegistroDigest`).
        public var digest: RegistroDigest.Digest
        /// Something new came since the last run ended, from someone other than
        /// the director: the person, a role, a probe. The director's own writes
        /// do not count, so it cannot keep itself awake.
        public var newInput: Bool
        public var stopped: Bool

        public init(now: Date, digest: RegistroDigest.Digest, newInput: Bool, stopped: Bool = false) {
            self.now = now
            self.digest = digest
            self.newInput = newInput
            self.stopped = stopped
        }
    }

    /// Wakes closer than this to the first one waiting fold into it.
    public static let gather: TimeInterval = 60
    /// Never two runs closer than this, the person's message apart.
    public static let minInterval: TimeInterval = 2 * 60
    /// A run that never said it ended counts as ended, without progress, after this.
    public static let staleRun: TimeInterval = 2 * 3600

    // Paperclip's throttle: two runs without progress, then 2 minutes doubling to 30.
    public static let noProgressThreshold = 2
    public static let baseCooldown: TimeInterval = 120
    public static let maxCooldown: TimeInterval = 30 * 60
    public static let runSample = 8
    public static let skipsKept = 50

    /// The cooldown after a streak of runs that moved nothing.
    public static func cooldown(streak: Int) -> TimeInterval {
        let doublings = max(0, streak - noProgressThreshold)
        return min(baseCooldown * pow(2, Double(min(doublings, 16))), maxCooldown)
    }

    /// Consecutive finished runs, newest first, that succeeded and moved
    /// nothing. A failed run breaks the streak: what follows it is recovery.
    public static func streak(_ runs: [Run]) -> Int {
        var n = 0
        for run in runs.prefix(runSample) {
            guard run.succeeded, run.finishedAt != nil, !run.progress else { break }
            n += 1
        }
        return n
    }

    public static func decide(_ ledger: Ledger, _ s: Situation) -> Verdict {
        if ledger.pending.isEmpty { return .skip(.noWork) }
        if s.stopped { return .hold(.stopped, until: nil) }
        if let running = ledger.running { return .hold(.running, until: running.startedAt.addingTimeInterval(staleRun)) }
        let coalesced = ledger.pending.count - 1
        if ledger.pending.contains(where: { $0.trigger == .message }) {
            return .run(.message, coalesced: coalesced, fingerprint: s.digest.fingerprint)
        }
        if s.digest.isEmpty { return .skip(.noWork) }
        if s.digest.fingerprint == ledger.lastFingerprint { return .skip(.sameDigest) }
        if let first = ledger.pending.map(\.at).min(), s.now < first.addingTimeInterval(gather) {
            return .hold(.gathering, until: first.addingTimeInterval(gather))
        }
        if let last = ledger.runs.first?.startedAt, s.now < last.addingTimeInterval(minInterval) {
            return .hold(.minInterval, until: last.addingTimeInterval(minInterval))
        }
        if !s.newInput, let finished = ledger.runs.first?.finishedAt {
            let n = streak(ledger.runs)
            if n >= noProgressThreshold {
                let next = finished.addingTimeInterval(cooldown(streak: n))
                if s.now < next { return .hold(.cooldown, until: next) }
            }
        }
        return .run(.digest, coalesced: coalesced, fingerprint: s.digest.fingerprint)
    }

    /// A wake asked for (or, with no trigger, the waiting ones looked at again):
    /// the verdict, and the ledger after it. A run takes every waiting wake; a
    /// skip drops them; a hold keeps them. Skips and holds are written down.
    public static func request(_ ledger: Ledger, _ trigger: Trigger?, _ s: Situation) -> (Ledger, Verdict) {
        var l = settled(ledger, now: s.now)
        if let trigger { l.pending.append(Wake(trigger, at: s.now)) }
        let verdict = decide(l, s)
        switch verdict {
        case .run(_, let coalesced, let fingerprint):
            l.running = Run(startedAt: s.now, finishedAt: nil, succeeded: false, progress: false,
                            fingerprint: fingerprint, coalesced: coalesced)
            l.pending = []
            l.lastFingerprint = fingerprint
        case .skip:
            if !l.pending.isEmpty { l.skips.insert(Skip(at: s.now, reason: verdict.line, wakes: l.pending.count), at: 0) }
            l.pending = []
        case .hold(let reason, _):
            // A hold is written once per reason, not at every look while it lasts.
            if l.skips.first?.reason.hasPrefix("hold \(reason.rawValue)") != true {
                l.skips.insert(Skip(at: s.now, reason: verdict.line, wakes: l.pending.count), at: 0)
            }
        }
        l.skips = Array(l.skips.prefix(skipsKept))
        return (l, verdict)
    }

    /// The run going ended. `fingerprint` is the digest as the run left it: the
    /// next wake runs only for something past it. With no word on progress, the
    /// run moved something when the digest it left differs from the one it read.
    public static func finished(_ ledger: Ledger, at: Date, succeeded: Bool, progress: Bool? = nil,
                                fingerprint: String? = nil) -> Ledger {
        guard var run = ledger.running else { return ledger }
        var l = ledger
        run.finishedAt = at
        run.succeeded = succeeded
        run.progress = progress ?? (fingerprint.map { $0 != run.fingerprint } ?? false)
        l.runs = Array(([run] + l.runs).prefix(runSample))
        l.running = nil
        if let fingerprint { l.lastFingerprint = fingerprint }
        return l
    }

    /// A run that never said it ended is ended, without progress, after `staleRun`.
    static func settled(_ ledger: Ledger, now: Date) -> Ledger {
        guard let running = ledger.running, now.timeIntervalSince(running.startedAt) > staleRun else { return ledger }
        var l = finished(ledger, at: running.startedAt.addingTimeInterval(staleRun), succeeded: false, progress: false)
        l.skips.insert(Skip(at: now, reason: "run never said it ended", wakes: 0), at: 0)
        return l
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
