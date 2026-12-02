// Ported from Paperclip (github.com/paperclipai/paperclip) at dadbc495:
// server/src/services/recovery/assigned-work-sweep.ts `stateKey`, `refusalsInState` and the
// wait of an unchanged refusal; server/src/services/recovery/disposition-repair.ts
// `dispositionRepairDelayMs`; server/src/services/recovery/assigned-work-invariant.ts, the
// activity's words. MIT, Copyright (c) 2025 Paperclip AI. Changed: FNV in place of SHA-256
// for a sample and a key nobody keeps secret. See Ported/PAPERCLIP.md.
import Foundation

/// A refused state that has not changed is not asked at every look (E-R7): two minutes,
/// doubled at each refusal, six hours at most. Another state is asked at once.
public enum RecoveryPace {

    public static let base: TimeInterval = 2 * 60
    public static let most: TimeInterval = 6 * 3600
    static let chain = 9

    public struct Refusal: Equatable, Sendable {
        public var key: String
        public var at: Date
        public init(key: String, at: Date) { self.key = key; self.at = at }
    }

    /// - Parameter last: the item's own tries, newest first; nil for one that was let go.
    // theirs: server/src/services/recovery/assigned-work-sweep.ts#refusalsInState at dadbc495
    public static func waitUntil(_ last: [Refusal?], key: String) -> (count: Int, until: Date?) {
        var count = 0
        var at: Date?
        for one in last.prefix(chain) {
            guard let one, one.key == key else { break }
            count += 1
            at = at ?? one.at
        }
        guard let at, count > 0 else { return (0, nil) }
        return (count, at.addingTimeInterval(delay(count)))
    }

    /// The wait after the n-th refusal of a state that did not change: two minutes, twice that
    /// each time, six hours at most.
    // theirs: server/src/services/recovery/assigned-work-sweep.ts#UNCHANGED_REFUSAL_MAX_WAIT_MS at dadbc495
    public static func delay(_ count: Int) -> TimeInterval { min(most, base * pow(2, Double(max(1, count) - 1))) }

    /// What the state is: the reason, and every fact but the ones that move by themselves.
    // theirs: server/src/services/recovery/assigned-work-sweep.ts#stateKey at dadbc495
    public static func key(_ why: AssignedWork.Violation, _ f: AssignedWork.ItemFacts) -> String {
        var f = f
        // The clock is no fact.
        f.limitUntil = f.limitUntil.map { Date(timeIntervalSince1970: $0.timeIntervalSince1970.rounded()) }
        return String(fnv("\(why.rawValue)|\(f)"), radix: 16)
    }

    static func fnv(_ text: String) -> UInt64 {
        var hash: UInt64 = 0xcbf2_9ce4_8422_2325
        for byte in text.utf8 {
            hash ^= UInt64(byte)
            hash = hash &* 0x100_0000_01b3
        }
        return hash
    }

    // theirs: server/src/services/recovery/assigned-work-invariant.ts#CONTINUATION_PENDING_MESSAGE at dadbc495
    public static let pending = "Starting it again by itself after an interruption."
    // theirs: server/src/services/recovery/assigned-work-invariant.ts#CONTINUATION_REFUSED_MESSAGE at dadbc495
    public static let refused = "lampd tried to continue it by itself, but it could not start yet. It will try again shortly."
    // theirs: server/src/services/recovery/assigned-work-invariant.ts#CONTINUATION_REFUSED_AGAIN_MESSAGE at dadbc495
    public static let refusedAgain = "lampd still could not start it. It will keep trying, less often each time, and right away when something about it changes."

    // theirs: server/src/services/recovery/assigned-work-invariant.ts#continuationActivityMessage at dadbc495
    public static func words(_ why: AssignedWork.Violation) -> String {
        switch why {
        case .runOwnerGone: return "Continued by itself: the process running it was gone, so lampd queued it again."
        case .recoveryBlock, .unknownBlock: return "Continued by itself after an interruption. Nothing needed you, so lampd queued it again."
        case .retryOffered: return "Continued by itself after an interruption. lampd queued it again, so you don't need to press Retry."
        case .blockedWithLiveRun: return "No longer blocked: it is already going, so nothing needs you."
        case .queuedRunStalled: return "Continued by itself: it had waited over an hour to start while its role started other work, so lampd queued it again."
        default: return "Continued by itself after an interruption. Nothing was running or scheduled, so lampd queued it again."
        }
    }
}

/// A run that did not say where its work stands is asked again, and then again later
/// (E-R18): five times, at 0, 1, 2, 4 and 8 minutes, each up to a tenth more.
public enum DispositionRepair {
    public static let attempts = 5
    public static let delays: [TimeInterval] = [0, 60, 120, 240, 480]

    public struct Timing: Equatable, Sendable { public var base: TimeInterval; public var jitter: TimeInterval
        public var delay: TimeInterval { base + jitter }
    }

    /// Nil past the last: said to the person.
    // theirs: server/src/services/recovery/disposition-repair.ts#dispositionRepairDelayMs at dadbc495
    public static func timing(_ attempt: Int, fingerprint: String) -> Timing? {
        guard attempt >= 1, attempt <= delays.count else { return nil }
        let base = delays[attempt - 1]
        guard base > 0 else { return Timing(base: 0, jitter: 0) }
        let bound = UInt64(base * 1000 * 0.1)
        return Timing(base: base, jitter: Double((RecoveryPace.fnv("\(fingerprint):\(attempt)") >> 32) % (bound + 1)) / 1000)
    }

    public enum Durable: String, Sendable, CaseIterable { case person = "user_owner", blocker, monitor, stage = "execution_stage", interaction, approval }

    public struct Facts: Equatable, Sendable {
        public var person = false, blocker = false, monitor = false, stage = false, interaction = false, approval = false
        public init() {}
    }

    /// What will take it up again without a repair: the repair is superseded.
    // theirs: server/src/services/recovery/disposition-repair.ts#dispositionRepairDurablePathReason at dadbc495
    public static func durable(_ f: Facts) -> Durable? {
        f.person ? .person : f.blocker ? .blocker : f.monitor ? .monitor : f.stage ? .stage : f.interaction ? .interaction : f.approval ? .approval : nil
    }

    public enum Next: Equatable, Sendable {
        case superseded(String)
        case repair(attempt: Int, at: Date)
        case exhausted
    }

    /// - Parameters:
    ///   - spent: the repairs made of this same state.
    ///   - fingerprint: of the state it was asked in; `now` of the state there is.
    public static func next(spent: Int, fingerprint: String, current: String, durable: Durable?, active: Bool, since: Date) -> Next {
        if fingerprint != current { return .superseded("its state changed") }
        if active { return .superseded("a run of it is open") }
        if let durable { return .superseded(durable.rawValue) }
        guard let timing = timing(spent + 1, fingerprint: fingerprint) else { return .exhausted }
        return .repair(attempt: spent + 1, at: since.addingTimeInterval(timing.delay))
    }
}
