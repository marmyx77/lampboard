import Foundation
import LampBoardCore
import TestKit

/// The order queued runs start in (E-Q4): Paperclip's queued-run-dispatch-order.test.ts, each case.
enum QueueOrderSuite {

    private typealias Q = QueueLine
    private typealias Run = QueueLine.Run
    private static let now = Date(timeIntervalSince1970: 1_794_526_200)
    nonisolated(unsafe) private static var sequence = 0
    private static func ago(_ minutes: Double, from: Date = now) -> Date { from.addingTimeInterval(-minutes * 60) }

    private static func run(_ reason: WakeReason, _ minutes: Double = 40, person: Bool = false, source: Double? = nil, readiness: Int = 0, priority: Int = 2, deferred: Bool = false,
                            tree: Bool = false, clean: Bool = false, at: Date? = nil, sourceAt: Date? = nil) -> Run {
        sequence += 1
        return Run(id: "run-\(sequence)", createdAt: at ?? ago(minutes), reason: reason, byPerson: person, sourceEndedAt: sourceAt ?? source.map { ago($0) }, readiness: readiness, priority: priority,
                   shareDeferred: deferred, personTask: tree, cleanContinuation: clean)
    }
    private static func backlog(_ minutes: Double = 40) -> Run { run(.recoveryRestored, minutes, source: 180) }
    private static func retry(_ minutes: Double = 1) -> Run { run(.taskRetry, minutes, person: true) }
    private static func assigned(_ minutes: Double) -> Run { run(.assigned, minutes, person: true, readiness: 1) }

    /// One start at a time, by the rule their helper has.
    private static func dispatch(_ queue: [Run], steps: Int, arrivals: ((Int) -> [Run])? = nil) -> (started: [Run], pending: [Run]) {
        var started: [Run] = [], pending = queue
        for step in 0..<steps where !pending.isEmpty || arrivals != nil {
            pending += arrivals?(step) ?? []
            if pending.isEmpty { break }
            let last = started.reversed().firstIndex { $0.reason?.isRecovery == true }.map { started.reversed().distance(from: started.reversed().startIndex, to: $0) }
            let next = Q.order(pending, now: now, sinceRecovery: last ?? min(started.count, Q.recoveryShare))[0]
            started.append(next)
            pending.removeAll { $0.id == next.id }
        }
        return (started, pending)
    }

    /// The same with the counters read from the history.
    private static func next(_ pending: [Run], after started: [Run], _ clock: Date = now) -> Run {
        let c = Q.counters(pending, starts: started.reversed().map { .init($0, clock) }, now: clock)
        return Q.order(pending, now: clock, sinceRecovery: c.recovery, sinceOldest: c.oldest)[0]
    }
    private static func drain(_ queue: [Run], steps: Int, _ clock: Date = now, arrivals: (Int) -> [Run] = { _ in [] }) -> [Run] {
        var started: [Run] = [], pending = queue
        for step in 0..<steps {
            pending += arrivals(step)
            if pending.isEmpty { break }
            let one = next(pending, after: started, clock)
            started.append(one)
            pending.removeAll { $0.id == one.id }
        }
        return started
    }
    private static func first(_ queue: [Run]) -> Run { Q.order(queue, now: now)[0] }
    private static func letters(_ runs: [Run]) -> String { runs.map { $0.reason == .taskRetry ? "P" : $0.reason == .assigned ? "A" : "R" }.joined() }

