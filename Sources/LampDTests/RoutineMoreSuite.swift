import Foundation
import LampBoardCore
import LampDKit
import TestKit

/// Routines in the store: the switch, what is carried out and what is not, the changes, the clocks (R04–R07, R10, R12, R14, R16–R20, R24, R25, R28, R30, R31).
enum RoutineMoreSuite {

    typealias R = RoutineSuite
    static let t0 = R.t0
    static func at(_ m: Double) -> Date { R.at(m) }
    static func iso(_ s: String) -> Date { ISO8601DateFormatter().date(from: s)! }

    /// A dispatch that makes items and says what it was asked.
    final class Hands: @unchecked Sendable {
        var made: [String] = [], woken: [String] = [], unmade: [String] = []
        /// Written into the engine as a wake, so that it is live there.
        var paths: LampDPaths?
        func dispatch(_ p: LampDPaths? = nil) -> RoutineDesk.Dispatch {
            .init(make: { run, order, project, role in
                self.made.append("\(order.title) \(project)/\(role)")
                return "wake-" + run.id
            }, wake: { item in
                self.woken.append(item)
                if let p { try RoutineMoreSuite.wake(p, item) }
            }, unmake: { self.unmade.append($0) })
        }
    }
    static func wake(_ p: LampDPaths, _ id: String, project: String = "shop", role: String = "qa", run: String? = nil) throws {
        try Store.open(p, now: { t0 }).write { tx in
            var w = Engine.Wake(id: id, project: project, role: role, source: .automation, reason: "routine", actorKind: "lampd", actor: "routine", at: t0)
            w.run = run
            try tx.insert(w)
        }
    }
    static func set(_ p: LampDPaths, wake id: String, _ state: WakeState) { _ = try? Store.open(p).write { try $0.query("UPDATE wakes SET state = ? WHERE id = ?", [.text(state.rawValue), .text(id)]) } }
    /// A run of the engine that had a wake, or nobody's.
    static func engineRun(_ t: Assertions, _ p: LampDPaths, _ id: String, _ state: RunState, wake: String? = nil, as wakeState: WakeState = .delivered, role: String = "qa", started: Date = t0, ended: Date? = nil) {
        do {
            try Store.open(p, now: { t0 }).write { tx in
                try tx.insert(Engine.Execution(id: id, project: "shop", role: role, origin: "auto", status: "done", spec: StoreChild.spec(id), createdAt: t0, updatedAt: t0))
                var run = Engine.Run(execution: id, n: 1, project: "shop", role: role, state: state, unit: "u", account: "a", at: t0)
                (run.startedAt, run.endedAt) = (started, ended)
                if state == .failed { run.errorCode = "max_turns" }
                try tx.insert(run)
                if let wake { try tx.query("UPDATE wakes SET run = ?, state = ? WHERE id = ?", [.text(run.id), .text(wakeState.rawValue), .text(wake)]) }
            }
        } catch { t.fail("\(error)") }
    }
    /// A home as the binary finds it, and the binary itself run in it, as many times at once as it is asked.
    static func binaryHome() -> (p: LampDPaths, environment: [String: String]) {
        let home = NSTemporaryDirectory() + "routine-\(UUID().uuidString)"
        try? FileManager.default.createDirectory(atPath: home, withIntermediateDirectories: true)
        let environment = ["HOME": home, "LAMPBOARD_HOME": home, "PATH": "/usr/bin:/bin"]
        return (LampDPaths.current(environment: environment), environment)
    }
    static func binary(_ t: Assertions, _ environment: [String: String], _ arguments: [String], times: Int = 1) -> [(code: Int32, text: String)] {
        let here = URL(fileURLWithPath: CommandLine.arguments[0]).deletingLastPathComponent().appendingPathComponent("LampD").path
        let all = (0..<times).compactMap { _ -> (Process, Pipe)? in
            let process = Process(), out = Pipe()
            process.executableURL = URL(fileURLWithPath: ProcessInfo.processInfo.environment["LAMPD_BIN"] ?? here)
            process.arguments = arguments
            process.environment = environment
            (process.standardOutput, process.standardError, process.standardInput) = (out, out, FileHandle.nullDevice)
            do { try process.run() } catch {
                t.fail("no lampd to run: build the LampD product")
                return nil
            }
            return (process, out)
        }
        return all.map { process, out in
            let text = String(decoding: out.fileHandleForReading.readDataToEndOfFile(), as: UTF8.self)
            process.waitUntilExit()
            return (process.terminationStatus, text)
        }
    }
    static func why(_ body: () throws -> Void) -> String? { R.why(body) }
    static func scheduled(_ t: Assertions, _ p: LampDPaths, _ clock: R.Clock, cron: String = "0 9 * * *", zone: String = "UTC", catchUp: Schedule.CatchUp = .skip) -> (RoutineDesk, Engine.Routine, Engine.RoutineTrigger)? {
        guard let d = R.desk(t, p, clock), let r = try? R.make(d, catchUp: catchUp), let s = try? d.schedule(r.id, cron: cron, zone: zone, label: nil) else {
            t.fail("not made")
            return nil
        }
        return (d, r, s)
    }
    static func team(_ p: LampDPaths, roles: [String] = ["qa", "dev"], director: String? = nil, folder: String? = nil) {
        var shop: [String: Any] = ["mode": director == nil ? "flat" : "org", "roles": roles]
        if let director { shop["director"] = director }
        if let folder { shop["folder"] = folder }
        try? LampDPaths.makeDirectory((p.teamsFile as NSString).deletingLastPathComponent)
        try? JSONSerialization.data(withJSONObject: ["shop": shop]).write(to: URL(fileURLWithPath: p.teamsFile))
    }
    static func role(_ p: LampDPaths, _ name: String, _ state: RoleState) {
        _ = try? Store.open(p).write { try $0.query("INSERT INTO roles (id, project, role, state, version, holds, createdAt, updatedAt) VALUES (?, 'shop', ?, ?, 1, '[]', '2026-07-15T08:00:00.000Z', '2026-07-15T08:00:00.000Z')",
                                                  [.text("shop/" + name), .text(name), .text(state.rawValue)]) }
    }

