import Foundation
import LampBoardCore
@testable import LampDKit
import TestKit

/// What lampd causes by itself (E-W16 to W19, W21), and what the person said and no run has
/// read (E-W23).
enum WorkCausesSuite {

    typealias Team = WorkWakesSuite.Team
    static let t0 = WorkF.t0
    static func with(_ t: Assertions, _ items: [String] = ["a", "b", "c"], roles: Bool = true, automatic: Bool = true, _ body: (Team) throws -> Void) {
        WorkWakesSuite.with(t, items, roles: roles, automatic: automatic, body)
    }

    /// `item` of `role`, waiting for `others`, with no wake of its assignment left.
    static func waiting(_ s: Team, _ item: String, _ role: String, on others: [String], by: String? = nil) {
        _ = s.person(["assign", "--item", item, "--to", role, "--backlog"])
        _ = s.person(["depends", "--item", item, "--on", others.joined(separator: ",")])
        try? Store.open(s.p).write { tx in
            try tx.query("UPDATE work SET state = 'blocked' WHERE item = ?", [.text(item)])
            try tx.fact(item, [("blockedAt", .text(EngineRowCodec.stamp(s.now))), ("blockedBy", .text(by ?? "shop/\(role)"))])
        }
        s.now += 10
    }
    static func resolved(_ s: Team, _ role: String) -> [String] { s.wakes(role).filter { $0.contains("blockers_resolved") } }

