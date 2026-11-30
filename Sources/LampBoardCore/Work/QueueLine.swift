// Ported from Paperclip (github.com/paperclipai/paperclip) at dadbc495:
// server/src/services/heartbeat/queued-run-dispatch-order.ts (`queuedRunDispatchClass`,
// `createQueuedRunDispatcher`, `queuedRunDispatchLine`), server/src/services/
// queued-run-dispatch-liveness.ts `createQueuedRunRedriveSchedule`, and the claim backoff
// of server/src/services/heartbeat/queue.ts (395-400). MIT, Copyright (c) 2025 Paperclip
// AI. Changed: one order by value, replayed (a person's machine queues tens, not
// thousands, and it is bounded); the schedule is a value. See Ported/PAPERCLIP.md.
import Foundation

/// The order queued runs start in, and each one's place (E-Q13).
public enum QueueLine {

    public static let recoveryBacklogAge: TimeInterval = 30 * 60
    public static let aging: TimeInterval = 3600
    public static let recoveryShare = 4
    public static let oldestShare = 4
    /// A piece of work's, first to last.
    public static let priorities = ["critical", "high", "medium", "low"]

    public enum Class: Int, Sendable { case person, work, recovery, recoveryBacklog }

    public struct Run: Equatable, Sendable {
        public var id: String
        public var createdAt: Date
        public var reason: WakeReason?
        public var byPerson: Bool
        public var sourceEndedAt: Date?
        /// 0…2 ready, 3 not.
        public var readiness: Int
        public var priority: Int
        public var shareDeferred: Bool
        public var personTask: Bool
        public var cleanContinuation: Bool
        public init(id: String, createdAt: Date, reason: WakeReason? = nil, byPerson: Bool = false, sourceEndedAt: Date? = nil, readiness: Int = 0,
                    priority: Int = 0, shareDeferred: Bool = false, personTask: Bool = false, cleanContinuation: Bool = false) {
            self.id = id; self.createdAt = createdAt; self.reason = reason; self.byPerson = byPerson; self.sourceEndedAt = sourceEndedAt
            self.readiness = readiness; self.priority = priority; self.shareDeferred = shareDeferred; self.personTask = personTask
            self.cleanContinuation = cleanContinuation
        }

        var countsAsRecovery: Bool { reason?.isRecovery == true && !byPerson }
        var isSystemRecovery: Bool { countsAsRecovery && !cleanContinuation }
        var isPersonRequested: Bool { byPerson || reason?.isPerson == true }
        var isReady: Bool { readiness < 3 }
        var holdsRecoveryShare: Bool { isReady && !isSystemRecovery && isPersonRequested }
        var oldestEligible: Bool { isReady && !shareDeferred }
        // theirs: server/src/services/heartbeat/queued-run-dispatch-order.ts#queuedRunDispatchClass at dadbc495
        public func kind(_ now: Date) -> Class {
            if isSystemRecovery { return now.timeIntervalSince(sourceEndedAt ?? createdAt) > recoveryBacklogAge ? .recoveryBacklog : .recovery }
            return isPersonRequested || personTask ? .person : .work
        }
        // theirs: server/src/services/heartbeat/queued-run-dispatch-order.ts#isPersonRequestedRun at dadbc495
        func personWaits(_ now: Date) -> Bool { personTask || kind(now) == .person }
        // theirs: server/src/services/heartbeat/queued-run-dispatch-order.ts#hasQueuedRunAged at dadbc495
        public func aged(_ now: Date) -> Bool { now.timeIntervalSince(createdAt) >= aging }
        func tier(_ now: Date) -> Int {
            guard isReady else { return 4 }
            let kind = kind(now)
            return kind == .recoveryBacklog && aged(now) ? Class.recovery.rawValue : kind.rawValue
        }
    }

    // theirs: server/src/services/heartbeat/queued-run-dispatch-order.ts#oldestReadyQueuedRun at dadbc495
    static func oldest(_ runs: [Run], _ include: (Run) -> Bool) -> Run? {
        runs.filter { $0.oldestEligible && include($0) }.enumerated().min { ($0.element.createdAt, $0.offset) < ($1.element.createdAt, $1.offset) }?.element
    }

    /// The run the oldest's share serves next: one a person waits on that has aged, else aged work.
    // theirs: server/src/services/heartbeat/queued-run-dispatch-order.ts#oldestShareCandidate at dadbc495
    public static func oldestCandidate(_ runs: [Run], _ now: Date) -> Run? {
        oldest(runs) { $0.aged(now) && $0.personWaits(now) } ?? oldest(runs) { $0.aged(now) && !$0.isSystemRecovery }
    }

