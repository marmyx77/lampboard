import Foundation
import LampBoardCore
import LampDKit
import TestKit

/// Routines and their tick (R01, R03, R15, R21, R29): received, never started.
enum RoutineSuite {

    /// Wednesday, 15 July 2026, 08:00 UTC.
    static let t0 = Date(timeIntervalSince1970: 1_784_102_400)
    static func at(_ minutes: Double) -> Date { t0.addingTimeInterval(minutes * 60) }

    final class Clock: @unchecked Sendable {
        var now = t0
    }
    static func desk(_ t: Assertions, _ p: LampDPaths, _ clock: Clock = Clock()) -> RoutineDesk? {
        do { return try RoutineDesk(paths: p, now: { clock.now }) } catch {
            t.fail("\(error)")
            return nil
        }
    }
    static func make(_ d: RoutineDesk, _ title: String = "Daily report", text: String? = nil, role: String? = "qa", catchUp: Schedule.CatchUp = .skip,
                     declared: [RoutineVariable] = [], env: [String] = []) throws -> Engine.Routine {
        try d.create(project: "shop", title: title, text: text, role: role, catchUp: catchUp, inputs: RoutineInputs(declared: declared, env: env), by: "you")
    }
    static func why(_ body: () throws -> Void) -> String? {
        do { try body(); return nil } catch { return "\(error)" }
    }
    static func run(_ p: LampDPaths, _ args: [String], _ input: String = "", _ clock: Clock = Clock()) -> (code: Int32, text: String) {
        if case .refused(let why, let code) = LampDArguments.check(args) { return (code, why) }
        let out = RoutineCommand.run(args, paths: p, input: { Data(input.utf8) }, now: { clock.now })
        return (out.code, out.text)
    }
    /// Nothing of the machine was started, written or woken.
    static func idle(_ t: Assertions, _ p: LampDPaths) {
        t.expectEqual(RegistroStore(paths: p).state().all.count, 0, "no item")
        t.expectEqual(TaskLedger(paths: p).snapshot().tasks.count, 0, "no task")
        // A team's wakes are the store's (p-work): counted with the rows below.
        let rows = (try? Store.open(p).read { tx in try ["wakes", "runs", "executions", "work"].map { try tx.query("SELECT count(*) AS n FROM \($0)").first?["n"]?.int ?? -1 } }) ?? []
        t.expectEqual(rows, [0, 0, 0, 0], "no row of another lane")
    }