    static let dependencies = TestSuite("lampd: what waited, and waits no more", [

        // theirs: server/src/__tests__/issue-dependency-wakeups-routes.test.ts › issue dependency wakeups in issue routes › wakes dependents when the final blocker transitions to done
        // theirs: server/src/__tests__/issue-dependency-wakeups-routes.test.ts › issue dependency wakeups in issue routes › does not enqueue a second wake when the blocker is already done
        // theirs: server/src/__tests__/issue-dependency-wakeups-routes.test.ts › issue dependency wakeups in issue routes › does not emit a dependency wake when an unresolved or cancelled blocker remains
        // theirs: server/src/__tests__/heartbeat-dependency-scheduling.test.ts › heartbeat dependency-aware queued run selection › keeps blocked descendants idle until their blockers resolve
        TestCase("E-W16: the last it waited for is closed by hand in the file: the next look wakes its role, once, never twice; one left, or cancelled, is not done") { t in
            with(t) { s in
                waiting(s, "a", "qa", on: ["b", "c"])
                s.settle(2)
                t.expectEqual(resolved(s, "qa"), [])
                s.close("b")
                s.settle(2)
                t.expectEqual(resolved(s, "qa"), [], "one is left")
                _ = s.person(["assign", "--item", "c", "--to", "cto", "--backlog"])
                try RegistroStore(paths: s.p).append([RegistroEvent(at: s.now, .withdrawn(item: "c", by: "qa"))])
                s.settle(2)
                t.expectEqual(resolved(s, "qa"), [], "cancelled is not done")
                _ = s.person(["depends", "--item", "a", "--on", "b"])
                s.look()
                t.expectEqual(resolved(s, "qa").count, 1)
                s.settle(10)
                t.expectEqual(resolved(s, "qa"), ["qa issue_blockers_resolved:a delivered"])
                t.expectEqual(s.runs("qa"), ["qa succeeded"])
            }
        },

        // theirs: server/src/__tests__/issue-dependency-wakeups-routes.test.ts › issue dependency wakeups in issue routes › wakes an assigned blocked issue when blockers are applied after the blocker is already done
        // theirs: server/src/__tests__/heartbeat-issue-liveness-escalation.test.ts › heartbeat issue graph liveness escalation › heals a self-blocked issue after a later board edit in the same blocked cycle
        // theirs: server/src/__tests__/heartbeat-issue-liveness-escalation.test.ts › heartbeat issue graph liveness escalation › does not re-wake an assignee agent that opened the current blocked cycle itself
        TestCase("E-W16: a role that says its own waits, on what has ended already, is not woken straight back; the person's edit after it is news") { t in
            with(t) { s in
                _ = s.person(["assign", "--item", "b", "--to", "cto"])
                s.close("b")
                s.settle(1)
                _ = s.person(["assign", "--item", "a", "--to", "qa"])
                var blocks = 0
                s.settle(1, during: {
                    guard let run = s.m.runs().last?.id else { return }
                    blocks += 1
                    t.expectEqual(s.by("qa", ["block", "--item", "a", "--on", "b"], run).code, 0, "\(s.work("a"))")
                })
                t.expectEqual([blocks, s.runs("qa").count], [1, 1])
                s.settle(6)
                t.expectEqual(resolved(s, "qa"), [], "it waits for something that is not in the graph")
                _ = s.person(["depends", "--item", "a", "--on", "b,c"])
                s.now += 10
                _ = s.person(["depends", "--item", "a", "--on", "b"])
                s.settle(3)
                t.expectEqual(resolved(s, "qa").count, 1)
            }
        },

        // theirs: server/src/__tests__/issue-dependency-wakeups-routes.test.ts › issue dependency wakeups in issue routes › wakes a Release-like dependent after a terminal reset using the current blocked cycle
        // theirs: server/src/__tests__/issue-dependency-wakeups-routes.test.ts › issue dependency wakeups in issue routes › restores a blocked-and-ready dependent under the new blocked cycle key
        // theirs: server/src/__tests__/heartbeat-issue-liveness-escalation.test.ts › heartbeat issue graph liveness escalation › heals a blocked dependent after a terminal reset when a previous-cycle old-key wake exists
        TestCase("E-W16: another cycle of the same wait is another wake; a wake that was skipped is made again") { t in
            with(t) { s in
                waiting(s, "a", "qa", on: ["b"])
                s.close("b")
                s.settle(3)
                t.expectEqual(resolved(s, "qa").count, 1)
                waiting(s, "a", "qa", on: ["b"], by: "person")
                s.settle(3)
                t.expectEqual(resolved(s, "qa").count, 2)
                waiting(s, "a", "qa", on: ["b"], by: "person")
                s.look()
                t.expectEqual(resolved(s, "qa").count, 3)
                try Store.open(s.p).write { try $0.query("UPDATE wakes SET state = 'skipped' WHERE state IN ('held', 'queued', 'requested')") }
                try Store.open(s.p).write { try $0.query("UPDATE runs SET state = 'cancelled' WHERE state IN ('queued', 'launching', 'launched')") }
                s.look()
                t.expectEqual(resolved(s, "qa").count, 4)
            }
        },

        // theirs: server/src/__tests__/issue-dependency-wakeups-routes.test.ts › issue dependency wakeups in issue routes › wakes a QA-like chain one dependent at a time after each blocker completes
        TestCase("E-W16: a chain goes one at a time; a wake while its piece of work is running goes behind it") { t in
            with(t) { s in
                waiting(s, "b", "cto", on: ["a"])
                waiting(s, "c", "qa", on: ["b"])
                _ = s.person(["assign", "--item", "a", "--to", "ceo"])
                s.settle(2)
                s.close("a")
                s.settle(3)
                t.expectEqual([resolved(s, "cto").count, resolved(s, "qa").count], [1, 0])
                s.close("b")
                s.settle(3)
                t.expectEqual(resolved(s, "qa"), ["qa issue_blockers_resolved:c delivered"])
            }
        },

        TestCase("D335, D404: while the team's roles do not start it is written and kept, starts nothing in any number of looks, and goes once on the team's word, retries off") { t in
            with(t, roles: false, automatic: false) { s in
                waiting(s, "a", "qa", on: ["b"])
                let before = s.units.count
                s.close("b")
                s.settle(8)
                t.expectEqual(resolved(s, "qa"), ["qa issue_blockers_resolved:a held(automatic_off)"])
                t.expectEqual(s.units.count, before)
                s.put(RoleSwitch.name(project: "shop"))
                s.settle(4)
                t.expectEqual(resolved(s, "qa"), ["qa issue_blockers_resolved:a delivered"])
            }
        },

        // theirs: server/src/__tests__/issue-dependency-wakeups-routes.test.ts › issue dependency wakeups in issue routes › wakes the parent when all direct children become terminal
        TestCase("E-W17: three parts closed, the third wakes the parent's role, once; a part open again and closed is another time; one that waits for others is not") { t in
            with(t, ["p", "c1", "c2", "c3", "x"]) { s in
                _ = s.person(["assign", "--item", "p", "--to", "ceo"])
                s.settle(2)
                for child in ["c1", "c2", "c3"] { _ = s.person(["assign", "--item", child, "--to", "qa", "--backlog"]); _ = s.person(["part", "--item", child, "--of", "p"]) }
                func woken() -> [String] { s.wakes("ceo").filter { $0.contains("children_completed") } }
                try Store.open(s.p).write { try $0.query("UPDATE work SET state = 'todo' WHERE item LIKE 'c%'") }
                s.close("c1"); s.settle(2); s.close("c2"); s.settle(2)
                t.expectEqual(woken(), [])
                try RegistroStore(paths: s.p).append([RegistroEvent(at: s.now, .withdrawn(item: "c3", by: "qa"))])
                s.settle(6)
                t.expectEqual(woken(), ["ceo issue_children_completed:p delivered"])
                _ = s.person(["depends", "--item", "p", "--on", "x"])
                try Store.open(s.p).write { tx in
                    try tx.query("UPDATE workFacts SET doneAt = ? WHERE item = 'c1'", [.text(EngineRowCodec.stamp(s.now))])
                }
                s.settle(3)
                t.expectEqual(woken().count, 1, "it waits for another")
                _ = s.person(["depends", "--item", "p"])
                s.settle(3)
                t.expectEqual(woken().count, 2)
            }
        },

        // theirs: server/src/__tests__/heartbeat-dependency-scheduling.test.ts › heartbeat dependency-aware queued run selection › admits an issue_blocker_stalled wake while a blocker is unresolved
        TestCase("E-W18: who waits for what is stuck on the person is woken once for that stall, though it still waits; a wake that went nowhere is tried again after ten minutes, three times") { t in
            with(t) { s in
                waiting(s, "a", "qa", on: ["b"])
                func stalled() -> [String] { s.wakes("qa").filter { $0.contains("stalled") } }
                s.settle(2)
                t.expectEqual(stalled(), [], "b is only to be done")
                _ = s.person(["assign", "--item", "b", "--to", "cto", "--backlog"])
                try Store.open(s.p).write { tx in
                    try tx.query("UPDATE work SET state = 'blocked' WHERE item = 'b'")
                    try tx.fact("b", [("blockedAt", .text(EngineRowCodec.stamp(s.now))), ("blockedBy", .text("shop/cto"))])
                }
                let read = s.settle(6).joined()
                t.expectEqual(stalled(), ["qa issue_blocker_stalled:a delivered"])
                t.expect(read.contains("b, which it waits for, is stuck until the person moves it"), read)
                try Store.open(s.p).write { tx in try tx.fact("b", [("blockedAt", .text(EngineRowCodec.stamp(s.now)))]) }
                for tries in 1...5 {
                    s.settle(2, run: false, step: 10)
                    try Store.open(s.p).write { tx in
                        try tx.query("UPDATE wakes SET state = 'cancelled', updatedAt = ? WHERE reason = 'issue_blocker_stalled' AND state <> 'delivered' AND state <> 'cancelled'", [.text(EngineRowCodec.stamp(s.now))])
                        try tx.query("UPDATE runs SET state = 'cancelled' WHERE state IN ('queued', 'launching', 'launched')")
                    }
                    s.settle(2, run: false, step: 10)
                    t.expectEqual(stalled().count, 1 + min(tries, 3), "\(tries): not sooner than ten minutes, and no more than three")
                    s.now += 700
                }
            }
        },

        // theirs: server/src/services/recovery/blocker-stall-wakeups.ts (a stall: what is waited for needs the person, «a run whose retries are exhausted») at dadbc495
        TestCase("red 16, E-W18: retries off, the run of what it waits for fails and nothing will try it again: who waits is woken once for that stall, issue_blocker_stalled") { t in
            with(t, automatic: false) { s in
                waiting(s, "a", "qa", on: ["b"])
                func stalled() -> [String] { s.wakes("qa").filter { $0.contains("stalled") } }
                t.expectEqual(s.person(["assign", "--item", "b", "--to", "cto"]).code, 0)
                s.look(1)
                let launched = s.m.runs().filter { $0.state == .launched && $0.role == "cto" }
                t.expectEqual(launched.count, 1, "\(s.runs())")
                for row in launched {
                    let at = s.now + 5
                    _ = s.m.executor.exec(id: row.execution, run: row.n, process: LiveTaskProcess(), claude: nil, home: s.p.home, now: { at })
                    s.m.control.states[row.unit] = .inactive
                }
                // The team's agent is a real program, which says nothing a run can end well on.
                t.expect(s.m.runs().first { $0.role == "cto" }?.pid != nil, "a real process ran")
                t.expectEqual(s.runs("cto").first.map { $0.hasPrefix("cto failed") }, true, "\(s.runs("cto"))")
                s.settle(3, run: false)
                t.expectEqual(s.runs("cto").count, 1, "retries off: nothing tries it again")
                t.expectEqual(stalled().count, 1, "\(s.wakes())")
                t.expect(stalled().allSatisfy { $0.hasPrefix("qa issue_blocker_stalled:a ") && !$0.contains("cancelled") && !$0.contains("skipped") }, "\(stalled())")
                s.settle(4, run: false)
                t.expectEqual(stalled().count, 1, "once for that stall")
            }
        },

        // theirs: server/src/__tests__/heartbeat-issue-liveness-escalation.test.ts › heartbeat issue graph liveness escalation › backs off re-waking a blocked task whose resolved-dependency runs keep failing
        // theirs: server/src/__tests__/heartbeat-issue-liveness-escalation.test.ts › heartbeat issue graph liveness escalation › wakes again once the failure backoff has passed
        // theirs: server/src/__tests__/heartbeat-issue-liveness-escalation.test.ts › heartbeat issue graph liveness escalation › resets the failure backoff after a later successful run on the task
        // theirs: server/src/__tests__/heartbeat-issue-liveness-escalation.test.ts › heartbeat issue graph liveness escalation › resets the failure backoff when the blocker set is edited
        TestCase("E-W19: a role that always fails and says it waits again: asked after one, five, twenty-five minutes, not at every look; a change of what it waits for begins again") { t in
            with(t) { s in
                _ = s.person(["assign", "--item", "b", "--to", "cto", "--backlog"])
                waiting(s, "a", "qa", on: ["b"])
                s.close("b")
                try Store.open(s.p).write { try $0.query("UPDATE work SET state = 'todo' WHERE item = 'b'") }
                s.look(); // the cause
                var starts: [Date] = []
                func count() -> Int { resolved(s, "qa").count }
                var seen = 0
                let begun = s.now
                // Every ten seconds for two hours: each run fails, and its role says it waits again.
                while s.now < begun + 7200 {
                    s.now += 10
                    s.m.look(s.now)
                    if count() > seen {
                        seen = count()
                        starts.append(s.now)
                        try Store.open(s.p).write { tx in
                            try tx.query("UPDATE wakes SET state = 'cancelled' WHERE role = 'qa' AND state <> 'cancelled'")
                            try tx.query("UPDATE runs SET state = 'cancelled' WHERE role = 'qa' AND state IN ('queued', 'launching', 'launched')")
                            let id = "f\(seen)"
                            var row = Engine.Execution(id: id, origin: "auto", status: "failed", spec: ExecutorSuite.spec(s.p, id: id), createdAt: s.now, updatedAt: s.now)
                            row.project = "shop"; row.role = "qa"; row.item = "a"
                            try tx.insert(row)
                            var run = Engine.Run(execution: id, n: 1, project: "shop", role: "qa", state: .failed, unit: id, account: "a", at: s.now)
                            run.startedAt = s.now
                            run.endedAt = s.now
                            try tx.insert(run)
                            try tx.query("UPDATE work SET state = 'blocked' WHERE item = 'a'")
                            // Said again by somebody else: the case the breaker is for.
                            try tx.fact("a", [("blockedAt", .text(EngineRowCodec.stamp(s.now))), ("blockedBy", .text("shop/ceo"))])
                        }
                    }
                }
                let gaps = zip(starts, starts.dropFirst()).map { $1.timeIntervalSince($0) }
                t.expectEqual(gaps.map { ($0 / 60).rounded() }, [1, 5, 25], "\(gaps)")
                _ = s.person(["depends", "--item", "a", "--on", "b,c"])
                s.now += 1
                _ = s.person(["depends", "--item", "a", "--on", "b"])
                s.now += 10
                s.m.look(s.now)
                t.expectEqual(count(), seen + 1, "edited: it begins again")
            }
        },
    ])

