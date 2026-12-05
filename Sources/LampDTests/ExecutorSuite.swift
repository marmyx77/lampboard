import Foundation
import LampBoardCore
@testable import LampDKit
import TestKit

/// The full executor (§10, §13 steps 7–8): a task as a transient unit with its
/// row written first, never launched again after a timeout, held by its caps
/// with one item, deferred while it waits on the person; the round waking a
/// director only on a new digest, and nothing at all with `executor` off.
/// `systemd-run` is a fake: a recorder, or a small script run for real.
enum ExecutorSuite {

    static let t0 = Date(timeIntervalSince1970: 1_800_000_000)

    /// Records each unit, and what the runs' file held when it was asked.
    final class FakeLauncher: UnitLauncher {
        var units: [TransientUnit] = []
        var runsAtLaunch: [String] = []
        var outcome: LaunchOutcome = .launched
        var onLaunch: (TransientUnit) -> Void = { _ in }
        let runsPath: String
        init(paths: LampDPaths) { runsPath = paths.stateDirectory + "/task-runs.jsonl" }
        func launch(_ unit: TransientUnit) -> LaunchOutcome {
            units.append(unit)
            onLaunch(unit)
            runsAtLaunch.append((try? String(contentsOfFile: runsPath, encoding: .utf8)) ?? "")
            return outcome
        }
    }

    static func home() -> LampDPaths {
        let path = NSTemporaryDirectory() + "executor-\(UUID().uuidString)"
        try? FileManager.default.createDirectory(atPath: path + "/config", withIntermediateDirectories: true)
        try? FileManager.default.createDirectory(atPath: path + "/work/shop", withIntermediateDirectories: true)
        return LampDPaths(home: path, stateDirectory: path + "/state", configDirectory: path + "/config", runtimeDirectory: path + "/run")
    }

    static func folder(_ p: LampDPaths) -> String { p.home + "/work/shop" }

    /// The fake adapter: an executable the spec names. The fake process answers for it.
    static func adapter(_ p: LampDPaths) -> String {
        TaskRunnerSuite.script(in: p.home, "adapter", "exit 0")
    }

    static func spec(_ p: LampDPaths, id: String = "t1", instructions: String = "Tidy the notes.") -> TaskSpec {
        TaskSpec(id: id, adapter: .command, folder: folder(p), instructions: instructions, command: adapter(p))
    }

    static func executor(_ p: LampDPaths, _ launcher: UnitLauncher, windows: ExecutorCaps.Windows = .none) -> TaskExecutor {
        TaskExecutor(paths: p, launcher: launcher, selfPath: "/opt/lampd", windows: { _ in windows })
    }

    /// The command adapter's answer, as one line of JSON.
    static func answer(_ id: String, text: String = "Done.", cost: Double? = 0.01, tokens: Int = 30, cacheRead: Int = 0,
                       session: String = "ses_1", outcome: String = "pass", failure: String = "null") -> String {
        let escaped = text.replacingOccurrences(of: "\n", with: "\\n")
        return #"{"id":"\#(id)","outcome":"\#(outcome)","text":"\#(escaped)","session":"\#(session)","failure":\#(failure),"#
            + #""tokens":{"input":\#(tokens),"cacheWrite":0,"cacheRead":\#(cacheRead),"output":0,"calls":1},"products":[],"costUsd":\#(cost.map { "\($0)" } ?? "null")}"#
    }

    /// A deferred task, its question answered or not: its id and the item's.
    static func deferred(_ p: LampDPaths, _ ex: TaskExecutor, id: String = "t1", answered: Bool) -> String? {
        _ = ex.start(spec(p, id: id), origin: .person, now: t0)
        let asking = answer(id, text: "QUESTION FOR YOU: Pay the invoice \(id)?\nPROPOSAL: Pay it\nDEADLINE: 2027-01-01 10:00")
        ex.exec(id: id, run: 1, process: TaskRunnerSuite.FakeProcess(lines: [asking]), claude: nil, home: p.home, now: { t0 + 30 })
        guard let item = task(p, id)?.waitingOn.first else { return nil }
        if answered {
            try? RegistroStore(paths: p).append([RegistroEvent(at: t0 + 60, .answered(item: item, option: "proposal", text: nil, seq: nil, device: "phone"))])
        }
        return item
    }

    static func runs(_ p: LampDPaths, _ id: String) -> [TaskRunRecord] { TaskLedger(paths: p).snapshot().runs[id] ?? [] }
    static func task(_ p: LampDPaths, _ id: String) -> TaskRecord? { TaskLedger(paths: p).snapshot().tasks[id] }

    static func config(_ p: LampDPaths, _ json: String) {
        _ = FileManager.default.createFile(atPath: p.configFile, contents: Data(json.utf8))
    }

