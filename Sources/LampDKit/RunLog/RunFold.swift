// Ported from Paperclip (github.com/paperclipai/paperclip),
// server/src/modules/active-run-watchdog/application/use-cases.ts and
// adapters/process.ts at dadbc495. MIT, Copyright (c) 2025 Paperclip AI. Changed:
// no process is signalled whose identity is not proved; the kill and the end are
// the machine's own, injected. See Ported/PAPERCLIP.md.
import Foundation
import LampBoardCore
#if canImport(Glibc)
import Glibc
#elseif canImport(Musl)
import Musl
#elseif canImport(Darwin)
import Darwin
#endif

/// The process of a run that is over in fact: ended, with proof of whose it is.
public struct RunProcessCleanup {

    public enum Outcome: Equatable, Sendable {
        case noProcess, notRunning, terminated, stillRunning
        /// Somebody has the number, and nothing proves it is the run's.
        case notProved
        case failed(String)
        var attempted: Bool { self == .terminated || self == .stillRunning || { if case .failed = self { return true }; return false }() }
    }

    /// Whether a process, or a group, is alive; and the end of it.
    public var alive: (Int32) -> Bool
    public var groupAlive: (Int32) -> Bool
    public var identify: (RunIdentity) -> RunIdentity.Verdict
    public var terminate: (_ pid: Int32, _ group: Int32?) throws -> Void

    public init(alive: @escaping (Int32) -> Bool, groupAlive: @escaping (Int32) -> Bool,
                identify: @escaping (RunIdentity) -> RunIdentity.Verdict, terminate: @escaping (Int32, Int32?) throws -> Void) {
        self.alive = alive
        self.groupAlive = groupAlive
        self.identify = identify
        self.terminate = terminate
    }

    /// SIGTERM to the group, a grace, SIGKILL, and a look.
    public static func live(grace: TimeInterval = 20) -> RunProcessCleanup {
        RunProcessCleanup(alive: { RunIdentity.exists($0) }, groupAlive: { RunIdentity.exists(-$0) }, identify: { $0.verdict() }) { pid, group in
            let target = group.map { -$0 } ?? pid
            for (signal, wait) in [(SIGTERM, grace), (SIGKILL, 3.0)] {
                guard kill(target, signal) == 0 else {
                    if errno == ESRCH { return }
                    throw LampDError.io(String(cString: strerror(errno)))
                }
                let until = Date().addingTimeInterval(wait)
                while RunIdentity.exists(target), Date() < until { usleep(50_000) }
                if !RunIdentity.exists(target) { return }
            }
        }
    }

    public func clean(_ run: Engine.Run) -> Outcome {
        func valid(_ n: Int?) -> Int32? { n.flatMap { $0 > 0 && $0 <= Int(Int32.max) ? Int32($0) : nil } }
        let pid = valid(run.pid), group = valid(run.pgid)
        guard let target = pid ?? group else { return .noProcess }
        guard pid.map(alive) == true || group.map(groupAlive) == true else { return .notRunning }
        // The leader's own number may be somebody else's by now; its group is
        // signalled only if it is the run's.
        switch RunIdentity(run).map(identify) ?? .unsure {
        case .alive: break
        case .dead where group.map(groupAlive) != true: return .notRunning
        case .dead, .unsure: return .notProved
        }
        do {
            try terminate(target, group)
            return pid.map(alive) == true || group.map(groupAlive) == true ? .stillRunning : .terminated
        } catch {
            return .failed("\(error)")
        }
    }
}

/// A run that wrote nothing more after it closed its own work: ended well, not
/// failed (E-M3).
public struct RunFold {

    public enum Outcome: Equatable, Sendable {
        case folded
        case stale(retryAt: Date?)
    }

    public static let retryAfter: TimeInterval = 30

    public var cleanup: RunProcessCleanup
    /// The run is being settled by whoever runs it: nothing here is done.
    public var settling: (Engine.Run) -> Bool
    /// The run ended well, from `running`, and by nobody else meanwhile.
    public var settle: (Engine.Run, RunProcessCleanup.Outcome) -> Bool

    public init(cleanup: RunProcessCleanup, settling: @escaping (Engine.Run) -> Bool,
                settle: @escaping (Engine.Run, RunProcessCleanup.Outcome) -> Bool) {
        self.cleanup = cleanup
        self.settling = settling
        self.settle = settle
    }

    public func fold(_ run: Engine.Run, now: Date) -> Outcome {
        if settling(run) { return .stale(retryAt: nil) }
        let ended = cleanup.clean(run)
        // What is alive and cannot be ended, or is not proved to be the run's,
        // is not called ended.
        guard ended == .terminated || ended == .notRunning || ended == .noProcess else {
            return .stale(retryAt: ended == .stillRunning ? now.addingTimeInterval(Self.retryAfter) : nil)
        }
        return settle(run, ended) ? .folded : .stale(retryAt: nil)
    }

    /// Both moves in one transaction, from the state that was seen; the loser
    /// writes nothing but its loss.
    public static func settle(in store: Store, _ run: Engine.Run, closed item: String, cleanup: RunProcessCleanup.Outcome) -> Bool {
        let out = try? store.write { tx -> Bool in
            guard try tx.move(Engine.Run.self, run.id, seen: .running, version: run.version, event: .exited, by: "fold").won != nil else { return false }
            guard let ended = try tx.move(Engine.Run.self, run.id, seen: .settling, event: .succeed, by: "fold", change: {
                $0.endedAt = tx.at
                $0.cause = "source_resolved"
                $0.outcome = .pass
                $0.detail = "it closed \(item) and then wrote nothing; \(cleanup)"
            }).won else { throw StoreError.invalid("a run that exited did not settle") }
            try tx.mirror(ended)
            return true
        }
        return out ?? false
    }

    /// What one look at the silent runs comes to: theirs to fold, left quiet, or neither.
    public struct Scan: Equatable, Sendable {
        public var scanned = 0, folded = 0, snoozed = 0, skipped = 0
        public var retryAt: [Date] = []
    }

    public struct Candidate {
        public var run: Engine.Run
        public var quiet: RunSilence.Summary
        public var standing: RunSilence.Standing
        public var work: WorkState?
        public var recoveryOrigin: Bool
        public var closedByThisRun: Bool

        public init(run: Engine.Run, quiet: RunSilence.Summary, standing: RunSilence.Standing = .init(), work: WorkState?,
                    recoveryOrigin: Bool = false, closedByThisRun: Bool) {
            self.run = run
            self.quiet = quiet
            self.standing = standing
            self.work = work
            self.recoveryOrigin = recoveryOrigin
            self.closedByThisRun = closedByThisRun
        }
    }

    public func scan(_ candidates: [Candidate], now: Date) -> Scan {
        var out = Scan()
        for candidate in candidates where (candidate.quiet.seconds ?? 0) >= Int(RunSilence.suspicion) {
            out.scanned += 1
            if RunSilence.suppression(snoozed: candidate.standing.snoozedUntil != nil) != nil {
                out.snoozed += 1
                continue
            }
            guard RunSilence.suppression(recoveryOrigin: candidate.recoveryOrigin) == nil,
                  RunSilence.folds(work: candidate.work, closedByThisRun: candidate.closedByThisRun) else {
                out.skipped += 1
                continue
            }
            switch fold(candidate.run, now: now) {
            case .folded: out.folded += 1
            case .stale(let retry):
                out.skipped += 1
                if let retry { out.retryAt.append(retry) }
            }
        }
        return out
    }
}
