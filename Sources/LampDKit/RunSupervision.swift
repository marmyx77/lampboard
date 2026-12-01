import Foundation
import LampBoardCore
#if canImport(Glibc)
import Glibc
#elseif canImport(Musl)
import Musl
#elseif canImport(Darwin)
import Darwin
#endif

/// Waits for a run's process and stops it when it must: the reason is set
/// first, then SIGTERM to all of it, the grace, SIGKILL; and it is over when
/// nothing of it is left.
struct RunSupervision {
    enum Stop: Equatable { case deadline, budget, inactivity, asked, leftovers }

    let child: RunSpawn
    let table: RunProcessTable
    let limits: RunLimits
    let shared: LiveTaskProcess.Shared
    private let started = Date()
    private let until: Date?
    private(set) var stop: Stop?
    private(set) var cleanup: RunCleanup?
    private var endedAt: Date?
    private var signalledAt: Date?
    private var killed = false
    private var activity: RunActivity
    private var still: RunInactivity?
    private var sampledAt = Date()
    private var stopped: [String] = []

    static let tick: useconds_t = 50_000
    static let giveUp: TimeInterval = 10
    static let askedWithin: TimeInterval = 0.5

    init(child: RunSpawn, table: RunProcessTable, limits: RunLimits, deadline: TimeInterval, shared: LiveTaskProcess.Shared) {
        self.child = child
        self.table = table
        self.limits = limits
        self.shared = shared
        until = deadline > 0 ? Date().addingTimeInterval(deadline) : nil
        activity = RunActivity(every: limits.sampleEvery)
        still = RunInactivity(timeout: limits.inactivity, startedAt: started)
    }

    /// Waits for its end, and reaps it when nothing of it is left to signal.
    mutating func wait() -> RunSpawn.End {
        while true {
            let now = Date()
            if endedAt == nil, child.hasEnded() { endedAt = now }
            if endedAt != nil, settled(now: now) { return finish(child.reap() ?? .exited(-1)) }
            // Past SIGKILL and ten seconds its own process cannot be ended from
            // here (a disk that answers nothing): the run is, and says so.
            if endedAt == nil, killed, let signalledAt, now.timeIntervalSince(signalledAt) > limits.grace + Self.giveUp { return finish(.exited(-1)) }
            if let why = reason(now: now), signalledAt == nil { begin(why, now: now) }
            escalate(now: now)
            usleep(Self.tick)
        }
    }

    /// Its own process is gone and nothing of it lives.
    private func settled(now: Date) -> Bool {
        if table.alive().isEmpty { return true }
        // Past SIGKILL and a second, what is left cannot be killed from here.
        if killed, let signalledAt { return now.timeIntervalSince(signalledAt) > grace + 3 }
        return false
    }

    /// Why it must be stopped now, or nil.
    private mutating func reason(now: Date) -> Stop? {
        if shared.wasAsked != nil { return .asked }
        if shared.isOver { return .budget }
        if endedAt == nil, shared.probe?.isOver(now: now) == true { shared.passedBudget(); return .budget }
        if let until, now >= until, shared.sawResultAt == nil { return .deadline }
        if let at = shared.sawResultAt ?? endedAt, now.timeIntervalSince(at) >= limits.terminalGrace,
           endedAt != nil || !shared.hasMail || now.timeIntervalSince(at) >= limits.mailGrace { return .leftovers }
        if endedAt == nil, shared.sawResultAt == nil, idle(now: now) { return .inactivity }
        return nil
    }

    private mutating func idle(now: Date) -> Bool {
        guard let limit = limits.inactivity, still != nil else { return false }
        if now.timeIntervalSince(sampledAt) >= min(limits.sampleEvery, limit / 4) {
            sampledAt = now
            if activity.worked(table.sample()) { still?.worked(at: now) }
        }
        let lastOutputAt = shared.lastOutputAt
        still?.wrote(at: lastOutputAt)
        return still?.isOver(now: now) ?? false
    }

    /// From SIGTERM to SIGKILL, for why it is stopped.
    private var grace: TimeInterval { stop == .inactivity ? limits.inactivityGrace ?? limits.grace : limits.grace }

    private mutating func begin(_ why: Stop, now: Date) {
        stop = why
        stopped = Array(Set(table.alive().map(\.name).filter { !$0.isEmpty })).sorted()
        signalledAt = now
        table.signal(SIGTERM)
        // One frozen by its budget hears the stop as soon as it can.
        table.signal(SIGCONT)
    }

    private mutating func escalate(now: Date) {
        guard let signalledAt, !killed, now.timeIntervalSince(signalledAt) >= grace else { return }
        killed = true
        table.signal(SIGKILL)
    }

    private mutating func finish(_ end: RunSpawn.End) -> RunSpawn.End {
        // A stop asked of the whole unit reaches the run's own process too, and
        // maybe first: dead by a signal nobody here sent, it waits a moment to
        // hear whether this process was asked the same.
        if signalledAt == nil, shared.sawResultAt == nil, case .signalled(let number) = end, RunSignals.numbers.contains(number) {
            let until = Date().addingTimeInterval(Self.askedWithin)
            while shared.wasAsked == nil, shared.hears, Date() < until { usleep(10_000) }
        }
        if stop == nil, shared.wasAsked != nil, shared.sawResultAt == nil { stop = .asked }
        if signalledAt != nil {
            cleanup = RunCleanup(afterResult: stop == .leftovers && shared.sawResultAt != nil, stopped: stopped, killed: killed)
        }
        return end
    }
}