    // theirs: server/src/services/heartbeat/queued-run-dispatch-order.ts#servesOldestShare at dadbc495
    static func serves(_ started: Start, _ candidate: Run, _ now: Date) -> Bool {
        started.createdAt <= candidate.createdAt && (started.personWaiting || !candidate.personWaits(now))
    }

    /// One start at a time: what may go next, and what did. One that could not be claimed
    /// was offered, and spends nobody's share.
    // theirs: server/src/services/heartbeat/queued-run-dispatch-order.ts#createQueuedRunDispatcher at dadbc495
    public struct Dispatcher {
        private var remaining: [Run]
        private var sinceRecovery: Int
        private var sinceOldest: Int
        let now: Date

        public init(_ runs: [Run], now: Date, sinceRecovery: Int = 0, sinceOldest: Int = 0) {
            remaining = runs.enumerated().sorted { a, b in
                let l = a.element, r = b.element
                return (l.tier(now), l.readiness, l.priority, l.createdAt, a.offset) < (r.tier(now), r.readiness, r.priority, r.createdAt, b.offset)
            }.map(\.element)
            self.sinceRecovery = sinceRecovery
            self.sinceOldest = sinceOldest
            self.now = now
        }

        public mutating func next() -> Run? {
            guard !remaining.isEmpty else { return nil }
            var pick = 0
            if sinceOldest >= oldestShare - 1, let candidate = oldestCandidate(remaining, now), let i = remaining.firstIndex(of: candidate) {
                pick = i
            } else if !remaining.contains(where: \.holdsRecoveryShare), sinceRecovery >= recoveryShare - 1 {
                // Recovery's share goes to the one that has waited past the bound, so that a fresh one does not keep it waiting.
                let aged = oldest(remaining) { $0.isSystemRecovery && $0.aged(now) }
                pick = aged.flatMap { remaining.firstIndex(of: $0) } ?? remaining.firstIndex { $0.isReady && $0.isSystemRecovery } ?? 0
            }
            return remaining.remove(at: pick)
        }

        public mutating func claimed(_ run: Run) {
            sinceRecovery = run.countsAsRecovery ? 0 : sinceRecovery + 1
            sinceOldest = oldestCandidate(remaining + [run], now).map { serves(.init(run, now), $0, now) } ?? true ? 0 : sinceOldest + 1
        }
    }

    /// Every run in the order it would start, were each of them claimed.
    // theirs: server/src/services/heartbeat/queued-run-dispatch-order.ts#orderQueuedRunsForDispatch at dadbc495
    // theirs: server/src/services/heartbeat/queued-run-dispatch-order.ts#queuedRunDispatchLine at dadbc495
    public static func order(_ runs: [Run], now: Date, sinceRecovery: Int = 0, sinceOldest: Int = 0) -> [Run] {
        var dispatcher = Dispatcher(runs, now: now, sinceRecovery: sinceRecovery, sinceOldest: sinceOldest)
        var out: [Run] = []
        while let run = dispatcher.next() {
            out.append(run)
            dispatcher.claimed(run)
        }
        return out
    }

    /// A run as the history of starts has it.
    public struct Start: Equatable, Sendable {
        public var reason: WakeReason?
        public var createdAt: Date
        public var startedAt: Date?
        public var personOrigin: Bool
        public var personWaiting: Bool
        public init(reason: WakeReason?, createdAt: Date, startedAt: Date? = nil, personOrigin: Bool = false, personWaiting: Bool = false) {
            self.reason = reason; self.createdAt = createdAt; self.startedAt = startedAt; self.personOrigin = personOrigin; self.personWaiting = personWaiting
        }
        // theirs: server/src/services/heartbeat/queued-run-dispatch-order.ts#queuedRunStartOf at dadbc495
        public init(_ run: Run, _ now: Date) {
            self.init(reason: run.reason, createdAt: run.createdAt, personOrigin: !run.isSystemRecovery && run.isPersonRequested, personWaiting: run.personWaits(now))
        }
        var countsAsRecovery: Bool { reason?.isRecovery == true && !personOrigin }
    }

    /// The counters as the starts before say them, newest first: nothing of them is kept
    /// anywhere else, so a service begun again counts the same.
    // theirs: server/src/services/heartbeat/queued-run-dispatch-order.ts#dispatchCountersFromStarts at dadbc495
    public static func counters(_ runs: [Run], starts: [Start], now: Date) -> (recovery: Int, oldest: Int) {
        func since(_ at: Date) -> [Start] { starts.filter { $0.startedAt.map { $0 >= at } ?? true } }
        let recovery = runs.filter(\.isSystemRecovery)
        var sinceRecovery = 0
        if !recovery.isEmpty, recovery.count < runs.count {
            let recent = since(recovery.map(\.createdAt).min()!).prefix(recoveryShare)
            sinceRecovery = recent.firstIndex { $0.countsAsRecovery } ?? recent.count
        }
        var sinceOldest = 0
        if runs.count > 1, let candidate = oldestCandidate(runs, now) {
            let recent = since(candidate.createdAt).prefix(oldestShare)
            sinceOldest = recent.firstIndex { serves($0, candidate, now) } ?? recent.count
        }
        return (sinceRecovery, sinceOldest)
    }