    // MARK: E-W21

    static func clock(_ s: Team, _ role: String, _ more: [String] = []) -> TeamCommand.Output { s.person(["timer", "--project", "shop", "--role", role, "--every", "15"] + more) }
    static func ticks(_ s: Team, _ role: String = "qa") -> [String] { s.wakes(role).filter { $0.contains("heartbeat_timer") } }

    static let clocks = TestSuite("lampd: a role's own clock", [

        // theirs: server/src/__tests__/heartbeat-stale-queue-invalidation.test.ts › heartbeat stale queued-run invalidation › skips generic timer wakes with no actionable assigned work before adapter execution
        // theirs: server/src/__tests__/heartbeat-stale-queue-invalidation.test.ts › heartbeat stale queued-run invalidation › allows generic timer wakes when the agent has assigned todo work
        TestCase("every quarter of an hour, only with work, and none: no model is asked, the skip is written once and the clock disarmed; with a piece of work, it runs about it") { t in
            with(t) { s in
                t.expectEqual(clock(s, "qa", ["--only-with-work"]).text, "shop/qa looks every 15 minutes, only with work of its own")
                let before = s.units.count
                s.settle(12, step: 300)
                t.expectEqual(s.units.count, before)
                t.expectEqual(ticks(s), ["qa heartbeat_timer skipped"])
                _ = s.person(["assign", "--item", "a", "--to", "qa"])
                s.settle(2)
                s.settle(6, step: 300)
                t.expect(ticks(s).contains("qa heartbeat_timer:a delivered"), "\(ticks(s))")
            }
        },

        TestCase("D404: a role's clock is the person's alone; a director's rings with retries off; off, it rings no more") { t in
            with(t, automatic: false) { s in
                t.expectEqual(s.by("qa", ["timer", "--project", "shop", "--role", "qa", "--every", "1"]).code, 2)
                t.expectEqual(clock(s, "ceo").code, 0)
                _ = s.person(["assign", "--item", "a", "--to", "ceo"])
                s.settle(2)
                t.expect(try Store.open(s.p).read { try WakeDesk.nextTimer($0, after: s.now, paths: s.p) } != nil, "armed with retries off")
                s.settle(10)
                let rang = ticks(s, "ceo").count
                t.expect(rang >= 1, "\(ticks(s, "ceo"))")
                t.expectEqual(s.person(["timer", "--project", "shop", "--role", "ceo", "--off"]).code, 0)
                s.settle(8)
                t.expectEqual(ticks(s, "ceo").count, rang)
            }
        },

        // theirs: server/src/__tests__/agent-timer-deadlines.test.ts › agent timer deadlines › claims a due timer only once and publishes its timestamp change at outer commit
        // theirs: server/src/__tests__/agent-timer-deadlines.test.ts › agent timer deadlines › releases a rolled-back timer claim so another claimant can own it
        // theirs: server/src/__tests__/heartbeat-stale-queue-invalidation.test.ts › heartbeat stale queued-run invalidation › atomically claims a due timer interval across overlapping scheduler ticks
        // theirs: server/src/services/heartbeat/scheduling.test.ts › heartbeat scheduling › does not enqueue a timer after losing its due claim
        TestCase("a due interval is claimed once, however many look; one that was undone is there again; the next is an interval after, and is told to the engine's clock") { t in
            with(t) { s in
                _ = s.person(["assign", "--item", "a", "--to", "qa"])
                s.settle(2)
                _ = clock(s, "qa")
                s.now += 1000
                let teams = TeamsConfig.load(s.p.teamsFile)
                struct Undone: Error {}
                try? Store.open(s.p, now: { s.now }).write { tx in
                    try WakeRound.timers(tx, teams: teams, enabled: ["shop"])
                    t.expectEqual(try tx.all(Engine.Wake.self, where: "reason = 'heartbeat_timer'").count, 1)
                    throw Undone()
                }
                t.expectEqual(ticks(s), [])
                let read = try Store.open(s.p, now: { s.now }).read { try $0.roleTimers() }
                for _ in 0..<3 { try Store.open(s.p, now: { s.now }).write { try WakeRound.timers($0, teams: teams, enabled: ["shop"]) } }
                t.expectEqual(ticks(s).count, 1)
                try Store.open(s.p, now: { s.now }).write { t.expect(try !$0.claim(read[0], at: s.now), "what was read before it was claimed is too old") }
                try Store.open(s.p, now: { s.now }).read { tx in
                    t.expectEqual(try tx.due(tx.roleTimers()[0], now: s.now), s.now + 900)
                }
                // A clock that goes back asks for nothing sooner.
                try Store.open(s.p, now: { s.now - 5000 }).write { try WakeRound.timers($0, teams: teams, enabled: ["shop"]) }
                t.expectEqual(ticks(s).count, 1)
            }
        },

        TestCase("over the hour that happens twice and the one that does not, and with the clock put back: one interval is one wake, never lost and never doubled") { t in
            with(t) { s in
                _ = s.person(["assign", "--item", "a", "--to", "qa"])
                s.settle(2)
                _ = clock(s, "qa")
                let teams = TeamsConfig.load(s.p.teamsFile)
                func look(_ at: Date) { _ = try? Store.open(s.p, now: { at }).write { try WakeRound.timers($0, teams: teams, enabled: ["shop"]) } }
                func last() -> Date? { (try? Store.open(s.p).read { try $0.roleTimers().first?.last.flatMap(EngineRowCodec.date) }) ?? nil }
                // Europe/Rome's spring change (01:00Z, 28 March 2027) and its autumn one (01:00Z, 31 October 2027).
                for change in [1_806_195_600.0, 1_824_944_400.0] {
                    let before = ticks(s).count
                    try Store.open(s.p).write { try $0.query("UPDATE roleTimers SET lastAt = ?", [.text(EngineRowCodec.stamp(Date(timeIntervalSince1970: change - 600)))]) }
                    look(Date(timeIntervalSince1970: change + 299))
                    t.expectEqual(ticks(s).count, before, "five minutes past the change is ten past the last: not due")
                    for _ in 0..<3 { look(Date(timeIntervalSince1970: change + 300)) }
                    t.expectEqual(ticks(s).count, before + 1, "fifteen minutes later in UTC, whatever the wall says, once")
                    let claimed = last()
                    // The clock put back an hour: nothing is due, nothing is claimed again, and the claim stays.
                    for back in [3600.0, 60, 1] { look(Date(timeIntervalSince1970: change + 300 - back)) }
                    t.expectEqual([ticks(s).count, last() == claimed ? 1 : 0], [before + 1, 1])
                    // And forward again: the next interval, once.
                    for _ in 0..<2 { look(Date(timeIntervalSince1970: change + 1200)) }
                    t.expectEqual(ticks(s).count, before + 2)
                    try Store.open(s.p).write { try $0.query("UPDATE wakes SET state = 'cancelled' WHERE reason = 'heartbeat_timer' AND state <> 'cancelled'") }
                }
            }
        },

        // theirs: server/src/__tests__/heartbeat-stale-queue-invalidation.test.ts › heartbeat stale queued-run invalidation › skips wakes before queueing when per-agent daily run cap is reached
        // theirs: server/src/__tests__/heartbeat-stale-queue-invalidation.test.ts › heartbeat stale queued-run invalidation › treats zero daily run cap as a hard stop
        // theirs: server/src/__tests__/heartbeat-stale-queue-invalidation.test.ts › heartbeat stale queued-run invalidation › counts started cancelled runs toward the per-agent daily run cap
        // theirs: server/src/__tests__/heartbeat-stale-queue-invalidation.test.ts › heartbeat stale queued-run invalidation › skips wakes before queueing when per-agent daily cost cap is reached
        TestCase("three a day: the fourth waits for midnight; a run that was stopped counts; none a day is never") { t in
            with(t) { s in
                _ = s.person(["assign", "--item", "a", "--to", "qa"])
                s.settle(2)
                s.now = TimerPolicy.day(s.now).end + 60
                _ = clock(s, "qa", ["--daily-runs", "3"])
                let day = TimerPolicy.day(s.now)
                for _ in 0..<40 { s.settle(1, step: 600) }
                let started = s.m.runs().filter { $0.role == "qa" && ($0.startedAt ?? .distantPast) >= day.start && ($0.startedAt ?? .distantPast) < day.end }
                t.expectEqual(started.count, 3)
                t.expectEqual(try Store.open(s.p).read { try $0.due($0.roleTimers()[0], now: s.now) }, Optional(day.end))
                try Store.open(s.p).write { try $0.query("UPDATE runs SET state = 'cancelled' WHERE id = ?", [.text(started[0].id)]) }
                t.expectEqual(try Store.open(s.p).read { try $0.due($0.roleTimers()[0], now: s.now) }, Optional(day.end), "stopped, it was started")
                s.now = day.end + 1
                s.settle(2, step: 60)
                t.expectEqual(s.m.runs().filter { $0.role == "qa" && ($0.startedAt ?? .distantPast) >= day.end }.count, 1)
                _ = clock(s, "qa", ["--daily-runs", "0"])
                let before = s.units.count
                for _ in 0..<10 { s.settle(1, step: 1200) }
                t.expectEqual(s.units.count, before)
                // A day's money, from what was charged.
                _ = clock(s, "qa", ["--daily-cents", "5"])
                try Store.open(s.p).write { tx in
                    t.expectEqual(try tx.cap(tx.roleTimers()[0], now: s.now), nil)
                    try tx.query("UPDATE roleTimers SET policy = replace(policy, '\"dailyMicroUsd\":50000', '\"dailyMicroUsd\":0')")
                    t.expectEqual(try tx.due(tx.roleTimers()[0], now: s.now), nil)
                }
            }
        },

        // theirs: server/src/__tests__/agent-timer-deadlines.test.ts › agent timer deadlines › disarms on pause and reactivates only after lifecycle resume completes
        TestCase("a role that is kept, or is over, has its interval left where it is") { t in
            with(t) { s in
                _ = s.person(["assign", "--item", "a", "--to", "qa"])
                s.settle(2)
                _ = clock(s, "qa")
                try Store.open(s.p).write { tx in
                    t.expect(try RoleGate.budget(true, project: "shop", role: "qa", in: tx) != nil)
                }
                s.settle(5)
                t.expectEqual(ticks(s), [])
                t.expectEqual(try Store.open(s.p).read { try $0.roleTimers().first?.last }, .some(nil))
            }
        },
    ])

