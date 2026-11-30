// Ported from Paperclip (github.com/paperclipai/paperclip) at dadbc495,
// server/src/services/recovery/automatic-run-brake.ts whole. MIT, Copyright (c) 2025
// Paperclip AI. Changed: one brake for the machine, in one value instead of a row, a cache
// and a skewed clock; every run that is nobody's word is automatic, where theirs counts
// recoveries alone; a provider that cannot be reached stands for their sandbox's refusal;
// what a start is told is decided in the transaction that makes it. See Ported/PAPERCLIP.md.
import Foundation

/// The machine's brake on automatic work (E-R19): when most of what starts by itself fails
/// before it starts, nothing more does, but for one try a minute; the person's never waits.
public enum RetryBrake {

    // theirs: server/src/services/recovery/automatic-run-brake.ts#AUTOMATIC_RUN_BRAKE at dadbc495
    public static let window: TimeInterval = 10 * 60
    public static let minCounted = 12
    public static let failureShare = 0.8
    public static let refusalsInARow = 5
    public static let minOpen: TimeInterval = 2 * 60
    public static let quietClose: TimeInterval = 15 * 60
    public static let probeEvery: TimeInterval = 60
    /// A probe that was let go and has not started by then is given to another.
    public static let probeClaim: TimeInterval = 10
    public static let probeRunning: TimeInterval = 10 * 60
    public static let probesToRelease = 2
    public static let releaseEvery: TimeInterval = 60
    public static let releaseFirst = 2
    public static let releaseSteps = 6

    public enum State: String, Codable, Sendable, CaseIterable { case closed, open, halfOpen = "half_open" }

    public enum Outcome: String, Sendable, CaseIterable { case failedBeforeStarting, healthy, neutral }

    /// A run that nobody's word started, as it stands.
    public struct Run: Equatable, Sendable {
        public var id: String
        public var state: RunState
        public var startedAt: Date?
        public var endedAt: Date?
        public var code: RunErrorClass?
        /// The engine's own word of a start that never was.
        public var neverStarted: Bool
        /// False is proof that the provider was not reached.
        public var workStarted: Bool?
        public var hasOutput: Bool
        public init(id: String, state: RunState, startedAt: Date? = nil, endedAt: Date? = nil, code: RunErrorClass? = nil, neverStarted: Bool = false,
                    workStarted: Bool? = nil, hasOutput: Bool = false) {
            self.id = id; self.state = state; self.startedAt = startedAt; self.endedAt = endedAt
            self.code = code; self.neverStarted = neverStarted; self.workStarted = workStarted; self.hasOutput = hasOutput
        }
    }

    /// What only the person repairs says nothing of the machine.
    public static let outcomesOwned: Set<RunErrorClass> = [.loginRequired, .accountAction, .quota, .quotaAction, .modelQuota, .modelNotFound, .maxTurns, .maxBudget,
                                                  .refusal, .denied, .overBudget]
    /// The provider cannot be reached from here.
    static let unreachable: Set<RunErrorClass> = [.connection, .networkAction]

    // theirs: server/src/services/recovery/automatic-run-brake.ts#classifyAutomaticRunOutcome at dadbc495
    public static func outcome(_ run: Run) -> Outcome {
        if run.state.isLive { return run.hasOutput ? .healthy : .neutral }
        switch run.state {
        case .succeeded: return .healthy
        case .failed, .timedOut:
            if let code = run.code, outcomesOwned.contains(code) { return .healthy }
            if run.neverStarted || run.workStarted == false || run.code == .couldNotStart { return .failedBeforeStarting }
            return .healthy
        default: return .neutral
        }
    }

    public struct Evidence: Equatable, Sendable {
        public var counted = 0
        public var failed = 0
        public var refusals = false
        public var recovered = false
        public var lastActivity: Date?
        public var trips: Bool { refusals || (counted >= minCounted && Double(failed) / Double(counted) >= failureShare) }
    }