    static let suite = TestSuite("The order queued runs start in", [

        // theirs: server/src/services/heartbeat/queued-run-dispatch-order.test.ts › queued run dispatch order › starts a person's Retry ahead of a burst of recovery wakes, and every recovery wake still runs
        TestCase("a person's Retry before a burst of recovery, and every recovery still runs") { t in
            let one = retry(), burst = (0..<40).map { backlog(60 - Double($0)) }
            let d = dispatch(burst + [one], steps: 100)
            t.expectEqual(d.started[0].id, one.id)
            t.expectEqual([d.pending.count, d.started.filter { $0.reason == .recoveryRestored }.count], [0, 40])
        },
        // theirs: server/src/services/heartbeat/queued-run-dispatch-order.test.ts › queued run dispatch order › puts chat messages and assignments by a person ahead of recovery wakes
        TestCase("a person's message and a person's assignment before recovery") { t in
            let message = run(.personMessage, 2), given = run(.assigned, 1, person: true)
            t.expectEqual(Set(Q.order((0..<5).map { _ in backlog() } + [message, given], now: now).prefix(2).map(\.id)), [message.id, given.id])
        },
        // theirs: server/src/services/heartbeat/queued-run-dispatch-order.test.ts › queued run dispatch order › holds recovery wakes while people keep sending work
        TestCase("recovery waits while a person keeps asking") { t in
            let d = dispatch((0..<10).map { _ in backlog() }, steps: 40) { _ in [retry()] }
            t.expect(d.started.allSatisfy { $0.reason == .taskRetry })
            t.expectEqual(d.pending.filter { $0.reason == .recoveryRestored }.count, 10)
        },
        // theirs: server/src/services/heartbeat/queued-run-dispatch-order.test.ts › queued run dispatch order › keeps draining recovery wakes at their share while agents keep sending work
        TestCase("recovery drains at its share while roles keep sending work") { t in
            let d = dispatch((0..<10).map { _ in backlog() }, steps: 40) { _ in [run(.assigned, 1)] }
            t.expectEqual(d.started.filter { $0.reason == .recoveryRestored }.count, 10)
            for i in 0...36 { t.expect(d.started[i..<(i + 4)].contains { $0.reason == .recoveryRestored }, "\(i)") }
            t.expectEqual(d.started.filter { $0.reason == .assigned }.count, 30)
        },
        // theirs: server/src/services/heartbeat/queued-run-dispatch-order.test.ts › queued run dispatch order › keeps recovery's share of agent work when one dispatch fills many slots, and none of a person's
        TestCase("many slots at once: recovery's share of a role's work, and none of a person's") { t in
            let work = (0..<12).map { _ in run(.assigned, 1) }, recovery = (0..<6).map { _ in backlog() }
            t.expectEqual(letters(Array(Q.order(recovery + work, now: now).prefix(8))), "AAARAAAR")
            t.expectEqual(letters(Array(Q.order(recovery + (0..<4).map { _ in retry() } + work, now: now).prefix(8))), "PPPPRAAA")
        },
        // theirs: server/src/services/heartbeat/queued-run-dispatch-order.test.ts › queued run dispatch order › offers the next recovery run when the reserved recovery run cannot be claimed
        TestCase("the recovery that cannot be claimed leaves its turn to the next") { t in
            let stuck = backlog(59), other = backlog(30)
            var d = Q.Dispatcher((0..<4).map { _ in run(.assigned, 1) } + [stuck, other], now: now, sinceRecovery: 3)
            t.expectEqual(d.next()?.id, stuck.id)
            let second = d.next()
            t.expectEqual(second?.id, other.id)
            d.claimed(second!)
            t.expectEqual(d.next()?.reason, .assigned)
        },
        // theirs: server/src/services/heartbeat/queued-run-dispatch-order.test.ts › queued run dispatch order › does not put a fresh interruption's continuation behind old-backlog recovery wakes
        TestCase("what was just interrupted goes before an old backlog") { t in
            let old = (0..<12).map { backlog(50 - Double($0)) }, fresh = run(.recoveryRestored, 1, source: 3)
            t.expectEqual([fresh.kind(now), old[0].kind(now)], [.recovery, .recoveryBacklog])
            t.expectEqual(first(old + [fresh]).id, fresh.id)
        },
        // theirs: server/src/services/heartbeat/queued-run-dispatch-order.test.ts › queued run dispatch order › treats a recovery wake without a known source as backlog once it has waited past the backlog age
        TestCase("with no known source it is a backlog once it has waited long enough") { t in
            t.expectEqual(run(.continuationNeeded, at: now.addingTimeInterval(-Q.recoveryBacklogAge - 0.001)).kind(now), .recoveryBacklog)
            t.expectEqual(run(.continuationNeeded, 5).kind(now), .recovery)
        },
        // theirs: server/src/services/heartbeat/queued-run-dispatch-order.test.ts › queued run dispatch order › keeps runs whose dependencies are not ready last, even a person's
        TestCase("what is not ready is last, a person's too") { t in
            let blocked = run(.taskRetry, 1, person: true, readiness: 3), recovery = backlog()
            t.expectEqual(Q.order([blocked, recovery], now: now).map(\.id), [recovery.id, blocked.id])
        },
        // theirs: server/src/services/heartbeat/queued-run-dispatch-order.test.ts › queued run dispatch order › keeps the existing readiness, priority and age order within a class
        TestCase("within a class: readiness, priority, age") { t in
            let later = run(.assigned, 1), earlier = run(.assigned, 5), urgent = run(.assigned, 1, priority: 0), low = run(.assigned, 1, priority: 3), todo = run(.assigned, 9, readiness: 1, priority: 0)
            t.expectEqual(Q.order([todo, later, earlier, urgent, low], now: now).map(\.id), [urgent, earlier, later, low, todo].map(\.id))
        },
        // theirs: server/src/services/heartbeat/queued-run-dispatch-order.test.ts › queued run dispatch order › starts an old queued continuation within a bounded number of starts while fresh agent and recovery work keeps arriving
        TestCase("an old continuation starts within a bound while fresh work keeps coming") { t in
            let old = run(.continuationNeeded, 150, source: 152)
            let started = drain([old], steps: 40) { _ in [run(.assigned, 1), run(.continuationNeeded, 1, source: 2)] }
            let at = started.firstIndex { $0.id == old.id } ?? 99
            t.expect(at < Q.recoveryShare, "\(at)")
            t.expect(started.prefix(min(at, started.count)).allSatisfy { $0.reason == .assigned })
        },
        // theirs: server/src/services/heartbeat/queued-run-dispatch-order.test.ts › queued run dispatch order › serves the longest-waiting run once every share even when fresher work outranks it
        TestCase("the longest-waiting is served once in four, whatever outranks it") { t in
            let people = (0..<8).map { _ in retry() }, old = run(.monitorDue, 200, priority: 3)
            t.expectEqual(Q.order(people + [old], now: now).firstIndex { $0.id == old.id }, Q.oldestShare - 1)
            t.expectEqual(Q.order(people + [old], now: now, sinceOldest: Q.oldestShare - 1)[0].id, old.id)
        },
        // theirs: server/src/services/heartbeat/queued-run-dispatch-order.test.ts › queued run dispatch order › does not use the oldest-run share for a run that has not waited past the aging bound
        TestCase("not for one that has not waited an hour") { t in
            let recent = run(.assigned, at: now.addingTimeInterval(-Q.aging + 60))
            t.expectEqual(Q.order((0..<3).map { _ in retry() } + [recent], now: now, sinceOldest: 3)[0].reason, .taskRetry)
        },
        // theirs: server/src/services/heartbeat/queued-run-dispatch-order.test.ts › queued run dispatch order › never lets a long-waiting recovery run age ahead of agent work or into the oldest-run share
        TestCase("an old recovery never ages ahead of work") { t in
            let aged = run(.continuationNeeded, 400, source: 402), fresh = run(.assigned, 1)
            t.expectEqual(Q.order([fresh, aged], now: now, sinceOldest: 3).map(\.id), [fresh.id, aged.id])
        },
        // theirs: server/src/services/heartbeat/queued-run-dispatch-order.test.ts › queued run dispatch order › passes the oldest-run share to the next oldest run while the oldest one keeps failing to claim
        TestCase("the oldest that cannot be claimed leaves its share to the next oldest") { t in
            let stuck = run(.continuationNeeded, 300, deferred: true), other = run(.monitorDue, 200, priority: 3)
            let order = Q.order((0..<3).map { _ in retry() } + [stuck, other], now: now, sinceOldest: 3)
            t.expectEqual(order[0].id, other.id)
            t.expect(order[1...2].allSatisfy { $0.reason == .taskRetry })
        },
        // theirs: server/src/services/heartbeat/queued-run-dispatch-order.test.ts › queued run dispatch order › starts the oldest continuations of a long backlog within a bound while later assignments and fresh recovery keep arriving
        TestCase("the oldest of a long backlog within a bound, while more keeps coming") { t in
            let old = [278.0, 245, 243].map { run(.continuationNeeded, $0, source: $0 + 2) }
            let work = (0..<80).map { run(.assigned, 230 - Double($0) * 2, readiness: 1) }
            let started = drain(old + work, steps: 12) { _ in [run(.recoveryRestored, 1, source: 2), run(.assigned, 1, readiness: 1)] }.map(\.id)
            for one in old { t.expect(started.contains(one.id), one.id) }
        },

        // theirs: server/src/services/heartbeat/queued-run-dispatch-order.test.ts › work on a task tree a person created › starts the parent's resume after its children complete ahead of a newer assignment by a person
        TestCase("a person's work that goes on when its parts end goes before a newer assignment") { t in
            let resume = run(.childrenCompleted, 20, readiness: 1, tree: true), given = assigned(10)
            t.expectEqual(resume.kind(now), .person)
            t.expectEqual(first([given, resume]).id, resume.id)
        },
        // theirs: server/src/services/heartbeat/queued-run-dispatch-order.test.ts › work on a task tree a person created › starts a subtask of a person's task ahead of a newer assignment by a person
        TestCase("a part of a person's work, before a newer assignment") { t in
            let part = run(.assigned, 20, readiness: 1, tree: true)
            t.expectEqual(first([assigned(10), part]).id, part.id)
        },
        // theirs: server/src/services/heartbeat/queued-run-dispatch-order.test.ts › work on a task tree a person created › keeps work on a tree an agent started in the work tier, behind a newer assignment by a person
        TestCase("a role's own tree is work, behind a person's assignment") { t in
            let tree = run(.childrenCompleted, 20, readiness: 1), given = assigned(10)
            t.expectEqual(tree.kind(now), .work)
            t.expectEqual(first([tree, given]).id, given.id)
        },
        // theirs: server/src/services/heartbeat/queued-run-dispatch-order.test.ts › work on a task tree a person created › keeps system recovery on a person's tree in the recovery tier
        TestCase("recovery on a person's tree is recovery") { t in t.expectEqual(run(.continuationNeeded, 4, source: 5, tree: true).kind(now), .recovery) },
        // theirs: server/src/services/heartbeat/queued-run-dispatch-order.test.ts › work on a task tree a person created › starts a person's task continuing after the tool-call loop limit with that person's work, not after the aging bound
        TestCase("a person's work that goes on cleanly goes with that person's") { t in
            let go = run(.continuationNeeded, 5, tree: true, clean: true)
            t.expectEqual(go.kind(now), .person)
            t.expectEqual(drain([go, assigned(8), assigned(6)], steps: 1) { _ in [assigned(0), run(.assigned, 0)] }[0].id, go.id)
        },
        // theirs: server/src/services/heartbeat/queued-run-dispatch-order.test.ts › work on a task tree a person created › keeps a failure retry of a person's task in the recovery tier while people wait
        TestCase("a failure tried again stays recovery while a person waits") { t in
            let again = run(.continuationNeeded, 5, source: 6, tree: true), people = [assigned(4), assigned(3)]
            t.expectEqual(again.kind(now), .recovery)
            t.expectEqual(Q.order([again] + people, now: now, sinceRecovery: 3).map(\.id), (people + [again]).map(\.id))
        },
        // theirs: server/src/services/heartbeat/queued-run-dispatch-order.test.ts › work on a task tree a person created › counts a clean continuation's start against system recovery's share, as the start history does
        TestCase("a clean continuation counts against recovery's share, as the history says") { t in
            let go = run(.continuationNeeded, 3, clean: true), recovery = run(.recoveryRestored, 2, source: 3), work = (0..<4).map { _ in run(.assigned, 1) }
            let order = Q.order([go, recovery] + work, now: now, sinceRecovery: 2)
            t.expectEqual(order[0].id, go.id)
            t.expectEqual(order.firstIndex { $0.id == recovery.id }, Q.recoveryShare)
            t.expectEqual(Q.counters([recovery] + work, starts: [.init(go, now)], now: now).recovery, 0)
        },
        // theirs: server/src/services/heartbeat/queued-run-dispatch-order.test.ts › work on a task tree a person created › starts another person's new task within the oldest-run share while a deep tree keeps adding in-progress work
        TestCase("another's new work within the share, while a deep tree keeps adding") { t in
            let start = now.addingTimeInterval(-7200)
            func at(_ m: Int) -> Date { start.addingTimeInterval(Double(m) * 60) }
            func tree(_ m: Int) -> Run { run(.commented, priority: 1, tree: true, at: at(m)) }
            let other = run(.assigned, person: true, readiness: 1, at: at(0))
            var pending = [other] + (0..<10).map { _ in tree(0) }, started: [Run] = []
            for minute in 0..<120 where !started.contains(other) {
                pending += [tree(minute), tree(minute)]
                let one = next(pending, after: started, at(minute))
                started.append(one)
                pending.removeAll { $0.id == one.id }
            }
            t.expect((started.firstIndex(of: other) ?? 999) < Int(Q.aging / 60) + Q.oldestShare, "\(started.count)")
        },
        // theirs: server/src/services/heartbeat/queued-run-dispatch-order.test.ts › work on a task tree a person created › never lets newer tree work pass another person's waiting task of the same rank
        TestCase("newer work of a tree never passes a person's that waits, of the same rank") { t in
            let other = assigned(5)
            t.expectEqual(first((0..<20).map { run(.assigned, 4 - Double($0) * 0.1, readiness: 1, tree: true) } + [other]).id, other.id)
        },
        // theirs: server/src/services/heartbeat/queued-run-dispatch-order.test.ts › work on a task tree a person created › does not hold recovery's share for tree work a person did not ask for
        TestCase("a tree nobody asked for does not hold recovery's share") { t in
            let recovery = run(.recoveryRestored, 3, source: 4)
            t.expectEqual(Q.order((0..<5).map { _ in run(.assigned, 2, tree: true) } + [recovery], now: now, sinceRecovery: 3)[0].id, recovery.id)
        },

        // theirs: server/src/services/heartbeat/queued-run-dispatch-order.test.ts › deep per-agent queue: a recovery burst behind 20 busy slots (paperclip.staging, 2026-11-13) › starts the oldest run on a task a person is waiting on within the oldest-run share, and never starts recovery while a person waits
        TestCase("a deep queue: the oldest a person waits for within the share, and no recovery while one waits") { t in
            let d = Deep()
            var pending = d.burst + d.work + d.later + d.waiting, started: [(run: Run, waiting: Bool)] = []
            for step in 0..<40 {
                if step % 2 == 0 { pending.append(run(.commented, person: true, priority: 1, at: d.at)) }
                pending.append(run(.assigned, readiness: 1, at: d.at))
                let one = next(pending, after: started.map(\.run), d.at)
                started.append((one, pending.contains { $0.id != one.id && $0.byPerson && $0.readiness < 3 }))
                pending.removeAll { $0.id == one.id }
            }
            t.expect((started.firstIndex { $0.run.id == d.waiting[0].id } ?? 99) < Q.oldestShare)
            t.expect((started.firstIndex { $0.run.id == d.waiting[1].id } ?? 99) < 2 * Q.oldestShare)
            t.expectEqual(started.filter { $0.run.reason == .recoveryRestored && $0.waiting }.count, 0)
        },
        // theirs: server/src/services/heartbeat/queued-run-dispatch-order.test.ts › deep per-agent queue: a recovery burst behind 20 busy slots (paperclip.staging, 2026-11-13) › does not let older agent work use up the turn of a run on a task a person created
        TestCase("older work of roles does not use up the turn of a person's") { t in
            let d = Deep()
            let work = (0..<60).map { run(.assigned, readiness: 1, priority: 1, at: d.clock(5, 0).addingTimeInterval(Double($0) * 120)) }
            let monitor = run(.monitorDue, readiness: 1, priority: 3, tree: true, at: d.clock(7, 29))
            t.expect((drain(work + [monitor], steps: 8, d.at).firstIndex { $0.id == monitor.id } ?? 99) < Q.oldestShare)
            t.expect((Q.order(work + [monitor], now: d.at).firstIndex { $0.id == monitor.id } ?? 99) < Q.oldestShare)
        },
        // theirs: server/src/services/heartbeat/queued-run-dispatch-order.test.ts › deep per-agent queue: a recovery burst behind 20 busy slots (paperclip.staging, 2026-11-13) › keeps recovery behind agent assignments once people are served, and still drains it at its share
        TestCase("with nobody waiting, recovery stays behind work and still drains") { t in
            let d = Deep()
            let started = drain(Array(d.burst.prefix(3)) + d.work, steps: 16, d.at)
            t.expectEqual(started.filter { $0.reason == .recoveryRestored }.count, 3)
            t.expectEqual(started[0].reason, .assigned)
        },
        TestCase("the counters are asked of the starts since what they are for, and of nothing when nothing counts") { t in
            t.expectEqual(Q.historyStart([run(.assigned, 5)], now: now), nil)
            t.expectEqual(Q.historyStart([run(.assigned, 5), backlog(40)], now: now), ago(40))
            t.expectEqual(Q.historyStart([run(.assigned, 5), run(.monitorDue, 70)], now: now), ago(70))
            let recovery = backlog(40), work = run(.assigned, 5)
            let before = Q.Start(reason: .assigned, createdAt: ago(90), startedAt: ago(80)), after = Q.Start(reason: .assigned, createdAt: ago(30), startedAt: ago(20))
            t.expectEqual(Q.counters([recovery, work], starts: [after, before], now: now).recovery, 1, "one that started before it waited is not counted")
        },
    ])

    /// Their staging queue of 13 November.
    private struct Deep {
        let at = Date(timeIntervalSince1970: 1_794_580_200)
        func clock(_ h: Int, _ m: Int) -> Date { at.addingTimeInterval(Double((h * 60 + m) - (14 * 60 + 30)) * 60) }
        var work: [Run] = [], waiting: [Run] = [], later: [Run] = [], burst: [Run] = []
        init() {
            let d = self
            work = (0..<60).map { run(.assigned, readiness: 1, at: d.clock(5, 0).addingTimeInterval(Double($0) * 120)) }
            waiting = [run(.monitorDue, tree: true, at: d.clock(7, 29)), run(.continuationNeeded, tree: true, at: d.clock(7, 30), sourceAt: d.clock(7, 27))]
            later = (0..<30).map { run(.commented, person: true, priority: 1, at: d.clock(8, 0).addingTimeInterval(Double($0) * 720)) }
            burst = (0..<139).map { run(.recoveryRestored, at: d.clock(10, 46).addingTimeInterval(Double($0 * 61 / 139) * 60), sourceAt: d.clock(9, 0)) }
        }
    }
}
