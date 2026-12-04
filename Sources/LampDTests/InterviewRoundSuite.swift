import Foundation
@testable import LampBoardCore
@testable import LampDKit
import TestKit
#if canImport(Glibc)
import Glibc
#endif

/// The runs of a project's first conversation (J2): written by the Mac's link, which is an ssh
/// command often with no XDG_RUNTIME_DIR, and started by lampd's service, its executor on or off.
enum InterviewRoundSuite {

    static let t0 = InterviewLinkSuite.t0

    /// The Mac's link as ssh starts it: no XDG_RUNTIME_DIR, and a `systemd-run` that cannot reach
    /// the user's systemd from there, and says so, as the real one does.
    static func overSSH(_ p: LampDPaths) -> [String: String] {
        let bin = p.home + "/bin", tool = bin + "/systemd-run"
        try? FileManager.default.createDirectory(atPath: bin, withIntermediateDirectories: true)
        let script = """
        #!/bin/sh
        echo "$*" >> "\(p.home)/asked-from-link.log"
        [ -n "$XDG_RUNTIME_DIR" ] || { echo "Failed to connect to bus: No medium found" >&2; exit 1; }
        exit 0
        """
        _ = FileManager.default.createFile(atPath: tool, contents: Data(script.utf8))
        chmod(tool, 0o755)
        return ["LAMPBOARD_HOME": p.home, "HOME": p.home, "PATH": bin + ":/usr/bin:/bin", "LAMPD_SYSTEMD_RUN": tool]
    }

    /// What the link's own process asked of systemd.
    static func askedFromLink(_ p: LampDPaths) -> [String] {
        ((try? String(contentsOfFile: p.home + "/asked-from-link.log", encoding: .utf8)) ?? "").split(separator: "\n").map(String.init)
    }

    static func link(_ p: LampDPaths, _ env: [String: String]) -> InterviewLink { InterviewLink(paths: p, asker: .person, environment: env, now: { t0 }) }
    static func act(_ p: LampDPaths, _ env: [String: String], _ a: InterviewAction) -> InterviewAnswer { link(p, env).act(InterviewAsk(ask: "q", action: a)) }
    static func runs(_ p: LampDPaths, _ task: String) -> [Engine.Run] {
        ((try? Store.open(p).read { try $0.all(Engine.Run.self, where: "execution = ?", [.text(task)], order: "n") }) ?? nil) ?? []
    }
    /// lampd's service, at its look: its own executor, its own systemd.
    @discardableResult
    static func service(_ p: LampDPaths, at s: Double) -> [String: TaskExecutor.Outcome] {
        InterviewRound.run(p, executor: RetryChild.executor(p), now: t0.addingTimeInterval(s))
    }
    /// A run's process ends, well or not, as `task exec` writes it.
    static func ended(_ p: LampDPaths, _ run: Engine.Run, ok: Bool) {
        _ = try? Store.open(p).write { tx in
            _ = try tx.move(Engine.Run.self, run.id, seen: .launched, event: .claim, by: "check")
            _ = try tx.move(Engine.Run.self, run.id, seen: .running, event: .exited, by: "check")
            _ = try tx.move(Engine.Run.self, run.id, seen: .settling, event: ok ? .succeed : .fail, by: "check") {
                $0.endedAt = tx.at
                if !ok { $0.errorCode = "harness_crash" }
            }
            guard var record = try tx.record(run.execution) else { return }
            record.status = ok ? .done : .failed
            record.reason = ok ? nil : "it crashed"
            try tx.put(record)
        }
    }