    // theirs: server/src/services/recovery/automatic-run-brake.ts#evaluate at dadbc495
    static func evaluate(_ runs: [Run], _ brake: Brake, now: Date) -> Evidence {
        let floor = now.addingTimeInterval(-window)
        let from = brake.state == .open ? brake.changedAt ?? floor : max(floor, brake.changedAt ?? floor)
        var out = Evidence()
        out.lastActivity = runs.flatMap { [$0.startedAt, $0.endedAt] }.compactMap { $0 }.max()
        let seen = runs.compactMap { run -> (Run, Outcome, Date)? in
            guard let at = run.state.isLive ? run.startedAt : run.endedAt, at >= from, at <= now else { return nil }
            let outcome = Self.outcome(run)
            return outcome == .neutral ? nil : (run, outcome, at)
        }.sorted { ($0.2, $0.0.id) > ($1.2, $1.0.id) }
        out.counted = seen.count
        out.failed = seen.filter { $0.1 == .failedBeforeStarting }.count
        let last = seen.prefix(refusalsInARow)
        out.refusals = last.count == refusalsInARow && last.allSatisfy { $0.0.code.map(unreachable.contains) ?? false }
        if brake.state == .open, let newest = seen.first {
            out.recovered = newest.0.state == .succeeded
                || (seen.count >= probesToRelease && seen.prefix(probesToRelease).allSatisfy { $0.1 == .healthy && !($0.0.code.map(unreachable.contains) ?? false) })
        }
        return out
    }

    /// The brake as it is kept.
    public struct Brake: Codable, Equatable, Sendable {
        public var state: State = .closed
        public var changedAt: Date?
        /// Since when automatic work is held; kept through a half open one that shut again.
        public var openedAt: Date?
        public var why: String?
        public var nextProbeAt: Date?
        public var probe: String?
        public var probes = 0
        public var rampAt: Date?
        public var ramped = 0
        public init() {}
    }

    /// The brake with what is known now: what the runs say, and the time.
    // theirs: server/src/services/recovery/automatic-run-brake.ts#createAutomaticRunBrake at dadbc495
    public static func look(_ kept: Brake, _ runs: [Run], now: Date) -> Brake {
        var brake = settled(kept, runs)
        // A clock that went back: what was said of later is said of now.
        if let changed = brake.changedAt, changed > now { brake.changedAt = now }
        if let next = brake.nextProbeAt, next.timeIntervalSince(now) > probeEvery { brake.nextProbeAt = now.addingTimeInterval(probeEvery) }
        let seen = evaluate(runs, brake, now: now)
        let since = now.timeIntervalSince(brake.changedAt ?? now)
        switch brake.state {
        case .closed:
            return seen.trips ? turned(brake, .open, words(seen), now) : brake
        case .halfOpen:
            if seen.trips { return turned(brake, .open, words(seen), now) }
            return step(brake, now) >= releaseSteps ? turned(brake, .closed, nil, now) : brake
        case .open:
            if since >= minOpen, seen.recovered || brake.probes >= probesToRelease { return turned(brake, .halfOpen, brake.why, now) }
            if since >= quietClose, (seen.lastActivity ?? .distantPast) < now.addingTimeInterval(-quietClose) { return turned(brake, .closed, nil, now) }
            return brake
        }
    }

    // theirs: server/src/services/recovery/automatic-run-brake.ts#transition at dadbc495
    static func turned(_ brake: Brake, _ to: State, _ why: String?, _ now: Date) -> Brake {
        var next = Brake()
        next.state = to
        next.changedAt = now
        next.why = why
        next.openedAt = to == .closed ? nil : to == .open && brake.state == .closed ? now : brake.openedAt ?? now
        return next
    }

