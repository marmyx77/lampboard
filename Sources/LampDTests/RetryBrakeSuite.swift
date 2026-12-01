import Foundation
import LampBoardCore
@testable import LampDKit
import TestKit

/// The brakes over the engine: the hour of a piece of work, the machine's own, how many at
/// once, and the words that try a run again.
extension RetrySuite {

    static func taskFailed(_ p: LampDPaths, _ m: Machine, _ id: String = "t1", at when: Date = t0, failure: String = #"{"category":"other","detail":"it broke","resetsAt":null}"#) {
        _ = m.executor.start(RunSuite.spec(p, id), origin: .person, now: when)
        _ = m.run(when + 5, failure: failure)
    }
    static func problems(_ m: Machine) -> [RegistroState.Entry] { m.registro().all.filter { $0.isOpen && $0.item.kind == .problem && $0.item.source.via == ItemSource.executor } }

    static let ended = TaskResult(id: "t", adapter: .claude, outcome: .fail, text: "", session: nil, tokens: .init(), failure: nil, items: [], products: [], startedAt: t0, endedAt: t0)

    static let brakes = TestSuite("lampd: the brakes on what starts by itself", [

        // theirs: server/src/services/heartbeat/retries.test.ts › heartbeat retry module database wiring › a lasting outage gets at most the task's hourly cap of automatic attempts across the sweep and the transient lane
        TestCase("E-T9: a role that always fails starts by itself six times in an hour, whatever asks; the seventh waits for the oldest to leave") { t in
            WorkF.with(t) { p in
                let m = machine(p)
                var now = t0
                for n in 0..<5 {
                    WorkF.item(p, "b\(n)", at: now)
                    for s in stride(from: 1.0, to: 420, by: 5) {
                        m.look(now + s)
                        if m.control.states[m.launcher.units.last?.name ?? ""] == nil, m.runs().last?.state == .launched { _ = m.run(now + s, failure: WorkF.busy) }
                    }
                    now += 420
                }
                // A start its role's card caused is counted with the repairs (D329).
                let repairs = m.runs().filter { run in run.lane != nil || RunSuite.events(p, run.id).contains { $0.kind == RetryDesk.cardKind } }
                t.expect(repairs.count >= 6, "\(repairs.count)")
                for run in repairs where run.startedAt != nil {
                    let hour = repairs.filter { other in other.startedAt.map { $0 <= run.startedAt! && $0 > run.startedAt! - 3600 } ?? false }
                    t.expect(hour.count <= 6, "\(hour.count) in an hour")
                }
                // The seventh waits: a retry put past the hour, or a start its card asked for, kept queued (D329).
                if let last = repairs.last(where: { $0.state == .scheduled }) {
                    t.expect((last.notBefore ?? t0) >= (repairs.first?.createdAt ?? t0) + 3600, "\(String(describing: last.notBefore))")
                    t.expect(RunSuite.events(p, last.id).contains { $0.kind == "retry.capped" }, "and says why")
                } else {
                    t.expect(m.runs().last?.state == .queued, "the seventh waits: \(m.runs().suffix(2).map { "\($0.id) \($0.state)" })")
                }
            }
        },

        // theirs: server/src/services/heartbeat/retries.test.ts › heartbeat retry module callbacks › records exhaustion before escalating a plan-resume failure
        // The role in error is a card of its own (A-A21), as theirs: a failed run puts the agent in
        // error whatever is scheduled after it (agent-status.ts#settledStatus counts only a running
        // run), and the feed shows agent_error_alert while it is so (attention.ts, the provider's
        // usage limit apart). What counts down is not told; the role's state is.
        // theirs: server/src/services/heartbeat/agent-status.ts#settledStatus at dadbc495
        TestCase("E-T8: while it counts down no failure is told, only the role's error, as theirs; tried enough, one card that says how often; both close when it works") { t in
            WorkF.with(t) { p in
                let m = woken(p)
                func failures() -> [RegistroState.Entry] { problems(m).filter { $0.item.identityKey?.hasPrefix(AttentionDesk.failedPrefix) == true } }
                func erring() -> [String] { problems(m).filter { $0.item.identityKey?.hasPrefix(AttentionDesk.rolePrefix) == true }.map { "\($0.item.title): \($0.item.detail ?? "")" } }
                t.expectEqual(problems(m).count, 0)
                _ = m.run(t0 + 70, failure: WorkF.busy)
                m.look(t0 + 80)
                t.expectEqual(failures().count, 0, "no alarm of its failure while it is tried again")
                t.expectEqual(erring().count, 1, "the role is in error, and says so: \(erring())")
                m.look(t0 + 100); _ = m.run(t0 + 101, failure: WorkF.busy)
                t.expectEqual(failures().count, 0)
                m.look(t0 + 161); _ = m.run(t0 + 162, failure: WorkF.busy)
                t.expectEqual(failures().map { $0.item.title.hasSuffix("(tried 3 times by itself)") }, [true])
                t.expect(failures().first?.item.detail?.hasPrefix("Tried again 2 times by itself, and no more. Last: 529") == true, failures().first?.item.detail ?? "")
                for s in stride(from: 200.0, to: 2000, by: 100) { m.look(t0 + s) }
                t.expectEqual(failures().count, 1, "one")
                t.expectEqual(erring().count, 1, "one for the role, beside it")
                _ = TeamCommand.queueWake(paths: p, project: "shop", role: nil, now: t0 + 2100)
                m.look(t0 + 2101); _ = m.run(t0 + 2102)
                m.look(t0 + 2110)
                t.expectEqual(problems(m).map { "\($0.item.identityKey ?? "-") \($0.item.title)" }, [], "\(m.states()) \(m.said())")
            }
        },

        // theirs: server/src/services/heartbeat/retries.test.ts › interrupted preparation retry schedule › retries a preparation a restart interrupted at once, and backs off only if it keeps being interrupted
        TestCase("E-T12: refused by systemd twice: tried at once, then at thirty seconds, and the third goes; never by the switch off's own road") { t in
            WorkF.with(t) { p in
                let m = machine(p)
                m.launcher.outcome = .failed("no bus")
                _ = m.executor.start(RunSuite.spec(p), origin: .person, now: t0)
                t.expectEqual(m.runs().last?.lane, .preparation); t.expectEqual(m.runs().last?.notBefore, t0)
                m.executor.dispatchDue(now: t0 + 1, enabled: [])
                t.expectEqual(m.runs().map(\.state), [.failed, .failed, .scheduled]); t.expectEqual(m.runs().last?.notBefore, t0 + 31)
                m.launcher.outcome = .launched
                m.executor.dispatchDue(now: t0 + 30, enabled: []); t.expectEqual(m.launcher.units.count, 2)
                m.executor.dispatchDue(now: t0 + 31, enabled: []); t.expectEqual(m.launcher.units.count, 3)
                t.expectEqual(problems(m).count, 0)
            }
        },

        // theirs: server/src/services/heartbeat/retries.test.ts › heartbeat retry module callbacks › does not schedule provider work for a quota that needs account repair
        TestCase("E-T7: what waiting does not change is said and not tried again: a start too long, an account, a payload; a full disk waits in a lane of its own (E-T18)") { t in
            for detail in ["the run could not start: Argument list too long (E2BIG)"] {
                var f = TaskFailure(category: .other, detail: detail)
                f.code = .couldNotStart
                var result = ended
                result.failure = f
                guard case .needsAction = TaskExecutor.ending(.fail, result, now: t0) else { t.fail(detail); continue }
            }
            // theirs: server/src/services/heartbeat/retries.ts (storage-unavailable lane) at dadbc495: uncharged, a lane of its own
            for (detail, cause) in [("the run could not start: No space left on device", nil), ("the run could not start: EROFS", nil), ("the run could not start: x", "ENOSPC"),
                                    ("the store: database or disk is full", nil), ("write: Disk quota exceeded", nil)] as [(String, String?)] {
                var f = TaskFailure(category: .other, detail: detail)
                f.code = .couldNotStart
                f.cause = cause
                var result = ended
                result.failure = f
                t.expectEqual(TaskExecutor.ending(.fail, result, now: t0), .storage, detail)
                let verdict = RetryPlan.after(TaskExecutor.ending(.fail, result, now: t0), chain: [.init(lane: .transient, attempt: 2, at: t0)], now: t0, sample: 0.5)
                t.expectEqual(verdict, .retry(lane: .storage, attempt: 1, max: RetryPlan.storageMax, at: t0 + RetryPlan.storageDelay), "a spent failure budget does not hold it: \(detail)")
            }
            t.expect(RetryDesk.repairs.contains(.storage), "the hour's and the machine's brakes count it (T9, R19)")
            for code in [RunErrorClass.loginRequired, .accountAction, .quotaAction, .modelQuota, .networkAction, .modelNotFound, .maxBudget, .refusal, .denied, .invalidRequest, .configuration, .overBudget] {
                var f = TaskFailure(category: code.category, detail: "no")
                f.code = code
                var result = ended
                result.failure = f
                t.expect(!RetryPlan.after(TaskExecutor.ending(.fail, result, now: t0), chain: [], now: t0, sample: 0.5).retries, code.rawValue)
            }
            var offline = TaskFailure(category: .transient, detail: "ENOTFOUND")
            offline.code = .connection
            var result = ended
            result.failure = offline
            t.expectEqual(TaskExecutor.ending(.fail, result, workNeverStarted: true, now: t0), .neverStarted, "a machine with no network spends no failure")
            t.expectEqual(TaskExecutor.ending(.fail, result, workNeverStarted: false, now: t0), .transient, "cut in the middle it does")
        },

        TestCase("E-T7: a start whose folder was refused is not tried again; one that systemd refused is") { t in
            WorkF.with(t) { p in
                let ex = machine(p).executor
                var run = Engine.Run(execution: "t1", n: 1, state: .failed, unit: "u", account: "a", at: t0)
                t.expect(ex.planned(after: .launchRefused, nil, run: run, record: nil, chain: [], now: t0).retries, "systemd")
                run.errorCode = "workspace_validation_failed"
                t.expect(!ex.planned(after: .launchRefused, nil, run: run, record: nil, chain: [], now: t0).retries, "the folder")
            }
        },

        TestCase("E-R19: what cannot start is started twelve times and no more, but for one a minute; the person's is tried all the same; it heals by itself") { t in
            WorkF.with(t) { p in
                LimitSuite.two(p, others: ["yard", "mill"])
                let m = Machine(p)
                m.launcher.outcome = .failed("no bus")
                for project in ["shop", "yard", "mill"] { LimitSuite.item(p, "i-\(project)", project: project, at: t0) }
                for s in stride(from: 1.0, to: 250, by: 10) { LimitSuite.look(m, t0 + s) }
                let tried = m.launcher.units.count
                t.expect(tried >= 12 && tried <= 15, "\(tried): without it, eighteen")
                let brake = try Store.open(p).read { try RetryDesk.brake($0) }
                t.expectEqual(brake.state, .open)
                t.expect(RetryBrake.line(brake)?.contains("failed before they started") == true)
                // A person's own start is tried whatever the brake says.
                for (n, id) in ["mine", "mine2", "mine3"].enumerated() {
                    let before = m.launcher.units.count
                    _ = m.executor.start(RunSuite.spec(p, id), origin: .person, now: t0 + 401 + Double(n))
                    t.expectEqual(m.launcher.units.count, before + 1, "\(id): the person's is never held")
                }
                t.expectEqual(m.runs().last { $0.execution == "mine" }?.state, .failed, "tried, and not held")
                // What was broken is mended: nobody says so, and it lets go by itself.
                m.launcher.outcome = .launched
                for s in stride(from: 410.0, to: 5000, by: 20) {
                    LimitSuite.look(m, t0 + s)
                    if m.runs().contains(where: { $0.state == .launched }) { _ = m.run(t0 + s) }
                }
                t.expectEqual(try Store.open(p).read { try RetryDesk.brake($0) }.state, .closed)
                t.expectEqual(Set(m.wakes().map(\.state)), [.delivered], "\(m.said())")
            }
        },

        TestCase("E-Q3: two at once by the person's word: two run, the rest wait in their order, and one goes as one ends; no limit said is none") { t in
            WorkF.with(t) { p in
                let m = Machine(p)
                let command = RetryCommand(paths: p, environment: [:])
                t.expectEqual(RetryCommand.said(command, .person).cap(["--scope", "machine", "--max", "2"]).1, 0)
                t.expectEqual(RetryCommand.said(command, .agent("a run")).cap(["--scope", "machine", "--max", "9"]).1, 1, "an agent says nothing of it")
                for n in 1...10 { _ = m.executor.start(RunSuite.spec(p, "t\(n)"), origin: .person, now: t0 + Double(n)) }
                t.expectEqual(m.launcher.units.map(\.name), ["lampboard-task-t1", "lampboard-task-t2"])
                t.expectEqual(m.states().filter { $0 == "queued" }.count, 8)
                for n in 3...10 {
                    _ = m.run(t0 + 20 + Double(n) * 100)
                    m.executor.dispatchDue(now: t0 + 90 + Double(n) * 100, enabled: [])
                    t.expectEqual(m.launcher.units.last?.name, "lampboard-task-t\(n)", "in their order")
                }
                t.expectEqual(m.states().filter { $0 == "launched" }.count, 2)
                t.expectEqual(RetryCommand.said(command, .person).cap(["--scope", "machine", "--max", "none"]).1, 0)
                t.expectEqual(RetryCommand.said(command, .person).cap(["--scope", "machine"]).0, "machine: no limit")
                for bad in ["0", "-1", "1.5", "two"] { t.expectEqual(RetryCommand.said(command, .person).cap(["--scope", "machine", "--max", bad]).1, 64, bad) }
            }
        },

        TestCase("E-Q3, E-T15: fifty processes at once: no more than the cap are launched, and fifty taps on one failed run are one run") { t in
            WorkF.with(t) { p in
                let m = Machine(p)
                taskFailed(p, m)
                let taps = (0..<50).map { RetryChild.spawn(["retry", p.home, "\(t0.timeIntervalSince1970 + 60)", "-", "1", "k\($0)"]) }
                taps.forEach { $0.waitUntilExit() }
                t.expectEqual(m.runs().count, 2); t.expectEqual(RetryChild.launched(p), ["lampboard-task-t1 2"])
                let receipts = try Store.open(p).read { try $0.query("SELECT count(*) AS n FROM retryReceipts") }.first?["n"]?.int
                t.expectEqual(receipts, 1)
                t.expectEqual(taps.filter { $0.terminationStatus == 0 }.count, 50, "each is told its run")
            }
            WorkF.with(t) { p in
                try Store.open(p).write { try RetryDesk.set($0, "machine", .configured(3), by: "check") }
                let m = Machine(p)
                try RegistroSwitches(paths: p).setStopped(true)
                for n in 1...20 { _ = m.executor.start(RunSuite.spec(p, "q\(n)"), origin: .person, now: t0 + Double(n)) }
                try RegistroSwitches(paths: p).setStopped(false)
                let looks = (0..<50).map { _ in RetryChild.spawn(["look", p.home, "\(t0.timeIntervalSince1970 + 60)", "-", "1"]) }
                looks.forEach { $0.waitUntilExit() }
                t.expectEqual(RetryChild.launched(p).count, 3)
            }
        },

        TestCase("E-T15: the same key is the same answer; a key of something else, newer work, work that ended well and work that goes are refused with their reason") { t in
            WorkF.with(t) { p in
                let m = Machine(p)
                taskFailed(p, m)
                func ask(_ observed: String?, _ key: String?, _ s: Double, id: String = "t1") -> TaskExecutor.Retried { m.executor.retry(.init(execution: id, observed: observed, key: key), now: t0 + s) }
                guard case .started(let run, .launched) = ask("t1#1", "a", 10) else { return t.fail("not started") }
                t.expectEqual(run, "t1#2")
                t.expectEqual(ask("t1#1", "a", 11), .already(run: "t1#2"), "a second tap"); t.expectEqual(ask("t1#1", "b", 12), .already(run: "t1#2"), "another phone")
                t.expectEqual(ask("t1#2", "a", 13), .refused(RetryAsk.Refusal.keyUsed.words))
                t.expectEqual(ask("t1#2", "c", 14), .refused(RetryAsk.Refusal.stillGoing("t1#2").words))
                _ = m.run(t0 + 15, failure: WorkF.busy)
                t.expectEqual(ask("t1#1", "a", 16), .already(run: "t1#2"), "remembered after it ended")
                guard case .started(let third, _) = ask("t1#2", "d", 17) else { return t.fail("a new word, not started") }
                t.expectEqual(third, "t1#3")
                _ = m.run(t0 + 18)
                t.expectEqual(ask("t1#3", "e", 19), .refused(RetryAsk.Refusal.done.words))
                t.expectEqual(ask("t1#9", "f", 20), .refused(RetryAsk.Refusal.noSuchRun.words)); t.expectEqual(ask(nil, "g", 21, id: "none"), .refused(RetryAsk.Refusal.noSuchRun.words))
                t.expectEqual(m.runs().count, 3)
            }
        },

        // theirs: server/src/services/heartbeat/retries.test.ts › heartbeat retry module database wiring › binds retry-now to the requested issue and persists its actor before promotion
        TestCase("E-T14: what counts down goes now at the person's word, once, with what it carried; two taps are one run") { t in
            WorkF.with(t) { p in
                let m = machine(p)
                taskFailed(p, m, failure: WorkF.busy)
                t.expectEqual(m.states(), ["failed", "scheduled"])
                guard case .started("t1#2", .launched) = m.executor.retry(.init(execution: "t1", observed: "t1#1"), now: t0 + 6) else { return t.fail("not now") }
                t.expectEqual(m.executor.retry(.init(execution: "t1", observed: "t1#1"), now: t0 + 7), .already(run: "t1#2"))
                m.executor.dispatchDue(now: t0 + 60, enabled: [])
                t.expectEqual(m.launcher.units.count, 2); t.expectEqual(m.runs().count, 2)
            }
        },

        TestCase("E-T16: an agent may not; the role the person said may, three times a day of one task; the fourth is the person's, on one card; it is never the person") { t in
            WorkF.with(t) { p in
                WorkF.shop(p)
                let m = Machine(p)
                // The director's own run, from which it asks.
                _ = m.executor.start(RunSuite.spec(p, "boss"), origin: .auto, team: .init(project: "shop", role: "ceo"), now: t0)
                m.control.states["lampboard-task-boss"] = .active(invocation: nil)
                taskFailed(p, m, "t1", at: t0 + 10)
                func ask(_ s: Double, from: String? = "boss", key: String? = nil) -> TaskExecutor.Retried {
                    m.executor.retry(.init(execution: "t1", key: key, from: from, isAgent: true), now: t0 + s)
                }
                let project = TaskExecutor.project(m.executor.ledger.snapshot().tasks["t1"]!)
                t.expectEqual(project, "shop")
                t.expectEqual(ask(20), .refused(RetryAsk.Refusal.notGranted.words))
                t.expectEqual(RetryCommand.said(.init(paths: p, environment: [:]), .agent("a run")).retry(["--allow", "shop", "--role", "ceo"], executor: { m.executor }).1, 1, "nor gives it itself")
                t.expectEqual(RetryCommand.said(.init(paths: p, environment: [:]), .person).retry(["--allow", "shop", "--role", "ceo"], executor: { m.executor }).1, 0)
                t.expectEqual(ask(21, from: nil), .refused(RetryAsk.Refusal.notGranted.words), "an agent of no run"); t.expectEqual(ask(22, from: "t1"), .refused(RetryAsk.Refusal.notGranted.words), "a task of no team")
                for n in 1...3 {
                    guard case .started = ask(30 + Double(n) * 100, key: "k\(n)") else { return t.fail("\(n): \(ask(30 + Double(n) * 100, key: "k\(n)"))") }
                    t.expectEqual(ask(31 + Double(n) * 100, key: "k\(n)"), .already(run: "t1#\(n + 1)"), "asked twice is once")
                    let wake = m.wakes().last { $0.reason == WakeReason.retryFailedRun.rawValue }
                    t.expectEqual(wake?.actorKind, "role", "no wake of the person's")
                    _ = m.run(t0 + 35 + Double(n) * 100, failure: WorkF.busy)
                }
                t.expectEqual(ask(500), .refused(RetryAsk.Refusal.tooMany.words)); t.expectEqual(ask(600), .refused(RetryAsk.Refusal.tooMany.words))
                t.expectEqual(problems(m).filter { $0.item.identityKey == "executor:failed:t1" }.count, 1)
                guard case .started = m.executor.retry(.init(execution: "t1"), now: t0 + 700) else { return t.fail("the person may") }
                _ = m.run(t0 + 705, failure: WorkF.busy)
                guard case .started = ask(30 + 100 + 86_401) else { return t.fail("a day later, another") }
            }
        },

        TestCase("E-T16: which run an agent asks from is read from its cgroup, and from nothing it can write") { t in
            t.expectEqual(RetryCommand.execution("0::/user.slice/user@1000.service/app.slice/lampboard-task-shop-ceo-1.service\n"), "shop-ceo-1")
            t.expectNil(RetryCommand.execution("0::/user.slice/session-2.scope\n"))
        },

        // theirs: server/src/services/heartbeat/retries.test.ts › heartbeat retry module callbacks › leaves a %s cancellation race winner alone
        TestCase("E-X6: a cancel and a promotion at the same moment have one winner; a Stop whose process died before it asked the unit is asked again") { t in
            for n in 0..<20 {
                WorkF.with(t) { p in
                    let m = machine(p)
                    taskFailed(p, m, failure: WorkF.busy)
                    let a = m.executor
                    DispatchQueue.concurrentPerform(iterations: 2) { i in
                        if i == 0 { a.dispatchDue(now: t0 + 40, enabled: []) } else { _ = a.stop(id: "t1", RunSuite.stop(), now: { t0 + 40 }, patience: 0, nap: {}) }
                    }
                    let run = m.runs()[1]
                    t.expect(run.state == .cancelled && m.launcher.units.count == 1 || run.state == .stopping || run.state == .launched, "\(n): \(run.state) \(m.launcher.units.count)")
                    t.expect(!(run.state == .launched && run.stopRequestedAt != nil), "stopped, and going")
                }
            }
            WorkF.with(t) { p in
                let m = Machine(p)
                _ = m.executor.start(RunSuite.spec(p), origin: .person, now: t0)
                _ = m.executor.claim(id: "t1", run: 1, now: t0 + 1)
                // Written, and the process that wrote it is killed before systemctl.
                _ = try m.executor.ledger.transact(now: t0 + 2) { try TaskExecutor.askStop($0, "t1", RunSuite.stop()) }
                m.executor.dispatchDue(now: t0 + 10, enabled: [])
                t.expectEqual(m.control.stops, [], "its own time first")
                m.executor.dispatchDue(now: t0 + 90, enabled: [])
                t.expectEqual(m.control.stops, ["lampboard-task-t1"])
            }
        },

        TestCase("E-W14: a 529 on the run that carries an answer: the answer is not delivered, the retry has it; tried enough, the card says it has not been read") { t in
            WorkF.with(t) { p in
                let m = Machine(p)
                m.executor.brakes = Set(RetrySwitch.Brake.allCases)
                WorkF.switchOn(p)
                guard let item = ExecutorSuite.deferred(p, m.executor, answered: true) else { return t.fail("not deferred") }
                m.control.states["lampboard-task-t1"] = .inactive
                m.look(t0 + 100)
                t.expect(m.run(t0 + 101, failure: WorkF.busy)?.contains("the person answered: Pay it") == true, "told")
                t.expectEqual(m.said(), ["person_answered:\(item) queued"], "on its successor")
                t.expect(m.registro()[item]?.delivery.delivered != true, "not delivered yet")
                m.look(t0 + 131)
                t.expect(m.run(t0 + 132, failure: WorkF.busy)?.contains("the person answered: Pay it") == true, "told again")
                m.look(t0 + 192); _ = m.run(t0 + 193, failure: WorkF.busy)
                t.expectEqual(m.launcher.units.count, 4)
                t.expect(problems(m).contains { $0.item.detail?.contains("What you answered to \(item) has not been read yet.") == true }, "\(problems(m).map { $0.item.detail ?? "" })")
                for s in stride(from: 200.0, to: 2000, by: 100) { m.look(t0 + s) }
                t.expectEqual(m.launcher.units.count, 4, "and no more")
                guard case .started = m.executor.retry(.init(execution: "t1"), now: t0 + 2100) else { return t.fail("the person's") }
                t.expect(m.run(t0 + 2101)?.contains("the person answered: Pay it") == true, "the person's retry carries it")
            }
        },

        TestCase("off as it comes: nothing of all this starts anything by itself") { t in
            WorkF.with(t) { p in
                let m = Machine(p)
                for (n, failure) in [WorkF.busy, LimitSuite.quota(t0 + 100), LimitSuite.quota(nil)].enumerated() { taskFailed(p, m, "t\(n + 1)", at: t0 + Double(n) * 10, failure: failure) }
                for s in stride(from: 60.0, to: 90_000, by: 600) { m.executor.dispatchDue(now: t0 + s, enabled: ["shop"]) }
                t.expectEqual(m.launcher.units.count, 3); t.expectEqual(m.runs().count, 3)
            }
        },

        TestCase("killed -9 at every point of a retry's write, and a hundred times at random: one run, one receipt, and the second tap is told of it") { t in
            let points = ["begun", "firstStatement", "beforeCommit", "committed", "outboxBeforeAppend", "outboxHalfLine", "outboxAppended", "outboxForgotten", "launching", "launched"]
            var generator = SystemRandomNumberGenerator()
            var killed = 0
            let plan = points.flatMap { point in (1...3).map { (point, $0) } } + (0..<100).map { _ in (points.randomElement(using: &generator) ?? "begun", Int.random(in: 1...6, using: &generator)) }
            for (point, nth) in plan {
                WorkF.with(t) { p in
                    let m = Machine(p)
                    taskFailed(p, m)
                    let one = RetryChild.spawn(["retry", p.home, "\(t0.timeIntervalSince1970 + 60)", point, "\(nth)", "k"])
                    one.waitUntilExit()
                    if one.terminationReason == .uncaughtSignal { killed += 1 }
                    let two = RetryChild.spawn(["retry", p.home, "\(t0.timeIntervalSince1970 + 61)", "-", "1", "k"])
                    two.waitUntilExit()
                    t.expectEqual(two.terminationStatus, 0, "\(point) \(nth)")
                    let store = try Store.open(p)
                    try store.check()
                    let made = try store.read { try $0.query("SELECT (SELECT count(*) FROM runs) AS r, (SELECT count(*) FROM retryReceipts) AS k") }.first
                    t.expectEqual([made?["r"]?.int, made?["k"]?.int], [2, 1], "\(point) \(nth)")
                    t.expect(RetryChild.launched(p).count <= 1, "\(point) \(nth): \(RetryChild.launched(p))")
                }
            }
            t.expect(killed > 40, "killed \(killed)")
        },
    ])
}