    static let suite = TestSuite("lampd: the first conversation's runs, started by the service", [

        TestCase("J2: a held first task put on another account from the Mac, with no XDG_RUNTIME_DIR: its run is written there and the service starts it") { t in
            let p = InterviewLinkSuite.home(), env = overSSH(p)
            t.expectNil(env["XDG_RUNTIME_DIR"])
            t.expectEqual(TeamCommand.apply(paths: p, folder: p.home + "/bakery", change: .init(files: TeamDraft.chief(name: "bakery").files(slug: "bakery")), now: t0).code, 0)
            guard let task = InterviewLinkSuite.act(p, InterviewAction(verb: .start, project: "bakery", way: .ask)).wire?.task else { return t.fail("not started") }
            try? Store.open(p).write { tx in
                try tx.put(TaskRecord(id: task, spec: TaskSpec(id: task, adapter: .claude, folder: p.home + "/bakery", instructions: "x"), origin: .person,
                                      team: .init(project: "bakery", role: "chief"), status: .suspended, reason: "the account's week is at 100%", item: task, at: t0))
            }
            let work = p.home + "/.claude-work"
            try? FileManager.default.createDirectory(atPath: work, withIntermediateDirectories: true)
            t.expectEqual(TeamAccount.set(paths: p, name: "work", folder: work, forget: false, caller: .person).code, 0)
            // «Go on with it» in the chat, and `lampd team account --use` from the project's page.
            let moved = act(p, env, InterviewAction(verb: .account, task: task, words: "work"))
            t.expectNil(moved.why)
            // The project's header and its Rules row read lampd's team, which says the new account.
            let live = TeamLive.make(folder: p.home + "/bakery", check: TeamFolder.check(folder: p.home + "/bakery"), state: RegistroState(), ledgers: [:], now: t0)
            t.expectEqual(ProjectPage.meta(host: "node", team: live, account: "default", folder: p.home + "/bakery", home: nil)[2], "account work")
            t.expect(ProjectPage.rules(team: live, charter: .init(account: "default"), place: .lampd)[0].value.hasPrefix("work · "))
            t.expectNil(moved.wire?.hold, "the quota card closes")
            // `lampd team account --use` from the project's page, asked over ssh as well.
            try? Store.open(p).write { tx in
                try tx.put(TaskRecord(id: "on-week", spec: TaskSpec(id: "on-week", adapter: .claude, folder: p.home + "/bakery", instructions: "x"), origin: .person,
                                      team: .init(project: "bakery", role: "chief"), status: .suspended, reason: "the account's week is at 100%", at: t0))
            }
            let used = TeamAccount.use(paths: p, project: "bakery", name: "default", caller: .person, resume: TeamAccount.handOver(paths: p, environment: env), now: t0)
            t.expectEqual(used.code, 0, used.text)
            t.expectEqual(askedFromLink(p), [], "the link's own process asks no unit of systemd")
            t.expectEqual(runs(p, task).map(\.state), [.queued], "its run is written, queued")
            t.expectEqual(runs(p, "on-week").map(\.state), [.queued])
            t.expectEqual(moved.wire?.run?.phase, .reading, "queued is reading")
            // The service's look: the interview's run, started by the service's own systemd.
            service(p, at: 5)
            t.expectEqual(RetryChild.launched(p).count, 1, "the interview's own: \(RetryChild.launched(p))")
            t.expectEqual(runs(p, task).map(\.state), [.launched])
            t.expectEqual(askedFromLink(p), [])
        },

        TestCase("J2: with the executor off, the person's answers start the chief's next run, with them, exactly once; «Try again» after a failure too") { t in
            let p = InterviewLinkSuite.home(), env = overSSH(p)
            t.expectEqual(LampDConfig.load(p.configFile).config.executor, false, "the executor is off, and stays off")
            guard let task = act(p, env, InterviewAction(verb: .start, project: "bakery", way: .ask)).wire?.task else { return t.fail("not started") }
            t.expectEqual(askedFromLink(p), [], "the start too is the service's")
            t.expectEqual(runs(p, task).map(\.state), [.queued])
            service(p, at: 5)
            t.expectEqual(RetryChild.launched(p).count, 1)
            guard let first = runs(p, task).first else { return t.fail("no run") }
            t.expectEqual(InterviewLinkSuite.state(p, task)?.run?.phase, .reading)
            // Its run asks, and ends.
            let desk = try? InterviewDesk(paths: p, now: { t0 })
            let qs = [InterviewWire.Question(id: "q1", text: "Who sells today?", options: ["The shops", "Nobody yet"])]
            t.expectNil(RoutineSuite.why { try desk?.ask(task, qs, asker: InterviewLinkSuite.chief) })
            ended(p, first, ok: true)
            t.expectEqual(service(p, at: 10).count, 0, "nothing said yet: nothing runs")
            // The person answers.
            t.expectNil(act(p, env, InterviewAction(verb: .answer, task: task, answers: ["q1": 0])).why)
            t.expectEqual(askedFromLink(p), [])
            service(p, at: 15)
            t.expectEqual(RetryChild.launched(p).count, 2, "the chief runs again")
            let all = runs(p, task)
            t.expectEqual(all.map(\.state), [.succeeded, .launched])
            guard all.count == 2 else { return t.fail("no second run: \(all.map(\.state))") }
            let carried = ((try? Store.open(p).read { try WakeDesk.wakes($0, of: all[1].id, [.queued, .claimed]) }) ?? nil) ?? []
            t.expect(carried.contains { $0.item == task && $0.actorKind == "person" }, "with the answers: \(carried.map(\.reason))")
            service(p, at: 20)
            service(p, at: 25)
            t.expectEqual(RetryChild.launched(p).count, 2, "exactly once")
            // That run fails: the chat says so, never reading, and «Try again» starts it again through the service.
            ended(p, all[1], ok: false)
            let failed = InterviewLinkSuite.state(p, task)?.run
            t.expectEqual(failed, InterviewRun(phase: .failed, failure: .crashed))
            service(p, at: 30)
            t.expectEqual(RetryChild.launched(p).count, 2, "a failure does not start itself again here")
            let again = act(p, env, InterviewAction(verb: .retry, task: task))
            t.expectNil(again.why)
            t.expectEqual(again.wire?.run?.phase, .reading)
            t.expectEqual(askedFromLink(p), [])
            service(p, at: 35)
            t.expectEqual(RetryChild.launched(p).count, 3)
            t.expectEqual(LampDConfig.load(p.configFile).config.executor, false, "nothing turned on")
            t.expectEqual(TeamWaker.runsRoles(p, project: "bakery"), false)
            // Another's link, or a closed one: refused.
            t.expectNotNil(InterviewLink(paths: p, asker: .agent, environment: env, now: { t0 }).act(InterviewAsk(ask: "r", action: InterviewAction(verb: .retry, task: task))).why)
        },

        TestCase("J2: a second start of a project whose first chat failed reopens it saying the failure, with «Try again», which the service starts") { t in
            let p = InterviewLinkSuite.home(), env = overSSH(p)
            guard let task = act(p, env, InterviewAction(verb: .start, project: "bakery", way: .ask)).wire?.task else { return t.fail("not started") }
            service(p, at: 5)
            guard let first = runs(p, task).first else { return t.fail("no run") }
            ended(p, first, ok: false)
            // The person comes back and starts the same project again.
            let again = act(p, env, InterviewAction(verb: .start, project: "bakery", way: .ask))
            t.expectEqual(again.wire?.task, task, "the conversation still open, never a second one")
            t.expectEqual(again.wire?.run, InterviewRun(phase: .failed, failure: .crashed), "it says the failure, not «reading»")
            t.expectEqual(again.wire?.run?.words(role: "chief")?.tryAgain, true)
            t.expectEqual(runs(p, task).count, 1, "reopening starts nothing by itself")
            t.expectNil(act(p, env, InterviewAction(verb: .retry, task: task)).why)
            t.expectEqual(askedFromLink(p), [])
            service(p, at: 10)
            t.expectEqual(RetryChild.launched(p).count, 2, "«Try again» goes through the service")
            t.expectEqual(InterviewLinkSuite.state(p, task)?.run?.phase, .reading)
        },

        TestCase("J2: a fresh lampd, with no config.json (its Registro off): the first chat's run goes, the person answers, the chief comes back") { t in
            let p = InterviewLinkSuite.home(), env = overSSH(p)
            t.expect(!FileManager.default.fileExists(atPath: p.configFile), "no config.json at all")
            t.expectEqual(LampDConfig.load(p.configFile).config.registro, false)
            guard let task = act(p, env, InterviewAction(verb: .start, project: "bakery", way: .ask)).wire?.task else { return t.fail("not started") }
            // The service's moment, as its loop has it.
            EngineClock.due(p, now: t0.addingTimeInterval(5), executor: RetryChild.executor(p))
            t.expectEqual(RetryChild.launched(p).count, 1, "the run goes")
            guard let first = runs(p, task).first else { return t.fail("no run") }
            let desk = try? InterviewDesk(paths: p, now: { t0 })
            t.expectNil(RoutineSuite.why { try desk?.ask(task, [InterviewWire.Question(id: "q1", text: "Who sells?", options: ["Shops", "Nobody"])], asker: InterviewLinkSuite.chief) })
            ended(p, first, ok: true)
            t.expectNil(act(p, env, InterviewAction(verb: .answer, task: task, answers: ["q1": 1])).why)
            EngineClock.due(p, now: t0.addingTimeInterval(10), executor: RetryChild.executor(p))
            t.expectEqual(RetryChild.launched(p).count, 2, "the chief comes back")
            EngineClock.due(p, now: t0.addingTimeInterval(15), executor: RetryChild.executor(p))
            t.expectEqual(RetryChild.launched(p).count, 2, "once")
            t.expect(!FileManager.default.fileExists(atPath: p.configFile), "and nothing was switched on")
        },

        TestCase("J2: a flat team, its chief the primary and no director, roles off, no config.json: the person's words start the chief's next run, once, and nothing turns the roles on") { t in
            let p = TeamSuite.home(), env = overSSH(p)
            try? FileManager.default.createDirectory(atPath: p.home + "/bakery", withIntermediateDirectories: true)
            TeamSuite.teams(p, #"{"bakery":{"mode":"flat","primary":"chief","folder":"\#(p.home)/bakery","roles":["chief","baker"]}}"#)
            t.expect(!FileManager.default.fileExists(atPath: p.configFile), "no config.json at all")
            t.expectEqual(TeamWaker.runsRoles(p, project: "bakery"), false)
            t.expect(!WakeDesk.isDirector(p, .init(project: "bakery", role: "chief")), "the chief is no director")
            guard let task = act(p, env, InterviewAction(verb: .start, project: "bakery", way: .ask)).wire?.task else { return t.fail("not started") }
            EngineClock.due(p, now: t0.addingTimeInterval(5), executor: RetryChild.executor(p))
            t.expectEqual(RetryChild.launched(p).count, 1, "the first run goes")
            guard let first = runs(p, task).first else { return t.fail("no run") }
            ended(p, first, ok: true)
            t.expectNil(act(p, env, InterviewAction(verb: .say, task: task, words: "A shop for three bakeries.")).why)
            EngineClock.due(p, now: t0.addingTimeInterval(10), executor: RetryChild.executor(p))
            let all = runs(p, task)
            t.expectEqual(all.map(\.state), [.succeeded, .launched], "run #2 dispatched")
            t.expectEqual(RetryChild.launched(p).count, 2, "and launched")
            t.expect(InterviewLinkSuite.state(p, task)?.hold == nil, "nothing holds it: \(String(describing: InterviewLinkSuite.state(p, task)?.hold))")
            EngineClock.due(p, now: t0.addingTimeInterval(15), executor: RetryChild.executor(p))
            EngineClock.due(p, now: t0.addingTimeInterval(20), executor: RetryChild.executor(p))
            t.expectEqual(RetryChild.launched(p).count, 2, "exactly once")
            t.expectEqual(TeamWaker.runsRoles(p, project: "bakery"), false, "the team's roles still do not start by themselves")
            t.expect(!FileManager.default.fileExists(atPath: p.configFile), "and nothing was switched on")
        },

        TestCase("J2: a quota card says when the account resets or to pick another, with no ids and no commands; it is withdrawn when what it held goes on, and not before") { t in
            let p = InterviewLinkSuite.home(), task = "bakery-order-page"
            let ex = RetryChild.executor(p), week = "the account's week is at 100%"
            func hold(_ id: String) {
                _ = try? Store.open(p).write { tx in
                    var r = try tx.record(id) ?? TaskRecord(id: id, spec: TaskSpec(id: id, adapter: .claude, folder: p.home + "/bakery", instructions: "x"), origin: .person,
                                                            team: .init(project: "bakery", role: "chief"), status: .suspended, reason: week, at: t0)
                    r.status = .suspended
                    r.reason = week
                    try tx.put(r)
                }
            }
            hold(task)
            hold("bakery-other")
            guard let record = ((try? Store.open(p).read { try $0.record(task) }) ?? nil),
                  let id = try? ex.writePark(.init(kind: .quotaExhausted, reason: week, resumesAt: t0.addingTimeInterval(3 * 3600)), record: record, now: t0) else { return t.fail("no card") }
            let card = RegistroStore(paths: p).state()[id]?.item
            let said = (card?.title ?? "") + " " + (card?.detail ?? "")
            for not in ["lampd ", "--id", task] { t.expect(!said.contains(not), "«\(said)» has \(not)") }
            t.expect(said.contains("resets") && said.contains("pick another account"), said)
            // One of the two goes on: the other is still held, the card stays.
            _ = ex.resume(id: task, now: t0.addingTimeInterval(10))
            t.expectEqual(RegistroStore(paths: p).state()[id]?.isOpen, true, "another task is still held on it")
            // The other goes on too, at the reset: nothing is held on it any more, the card is withdrawn.
            _ = ex.resume(id: "bakery-other", now: t0.addingTimeInterval(3 * 3600 + 10))
            t.expectEqual(RegistroStore(paths: p).state()[id]?.isOpen, false, "withdrawn once nothing is held on it")
        },

        TestCase("J2: a queued first run lampd does not start says lampd's reason, never «reading»; one no look came to says the service has not started it") { t in
            let p = InterviewLinkSuite.home(), env = overSSH(p)
            guard let task = act(p, env, InterviewAction(verb: .start, project: "bakery", way: .ask)).wire?.task else { return t.fail("not started") }
            func said(at s: Double) -> InterviewWire? { InterviewLink(paths: p, asker: .person, environment: env, now: { t0.addingTimeInterval(s) }).act(InterviewAsk(ask: "s", task: task)).wire }
            t.expectEqual(said(at: 1)?.run?.phase, .reading, "just queued: reading")
            t.expectNil(said(at: 1)?.hold)
            // The service's look never comes.
            t.expect(said(at: 300)?.hold?.reason.contains("has not started it") == true, "\(String(describing: said(at: 300)?.hold))")
            t.expectEqual(said(at: 300)?.run?.phase, .held)
            // The service looks, and will not start it: no slot on this machine.
            _ = try? Store.open(p).write { try RetryDesk.set($0, "machine", .configured(0), by: "person") }
            service(p, at: 5)
            t.expectEqual(RetryChild.launched(p).count, 0)
            let held = said(at: 6)?.hold
            t.expectEqual(held?.kind, .other)
            t.expect(held?.reason.contains("runs of this machine are going") == true, "\(String(describing: held))")
            t.expectEqual(said(at: 6)?.run?.phase, .held, "never reading")
        },

        TestCase("J2: STOP still holds a run the person's word asks for: it waits queued, and the chat says STOP") { t in
            let p = InterviewLinkSuite.home(), env = overSSH(p)
            guard let task = act(p, env, InterviewAction(verb: .start, project: "bakery", way: .ask)).wire?.task else { return t.fail("not started") }
            _ = FileManager.default.createFile(atPath: p.stopFile, contents: Data())
            service(p, at: 5)
            t.expectEqual(RetryChild.launched(p).count, 0, "STOP holds it")
            t.expectEqual(InterviewLinkSuite.state(p, task)?.hold?.kind, .stopped)
            try? FileManager.default.removeItem(atPath: p.stopFile)
            TaskExecutor.backoff.forget(runs(p, task).first?.id ?? "")
            service(p, at: 10)
            t.expectEqual(RetryChild.launched(p).count, 1, "lifted, it goes")
        },
    ])
}