    // theirs: server/src/services/recovery/automatic-run-brake.ts#settleProbe at dadbc495
    static func settled(_ brake: Brake, _ runs: [Run]) -> Brake {
        guard brake.state == .open, let id = brake.probe else { return brake }
        var brake = brake
        guard let run = runs.first(where: { $0.id == id }) else { return brake }
        if run.state == .queued || run.state == .scheduled { return brake }
        let refused = run.code.map(unreachable.contains) ?? false
        let outcome = outcome(run)
        if run.state.isLive && outcome == .neutral { return brake }
        brake.probe = nil
        if outcome == .failedBeforeStarting || refused { brake.probes = 0 }
        else if outcome == .healthy {
            brake.probes += run.state == .succeeded ? probesToRelease : 1
            brake.nextProbeAt = nil
        }
        return brake
    }

    static func step(_ brake: Brake, _ now: Date) -> Int { max(0, Int((now.timeIntervalSince(brake.changedAt ?? now) / releaseEvery).rounded(.down))) }

    /// Which minute of the ramp it is.
    public static func ramp(_ brake: Brake, _ now: Date) -> Int { step(brake, now) }

    public enum Start: Equatable, Sendable {
        case go(Brake)
        case held(until: Date)
    }

    /// Whether an automatic run starts now, and the brake as it is after.
    // theirs: server/src/services/recovery/automatic-run-brake.ts#reserveStart at dadbc495
    public static func start(_ run: String, _ brake: Brake, _ runs: [Run], now: Date) -> Start {
        switch brake.state {
        case .closed: return .go(brake)
        case .open: return probe(run, brake, runs, now)
        case .halfOpen:
            let n = step(brake, now)
            let from = (brake.changedAt ?? now).addingTimeInterval(Double(n) * releaseEvery)
            let used = brake.rampAt == from ? brake.ramped : 0
            guard used < releaseFirst << min(n, releaseSteps) else { return .held(until: from.addingTimeInterval(releaseEvery)) }
            var next = brake
            next.rampAt = from
            next.ramped = used + 1
            return .go(next)
        }
    }

    // theirs: server/src/services/recovery/automatic-run-brake.ts#grantProbe at dadbc495
    private static func probe(_ run: String, _ brake: Brake, _ runs: [Run], _ now: Date) -> Start {
        let due = brake.nextProbeAt.map { $0 <= now } ?? true
        let there = brake.probe.flatMap { id in runs.first { $0.id == id } }
        let running = there.map { $0.state.isLive && ($0.startedAt ?? now) > now.addingTimeInterval(-probeRunning) } ?? false
        // Let go, and it never showed itself: another may have its turn.
        let lost = brake.probe != nil && brake.nextProbeAt.map { $0 <= now.addingTimeInterval(probeEvery - probeClaim) } ?? false
            && (there == nil || there?.startedAt == nil && there?.state.isLive == false)
        guard due && !running || lost else { return .held(until: max(brake.nextProbeAt ?? now, now.addingTimeInterval(1))) }
        var next = brake
        next.probe = run
        next.nextProbeAt = now.addingTimeInterval(probeEvery)
        return .go(next)
    }

    static func words(_ seen: Evidence) -> String {
        seen.refusals ? "the last \(refusalsInARow) automatic runs could not reach the provider"
            : "\(seen.failed) of the last \(seen.counted) automatic runs failed before they started"
    }

    /// One line for a person; nil when nothing is held.
    // theirs: server/src/services/recovery/automatic-run-brake.ts#automaticWorkStatusText at dadbc495
    public static func line(_ brake: Brake) -> String? {
        let iso = ISO8601DateFormatter()
        switch brake.state {
        case .closed: return nil
        case .halfOpen: return "automatic work is starting again, a little at a time, since \(brake.changedAt.map(iso.string) ?? "just now")"
        case .open:
            let next = brake.nextProbeAt.map { "; next try at \(iso.string(from: $0))" } ?? ""
            return "automatic work is paused since \(brake.openedAt.map(iso.string) ?? "just now"): \(brake.why ?? "its runs fail before they start")\(next). What you start yourself still starts"
        }
    }
}