    static let suite = TestSuite("lampd: routines", [

        // MARK: the decision, pure (Paperclip routines.ts, MIT)

        TestCase("routines.ts:3557 the decision: due, not due, off, paused, a draft, stopped, broken, and each missed tick by its own moment") { t in
            var routine = Engine.Routine(id: "r", project: "shop", title: "t", role: "qa", createdBy: "you", at: t0)
            var trigger = Engine.RoutineTrigger(id: "t", routine: "r", kind: .schedule, cron: "0 * * * *", timezone: "UTC", nextAt: t0, at: t0)
            func decide(_ minutes: Double, stopped: Bool = false) -> RoutineTick { .decide(routine, trigger, now: at(minutes), stopped: stopped) }
            t.expectEqual(decide(0), .fire(due: [t0], next: at(60), skipped: nil))
            t.expectEqual(decide(-1), .wait)
            t.expectEqual(decide(150), .fire(due: [t0], next: at(180), skipped: nil))
            t.expectEqual(decide(150, stopped: true), .fire(due: [t0], next: at(180), skipped: "stopped"))
            routine.catchUp = .enqueueMissedWithCap
            t.expectEqual(decide(150), .fire(due: [t0, at(60), at(120)], next: at(180), skipped: nil))
            t.expectEqual(decide(150, stopped: true), .fire(due: [t0], next: at(180), skipped: "stopped"))
            if case .fire(let due, let next, _) = decide(60 * 100) {
                t.expectEqual(due.count, 25)
                t.expectEqual(next, at(60 * 25))
            } else { t.fail("not fired") }
            trigger.enabled = false
            t.expectEqual(decide(0), .wait)
            trigger.enabled = true
            for state in [RoutineState.paused, .archived] {
                routine.state = state
                t.expectEqual(decide(0), .wait, state.rawValue)
            }
            routine.state = .active
            routine.role = nil
            t.expectEqual(decide(0), .wait, "a draft")
            routine.role = "qa"
            trigger.cron = "nonsense"
            if case .broken = decide(0) {} else { t.fail("a cron that is none") }
            trigger.cron = nil
            t.expectEqual(decide(0), .broken("a schedule with no cron or no zone"))
            trigger.kind = .manual
            t.expectEqual(decide(0), .wait)
        },

        // MARK: routines-service.test.ts: made, read

        TestCase("routines-service :1116 a routine with no role is a draft, paused, and fires for nobody") { t in
            let p = TeamSuite.home()
            guard let d = desk(t, p), let r = try? make(d, role: nil) else { return t.fail("not made") }
            t.expectEqual(try? d.routine(r.id)?.state, .paused)
            t.expect((try? d.routine(r.id)?.isDraft) == true, "a draft")
            t.expectEqual(why { _ = try d.move(r.id, .resume, by: "you") }, "cannot be given to nobody: a routine with no role is a draft: it runs for nobody")
            t.expectEqual(why { _ = try d.fire(r.id, key: nil, given: [:], by: "you") }, "cannot be given to nobody: a routine with no role is a draft: it runs for nobody")
        },
        TestCase("routines-service :1069 a run is a run of its own when the one before is open; a key asked twice is one run") { t in
            let p = TeamSuite.home()
            guard let d = desk(t, p), let r = try? make(d) else { return t.fail("not made") }
            let first = try? d.fire(r.id, key: nil, given: [:], by: "you"), second = try? d.fire(r.id, key: nil, given: [:], by: "you")
            t.expect(first != nil && second != nil && first?.id != second?.id, "two runs")
            let a = try? d.fire(r.id, key: "k", given: [:], by: "you"), b = try? d.fire(r.id, key: "k", given: [:], by: "you")
            t.expectEqual(a?.id, b?.id)
            t.expectEqual((try? d.runs(r.id))?.count, 3)
            idle(t, p)
        },
        TestCase("routines-service :1142 :1537 what is shown: the cron exactly, the zone, the label, the names of its environment and never a value") { t in
            let p = TeamSuite.home()
            t.expectEqual(run(p, ["routine", "new", "--project", "shop", "--title", "Report", "--role", "qa", "--env", "API_TOKEN"]).code, 0)
            let id = (try? desk(t, p)?.list(project: "shop").first?.id) ?? ""
            t.expectEqual(run(p, ["routine", "schedule", "--routine", id, "--cron", "0 8-18/2 * * 1-5", "--zone", "Europe/Rome", "--label", "Business hours"]).code, 0)
            let shown = run(p, ["routine", "show", "--routine", id]).text
            for said in ["\"cron\" : \"0 8-18/2 * * 1-5\"", "\"zone\" : \"Europe/Rome\"", "\"label\" : \"Business hours\"", "\"API_TOKEN\""] { t.expect(shown.contains(said), "\(said): \(shown)") }
            let opened = try? RoutineDesk(paths: p)
            t.expectEqual(try? opened?.triggers(id).first?.cron, "0 8-18/2 * * 1-5", "read again by another lampd")
            t.expect(run(p, ["routine", "list", "--project", "shop"]).text.contains("active  Report"), "listed")
            t.expectEqual(run(p, ["routine", "list", "--project", "other"]).text, "no routines")
        },
        TestCase("routines-service :2121 :2171 :2526 the words of a run are filled, the values kept with it, a wrong one refused before anything is kept") { t in
            let p = TeamSuite.home()
            guard let d = desk(t, p) else { return }
            t.expectEqual(why { _ = try make(d, "check {{startDate}}", declared: [RoutineVariable(name: "startDate", type: .date, defaultValue: .text("2024-02-30"))]) },
                          "Variable \"startDate\" must be a valid YYYY-MM-DD date")
            t.expectEqual((try? d.list(project: nil))?.count, 0)
            guard let r = try? make(d, "triage for {{repo}} on {{date}}", text: "Review {{repo}} from {{startDate}}") else { return t.fail("not made") }
            t.expectEqual(RoutineInputs(r.variables).declared.map { "\($0.name) \($0.type.rawValue)" }, ["repo text", "startDate date"])
            t.expectEqual(why { _ = try d.fire(r.id, key: nil, given: ["repo": .text("shop"), "startDate": .text("2024-13-01")], by: "you") }, "Variable \"startDate\" must be a valid YYYY-MM-DD date")
            t.expectEqual((try? d.runs(r.id))?.count, 0)
            let order = RoutineOrder((try? d.fire(r.id, key: nil, given: ["repo": .text("shop"), "startDate": .text("2024-02-29")], by: "you"))?.payload)
            t.expectEqual(order?.title, "triage for shop on 2026-07-15")
            t.expectEqual(order?.text, "Review shop from 2024-02-29")
            t.expectEqual(order?.variables, ["repo": .text("shop"), "startDate": .text("2024-02-29")])
        },
        TestCase("routines-service :2444 :2477 a schedule is refused while a required value has no default that can be read") { t in
            let p = TeamSuite.home()
            guard let d = desk(t, p), let r = try? make(d, "Review {{repo}}") else { return t.fail("not made") }
            t.expectEqual(why { _ = try d.schedule(r.id, cron: "0 10 * * *", zone: "UTC", label: nil) }, "Scheduled routines require defaults for required variables: repo")
            guard let ok = try? make(d, "Review {{repo}}", declared: [RoutineVariable(name: "repo", defaultValue: .text("shop"))]) else { return t.fail("not made") }
            t.expectEqual(why { _ = try d.schedule(ok.id, cron: "0 10 * * *", zone: "Nowhere/City", label: nil) }, "Invalid timezone: Nowhere/City")
            t.expectEqual(why { _ = try d.schedule(ok.id, cron: "0 0 31 2 *", zone: "UTC", label: nil) }, "0 0 31 2 * never comes")
            t.expectNotNil(why { _ = try d.schedule(ok.id, cron: "61 * * * *", zone: "UTC", label: nil) })
            t.expectEqual((try? d.triggers(ok.id))?.count, 0)
            t.expectEqual((try? d.schedule(ok.id, cron: "0 10 * * *", zone: "UTC", label: nil))?.nextAt, at(120))
        },
        TestCase("routine env (R21): the names go with the run, a value never does; a name that is none is refused") { t in
            let p = TeamSuite.home()
            guard let d = desk(t, p), let r = try? make(d, env: ["B_TOKEN", "A_KEY"]) else { return t.fail("not made") }
            t.expectEqual(RoutineOrder((try? d.fire(r.id, key: nil, given: [:], by: "you"))?.payload)?.env, ["A_KEY", "B_TOKEN"])
            t.expectEqual(why { _ = try make(d, env: ["A=s3cret"]) }, "A=s3cret is not an environment variable's name")
        },

        // MARK: the tick (R03)

        TestCase("the tick: each due once, its run received with its words; nothing is started; not due, nothing") { t in
            let p = TeamSuite.home(), clock = Clock()
            guard let d = desk(t, p, clock), let r = try? make(d, "Report of {{date}}"), let trigger = try? d.schedule(r.id, cron: "0 9 * * *", zone: "UTC", label: nil) else { return t.fail("not made") }
            t.expectEqual(try? d.nextDue(), at(60))
            t.expectEqual((try? d.tick()).map { $0 == RoutineDesk.Ticked() }, true)
            clock.now = at(61)
            let out = try? d.tick()
            t.expectEqual(out?.received.map(\.dueAt), [at(60)])
            t.expectEqual(RoutineOrder(out?.received.first?.payload)?.title, "Report of 2026-07-15")
            t.expectEqual((try? d.tick())?.received.count, 0, "once")
            let after = try? d.trigger(trigger.id)
            t.expectEqual(after?.nextAt, at(60 + 1440))
            t.expectEqual(after?.lastFiredAt, at(61))
            t.expectEqual(after?.lastResult, "received 1")
            t.expectEqual(try? d.routine(r.id)?.lastTriggeredAt, at(61))
            t.expectEqual((try? d.runs(r.id))?.map(\.state), [.received])
            idle(t, p)
        },
        TestCase("routines-service :3217 :3193 the missed ones, each with its moment, or one; skipped while stopped, and not replayed after") { t in
            let p = TeamSuite.home(), clock = Clock()
            guard let d = desk(t, p, clock), let r = try? make(d, catchUp: .each), (try? d.schedule(r.id, cron: "0 * * * *", zone: "UTC", label: nil)) != nil else { return t.fail("not made") }
            clock.now = at(200)
            t.expectEqual((try? d.tick())?.received.map(\.dueAt), [at(60), at(120), at(180)])
            _ = TeamCommand.stop(paths: p, project: "shop", now: clock.now)
            clock.now = at(500)
            let stopped = try? d.tick()
            t.expectEqual(stopped?.received.count, 0)
            t.expectEqual(stopped?.skipped.map(\.dueAt), [at(240)])
            t.expectEqual((try? d.runs(r.id))?.filter { $0.state == .skipped }.map(\.error), ["stopped"])
            _ = TeamCommand.resume(paths: p, project: "shop", now: clock.now)
            t.expectEqual((try? d.tick())?.received.count, 0, "what passed while it was stopped is not run")
            clock.now = at(541)
            t.expectEqual((try? d.tick())?.received.map(\.dueAt), [at(540)])
        },
        TestCase("two at once: the tick is claimed by one, and the loss is written down") { t in
            let p = TeamSuite.home(), clock = Clock()
            guard let d = desk(t, p, clock), let r = try? make(d), (try? d.schedule(r.id, cron: "*/5 * * * *", zone: "UTC", label: nil)) != nil else { return t.fail("not made") }
            clock.now = at(6)
            let group = DispatchGroup(), box = Said()
            for i in 0..<8 {
                DispatchQueue.global().async(group: group) {
                    guard let other = try? RoutineDesk(paths: p, now: { clock.now }), let out = try? other.tick() else { return box.add("\(i) failed") }
                    if !out.received.isEmpty { box.add("\(i) received") }
                }
            }
            group.wait()
            t.expectEqual(box.all.count, 1, "\(box.all)")
            t.expectEqual((try? d.runs(r.id))?.count, 1)
            t.expectEqual((try? d.triggers(r.id))?.first?.nextAt, at(10))
        },
        TestCase("a run that cannot be made is failed and says why; the others go on; a broken schedule is said and waits for nobody") { t in
            let p = TeamSuite.home(), clock = Clock()
            guard let d = desk(t, p, clock), let bad = try? make(d, "Bad"), let ok = try? make(d, "Ok"), let broken = try? make(d, "Broken"),
                  (try? d.schedule(bad.id, cron: "0 9 * * *", zone: "UTC", label: nil)) != nil, (try? d.schedule(ok.id, cron: "0 9 * * *", zone: "UTC", label: nil)) != nil,
                  let t3 = try? d.schedule(broken.id, cron: "0 9 * * *", zone: "UTC", label: nil) else { return t.fail("not made") }
            let store = try? Store.open(p, now: { clock.now })
            _ = try? store?.write { tx in
                try tx.query("UPDATE routines SET variables = ? WHERE id = ?", [.text(#"{"declared":[{"name":"x"}],"env":[]}"#), .text(bad.id)])
                try tx.query("UPDATE routineTriggers SET cron = 'nonsense' WHERE id = ?", [.text(t3.id)])
            }
            clock.now = at(61)
            let out = try? d.tick()
            t.expectEqual(out?.received.map(\.routine), [ok.id])
            t.expectEqual((try? d.runs(bad.id))?.map { "\($0.state.rawValue) \($0.error ?? "")" }, ["failed Missing routine variables: x"])
            t.expectEqual(out?.broken.count, 1)
            t.expectEqual((try? d.tick())?.received.count, 0)
        },
        TestCase("routines-service :513 an edit moves the next moment; off and on starts from now; an edit of what fired meanwhile is refused") { t in
            let p = TeamSuite.home(), clock = Clock()
            guard let d = desk(t, p, clock), let r = try? make(d), let trigger = try? d.schedule(r.id, cron: "0 * * * *", zone: "Europe/Rome", label: "Hourly") else { return t.fail("not made") }
            let edited = try? d.reschedule(trigger.id, cron: "30 * * * *", label: "Half past", fallbackZone: "UTC")
            t.expectEqual(edited?.nextAt, at(30))
            t.expectEqual(edited?.timezone, "Europe/Rome")
            t.expectEqual(why { try d.enable(trigger.id, false) }, nil)
            clock.now = at(500)
            t.expectEqual((try? d.tick())?.received.count, 0)
            t.expectEqual(why { try d.enable(trigger.id, true) }, nil)
            t.expectEqual((try? d.trigger(trigger.id))?.nextAt, at(510))
            t.expectEqual((try? d.tick())?.received.count, 0, "what passed while it was off is not missed")
            for event in [RoutineState.Event.pause, .resume, .archive, .restore] { t.expectEqual(why { _ = try d.move(r.id, event, by: "you") }, nil, event.rawValue) }
            t.expectEqual(try? d.routine(r.id)?.state, .paused, "back, and never firing by itself")
            t.expectEqual(why { _ = try d.move(r.id, .archive, by: "you") }, nil)
            t.expectEqual(why { _ = try d.fire(r.id, key: nil, given: [:], by: "you") }, "an archived routine does not run")
            t.expectEqual(why { _ = try d.schedule(r.id, cron: "0 * * * *", zone: "UTC", label: nil) }, "an archived routine takes no schedule")
            t.expectNotNil(why { _ = try d.move(r.id, .resume, by: "you") })
        },
        TestCase("the tick killed between the claim and the commit leaves the tick as it was, and the next one takes it") { t in
            let p = TeamSuite.home(), clock = Clock()
            guard let d = desk(t, p, clock), let r = try? make(d), let trigger = try? d.schedule(r.id, cron: "0 9 * * *", zone: "UTC", label: nil) else { return t.fail("not made") }
            clock.now = at(61)
            struct Killed: Error {}
            let store = try? Store.open(p, now: { clock.now })
            _ = try? store?.write { tx in
                _ = try tx.claim(Engine.RoutineTrigger.self, trigger.id, column: "nextAt", seen: .text("2026-07-15T09:00:00.000Z"), set: ["nextAt": .text("2026-07-16T09:00:00.000Z")], by: "tick")
                throw Killed()
            }
            t.expectEqual((try? d.trigger(trigger.id))?.nextAt, at(60), "nothing is lost")
            t.expectEqual((try? d.tick())?.received.count, 1)
        },

        // MARK: dispatch (R15)

        TestCase("routines-service :1714 :1839 a run is item_created only after its wake is queued, with the words it was received with") { t in
            let p = TeamSuite.home()
            guard let d = desk(t, p), let r = try? make(d, "Say {{date}}"), let run = try? d.fire(r.id, key: nil, given: [:], by: "you") else { return t.fail("not made") }
            var order: [String] = [], stateAtWake: RoutineRunState?
            let done = try? d.dispatch(run.id, .init(make: { _, o, _, _ in order.append("made \(o.title)"); return "item-1" }, wake: { item in
                stateAtWake = (try? d.runs(r.id))?.first?.state
                Thread.sleep(forTimeInterval: 0.02)
                order.append("woke \(item)")
            }, unmake: { _ in order.append("unmade") }))
            t.expectEqual(order, ["made Say 2026-07-15", "woke item-1"])
            t.expectEqual(stateAtWake, .received)
            t.expectEqual(done?.state, .itemCreated)
            t.expectEqual(done?.item, "item-1")
            t.expectEqual(why { _ = try d.dispatch(run.id, .init(make: { _, _, _, _ in "x" }, wake: { _ in }, unmake: { _ in })) }, "a item_created run is not dispatched")
        },
        TestCase("routines-service :2600 a wake that cannot be queued: the run has failed, and its item is taken back") { t in
            let p = TeamSuite.home()
            guard let d = desk(t, p), let r = try? make(d), let run = try? d.fire(r.id, key: nil, given: [:], by: "you") else { return t.fail("not made") }
            struct Unavailable: Error, CustomStringConvertible { var description: String { "queue unavailable" } }
            var items: Set<String> = []
            let done = try? d.dispatch(run.id, .init(make: { _, _, _, _ in items.insert("item-1"); return "item-1" }, wake: { _ in throw Unavailable() }, unmake: { items.remove($0) }))
            t.expectEqual(done?.state, .failed)
            t.expectEqual(done?.error, "queue unavailable")
            t.expectNil(done?.item)
            t.expectEqual(items, [])
            guard let second = try? d.fire(r.id, key: nil, given: [:], by: "you") else { return t.fail("not made") }
            t.expectEqual((try? d.dispatch(second.id, .init(make: { _, _, _, _ in throw Unavailable() }, wake: { _ in t.fail("woken") }, unmake: { _ in t.fail("unmade") })))?.state, .failed)
        },

        // MARK: ids (R29)

        TestCase("routines-service :579 and routines-e2e :296 an id that is none is refused before the store is asked, on every verb") { t in
            let p = TeamSuite.home()
            guard let d = desk(t, p), let r = try? make(d) else { return t.fail("not made") }
            let id = r.id
            let bad = ["", String(id.prefix(16)), "not-an-id", id + " ", " " + id, id + "\n", "{" + id, id + "}", id + "-", id.replacingOccurrences(of: "-", with: "--"), "routine-g" + id.dropFirst(9),
                       id + "\0", "é" + id.dropFirst(), id.uppercased(), id.replacingOccurrences(of: "routine", with: "trigger"), "' OR 1=1 --"]
            for one in bad {
                t.expectNil(try? d.routine(one) ?? nil, one)
                t.expectNil(try? d.trigger(one) ?? nil, one)
                t.expectEqual(RoutineID.isOne(one, "routine"), false, one)
                for verb in ["show", "pause", "resume", "archive", "restore", "run"] where !one.isEmpty && !one.hasPrefix("-") {
                    t.expectEqual(run(p, ["routine", verb, "--routine", one]).code, 1, "\(verb) \(one)")
                }
            }
            let upper = "routine-" + id.dropFirst(8).prefix(8).uppercased() + id.dropFirst(16)
            t.expectEqual(RoutineID.isOne("routine-ABCDEF01" + id.dropFirst(16), "routine"), false, upper)
            t.expect(RoutineID.isOne(id, "routine"), id)
            // Before any query: with the tables gone, an id that is none is still no mistake of the store's.
            let store = try? Store.open(p)
            _ = try? store?.write { tx in
                try tx.query("ALTER TABLE routines RENAME TO routinesGone")
                try tx.query("ALTER TABLE routineTriggers RENAME TO routineTriggersGone")
            }
            for one in bad {
                t.expectEqual(why { _ = try d.routine(one) }, nil, one)
                if !RoutineID.isOne(one, "trigger") { t.expectEqual(why { _ = try d.trigger(one) }, nil, one) }
            }
            t.expectNotNil(why { _ = try d.routine(id) }, "and one that is asks it")
            _ = try? store?.write { tx in
                try tx.query("ALTER TABLE routinesGone RENAME TO routines")
                try tx.query("ALTER TABLE routineTriggersGone RENAME TO routineTriggers")
            }
            let gone = RoutineID.make("routine")
            t.expectEqual(run(p, ["routine", "show", "--routine", gone]).text, "no routine \(gone)")
            t.expectEqual((try? d.list(project: nil))?.count, 1, "nothing was changed")
        },
        TestCase("the verbs: when asks nothing of the store, and what is not said is asked for") { t in
            let p = TeamSuite.home()
            t.expectEqual(run(p, ["routine", "when", "--cron", "30 2 * * *", "--zone", "Europe/Rome", "--count", "2"]).text, "2026-07-16T00:30:00.000Z\n2026-07-17T00:30:00.000Z")
            t.expect(!FileManager.default.fileExists(atPath: p.stateDirectory + "/engine.db"), "no store was made")
            t.expectEqual(run(p, ["routine", "when", "--cron", "x", "--zone", "UTC"]).code, 1)
            t.expectEqual(run(p, ["routine", "when", "--cron", "0 0 * * *", "--zone", "UTC", "--count", "0"]).code, 2)
            t.expectEqual(run(p, ["routine", "new", "--project", "shop", "--title", "x", "--catch-up", "always"]).code, 2)
            t.expectEqual(run(p, ["routine", "new", "--project", "../x", "--title", "x"]).code, 1)
            t.expectEqual(run(p, ["routine", "tick"]).text, "the clock is off: nothing is received and no trigger moves (lampd routine clock on, by the person)")
            t.expectEqual(run(p, ["routine", "tick"]).code, 3)
            t.expectEqual(run(p, ["routine", "new", "--project", "shop", "--title", "{{n}}", "--role", "qa", "--variables", "-"], #"[{"name":"n","type":"number","defaultValue":3}]"#).code, 0)
            let id = (try? desk(t, p)?.list(project: "shop").first?.id) ?? ""
            t.expect(run(p, ["routine", "run", "--routine", id, "--var", "n=4"]).text.hasSuffix("received: 4\n· nothing carries runs out on this machine: they are received and wait (lampd config: registro and executor are off)"), "its words")
            t.expectEqual(run(p, ["routine", "run", "--routine", id, "--var", "n"]).code, 2)
            idle(t, p)
        },
    ])
}