    static func shop(_ p: LampDPaths, adapter command: String, director: String = "ceo", adapterKind: String = "command", seeded: Bool = true) {
        TeamSuite.teams(p, #"{"shop":{"mode":"org","director":"\#(director)","account":"default","folder":"\#(folder(p))","adapter":"\#(adapterKind)","command":"\#(command)"}}"#)
        // As on a machine that had it: the first round lets what was already there (D262).
        if seeded { AgentGrants(paths: p).seed(now: t0) }
    }

    static let suite = TestSuite("lampd: the full executor", [

        TestCase("task start: the run's row is written before systemd-run; the unit is lampboard-task-<id>, collected, never restarted") { t in
            let p = home()
            let dir = p.home
            let systemdRun = TaskRunnerSuite.script(in: dir, "systemd-run",
                                                    #"echo "$@" >> "\#(dir)/calls"; cp "\#(p.stateDirectory)/task-runs.jsonl" "\#(dir)/runs-at-launch""#)
            let ex = executor(p, SystemdRunLauncher(tool: systemdRun))
            let out = ex.start(spec(p), origin: .person, now: t0)
            t.expectEqual(out, .launched(run: 1, unit: "lampboard-task-t1"))
            let seen = (try? String(contentsOfFile: dir + "/runs-at-launch", encoding: .utf8)) ?? ""
            t.expect(seen.contains(#""phase":"launching""#) && seen.contains(#""task":"t1""#), "the row was there before the launch: \(seen)")
            let call = (try? String(contentsOfFile: dir + "/calls", encoding: .utf8)) ?? ""
            for word in ["--user --unit lampboard-task-t1 --collect", "--property=Restart=no", "--property=RuntimeMaxSec=",
                         "--working-directory=\(folder(p))", "-- /opt/lampd task exec --id t1 --run 1"] {
                t.expect(call.contains(word), "systemd-run is given \(word): \(call)")
            }
            t.expectEqual(runs(p, "t1").last?.phase, .launched)
            // What the unit runs: the result, the run finished, the task done.
            let result = ex.exec(id: "t1", run: 1, process: TaskRunnerSuite.FakeProcess(lines: [answer("t1")]), claude: nil,
                                 home: p.home, now: { t0 + 30 })
            t.expectEqual(result?.outcome, .pass)
            t.expectEqual(runs(p, "t1").last?.phase, .finished)
            t.expectEqual(task(p, "t1")?.status, .done)
            t.expectNil(ex.exec(id: "t1", run: 1, process: TaskRunnerSuite.FakeProcess(lines: [answer("t1")]), claude: nil,
                                home: p.home), "a run is run once")
            t.expect(ex.listLines().first?.hasPrefix("t1  done  run 1 finished") == true, ex.listLines().joined())
        },

        TestCase("task start: a start that times out is never launched again; a run that never ended is lost, and stays so") { t in
            let p = home()
            let dir = p.home
            let slow = TaskRunnerSuite.script(in: dir, "systemd-run", #"echo x >> "\#(dir)/calls"; sleep 5"#)
            let ex = executor(p, SystemdRunLauncher(tool: slow, deadline: 0.5))
            t.expectEqual(ex.start(spec(p), origin: .auto, now: t0), .launchTimedOut)
            t.expectEqual(runs(p, "t1").last?.phase, .launchTimedOut)
            t.expectEqual(task(p, "t1")?.status, .unknown)
            guard case .refused(let why) = ex.start(spec(p), origin: .auto, now: t0 + 60) else { return t.fail("started again") }
            t.expect(why.contains("never started again by itself"), why)
            let calls = ((try? String(contentsOfFile: dir + "/calls", encoding: .utf8)) ?? "").split(separator: "\n")
            t.expectEqual(calls.count, 1, "systemd-run was asked once")

            // Launched, then silent past its deadline: lost, never relaunched.
            let fake = FakeLauncher(paths: p)
            let other = executor(p, fake)
            t.expectEqual(other.start(spec(p, id: "t2"), origin: .auto, now: t0), .launched(run: 1, unit: "lampboard-task-t2"))
            t.expect(other.reap(now: t0 + 60).isEmpty, "not yet")
            t.expectEqual(other.reap(now: t0 + TaskRunner.defaultDeadline + TaskExecutor.lostAfter + 1), ["t1", "t2"], "the one that never answered is given up too")
            t.expectEqual(runs(p, "t2").last?.phase, .lost)
            if case .launched = other.start(spec(p, id: "t2"), origin: .auto, now: t0 + 9000) { t.fail("a lost run started again") }
            t.expectEqual(fake.units.count, 1)
            // The person may: resume starts it.
            t.expectEqual(other.resume(id: "t2", now: t0 + 9100), .launched(run: 2, unit: "lampboard-task-t2"))
        },

        TestCase("caps: past its cap, the task is suspended with one blocked item; automatic runs past theirs, one quota item") { t in
            let p = home()
            let fake = FakeLauncher(paths: p)
            let ex = executor(p, fake)
            // Per task: 5% of the five-hour window is ~2.82 $; this run spent 5 $.
            _ = ex.start(spec(p), origin: .person, now: t0)
            ex.exec(id: "t1", run: 1, process: TaskRunnerSuite.FakeProcess(lines: [answer("t1", cost: 5)]), claude: nil,
                    home: p.home, now: { t0 + 30 })
            t.expectEqual(task(p, "t1")?.status, .suspended, "a run past its cap suspends the task")
            let state = RegistroStore(paths: p).state()
            let capped = state.all.filter { $0.item.identityKey == "shop:task-cap:t1" }
            t.expectEqual(capped.count, 1, "one item says so")
            t.expectEqual(capped.first?.item.kind, .blocked)
            t.expectEqual(capped.first?.item.waiting, .budget)
            t.expect(capped.first?.item.detail?.contains("past one task's cap") == true, capped.first?.item.detail ?? "")
            if case .launched = ex.start(spec(p), origin: .person, now: t0 + 60) { t.fail("a suspended task started again by itself") }

            // Cumulative: an account without a five-hour window, 20% of the week ≈ 118 $.
            let weekly = executor(p, fake, windows: .read(session: nil, week: .init(percent: 30, resetsAt: nil)))
            _ = weekly.start(spec(p, id: "a1"), origin: .auto, now: t0)
            weekly.exec(id: "a1", run: 1, process: TaskRunnerSuite.FakeProcess(lines: [answer("a1", cost: 2.5, tokens: 100)]),
                        claude: nil, home: p.home, now: { t0 + 10 })
            // Pretend more spending: fifty automatic runs at 2.5 $ each.
            var rows: [TaskRunRecord] = []
            for i in 2...50 {
                rows.append(TaskRunRecord(task: "a1", run: i, unit: "lampboard-task-a1", phase: .finished, at: t0 + Double(i),
                                          account: TaskExecutor.accountKey(spec(p)), outcome: .pass, costUsd: 2.5))
            }
            try? TaskLedger(paths: p).write(runs: rows)
            let launchesBefore = fake.units.count
            guard case .parked(_, let reason) = weekly.start(spec(p, id: "a2"), origin: .auto, now: t0 + 100) else { return t.fail("not held") }
            t.expect(reason.contains("past their cap of 20% of the week"), reason)
            _ = weekly.start(spec(p, id: "a3"), origin: .auto, now: t0 + 200)
            t.expectEqual(fake.units.count, launchesBefore, "nothing launched past the cap")
            let quota = RegistroStore(paths: p).state().all.filter { $0.item.kind == .quotaExhausted }
            t.expectEqual(quota.count, 1, "one item per account")
            t.expectEqual(quota.first?.count, 2, "said again, counted, not repeated")
            t.expectEqual(task(p, "a2")?.status, .suspended)
            // The person's own start is not an automatic run.
            t.expectEqual(weekly.start(spec(p, id: "m1"), origin: .person, now: t0 + 300), .launched(run: 1, unit: "lampboard-task-m1"))
            // A window read at 80% holds even the person's, until its reset.
            let full = executor(p, fake, windows: .read(session: .init(percent: 85, resetsAt: t0 + 3600), week: nil))
            guard case .parked(_, let why) = full.start(spec(p, id: "m2"), origin: .person, now: t0 + 400) else { return t.fail("not held at 85%") }
            t.expect(why.contains("five-hour window is at 85%"), why)
        },

        TestCase("caps: the defaults are Q7's mapping, configurable, and an account with a five-hour window counts five hours") { t in
            let s = ExecutorCaps.Settings()
            let task = ExecutorCaps.taskBudget(s)
            t.expect(abs(task.usd - 2.82) < 0.01, "5% of the five-hour window: \(task.usd) $")
            t.expectEqual(task.tokens, 786_729)
            let five = ExecutorCaps.cumulative(s, .read(session: .init(percent: 3, resetsAt: nil), week: nil))
            t.expectEqual(five.map(\.span), [ExecutorCaps.session])
            t.expectEqual(ExecutorCaps.cumulative(s, .unknown).count, 2, "windows unknown: both caps")
            let (read, refused) = ExecutorCaps.Settings.read(["taskSessionPercent": 10, "autoWeekPercent": "a lot"])
            t.expectEqual(read.taskSessionPercent, 10)
            t.expectEqual(refused, ["caps.autoWeekPercent"])
            let p = home()
            config(p, #"{"executor":true,"teams":["shop"],"caps":{"taskSessionPercent":2}}"#)
            let loaded = LampDConfig.load(p.configFile)
            t.expectEqual(loaded.config.teams, ["shop"])
            t.expectEqual(loaded.config.caps.taskSessionPercent, 2)
            t.expectNil(loaded.problem)
        },

        TestCase("defer: a task that asks the person ends its process and waits; task resume starts it on its session, with the answer") { t in
            let p = home()
            let fake = FakeLauncher(paths: p)
            let ex = executor(p, fake)
            _ = ex.start(spec(p), origin: .person, now: t0)
            let asking = answer("t1", text: "QUESTION FOR YOU: Pay the invoice?\nPROPOSAL: Pay it\nDEADLINE: 2027-01-01 10:00")
            ex.exec(id: "t1", run: 1, process: TaskRunnerSuite.FakeProcess(lines: [asking]), claude: nil, home: p.home, now: { t0 + 30 })
            guard let waiting = task(p, "t1"), waiting.status == .deferred, let item = waiting.waitingOn.first else {
                return t.fail("not deferred: \(String(describing: task(p, "t1")))")
            }
            t.expectEqual(RegistroStore(paths: p).state()[item]?.item.kind, .question)
            try? RegistroStore(paths: p).append([RegistroEvent(at: t0 + 60, .answered(item: item, option: "proposal", text: nil, seq: nil, device: "phone"))])
            t.expectEqual(ex.resume(id: "t1", now: t0 + 90), .launched(run: 2, unit: "lampboard-task-t1"))
            let given = ran(p, ex, "t1", 2)
            t.expectEqual(given?.session, "ses_1", "on its last session")
            t.expect(given?.instructions.contains("Pay the invoice? → the person answered: Pay it") == true, given?.instructions ?? "")
            t.expect(task(p, "t1")?.spec.instructions == "Tidy the notes.", "the task keeps its own words")
        },

        TestCase("caps by cost: a cheap model's millions of cached tokens at a few cents pass; with no cost said, the tokens hold it") { t in
            let p = home()
            let ex = executor(p, FakeLauncher(paths: p))
            // The real DeepSeek run of 28/11: 2.5M tokens, mostly read from the cache, for 0.06 $.
            _ = ex.start(spec(p, id: "cheap"), origin: .person, now: t0)
            ex.exec(id: "cheap", run: 1, process: TaskRunnerSuite.FakeProcess(lines: [answer("cheap", cost: 0.06, tokens: 164_625, cacheRead: 2_344_704)]),
                    claude: nil, home: p.home, now: { t0 + 30 })
            t.expectEqual(task(p, "cheap")?.status, .done, "held by its dollars alone: 0.06 $ is under the cap")
            t.expectNil(task(p, "cheap")?.spec.tokenBudget, "no token budget imposed on a run that says its cost")
            // As many tokens with no cost said, none from the cache: the tokens are the fallback
            // (the cache read is apart from the headline, row 37).
            _ = ex.start(spec(p, id: "silent"), origin: .person, now: t0)
            ex.exec(id: "silent", run: 1, process: TaskRunnerSuite.FakeProcess(lines: [answer("silent", cost: nil, tokens: 2_509_329)]),
                    claude: nil, home: p.home, now: { t0 + 30 })
            t.expectEqual(task(p, "silent")?.status, .suspended, "no cost known: past the tokens' share, suspended")
            t.expect(task(p, "silent")?.reason?.contains("said no cost") == true, task(p, "silent")?.reason ?? "")
            // Cumulative: dollars where said; the cheap run's tokens do not count.
            let many = (1...40).map { TaskRunRecord(task: "cheap", run: $0 + 1, unit: "lampboard-task-cheap", phase: .finished, at: t0 + Double($0),
                                                    account: TaskExecutor.accountKey(spec(p)), outcome: .pass,
                                                    tokens: TaskTokens(cacheRead: 2_500_000), costUsd: 0.06) }
            let auto = TaskRecord(id: "cheap", spec: spec(p, id: "cheap"), origin: .auto, status: .done, at: t0)
            try? TaskLedger(paths: p).write(tasks: [auto], runs: many)
            t.expectEqual(ex.start(spec(p, id: "next"), origin: .auto, now: t0 + 100), .launched(run: 1, unit: "lampboard-task-next"),
                          "100M cached tokens at 2.40 $ are far under 20% of the week")
        },

        TestCase("loginRequired: the task is held and the person gets one only-you item per account") { t in
            let p = home()
            let ex = executor(p, FakeLauncher(paths: p))
            let signedOut = #"{"category":"loginRequired","detail":"the key is missing: put it in place","resetsAt":null}"#
            for id in ["l1", "l2"] {
                _ = ex.start(spec(p, id: id), origin: .person, now: t0)
                ex.exec(id: id, run: 1, process: TaskRunnerSuite.FakeProcess(lines: [answer(id, outcome: "fail", failure: signedOut)]),
                        claude: nil, home: p.home, now: { t0 + 30 })
                t.expectEqual(task(p, id)?.status, .suspended)
            }
            let items = RegistroStore(paths: p).state().all.filter { $0.item.kind == .onlyYou }
            t.expectEqual(items.count, 1, "one item for the account")
            t.expectEqual(items.first?.count, 2)
            t.expect(items.first?.item.detail?.contains("the key is missing") == true, items.first?.item.detail ?? "")
        },

        TestCase("defer: the round resumes a task once every answer is in, once; the courier never carries the same answer") { t in
            let p = home()
            config(p, #"{"executor":true}"#)
            let fake = FakeLauncher(paths: p)
            let ex = executor(p, fake)
            let round = RegistroRound(paths: p, waker: TeamWaker(paths: p, executor: ex))
            guard let item = deferred(p, ex, answered: false) else { return t.fail("not deferred") }
            _ = try? round.run(now: t0 + 50)
            t.expectEqual(fake.units.count, 1, "not answered yet: it waits")
            try? RegistroStore(paths: p).append([RegistroEvent(at: t0 + 60, .answered(item: item, option: "proposal", text: nil, seq: nil, device: "phone"))])
            _ = try? round.run(now: t0 + 120)
            t.expectEqual(fake.units.count, 2, "answered: resumed by the round")
            t.expectEqual(RegistroStore(paths: p).state()[item]?.delivery.delivered, false, "a launch is not a delivery")
            let given = ran(p, ex, "t1", 2, at: t0 + 130)
            t.expectEqual(given?.session, "ses_1")
            t.expect(given?.instructions.contains("the person answered: Pay it") == true, given?.instructions ?? "")
            let state = RegistroStore(paths: p).state()
            t.expectEqual(state[item]?.delivery.delivered, true, "the resume carried it")
            t.expect(AnswerCourier.due(state, now: t0 + 130).isEmpty, "the courier has nothing left to send")
            _ = try? round.run(now: t0 + 240)
            t.expectEqual(fake.units.count, 2, "once")
            // The other road: an answer the courier delivered to a live session.
            let q = home()
            config(q, #"{"executor":true}"#)
            let other = FakeLauncher(paths: q)
            let qx = executor(q, other)
            guard let delivered = deferred(q, qx, answered: true) else { return t.fail("not deferred") }
            try? RegistroStore(paths: q).append([RegistroEvent(at: t0 + 70, .delivery(item: delivered, session: "ses_1", outcome: .delivered, detail: nil))])
            _ = try? RegistroRound(paths: q, waker: TeamWaker(paths: q, executor: qx)).run(now: t0 + 120)
            t.expectEqual(other.units.count, 1, "the live session has the answer: no resume")
            t.expectEqual(task(q, "t1")?.status, .deferred)
        },

        TestCase("defer: a project's own STOP holds the resume of its answered task; resumed, it starts") { t in
            let p = home()
            config(p, #"{"executor":true}"#)
            let fake = FakeLauncher(paths: p)
            let ex = executor(p, fake)
            let round = RegistroRound(paths: p, waker: TeamWaker(paths: p, executor: ex))
            guard let item = deferred(p, ex, answered: true) else { return t.fail("not deferred") }
            t.expectEqual(RegistroStore(paths: p).state()[item]?.item.owner.project, "shop")
            try? RegistroSwitches(paths: p).setStopped(project: "shop", true)
            _ = try? round.run(now: t0 + 120)
            t.expectEqual(fake.units.count, 1, "shop is stopped: its task is not started again")
            t.expectEqual(task(p, "t1")?.status, .deferred, "its answers wait, and are nobody's run")
            try? RegistroSwitches(paths: p).setStopped(project: "shop", false)
            _ = try? round.run(now: t0 + 240)
            t.expectEqual(fake.units.count, 2, "resumed")
        },

        TestCase("defer: with two questions, one answered is not enough; with the executor off nothing resumes") { t in
            let p = home()
            config(p, #"{"executor":true}"#)
            let fake = FakeLauncher(paths: p)
            let ex = executor(p, fake)
            _ = ex.start(spec(p), origin: .person, now: t0)
            let two = answer("t1", text: "QUESTION FOR YOU: Pay the invoice?\nPROPOSAL: Pay it\nDEADLINE: 2027-01-01 10:00\nPROBLEM: none")
            ex.exec(id: "t1", run: 1, process: TaskRunnerSuite.FakeProcess(lines: [two]), claude: nil, home: p.home, now: { t0 + 30 })
            guard let first = task(p, "t1")?.waitingOn.first else { return t.fail("not deferred") }
            // A second item it waits on, written by hand.
            let extra = RegistroItem(id: "x2", kind: .question, title: "Which bank?", owner: ItemOwner(project: "shop"), account: "default",
                                     author: "agent", source: ItemSource(text: "Which bank?", via: "block"), createdAt: t0 + 30)
            var waiting = task(p, "t1")!
            waiting.waitingOn = [first, "x2"]
            try? RegistroStore(paths: p).append([RegistroEvent(at: t0 + 30, .created(extra)),
                                                 RegistroEvent(at: t0 + 60, .answered(item: first, option: "proposal", text: nil, seq: nil, device: "phone"))])
            try? TaskLedger(paths: p).write(tasks: [waiting])
            let round = RegistroRound(paths: p, waker: TeamWaker(paths: p, executor: ex))
            _ = try? round.run(now: t0 + 120)
            t.expectEqual(fake.units.count, 1, "one answer of two: it waits")
            config(p, #"{"executor":false}"#)
            try? RegistroStore(paths: p).append([RegistroEvent(at: t0 + 130, .answered(item: "x2", option: nil, text: "The usual one", seq: nil, device: "phone"))])
            _ = try? round.run(now: t0 + 240)
            t.expectEqual(fake.units.count, 1, "executor off: nothing resumes")
            config(p, #"{"executor":true}"#)
            _ = try? round.run(now: t0 + 360)
            t.expectEqual(fake.units.count, 2, "both answered, executor on: resumed")
        },
        TestCase("defer: a director's deferred wake is not resumed by the round; its next wake, with the answer in its digest, ends it") { t in
            let p = home()
            config(p, #"{"executor":true,"teams":["shop"]}"#)
            shop(p, adapter: adapter(p))
            let fake = FakeLauncher(paths: p)
            let ex = executor(p, fake)
            let wake = TaskSpec(id: "shop-ceo-1", adapter: .command, folder: folder(p), instructions: "digest", command: adapter(p))
            _ = ex.start(wake, origin: .auto, team: .init(project: "shop", role: "ceo"), now: t0)
            let asking = answer("shop-ceo-1", text: "QUESTION FOR YOU: Sign the lease?\nPROPOSAL: Sign it\nDEADLINE: 2027-01-01 10:00")
            ex.exec(id: "shop-ceo-1", run: 1, process: TaskRunnerSuite.FakeProcess(lines: [asking]), claude: nil, home: p.home, now: { t0 + 30 })
            guard let item = task(p, "shop-ceo-1")?.waitingOn.first else { return t.fail("not deferred") }
            try? RegistroStore(paths: p).append([RegistroEvent(at: t0 + 60, .answered(item: item, option: "proposal", text: nil, seq: nil, device: "phone"))])
            let round = RegistroRound(paths: p, waker: TeamWaker(paths: p, executor: ex))
            // The person's answer starts its wake at once (D329): the run reads it, and the round after resumes nothing.
            _ = try? round.run(now: t0 + 200)
            guard let next = TaskLedger(paths: p).snapshot().all.last, next.id != "shop-ceo-1" else { return t.fail("no new wake") }
            let given = ran(p, ex, next.id, 1, at: t0 + 210)
            _ = try? round.run(now: t0 + 320)
            t.expectEqual(fake.units.count, 2, "one new wake, no resume beside it")
            t.expect(given?.instructions.contains("The person answered: Sign the lease?") == true, given?.instructions ?? "")
            t.expectEqual(given?.session, "ses_1", "on the director's session")
            t.expectEqual(task(p, "shop-ceo-1")?.status, .done)
        },

        TestCase("round: with the executor on, a director is woken on a new digest only, and the brake skips the same digest") { t in
            let p = home()
            config(p, #"{"executor":true,"teams":["shop"]}"#)
            shop(p, adapter: adapter(p))
            TeamSuite.write(p, ["new", "--kind", "question", "--project", "shop", "--role", "qa", "--title", "Which staging?", "--id", "b1"], at: t0 - 10)
            let fake = FakeLauncher(paths: p)
            let round = RegistroRound(paths: p, waker: TeamWaker(paths: p, executor: executor(p, fake)))
            _ = try? round.run(now: t0)
            t.expectEqual(fake.units.count, 0, "gathered first")
            _ = try? round.run(now: t0 + 120)
            t.expectEqual(fake.units.count, 1, "then woken")
            guard let id = TaskLedger(paths: p).snapshot().all.last?.id, let woken = task(p, id) else { return t.fail("no task") }
            t.expectEqual(woken.team, TaskRecord.TeamRef(project: "shop", role: "ceo"))
            t.expectEqual(woken.origin, .auto)
            t.expect(fake.units.first?.command.suffix(5) == ["exec", "--id", id, "--run", "1"], "\(fake.units)")
            let given = ran(p, ex(p, fake), id, 1, text: "Looked at it.", at: t0 + 150)
            t.expect(given?.instructions.contains("- b1 qa: Which staging? [question]") == true, given?.instructions ?? "")
            t.expect(given?.instructions.contains("(item_blocked)") == true, "and why it was woken")
            t.expectNil(WakeDesk(paths: p).ledgers()["shop/ceo"]?.running, "ended")
            _ = try? round.run(now: t0 + 240)
            _ = try? round.run(now: t0 + 360)
            t.expectEqual(fake.units.count, 1, "what was read wakes nobody again")
            // Something new of class: woken again.
            TeamSuite.write(p, ["new", "--kind", "question", "--project", "shop", "--role", "qa", "--title", "Which logo?", "--id", "b2"], at: t0 + 400)
            _ = try? round.run(now: t0 + 480)
            _ = try? round.run(now: t0 + 600)
            t.expectEqual(fake.units.count, 2, "a new digest wakes it")
            // The director's word on an item: a note, and the item leaves its digest.
            guard let second = TaskLedger(paths: p).snapshot().all.last?.id else { return t.fail("no second task") }
            ex(p, fake).exec(id: second, run: 1, process: TaskRunnerSuite.FakeProcess(lines: [answer(second, text: "NOTE b1: use the second staging.\nDone.")]),
                             claude: nil, home: p.home, now: { t0 + 620 })
            t.expectEqual(RegistroStore(paths: p).state()["b1"]?.directorNote, "use the second staging.")
        },

        TestCase("round: with the executor off, or the project not in teams, nothing is woken and nothing is written") { t in
            for json in [#"{"executor":false,"teams":["shop"]}"#, #"{"executor":true}"#, #"{"executor":true,"teams":["blog"]}"#] {
                let p = home()
                config(p, json)
                shop(p, adapter: adapter(p))
                TeamSuite.write(p, ["new", "--kind", "question", "--project", "shop", "--role", "qa", "--title", "Which staging?", "--id", "b1"], at: t0 - 10)
                let fake = FakeLauncher(paths: p)
                let round = RegistroRound(paths: p, waker: TeamWaker(paths: p, executor: executor(p, fake)))
                for i in 0..<4 { _ = try? round.run(now: t0 + Double(i) * 120) }
                t.expectEqual(fake.units.count, 0, json)
                t.expect(!FileManager.default.fileExists(atPath: p.stateDirectory + "/tasks.jsonl"), "no task written: \(json)")
                t.expect(!FileManager.default.fileExists(atPath: p.stateDirectory + "/team-wakes.json") && WakeDesk(paths: p).ledgers().isEmpty, "no wake asked: \(json)")
            }
        },

        TestCase("round: the invariant sees the executor's live runs; an absence is one problem, closed when it goes") { t in
            let p = home()
            config(p, #"{"executor":true,"teams":["shop"]}"#)
            shop(p, adapter: adapter(p))
            TeamSuite.write(p, ["new", "--kind", "problem", "--project", "shop", "--role", "qa", "--title", "Flaky test", "--id", "p1"], at: t0 - 600)
            let fake = FakeLauncher(paths: p)
            let ex = executor(p, fake)
            let round = RegistroRound(paths: p, waker: TeamWaker(paths: p, executor: ex))
            _ = try? round.run(now: t0)
            let absent = { RegistroStore(paths: p).state().all.first { $0.item.identityKey == "shop:absence" } }
            t.expectEqual(absent()?.isOpen, true, "nothing runs for qa: an absence")
            // qa runs now: the same item, no second one.
            _ = ex.start(TaskSpec(id: "qa-1", adapter: .command, folder: folder(p), instructions: "Fix it.", command: adapter(p)),
                         origin: .auto, team: .init(project: "shop", role: "qa"), now: t0 + 60)
            _ = try? round.run(now: t0 + 120)
            // theirs: server/src/services/recovery/assigned-work-invariant.ts#AssignedWorkFacts at dadbc495 (activeRuns: «for this task»): another item's run is no path of this one.
            t.expectEqual(absent()?.isOpen, true, "its run is of something else (E-R1)")
            _ = try? Store.open(p).write { try $0.query("UPDATE executions SET item = 'p1' WHERE id = 'qa-1'") }
            // Its exec claimed it: one only launched would be given up by now.
            if var began = runs(p, "qa-1").last {
                (began.phase, began.at) = (.started, t0 + 121)
                try? ex.ledger.write(runs: [began])
            }
            _ = try? round.run(now: t0 + 240)
            t.expectEqual(RegistroStore(paths: p).state().all.filter { $0.item.identityKey == "shop:absence" }.count, 1)
            t.expectEqual(absent()?.isOpen, false, "a live run: the absence passes and closes")
        },

        TestCase("round: a director's session rotates between wakes from its handoff, and the chain is relinked") { t in
            let p = home()
            config(p, #"{"executor":true,"teams":["shop"]}"#)
            shop(p, adapter: "", adapterKind: "claude")
            let old = "d1e2f3a4-1111-4aaa-8bbb-000000000001"
            let dir = p.claudeDirectory + "/projects/-work-shop"
            try? FileManager.default.createDirectory(atPath: dir, withIntermediateDirectories: true)
            let lines = [
                #"{"type":"user","uuid":"u1","timestamp":"2027-01-15T08:00:00Z","cwd":"/work/shop","origin":{"kind":"human"},"message":{"role":"user","content":"Review the board."}}"#,
                #"{"type":"assistant","uuid":"a1","timestamp":"2027-01-15T08:01:00Z","cwd":"/work/shop","message":{"id":"m1","role":"assistant","stop_reason":"end_turn","content":[{"type":"text","text":"Reviewed: two blocked."}],"usage":{"input_tokens":10,"cache_read_input_tokens":160000,"output_tokens":5}}}"#,
            ]
            _ = FileManager.default.createFile(atPath: "\(dir)/\(old).jsonl", contents: Data((lines.joined(separator: "\n") + "\n").utf8))
            // The director's last wake ran on that session.
            let earlier = TaskSpec(id: "shop-ceo-0", adapter: .claude, folder: folder(p), instructions: "x")
            try? TaskLedger(paths: p).write(
                tasks: [TaskRecord(id: "shop-ceo-0", spec: earlier, origin: .auto, team: .init(project: "shop", role: "ceo"), status: .done, at: t0 - 900)],
                runs: [TaskRunRecord(task: "shop-ceo-0", run: 1, unit: "lampboard-task-shop-ceo-0", phase: .finished, at: t0 - 900,
                                     account: "claude:default", outcome: .pass, session: old)])
            TeamSuite.write(p, ["new", "--kind", "question", "--project", "shop", "--role", "qa", "--title", "Which staging?", "--id", "b1"], at: t0 - 10)
            let fake = FakeLauncher(paths: p)
            let round = RegistroRound(paths: p, waker: TeamWaker(paths: p, executor: executor(p, fake)))
            _ = try? round.run(now: t0)
            _ = try? round.run(now: t0 + 120)
            guard let id = TaskLedger(paths: p).snapshot().all.last?.id, let woken = task(p, id), id != "shop-ceo-0" else { return t.fail("not woken") }
            t.expectEqual(woken.spec.session, nil)
            let process = TaskRunnerSuite.FakeProcess(lines: TaskRunnerSuite.stream)
            ex(p, fake).exec(id: id, run: 1, process: process, claude: "/bin/true", home: p.home, now: { t0 + 150 })
            let said = process.invocations.last.map { String(decoding: $0.input, as: UTF8.self) } ?? ""
            t.expect(process.invocations.last?.arguments.contains("--resume") == false, "a fresh session: the context was past 150k")
            t.expectEqual(task(p, id)?.rotatedFrom, old)
            t.expect(said.contains("What is left of your conversation before") && said.contains("Reviewed: two blocked"), said)
            let relinked = RegistroStore(paths: p).state()["b1"]
            t.expect(relinked != nil, "the item is there")
            let file = (try? String(contentsOfFile: p.registroFile, encoding: .utf8)) ?? ""
            t.expect(file.contains(#""from":"\#(old)""#) && file.contains(#""to":"s-7""#), "the chain of ids is written")
        },

        TestCase("E-E26: a director whose last wake ended at its turn limit wakes fresh, from the handoff of the session it left; one that lost its connection goes on") { t in
            for (code, fresh) in [(RunErrorClass.maxTurns, true), (.connection, false)] {
                let p = home()
                config(p, #"{"executor":true,"teams":["shop"]}"#)
                shop(p, adapter: "", adapterKind: "claude")
                let old = "d1e2f3a4-1111-4aaa-8bbb-000000000001"
                let dir = p.claudeDirectory + "/projects/-work-shop"
                try? FileManager.default.createDirectory(atPath: dir, withIntermediateDirectories: true)
                let lines = [
                    #"{"type":"user","uuid":"u1","timestamp":"2027-01-15T08:00:00Z","cwd":"/work/shop","origin":{"kind":"human"},"message":{"role":"user","content":"Review the board."}}"#,
                    #"{"type":"assistant","uuid":"a1","timestamp":"2027-01-15T08:01:00Z","cwd":"/work/shop","message":{"id":"m1","role":"assistant","stop_reason":"end_turn","content":[{"type":"text","text":"Reviewed: two blocked."}],"usage":{"input_tokens":10,"cache_read_input_tokens":1000,"output_tokens":5}}}"#,
                ]
                _ = FileManager.default.createFile(atPath: "\(dir)/\(old).jsonl", contents: Data((lines.joined(separator: "\n") + "\n").utf8))
                let earlier = TaskSpec(id: "shop-ceo-0", adapter: .claude, folder: folder(p), instructions: "x")
                try? TaskLedger(paths: p).write(
                    tasks: [TaskRecord(id: "shop-ceo-0", spec: earlier, origin: .auto, team: .init(project: "shop", role: "ceo"), status: .failed, at: t0 - 900)],
                    runs: [TaskRunRecord(task: "shop-ceo-0", run: 1, unit: "lampboard-task-shop-ceo-0", phase: .finished, at: t0 - 900,
                                         account: "claude:default", outcome: .fail, failure: TaskFailure(code: code, detail: "x"), session: old,
                                         evidence: fresh ? RunEvidence(droppedSession: old) : nil)])
                TeamSuite.write(p, ["new", "--kind", "question", "--project", "shop", "--role", "qa", "--title", "Which staging?", "--id", "b1"], at: t0 - 10)
                let round = RegistroRound(paths: p, waker: TeamWaker(paths: p, executor: executor(p, FakeLauncher(paths: p))))
                _ = try? round.run(now: t0)
                _ = try? round.run(now: t0 + 120)
                // What it starts on is read when it starts.
                guard let id = TaskLedger(paths: p).snapshot().all.last?.id, id != "shop-ceo-0", let woken = executor(p, FakeLauncher(paths: p)).claim(id: id, run: 1, now: t0 + 121)?.1 else { t.fail("not woken"); continue }
                t.expectEqual(woken.spec.session, fresh ? nil : old, code.rawValue)
                t.expectEqual(woken.rotatedFrom, fresh ? old : nil, code.rawValue)
                t.expectEqual(woken.spec.instructions.contains("What is left of your conversation before") && woken.spec.instructions.contains("Reviewed: two blocked"), fresh, code.rawValue)
            }
        },
    ])

    /// A run run by the fake adapter: the spec it was given.
    static func ran(_ p: LampDPaths, _ ex: TaskExecutor, _ id: String, _ n: Int, text: String = "Done.", at: Date = t0 + 100) -> TaskSpec? {
        let process = TaskRunnerSuite.FakeProcess(lines: [answer(id, text: text)])
        ex.exec(id: id, run: n, process: process, claude: nil, home: p.home, now: { at })
        return process.invocations.last.flatMap { try? TaskContract.decoder.decode(TaskSpec.self, from: $0.input) }
    }

    static func ex(_ p: LampDPaths, _ launcher: UnitLauncher) -> TaskExecutor { executor(p, launcher) }
}