    /// How far back the history of starts is asked; nil when nothing is counted.
    // theirs: server/src/services/heartbeat/queued-run-dispatch-order.ts#dispatchHistoryStart at dadbc495
    public static func historyStart(_ runs: [Run], now: Date) -> Date? {
        let recovery = runs.filter(\.isSystemRecovery)
        let counted = !recovery.isEmpty && recovery.count < runs.count ? recovery.map(\.createdAt).min() : nil
        return [counted, runs.count > 1 ? oldestCandidate(runs, now)?.createdAt : nil].compactMap { $0 }.min()
    }

    /// «third, after a» — the first lines of a queue a person reads.
    // theirs: server/src/services/heartbeat/queued-run-dispatch-order.ts#queuedRunDispatchLine at dadbc495
    public static func places(_ order: [Run], most: Int = 8) -> [String] {
        order.prefix(most).enumerated().map { i, run in i == 0 ? "\(run.id): next" : "\(run.id): \(i + 1) in line, after \(order[i - 1].id)" }
    }
}

/// A claim refused is tried again later and later; a person's, soon (E-Q6).
public struct ClaimBackoff: Equatable, Sendable {
    public static let base: TimeInterval = 5
    public static let most: TimeInterval = 60
    public static let person: TimeInterval = 2
    public static let attemptsPerPass = 24

    private var refused: [String: (count: Int, at: Date, mark: String)] = [:]
    public init() {}

    public static func == (a: ClaimBackoff, b: ClaimBackoff) -> Bool {
        a.refused.mapValues { "\($0.count)|\($0.at)|\($0.mark)" } == b.refused.mapValues { "\($0.count)|\($0.at)|\($0.mark)" }
    }

    public static func delay(_ count: Int, person isPerson: Bool) -> TimeInterval {
        isPerson ? person : min(base * pow(2, Double(max(0, min(count, 16) - 1))), most)
    }

    /// - Parameter mark: of the task as it is: one that changed is asked again at once.
    public mutating func note(_ run: String, mark: String, at: Date) {
        let before = refused[run].flatMap { $0.mark == mark ? $0.count : nil } ?? 0
        refused[run] = (before + 1, at, mark)
    }
    public mutating func forget(_ run: String) { refused[run] = nil }
    public func allows(_ run: String, mark: String, person: Bool, now: Date) -> Bool {
        guard let last = refused[run], last.mark == mark else { return true }
        return now >= last.at.addingTimeInterval(Self.delay(last.count, person: person))
    }
}

/// A queued run nobody picks up is looked at again, less and less often (E-Q14).
// theirs: server/src/services/queued-run-dispatch-liveness.ts#createQueuedRunRedriveSchedule at dadbc495
public struct Redrive: Sendable {
    public static let after: TimeInterval = 60
    public static let most: TimeInterval = 15 * 60
    public static let delay: TimeInterval = 1
    /// Passed over for this long while newer ones start, it is stalled.
    public static let stalledAfter: TimeInterval = 60 * 60

    public struct Run: Equatable, Sendable {
        public var id: String
        public var project: String
        public var createdAt: Date
        public init(_ id: String, _ project: String, _ createdAt: Date) { self.id = id; self.project = project; self.createdAt = createdAt }
    }

    private var known: [String: (run: Run, due: Date, interval: TimeInterval)] = [:]
    public init() {}

    /// - Parameter of: the projects a pass read; nil for all of them.
    public mutating func refresh(of projects: Set<String>? = nil, _ undispatched: [Run], now: Date) -> (projects: [String], next: Date?) {
        let ids = Set(undispatched.map(\.id))
        known = known.filter { id, one in ids.contains(id) || (projects.map { !$0.contains(one.run.project) } ?? false) }
        for run in undispatched where known[run.id] == nil { known[run.id] = (run, run.createdAt.addingTimeInterval(Self.after), Self.after) }
        var due = Set<String>()
        for (id, one) in known where one.due <= now && (projects?.contains(one.run.project) ?? true) {
            due.insert(one.run.project)
            known[id] = (one.run, now.addingTimeInterval(one.interval), min(one.interval * 2, Self.most))
        }
        let next = due.isEmpty ? known.values.map(\.due).min() : now.addingTimeInterval(Self.delay)
        return (due.sorted(), next)
    }
}