    static let suite = TestSuite("lampd: routines, carried out", [

        // MARK: the switch

        TestCase("with the switch off a schedule that is due starts nothing: lampd's round does not look, and nothing is claimed (D300)") { t in
            let p = TeamSuite.home(), clock = R.Clock(), hands = Hands()
            guard let (d, r, s) = scheduled(t, p, clock) else { return }
            t.expectEqual(try? d.switchState().isOn, false, "off from the start")
            clock.now = at(500)
            let out = try? RoutineRound(paths: p, dispatch: hands.dispatch(), wake: { _, _, _ in t.fail("a role was woken") }).run(now: { clock.now })
            t.expectEqual(out, RoutineRound.Out())
            t.expectEqual((try? d.runs(r.id))?.count, 0, "no run")
            t.expectEqual((try? d.trigger(s.id))?.nextAt, at(60), "not claimed")
            t.expectEqual(hands.made + hands.woken, [], "nothing made, nothing woken")
            // The service's own round, the whole of it.
            _ = try? RegistroRound(paths: p).run(now: clock.now)
            t.expectEqual((try? d.runs(r.id))?.count, 0, "the service's round neither")
            R.idle(t, p)
        },
        TestCase("turned on it goes on from now: what passed while it was off is not run; the next is, once; off again it stops") { t in
            let p = TeamSuite.home(), clock = R.Clock(), hands = Hands()
            guard let (d, r, s) = scheduled(t, p, clock, cron: "0 * * * *", catchUp: .each) else { return }
            clock.now = at(500)
            t.expectEqual(why { try d.turn(true, by: .agent) }, "only the person turns this on or off")
            t.expectEqual(why { try d.turn(true, by: .role(project: "shop", role: "qa")) }, "only the person turns this on or off")
            t.expectEqual(R.run(p, ["routine", "clock", "on"], "", clock).code, 0)
            t.expectEqual((try? d.trigger(s.id))?.nextAt, at(540))
            let round = RoutineRound(paths: p, dispatch: hands.dispatch(p))
            t.expectEqual((try? round.run(now: { clock.now }))?.ticked.received.count, 0)
            clock.now = at(541)
            let out = try? round.run(now: { clock.now })
            t.expectEqual(out?.ticked.received.map(\.dueAt), [at(540)])
            t.expectEqual(out?.dispatched.map(\.state), [.itemCreated])
            t.expectEqual(hands.made, ["Daily report shop/qa"])
            t.expectEqual((try? round.run(now: { clock.now }))?.dispatched.count, 0, "once")
            t.expectEqual(R.run(p, ["routine", "clock"], "", clock).text.hasPrefix("on: what is due is received, since 2026-07-15T16:20:00.000Z by you"), true, R.run(p, ["routine", "clock"], "", clock).text)
            t.expectEqual(R.run(p, ["routine", "clock", "off"], "", clock).text.hasPrefix("off: nothing starts by itself"), true)
            clock.now = at(700)
            t.expectEqual((try? round.run(now: { clock.now }))?.isOn, false)
            t.expectEqual((try? d.runs(r.id))?.count, 1)
            t.expectEqual(R.run(p, ["routine", "clock", "maybe"]).code, 2)
        },
        TestCase("with nobody to carry them out, on, the runs are received and wait: no role is woken") { t in
            let p = TeamSuite.home(), clock = R.Clock()
            guard let (d, r, _) = scheduled(t, p, clock) else { return }
            t.expectEqual(why { try d.turn(true, by: .person) }, nil)
            clock.now = at(61)
            _ = try? RegistroRound(paths: p).run(now: clock.now)
            t.expectEqual((try? d.runs(r.id))?.map(\.state), [.received])
            t.expectEqual(TaskLedger(paths: p).snapshot().tasks.count, 0)
            t.expectEqual((try? d.page(r.id))?.history.map(\.word), [.waiting])
        },
        TestCase("the person's verbs are refused to an agent, however they are written; looking, and a role's own words, are not") { t in
            let agents: [RoutineAsker] = [.agent, .role(project: "shop", role: "qa")]
            for who in agents {
                for no in [["routine", "clock", "on"], ["routine", "new", "--project", "x"], ["routine", "on", "--trigger", "t"], ["routine", "run", "--routine", "r"], ["routine", "rotate", "--trigger", "t"],
                           ["routine", "hook", "--routine", "r"], ["routine", "accept", "--task", "t"], ["routine", "timer", "--role", "a/b", "--set", "-"], ["skill", "add", "x"], ["skill", "scan", "f", "--import", "a"],
                           ["team", "inputs", "--folder", "f", "--set", "-"], ["routine", "live", "--trigger", "t"], ["routine", "resume-all"],
                           ["grant", "set", "--role", "shop/qa"], ["grant", "revoke", "--role", "shop/qa"], ["task", "say", "--task", "t"], ["folder", "set", "--project", "shop"], ["folder", "remove", "--project", "shop"],
                           ["interview", "start"], ["interview", "answer"], ["interview", "skip"], ["interview", "say"], ["interview", "choose"], ["interview", "change"], ["interview", "no"], ["interview", "later"]] {
                    t.expectNotNil(who.refusal(no), "\(who) \(no)")
                }
                for yes in [["routine", "list"], ["routine", "show", "--routine", "r"], ["routine", "report", "--routine", "r"], ["routine", "offer", "--task", "t"], ["routine", "update", "--routine", "r"], ["skill", "list"],
                            ["skill", "scan", "f"], ["team", "inputs", "--folder", "f"], ["team", "check", "f"], ["routine", "pause", "--routine", "r"], ["routine", "timer", "--role", "a/b"], ["skill"], ["grant", "list"], ["task", "show"], ["routine", "tick"], ["interview", "state"], ["interview", "ask"], ["interview", "propose"], ["folder", "list"]] {
                    t.expectNil(who.refusal(yes), "\(who) \(yes)")
                }
            }
            t.expectNil(RoutineAsker.person.refusal(["routine", "clock", "on"]))
            // Who asks is read from the processes above it: lampd: who speaks for the person.
            let unit = "0::/user.slice/lampboard-task-abc.service"
            t.expectEqual(RoutineAsker.of(environment: [:], me: AskerSuite.link("LampD", cgroup: unit), above: AskerSuite.login, team: { $0 == "abc" ? .init(project: "shop", role: "qa") : nil }), .role(project: "shop", role: "qa"))
            t.expectEqual(RoutineAsker.of(environment: [:], me: AskerSuite.link("LampD", cgroup: unit), above: AskerSuite.login, team: { _ in nil }), .agent, "a run of nobody's")
            // The binary itself, from inside an agent's session.
            let home = binaryHome()
            for (arguments, code) in [(["routine", "clock", "on"], Int32(1)), (["skill", "new", "--name", "x"], 1), (["routine", "list"], 0)] {
                for out in binary(t, home.environment.merging(["CLAUDECODE": "1"]) { $1 }, arguments) {
                    t.expectEqual(out.code, code, "\(arguments): \(out.text)")
                    if code == 1 { t.expect(out.text.contains("only the person does this"), out.text) }
                }
            }
            // Here nothing above is a terminal or a login of the person's: closed, the clock stays off (D307).
            t.expect(binary(t, home.environment, ["routine", "clock", "on"]).first?.text.contains("only the person does this") == true, "nobody shown to be the person")
            t.expectEqual((try? RoutineDesk(paths: home.p).switchState())?.isOn, false)
        },

        // MARK: the clocks

        TestCase("asleep over several firings: one that skips runs once, one that catches up runs each, in its zone, through the hour that is skipped") { t in
            let p = TeamSuite.home(), clock = R.Clock()
            clock.now = iso("2026-03-28T12:00:00Z")
            guard let d = R.desk(t, p, clock), let skip = try? R.make(d, "Skips"), let each = try? R.make(d, "Catches up", catchUp: .each),
                  (try? d.schedule(skip.id, cron: "30 2 * * *", zone: "Europe/Rome", label: nil)) != nil, (try? d.schedule(each.id, cron: "30 2 * * *", zone: "Europe/Rome", label: nil)) != nil else { return t.fail("not made") }
            // Asleep from the 28th to the 31st: 02:30 of the 29th does not exist in Rome, it is at the jump, 03:00.
            clock.now = iso("2026-03-31T12:00:00Z")
            _ = try? d.tick()
            t.expectEqual((try? d.runs(skip.id))?.map(\.dueAt), [iso("2026-03-29T01:00:00Z")])
            t.expectEqual((try? d.runs(each.id))?.compactMap(\.dueAt).sorted(), ["2026-03-29T01:00:00Z", "2026-03-30T00:30:00Z", "2026-03-31T00:30:00Z"].map(iso))
            for r in [skip, each] { t.expectEqual((try? d.triggers(r.id))?.first?.nextAt, iso("2026-04-01T00:30:00Z"), r.title) }
        },
        TestCase("the hour that comes twice: by the wall clock once, by the hour both") { t in
            let p = TeamSuite.home(), clock = R.Clock()
            clock.now = iso("2026-10-24T12:00:00Z")
            guard let d = R.desk(t, p, clock), let daily = try? R.make(d, "Daily", catchUp: .each), let hourly = try? R.make(d, "Hourly", catchUp: .each),
                  (try? d.schedule(daily.id, cron: "30 2 * * *", zone: "Europe/Rome", label: nil)) != nil, (try? d.schedule(hourly.id, cron: "30 * * * *", zone: "Europe/Rome", label: nil)) != nil else { return t.fail("not made") }
            for hour in ["2026-10-24T23:31:00Z", "2026-10-25T00:31:00Z", "2026-10-25T01:31:00Z", "2026-10-25T02:31:00Z"] {
                clock.now = iso(hour)
                _ = try? d.tick()
            }
            t.expectEqual((try? d.runs(daily.id))?.map(\.dueAt), [iso("2026-10-25T00:30:00Z")])
            let hours = ((try? d.runs(hourly.id)) ?? []).compactMap(\.dueAt)
            t.expect(hours.contains(iso("2026-10-25T00:30:00Z")) && hours.contains(iso("2026-10-25T01:30:00Z")), "02:30 and 02:30 again: \(hours)")
            t.expectEqual(Set(hours).count, hours.count, "each once")
        },
        TestCase("the clock went back: what waits for a moment worked out ahead waits for the next as it is now, and what ran already does not run twice") { t in
            let p = TeamSuite.home(), clock = R.Clock()
            guard let (d, r, s) = scheduled(t, p, clock, cron: "0 * * * *") else { return }
            clock.now = at(61)
            t.expectEqual((try? d.tick())?.received.count, 1)
            // A wrong clock, years ahead.
            clock.now = at(60 * 24 * 900)
            t.expectEqual((try? d.tick())?.received.count, 1)
            let ahead = (try? d.trigger(s.id))?.nextAt
            t.expect((ahead ?? t0) > at(60 * 24 * 899), "\(String(describing: ahead))")
            // Put right: ten minutes after the first firing.
            clock.now = at(71)
            let back = try? d.tick()
            t.expectEqual(back?.rearmed, [s.id])
            t.expectEqual(back?.received.count, 0)
            t.expectEqual((try? d.trigger(s.id))?.nextAt, at(120))
            // What it waited for, 120, ran when the clock was ahead: it is one run for ever.
            clock.now = at(121)
            t.expectEqual((try? d.tick())?.received.count, 0)
            clock.now = at(181)
            t.expectEqual((try? d.tick())?.received.map(\.dueAt), [at(180)], "and it goes on")
            // Half a minute back is no clock put right; half an hour is, and 180 runs no second time.
            clock.now = at(180.5)
            t.expectEqual((try? d.tick())?.rearmed, [])
            clock.now = at(150)
            t.expectEqual((try? d.tick())?.rearmed, [s.id])
            t.expectEqual((try? d.trigger(s.id))?.nextAt, at(180))
            clock.now = at(182)
            t.expectEqual((try? d.tick())?.received.count, 0, "the same moment")
            t.expectEqual((try? d.trigger(s.id))?.nextAt, at(240))
            t.expectEqual((try? d.runs(r.id))?.filter { $0.dueAt == at(180) }.count, 1)
        },
        TestCase("routine tick by hand with the clock off: nothing due is received and no trigger moves; on, it is what the clock does (verifier three, D300)") { t in
            let p = TeamSuite.home(), clock = R.Clock()
            guard let (d, r, s) = scheduled(t, p, clock, cron: "0 * * * *") else { return }
            clock.now = clock.now.addingTimeInterval(7200)
            let before = try? d.trigger(s.id)
            let out = R.run(p, ["routine", "tick"], "", clock)
            t.expectEqual(out.code, 3, out.text)
            t.expectEqual((try? d.runs(r.id))?.count, 0)
            t.expectEqual((try? d.trigger(s.id))?.nextAt, before?.nextAt)
            t.expectEqual((try? d.trigger(s.id))?.lastFiredAt, before?.lastFiredAt)
            try? d.turn(true, by: .person)
            // What passed while it was off is not run: the next moment is.
            clock.now = clock.now.addingTimeInterval(3600)
            t.expect(R.run(p, ["routine", "tick"], "", clock).text.contains("received run-"), "on")
            t.expectEqual((try? d.runs(r.id))?.count, 1)
        },
        TestCase("two processes at the same minute: one run, whoever comes first") { t in
            let home = binaryHome(), clock = R.Clock()
            clock.now = Date().addingTimeInterval(-7200)
            guard let (d, r, _) = scheduled(t, home.p, clock, cron: "0 * * * *") else { return }
            try? d.turn(true, by: .person)
            for round in 1...3 {
                _ = try? Store.open(home.p).write { try $0.query("UPDATE routineTriggers SET nextAt = ?, lastFiredAt = NULL", [.text("2026-01-0\(round)T00:00:00.000Z")]) }
                let said = binary(t, home.environment, ["routine", "tick"], times: 4).map(\.text)
                t.expectEqual(said.count, 4)
                t.expectEqual(said.filter { $0.contains("received run-") }.count, 1, "\(round): \(said)")
                t.expectEqual((try? d.runs(r.id))?.count, round, "\(said)")
            }
        },

        // MARK: routines-service.test.ts: the gate on a tick (R06), suppression (R07)

        // theirs: server/src/__tests__/routines-service.test.ts › routine service live-execution coalescing › skips a gated scheduled tick when quiet without advancing the activity window
        TestCase("routines-service :3388 quiet, it is skipped and its window stays where it was; what happened after it ran fires it") { t in
            let p = TeamSuite.home(), clock = R.Clock()
            guard let (d, r, _) = scheduled(t, p, clock, cron: "0 * * * *") else { return }
            var change = RoutineDesk.Change()
            change.gate = .requireExternalActivity
            _ = try? d.update(r.id, base: nil, change, asker: .person)
            var entries: [RoutineActivity.Entry] = [], asked: [Date] = []
            func tick() -> RoutineDesk.Ticked? {
                try? d.tick(activity: { _, since in
                    asked.append(since)
                    return entries
                })
            }
            clock.now = at(61)
            t.expectEqual(tick()?.received.count, 1, "the first fires")
            clock.now = at(121)
            t.expectEqual(tick()?.skipped.count, 1)
            t.expectEqual((try? d.runs(r.id))?.first?.error, "no_external_activity")
            clock.now = at(181)
            t.expectEqual(tick()?.skipped.count, 1)
            // Something, between the two that were skipped: the window is still of the one that ran.
            entries = [.init(at: at(100), what: "said", project: "shop", item: "x", by: "you")]
            clock.now = at(241)
            t.expectEqual(tick()?.received.count, 1)
            t.expectEqual(asked, [at(61), at(61), at(61)], "asked from the one carried out")
        },
        TestCase("the Registro and the commits are what happened: a person's word fires, its own item does not, a commit does") { t in
            let p = TeamSuite.home(), clock = R.Clock(), folder = p.home + "/shop"
            guard let (d, r, _) = scheduled(t, p, clock, cron: "0 * * * *") else { return }
            team(p, folder: folder)
            var change = RoutineDesk.Change()
            (change.gate, change.scope) = (.requireExternalActivity, .project)
            _ = try? d.update(r.id, base: nil, change, asker: .person)
            try? d.turn(true, by: .person)
            func round() -> RoutineDesk.Ticked? { (try? RoutineRound(paths: p).run(now: { clock.now }))?.ticked }
            clock.now = at(61)
            t.expectEqual(round()?.received.count, 1)
            clock.now = at(121)
            t.expectEqual(round()?.skipped.map(\.error).count, 1, "quiet")
            let item = RegistroItem(id: "i1", kind: .question, title: "t", owner: ItemOwner(project: "shop", role: "dev"), account: "default", author: "dev", source: ItemSource(text: "x", via: "report"), createdAt: at(130))
            try? RegistroStore(paths: p).append([RegistroEvent(at: at(130), .created(item))])
            clock.now = at(181)
            t.expectEqual(round()?.received.count, 1, "somebody asked something")
            clock.now = at(241)
            t.expectEqual(round()?.skipped.count, 1)
            // A commit, on the clock of the case.
            for arguments in [["init", "-q"], ["-c", "user.name=t", "-c", "user.email=t@example.com", "commit", "-q", "--allow-empty", "-m", "x"]] {
                let git = Process()
                git.executableURL = URL(fileURLWithPath: "/usr/bin/env")
                git.arguments = ["git", "-C", folder] + arguments
                git.environment = ["PATH": "/usr/bin:/bin", "HOME": p.home, "GIT_COMMITTER_DATE": "@\(Int(at(250).timeIntervalSince1970)) +0000", "GIT_AUTHOR_DATE": "@\(Int(at(250).timeIntervalSince1970)) +0000"]
                (git.standardOutput, git.standardError) = (FileHandle.nullDevice, FileHandle.nullDevice)
                try? FileManager.default.createDirectory(atPath: folder, withIntermediateDirectories: true)
                try? git.run()
                git.waitUntilExit()
            }
            clock.now = at(301)
            t.expectEqual(round()?.received.count, 1, "a commit")
            clock.now = at(361)
            t.expectEqual(round()?.skipped.count, 1, "and quiet again")
        },
        // theirs: server/src/__tests__/routines-service.test.ts › routine service live-execution coalescing › records suppressed automatic runs when worktree execution is disabled while allowing manual runs
        // theirs: server/src/__tests__/routines-service.test.ts › routine service live-execution coalescing › suppresses scheduled ticks while the routine project is paused, then resumes when unpaused
        TestCase("routines-service :3115 :3303 held, a tick is written as skipped with why and is not made up; one asked for is received; let go, it runs on") { t in
            let p = TeamSuite.home(), clock = R.Clock()
            guard let (d, r, _) = scheduled(t, p, clock, cron: "0 * * * *", catchUp: .each) else { return }
            _ = TeamCommand.stop(paths: p, project: "shop", now: clock.now)
            clock.now = at(190)
            let held = try? d.tick()
            t.expectEqual(held?.received.count, 0)
            t.expectEqual(held?.skipped.map(\.dueAt), [at(60)])
            t.expectEqual((try? d.page(r.id))?.history.first?.detail, "Skipped: STOP was on")
            t.expectEqual((try? d.fire(r.id, key: nil, given: [:], by: "you"))?.state, .received, "by hand")
            _ = TeamCommand.resume(paths: p, project: "shop", now: clock.now)
            t.expectEqual((try? d.tick())?.received.count, 0, "not made up")
            clock.now = at(241)
            t.expectEqual((try? d.tick())?.received.map(\.dueAt), [at(240)])
            clock.now = at(301)
            t.expectEqual((try? d.tick(suppressed: "off"))?.skipped.map(\.dueAt), [at(300)])
            t.expectEqual((try? d.runs(r.id))?.first { $0.dueAt == at(300) }?.error, "off")
        },

        // MARK: concurrency (R05)

        // theirs: server/src/__tests__/routines-service.test.ts › routine service live-execution coalescing › coalesces only when the existing routine issue has a live execution run
        // theirs: server/src/__tests__/routines-service.test.ts › routine service live-execution coalescing › does not coalesce live routine runs with different resolved variables
        TestCase("routines-service :1855 :2067 the same work that is live is joined, or skipped, or done again; other values are other work; what is over is joined by nobody") { t in
            let p = TeamSuite.home(), hands = Hands()
            guard let d = R.desk(t, p), let r = try? R.make(d, "pre-pr for {{branch}}") else { return t.fail("not made") }
            func go(_ branch: String) -> Engine.RoutineRun? {
                guard let run = try? d.fire(r.id, key: nil, given: ["branch": .text(branch)], by: "you") else { return nil }
                return try? d.dispatch(run.id, hands.dispatch(p))
            }
            let first = go("a"), second = go("b"), third = go("a")
            t.expectEqual([first, second, third].map { $0?.state }, [.itemCreated, .itemCreated, .coalesced])
            t.expectEqual(third?.into, first?.id)
            t.expectEqual(third?.item, first?.item)
            t.expectNotNil(third?.endedAt)
            t.expectEqual(hands.made.count, 2, "nothing new was made")
            var change = RoutineDesk.Change()
            change.concurrency = .skipIfActive
            _ = try? d.update(r.id, base: nil, change, asker: .person)
            // Another revision is other work; so the first of it runs, and the next is skipped.
            t.expectEqual(go("a")?.state, .itemCreated)
            let skipped = go("a")
            t.expectEqual(skipped?.state, .skipped)
            t.expectEqual(skipped?.error, "running")
            change.concurrency = .alwaysEnqueue
            _ = try? d.update(r.id, base: nil, change, asker: .person)
            t.expectEqual([go("a"), go("a")].map { $0?.state }, [.itemCreated, .itemCreated])
            // Over, it is joined by nobody.
            change.concurrency = .coalesceIfActive
            _ = try? d.update(r.id, base: nil, change, asker: .person)
            guard let last = go("z"), let item = last.item else { return t.fail("not made") }
            set(p, wake: item, .cancelled)
            t.expectEqual(go("z")?.state, .itemCreated)
        },
        // theirs: server/src/__tests__/routines-service.test.ts › routine service live-execution coalescing › serializes concurrent dispatches until the first execution issue is linked to a queued run
        TestCase("routines-service :2552 two at once: the second waits for the first's wake, and joins it") { t in
            let p = TeamSuite.home(), hands = Hands()
            guard let d = R.desk(t, p), let r = try? R.make(d), let a = try? d.fire(r.id, key: nil, given: [:], by: "you"), let b = try? d.fire(r.id, key: nil, given: [:], by: "you") else { return t.fail("not made") }
            var slow = hands.dispatch(p)
            let wake = slow.wake
            slow.wake = { item in
                Thread.sleep(forTimeInterval: 0.15)
                try wake(item)
            }
            let hold = slow, group = DispatchGroup(), box = Said()
            for run in [a, b] {
                DispatchQueue.global().async(group: group) {
                    guard let mine = try? RoutineDesk(paths: p, now: { t0 }), let out = try? mine.dispatch(run.id, hold) else { return box.add("failed") }
                    box.add(out.state.rawValue)
                }
            }
            group.wait()
            t.expectEqual(box.all.sorted(), ["coalesced", "item_created"])
            t.expectEqual(hands.made.count, 1)
        },

        // MARK: asked for (R10, R17, R24)

        // theirs: server/src/__tests__/routines-service.test.ts › routine service live-execution coalescing › returns only the same agent's earlier api receipt when it retries its key as a manual run
        TestCase("routines-service :1201 the same key by the same one is the same run, whichever way it is asked; another's is another") { t in
            let p = TeamSuite.home()
            guard let d = R.desk(t, p), let r = try? R.make(d) else { return t.fail("not made") }
            let api = try? d.fire(r.id, key: "k", source: .api, by: "shop/qa", causedBy: "run-7")
            t.expectEqual((try? d.fire(r.id, key: "k", source: .manual, by: "shop/qa"))?.id, api?.id)
            t.expect((try? d.fire(r.id, key: "k", by: "shop/dev"))?.id != api?.id, "another's")
            t.expectEqual(try? d.detail(run: api?.id ?? "")?.source, .api)
            t.expectEqual(try? d.detail(run: api?.id ?? "")?.causedBy, "run-7")
            t.expectEqual((try? d.page(r.id))?.history.last { $0.by == "shop/qa" }?.causedBy, "run-7", "R24: who caused it is on the page")
            t.expectNotNil(why { _ = try d.fire(r.id, key: "", by: "you") })
            // The same again, after the routine was put away: the answer it had.
            for _ in 0..<2 { t.expectEqual((try? d.runs(r.id))?.count, 2) }
        },
        // theirs: server/src/__tests__/routines-service.test.ts › routine service live-execution coalescing › runs draft routines with one-off agent and project overrides
        TestCase("routines-service :2375 a draft runs for a role named for that run alone, with words beside its own; the routine is as it was") { t in
            let p = TeamSuite.home(), hands = Hands()
            team(p)
            guard let d = R.desk(t, p), let r = try? R.make(d, text: "Do it.", role: nil) else { return t.fail("not made") }
            let run = try? d.fire(r.id, key: nil, once: .init(role: "dev", alsoSay: " And count them. "), by: "you")
            t.expectEqual(RoutineOrder(run?.payload)?.text, "Do it.\n\nAnd count them.")
            t.expectEqual((try? d.dispatch(run?.id ?? "", hands.dispatch()))?.state, .itemCreated)
            t.expectEqual(hands.made, ["Daily report shop/dev"])
            t.expectEqual(try? d.routine(r.id)?.isDraft, true)
            t.expectEqual(why { _ = try d.fire(r.id, key: nil, once: .init(role: "nobody"), by: "you") }, "cannot be given to nobody: shop has no role nobody")
        },
    ])
}