    // MARK: E-W23

    static func say(_ s: Team, _ text: String) -> String {
        _ = TeamCommand.queueWake(paths: s.p, project: "shop", role: nil, text: text, now: s.now)
        s.now += 1
        return s.m.wakes().last { WakeDesk.words($0) == text }?.id ?? "?"
    }
    static func version(_ s: Team, _ id: String) -> String { s.m.wakes().first { $0.id == id }.map { "\($0.version)" } ?? "?" }
    static func waitingWords(_ s: Team) -> [String] { ((try? Store.open(s.p).read { try WakeDesk.messages($0, .init(project: "shop", role: "ceo")) }) ?? []).compactMap(WakeDesk.words) }

    static let messages = TestSuite("lampd: what the person said, waiting behind a run", [

        // theirs: server/src/modules/wake-queue/application/queued-comment-use-cases.test.ts › queued comment use cases › updates the comment body and rebuilds the queue snapshot
        // theirs: server/src/modules/wake-queue/application/queued-comment-use-cases.test.ts › queued comment use cases › rejects a stale revision with queued_comment_revision_conflict
        // theirs: server/src/modules/wake-queue/application/queued-comment-use-cases.test.ts › queued comment use cases › rejects a comment the actor cannot edit
        // theirs: server/src/modules/wake-queue/application/queued-comment-use-cases.test.ts › queued comment use cases › rejects a stale queue id with queued_comment_stale_queue
        TestCase("changed until a run reads it: the new words are read; a change from an older reading is told, and changes nothing; nobody else's") { t in
            with(t, []) { s in
                let id = say(s, "Do X.")
                let old = version(s, id)
                t.expectEqual(s.person(["edit", "--id", id, "--text", "Do Y.", "--version", old]).code, 0)
                let stale = s.person(["edit", "--id", id, "--text", "Do Z.", "--version", old])
                t.expect(stale.code == 3 && stale.text.hasPrefix("message_changed:"), stale.text)
                // Taken back from an older reading too: told, and it stays (the edit has its own compare as well).
                let gone = s.person(["discard", "--id", id, "--version", old])
                t.expect(gone.code == 3 && gone.text.hasPrefix("message_changed:"), "a discard from an older reading is told and takes nothing back: \(gone.text)")
                t.expectEqual(s.by("ceo", ["edit", "--id", id, "--text", "Mine.", "--version", version(s, id)]).code, 2)
                t.expectEqual(WorkCommand.run(["discard", "--id", id], paths: s.p, caller: .agent("x"), now: s.now).code, 2)
                t.expectEqual(s.person(["edit", "--id", "w-nothing", "--text", "x", "--version", "1"]).code, 2)
                t.expectEqual(s.person(["edit", "--id", id, "--text", " ", "--version", version(s, id)]).code, 2)
                try Store.open(s.p).write { try WakeDesk.request($0, WakeDesk.make(.init(project: "shop", role: "ceo"), .itemBlocked, source: .automation, item: "z", by: .lampd, "registro", key: "z", at: s.now)) }
                let other = s.m.wakes().last!.id
                t.expect(s.person(["discard", "--id", other]).text.hasPrefix("message_not_yours:"))
                try Store.open(s.p).write { try $0.query("DELETE FROM wakes WHERE id = ?", [.text(other)]) }
                let read = s.settle(2).joined()
                t.expect(read.contains("Do Y.") && !read.contains("Do X.") && !read.contains("Do Z."), read)
                t.expect(s.person(["edit", "--id", id, "--text", "Late.", "--version", version(s, id)]).text.hasPrefix("message_already_started:"))
                t.expect(s.person(["discard", "--id", id]).text.hasPrefix("message_already_started:"))
            }
        },

        // theirs: server/src/modules/wake-queue/application/queued-comment-use-cases.test.ts › queued comment use cases › cancels the wake and the queued run when the discard empties the queue
        // theirs: server/src/modules/wake-queue/application/queued-comment-use-cases.test.ts › queued comment use cases › rewrites the remaining ids when other queued comments are left
        // theirs: server/src/modules/wake-queue/application/queued-comment-use-cases.test.ts › queued comment use cases › rolls back when the queued run to cancel already left the queued status
        // theirs: server/src/__tests__/issue-queued-comments-dispatch-routes.test.ts › issue queued comments dispatch routes › cancels the deferred wake when the final message is discarded before promotion (%s)
        // theirs: server/src/__tests__/issue-queued-comments-dispatch-routes.test.ts › issue queued comments dispatch routes › reports an explicit conflict after queued-run dispatch has begun (%s)
        TestCase("taken back: the run that was only for it is taken back with it; with others left it goes for them; once its unit runs, it is started") { t in
            with(t, []) { s in
                let one = say(s, "First.")
                guard let run = s.queue("ceo") else { return t.fail("not queued") }
                let before = s.units.count
                t.expectEqual(s.person(["discard", "--id", one]).code, 0)
                t.expectEqual(s.m.runs().first { $0.id == run }.map { "\($0.state.rawValue) \($0.errorCode ?? "-")" }, "cancelled discarded")
                s.settle(3)
                t.expectEqual(s.units.count, before)
                let two = say(s, "Second.")
                try Store.open(s.p).write { tx in
                    var also = WakeDesk.make(.init(project: "shop", role: "ceo"), .digest, source: .onDemand, by: .person, "you", key: "also", at: s.now)
                    also.state = .held
                    also.holdReason = "gathering"
                    try tx.insert(also)
                }
                guard let shared = s.queue("ceo") else { return t.fail("not queued") }
                t.expectEqual(s.person(["discard", "--id", two]).code, 0)
                t.expectEqual(s.m.runs().first { $0.id == shared }?.state, .queued, "what else it carries goes on")
                s.settle(2)
                let three = say(s, "Third.")
                s.look(1)
                t.expect(s.m.run(s.now + 1, during: { t.expect(s.person(["discard", "--id", three]).text.hasPrefix("message_already_started:")) })?.contains("Third.") == true)
            }
        },

        // theirs: server/src/modules/wake-queue/application/queued-comment-use-cases.test.ts › queued comment use cases › rewrites the wake payload with the submitted order
        // theirs: server/src/modules/wake-queue/application/queued-comment-use-cases.test.ts › queued comment use cases › rejects an order that is not a permutation of the current queue
        // theirs: server/src/__tests__/issue-queued-comments-dispatch-routes.test.ts › issue queued comments dispatch routes › throws queued_comment_order_mismatch and changes no row for an invalid reorder set
        TestCase("put in another order: they run in it, each in a run of its own; an order that is not all of them, once, changes nothing; now is first") { t in
            with(t, []) { s in
                let ids = ["One.", "Two.", "Three."].map { say(s, $0) }
                func order(_ list: [String]) -> TeamCommand.Output { s.person(["order", "--project", "shop", "--role", "ceo", "--ids", list.joined(separator: ",")]) }
                for wrong in [[ids[0]], ids + [ids[0]], [ids[0], ids[1], "w-x"], []] { t.expectEqual(order(wrong).code, 3, "\(wrong.count)") }
                t.expectEqual(waitingWords(s), ["One.", "Two.", "Three."])
                t.expectEqual(order([ids[2], ids[0], ids[1]]).code, 0)
                t.expectEqual(waitingWords(s), ["Three.", "One.", "Two."])
                t.expectEqual(s.person(["now", "--id", ids[1]]).code, 0)
                t.expectEqual(waitingWords(s), ["Two.", "Three.", "One."])
                let read = s.settle(8)
                t.expectEqual(read.map { r in ["One.", "Two.", "Three."].first { r.contains($0) } ?? "-" }, ["Two.", "Three.", "One."])
            }
        },
    ])
}
