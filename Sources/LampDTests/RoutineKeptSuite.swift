import Foundation
import LampBoardCore
import LampDKit
import TestKit

/// Routines in the store: their changes, whose they are, their checks, offers and timers, and what became of their runs.
enum RoutineKeptSuite {

    typealias R = RoutineSuite
    typealias M = RoutineMoreSuite
    typealias Hands = RoutineMoreSuite.Hands
    static let t0 = R.t0
    static func at(_ m: Double) -> Date { R.at(m) }
    static func iso(_ s: String) -> Date { M.iso(s) }
    static func why(_ body: () throws -> Void) -> String? { R.why(body) }
    static func scheduled(_ t: Assertions, _ p: LampDPaths, _ clock: R.Clock, cron: String = "0 9 * * *", zone: String = "UTC", catchUp: Schedule.CatchUp = .skip) -> (RoutineDesk, Engine.Routine, Engine.RoutineTrigger)? {
        M.scheduled(t, p, clock, cron: cron, zone: zone, catchUp: catchUp)
    }
    static func team(_ p: LampDPaths, roles: [String] = ["qa", "dev"], director: String? = nil, folder: String? = nil) { M.team(p, roles: roles, director: director, folder: folder) }
    static func role(_ p: LampDPaths, _ name: String, _ state: RoleState) { M.role(p, name, state) }
    static func set(_ p: LampDPaths, wake id: String, _ state: WakeState) { M.set(p, wake: id, state) }
    static func engineRun(_ t: Assertions, _ p: LampDPaths, _ id: String, _ state: RunState, wake: String? = nil, as wakeState: WakeState = .delivered, role: String = "qa", started: Date = R.t0, ended: Date? = nil) {
        M.engineRun(t, p, id, state, wake: wake, as: wakeState, role: role, started: started, ended: ended)
    }

    static let suite = TestSuite("lampd: routines, kept", [

        // MARK: changed, and changed back (R12, R20)

        // theirs: server/src/__tests__/routines-service.test.ts › routine service live-execution coalescing › creates revision 1 on routine create and appends revisions for real updates only
        // theirs: server/src/__tests__/routines-service.test.ts › routine service live-execution coalescing › rejects stale routine baseRevisionId updates
        TestCase("routines-service :1299 :1432 one at the start, one for each real change, none for the same thing again; an older base is refused") { t in
            let p = TeamSuite.home()
            guard let d = R.desk(t, p), let r = try? R.make(d) else { return t.fail("not made") }
            t.expectEqual((try? d.revisions(r.id))?.map { "\($0.n) \($0.summary) \($0.by)" }, ["1 Created you"])
            var change = RoutineDesk.Change()
            change.title = "Weekly report"
            let out = try? d.update(r.id, base: 1, change, asker: .person)
            t.expectEqual(out?.revision, 2)
            t.expectEqual(out?.lines, ["- Name: Daily report", "+ Name: Weekly report"])
            t.expectEqual(out?.undo, "lampd routine restore-to --routine \(r.id) --revision 1")
            let same = try? d.update(r.id, base: 2, change, asker: .person)
            t.expectEqual(same?.revision, 2, "nothing changed")
            t.expectNil(same?.undo)
            t.expectEqual(why { _ = try d.update(r.id, base: 1, change, asker: .person) }, "it changed meanwhile: it is at revision 2, not 1. Read it again")
            t.expectEqual(why { _ = try d.update(r.id, base: nil, RoutineDesk.Change(), asker: .person) }, "nothing to change was said")
            t.expectEqual((try? d.revisions(r.id))?.count, 2)
            t.expectNotNil(why { _ = try Store.open(p).write { try $0.query("UPDATE routineRevisions SET summary = 'x'") } }, "a revision is never changed")
            t.expectNotNil(why { _ = try Store.open(p).write { try $0.query("DELETE FROM routineRevisions") } })
        },
        // theirs: server/src/__tests__/routines-service.test.ts › routine service live-execution coalescing › stores routine env in revisions, syncs routine secret bindings, and stamps runs with the dispatch revision
        // theirs: server/src/__tests__/routines-service.test.ts › routine service live-execution coalescing › restores an older routine revision append-only and preserves run history
        // theirs: server/src/__tests__/routines-service.test.ts › routine service live-execution coalescing › rejects restoring the current latest routine revision
        TestCase("routines-service :1348 :1448 :1497 the names of its secrets are in it, a run says which it was of; an older one is written again as a new one, and the runs stay") { t in
            let p = TeamSuite.home()
            guard let d = R.desk(t, p), let r = try? R.make(d, env: ["B_KEY"]) else { return t.fail("not made") }
            let before = try? d.fire(r.id, key: nil, given: [:], by: "you")
            var change = RoutineDesk.Change()
            (change.title, change.env) = ("Other", ["C_KEY"])
            _ = try? d.update(r.id, base: 1, change, asker: .person)
            let after = try? d.fire(r.id, key: nil, given: [:], by: "you")
            t.expectEqual([before, after].map { run in (try? d.detail(run: run?.id ?? ""))?.revision }, [1, 2])
            t.expectEqual((try? d.revisions(r.id))?.map(\.snapshot.routine.env), [["C_KEY"], ["B_KEY"]])
            let back = try? d.restore(r.id, to: 1, asker: .person)
            t.expectEqual(back?.revision, 3)
            t.expectEqual(back?.routine.title, "Daily report")
            t.expectEqual((try? d.revisions(r.id))?.first?.snapshot.routine.env, ["B_KEY"], "the names of its secrets come back with it (a planted fault survived here)")
            t.expectEqual((try? d.revisions(r.id))?.first?.restoredFrom, 1)
            t.expectEqual((try? d.revisions(r.id))?.map(\.n), [3, 2, 1])
            t.expectEqual((try? d.runs(r.id))?.count, 2)
            t.expectEqual(why { _ = try d.restore(r.id, to: 3, asker: .person) }, "it is at revision 3 already")
            t.expectEqual(why { _ = try d.restore(r.id, to: 9, asker: .person) }, "no revision 9 of \(r.id)")
        },
        // theirs: server/src/__tests__/routines-service.test.ts › routine service live-execution coalescing › blocks agents from restoring routine revisions assigned to another agent
        // theirs: server/src/__tests__/routines-service.test.ts › routine service live-execution coalescing › blocks restoring routine revisions assigned to agents that are no longer assignable
        // theirs: server/src/__tests__/routines-routes.test.ts › routine routes › restores routine revisions with existing routine-management permissions
        TestCase("routines-service :1558 :1588 and routines-routes :502 a role changes and brings back its own alone; one whose role is gone comes back to nobody") { t in
            let p = TeamSuite.home()
            team(p)
            guard let d = R.desk(t, p), let r = try? R.make(d) else { return t.fail("not made") }
            var change = RoutineDesk.Change()
            change.role = .some("dev")
            _ = try? d.update(r.id, base: nil, change, asker: .person)
            t.expectEqual(why { _ = try d.restore(r.id, to: 1, asker: .role(project: "shop", role: "dev")) }, "dev may bring back its own routines alone")
            t.expectNotNil(why { _ = try d.restore(r.id, to: 1, asker: .agent) })
            var words = RoutineDesk.Change()
            words.text = .some("Count them.")
            t.expectEqual(why { _ = try d.update(r.id, base: nil, words, asker: .role(project: "shop", role: "qa")) }, "qa may change its own routines alone")
            t.expectEqual(why { _ = try d.update(r.id, base: nil, words, asker: .agent) }, "only the person, or the role whose it is, changes a routine")
            let own = try? d.update(r.id, base: nil, words, asker: .role(project: "shop", role: "dev"))
            t.expectEqual(own?.routine.description, "Count them.")
            t.expectEqual((try? d.revisions(r.id))?.first?.by, "shop/dev")
            t.expectEqual((try? d.restore(r.id, to: 2, asker: .role(project: "shop", role: "dev")))?.revision, 4, "its own it may")
            for (field, said) in [({ (c: inout RoutineDesk.Change) in c.role = .some("qa") }, "who does it is the person's to say"), ({ $0.env = ["A_KEY"] }, "the secrets it may read are the person's to say")] {
                var c = RoutineDesk.Change()
                field(&c)
                t.expectEqual(why { _ = try d.update(r.id, base: nil, c, asker: .role(project: "shop", role: "dev")) }, said)
            }
            team(p, roles: ["dev"])
            t.expectEqual(why { _ = try d.restore(r.id, to: 1, asker: .person) }, "cannot be given to qa: shop has no role qa")
        },
        // theirs: server/src/__tests__/routine-tools.test.ts › routine tools › changes a routine and its schedule in one call, files it, and reports each undo
        // theirs: server/src/__tests__/routine-tools.test.ts › routine tools › leaves the zone to the server when none is given, and turns schedules off with null
        // theirs: server/src/__tests__/routine-tools.test.ts › routine tools › refuses an empty change and a weekly schedule without its day
        // theirs: server/src/__tests__/routine-tools.test.ts › routine tools › says what was saved when filing fails after the routine changed
        TestCase("routine-tools :60 :88 :107 :124 a routine and its schedule in one change, with how it goes back; a wrong one changes neither; the zone stays when none is said; no schedule turns it off") { t in
            let p = TeamSuite.home(), clock = R.Clock()
            guard let (d, r, s) = scheduled(t, p, clock, cron: "0 9 * * 1", zone: "Europe/Rome") else { return }
            func verb(_ more: [String]) -> (code: Int32, text: String) { R.run(p, ["routine", "update", "--routine", r.id] + more, "", clock) }
            let n = (try? d.routine(r.id))?.revision ?? 0
            var out = verb(["--title", "Links", "--cron", "0 10 * * 1"])
            t.expectEqual(out.code, 0, out.text)
            for line in ["revision \(n + 1)", "- Name: Daily report", "+ Name: Links", "- schedule: 0 9 * * 1 Europe/Rome", "+ schedule: 0 10 * * 1 Europe/Rome", "· back: lampd routine restore-to --routine \(r.id) --revision \(n)"] {
                t.expect(out.text.contains(line), "\(line): \(out.text)")
            }
            t.expectEqual((try? d.trigger(s.id))?.nextAt, iso("2026-07-20T08:00:00Z"))
            // Half of it wrong, none of it is done.
            t.expectEqual(verb(["--title", "Never", "--cron", "0 10 31 2 *"]).code, 1)
            t.expectEqual((try? d.routine(r.id))?.title, "Links")
            t.expectEqual(verb([]).text, "nothing to change was said")
            t.expectEqual(verb(["--busy", "sometimes"]).code, 2)
            out = verb(["--no-schedule"])
            t.expect(out.text.contains("+ schedule: 0 10 * * 1 Europe/Rome off"), out.text)
            t.expectEqual((try? d.trigger(s.id))?.enabled, false)
            t.expectEqual(verb(["--cron", "0 11 * * *", "--zone", "UTC"]).code, 0)
            t.expectEqual((try? d.trigger(s.id)).map { "\($0.enabled) \($0.timezone ?? "")" }, "true UTC")
            // A required word with nothing in it cannot run by the clock.
            t.expectEqual(verb(["--text", "Open {{site}}"]).text, "Scheduled routines require defaults for required variables: site")
            t.expectNil((try? d.routine(r.id))?.description)
            out = R.run(p, ["routine", "restore-to", "--routine", r.id, "--revision", "\(n)"], "", clock)
            t.expectEqual(out.code, 0, out.text)
            t.expectEqual((try? d.trigger(s.id)).map { "\($0.enabled) \($0.cron ?? "") \($0.timezone ?? "")" }, "true 0 9 * * 1 Europe/Rome")
            t.expect(R.run(p, ["routine", "revisions", "--routine", r.id], "", clock).text.contains("Restored revision \(n)"), "in the list")
        },
        // theirs: server/src/__tests__/routine-tools.test.ts › routine tools › passes every filter to the routine list, so they apply before the limit
        // theirs: server/src/__tests__/routines-service.test.ts › routine service live-execution coalescing › filters listed routines by project
        // theirs: server/src/__tests__/routines-routes.test.ts › routine routes › passes project filters to the routine list service
        TestCase("routine-tools :42, routines-service :766 and routines-routes :338 listed by project, words and state") { t in
            let p = TeamSuite.home()
            guard let d = R.desk(t, p), let a = try? R.make(d, "Links"), (try? R.make(d, "Draft", role: nil)) != nil else { return t.fail("not made") }
            _ = try? d.create(project: "docs", title: "Elsewhere", text: nil, role: "qa", catchUp: .skip, inputs: RoutineInputs(), by: "you")
            func list(_ more: [String]) -> [String] { R.run(p, ["routine", "list"] + more).text.split(separator: "\n").compactMap { $0.components(separatedBy: "  ").last } }
            t.expectEqual(list(["--project", "shop"]).sorted(), ["Draft", "Links"])
            t.expectEqual(list(["--words", "links"]), ["Links"])
            t.expectEqual(list(["--state", "draft"]), ["Draft"])
            t.expectEqual(list(["--state", "on", "--project", "shop"]), ["Links"])
            _ = try? d.move(a.id, .archive, by: "you")
            t.expectEqual(list(["--project", "shop"]), ["Draft"])
            t.expectEqual(list(["--state", "archived"]), ["Links"])
            t.expectEqual(R.run(p, ["routine", "list", "--state", "odd"]).code, 2)
            let json = R.run(p, ["routine", "list", "--json"]).text
            let decoder = JSONDecoder()
            decoder.dateDecodingStrategy = .iso8601
            t.expectEqual((try? decoder.decode(RoutinePayload.List.self, from: Data(json.utf8)))?.routines.map(\.title).sorted(), ["Draft", "Elsewhere"], json)
        },

        // MARK: assignability (R16)

        // theirs: server/src/__tests__/routines-service.test.ts › routine service live-execution coalescing › blocks routine reassignment to agents under terminated managers
        // theirs: server/src/__tests__/routines-service.test.ts › routine service live-execution coalescing › blocks manual routine runs when the persisted assignee is no longer assignable
        // theirs: server/src/__tests__/routines-service.test.ts › routine service live-execution coalescing › rejects enabling automation for routines without a default agent
        TestCase("routines-service :1614 :1661 :2419 not given to one whose boss is gone, not run for one that is gone, not turned on for nobody") { t in
            let p = TeamSuite.home(), folder = p.home + "/shop", hands = Hands()
            for (path, text) in ["TEAM.md": "---\nname: S\ndescription: d\nschema: agentcompanies/v1\nmanager: agents/lead/AGENTS.md\n---\n", ".lampboard.yaml": "mode: org\ndirector: lead\naccount: default\n",
                                 "agents/lead/AGENTS.md": "---\nname: L\n---\n\nW.\n", "agents/mid/AGENTS.md": "---\nname: M\nreportsTo: lead\n---\n\nW.\n", "agents/dev/AGENTS.md": "---\nname: D\nreportsTo: mid\n---\n\nW.\n",
                                 "agents/qa/AGENTS.md": "---\nname: Q\nreportsTo: lead\n---\n\nW.\n"] { SkillVerbSuite.put(folder, path, text) }
            team(p, roles: ["lead", "mid", "dev", "qa"], director: "lead", folder: folder)
            guard let d = R.desk(t, p), let r = try? R.make(d) else { return t.fail("not made") }
            role(p, "mid", .terminated)
            var change = RoutineDesk.Change()
            change.role = .some("dev")
            t.expectEqual(why { _ = try d.update(r.id, base: nil, change, asker: .person) }, "cannot be given to dev: dev is under mid, who is terminated")
            guard let run = try? d.fire(r.id, key: nil, given: [:], by: "you") else { return t.fail("not fired") }
            role(p, "qa", .terminated)
            t.expectEqual(why { _ = try d.fire(r.id, key: nil, given: [:], by: "you") }, "cannot be given to qa: qa is terminated")
            let out = try? d.dispatch(run.id, hands.dispatch())
            t.expectEqual(out?.state, .failed, "and the one received before is not given")
            t.expectEqual(hands.made, [])
            t.expectEqual((try? d.page(r.id))?.routine.refused, "qa is terminated")
            t.expectEqual((try? d.page(r.id))?.history.first?.word, .notStarted)
            guard let draft = try? R.make(d, role: nil), let s = try? d.schedule(draft.id, cron: "0 9 * * *", zone: "UTC", label: nil) else { return t.fail("not made") }
            t.expectEqual(why { try d.enable(s.id, true) }, "cannot be given to nobody: a routine with no role is a draft: it runs for nobody")
        },

        // MARK: standing checks (R18)

        TestCase("a standing check fires for no clock; its role says what came of it, once told, and the next wake reads it") { t in
            let p = TeamSuite.home(), clock = R.Clock()
            guard let d = R.desk(t, p, clock), let r = try? d.create(project: "shop", title: "Look at the sign-ups", text: "Any?", role: "qa", catchUp: .skip, inputs: RoutineInputs(), by: "you"),
                  let s = try? d.stand(r.id, label: nil, by: "you") else { return t.fail("not made") }
            t.expectNotNil(why { _ = try d.stand(r.id, label: nil, by: "you") }, "one is enough")
            try? d.turn(true, by: .person)
            clock.now = at(5000)
            t.expectEqual((try? d.tick())?.isEmpty, true)
            let qa = RoutineAsker.role(project: "shop", role: "qa")
            t.expect(R.run(p, ["routine", "standing", "--role", "shop/qa"]).text.contains("1. Look at the sign-ups (\(r.id))"), "told")
            for who in [RoutineAsker.person, .agent, .role(project: "shop", role: "dev"), .role(project: "docs", role: "qa")] {
                t.expectEqual(why { _ = try d.report(r.id, .nothingNeeded, note: nil, asker: who) }, "only the role that does this check says what came of it", "\(who)")
            }
            t.expectEqual(why { _ = try d.report(r.id, .acted, note: nil, asker: qa) }, "a check that acted says what it did")
            let run = try? d.report(r.id, .acted, note: "answered 2", asker: qa, run: "run-3")
            t.expectEqual(run?.state, .completed)
            t.expectEqual((try? d.trigger(s.id))?.lastResult, "acted: answered 2")
            t.expect((try? d.standing(project: "shop", role: "qa"))?.first?.last == .init(at: at(5000), outcome: .acted, note: "answered 2"), "read at the next wake")
            let row = (try? d.page(r.id))?.history.first
            t.expectEqual(row.map { "\($0.word.rawValue) \($0.detail) \($0.source) \($0.causedBy ?? "")" }, "finished answered 2 standing run-3")
            t.expectEqual((try? d.page(r.id))?.routine.kind, .standing)
            // A wake that said nothing of it, and one that did.
            engineRun(t, p, "quiet", .succeeded, started: at(5010), ended: at(5020))
            engineRun(t, p, "said", .succeeded, started: at(4990), ended: at(5005))
            engineRun(t, p, "before", .succeeded, started: at(-10), ended: at(-5))
            t.expectEqual((try? d.page(r.id))?.history.map { "\($0.word.rawValue) \($0.causedBy ?? "")" }, ["did_not_report quiet#1", "finished run-3"])
            _ = try? d.move(r.id, .pause, by: "you")
            t.expectEqual(why { _ = try d.report(r.id, .nothingNeeded, note: nil, asker: qa) }, "this check is paused or put away: there is nothing to say")
            t.expectEqual((try? d.standing(project: "shop", role: "qa"))?.count, 0)
            guard let plain = try? R.make(d) else { return }
            t.expectEqual(why { _ = try d.report(plain.id, .nothingNeeded, note: nil, asker: qa) }, "this routine is no standing check")
        },

        // MARK: a trigger put away, and back (R31)

        // theirs: server/src/__tests__/routines-service.test.ts › routine service live-execution coalescing › excludes removed schedules from dispatch and resumes them after Undo
        TestCase("routines-service :3178 put away it fires for nothing and is in no list; brought back it goes on from now") { t in
            let p = TeamSuite.home(), clock = R.Clock()
            guard let (d, r, s) = scheduled(t, p, clock, cron: "0 * * * *", catchUp: .each) else { return }
            t.expectEqual(R.run(p, ["routine", "put-away", "--trigger", s.id], "", clock).text, "\(s.id) put away")
            t.expectEqual((try? d.triggers(r.id))?.count, 0)
            t.expectNil(try? d.nextDue() ?? nil)
            clock.now = at(500)
            t.expectEqual((try? d.tick())?.isEmpty, true)
            t.expectEqual(R.run(p, ["routine", "bring-back", "--trigger", s.id], "", clock).text, "\(s.id) back")
            t.expectEqual((try? d.trigger(s.id))?.nextAt, at(540))
            clock.now = at(541)
            t.expectEqual((try? d.tick())?.received.map(\.dueAt), [at(540)], "what passed while it was away is not made up")
            t.expectEqual((try? d.revisions(r.id))?.prefix(2).map(\.summary), ["Brought a trigger back", "Put a trigger away"])
            _ = try? d.move(r.id, .archive, by: "you")
            t.expectNotNil(why { _ = try d.archive(s.id, true, by: "you") })
        },

        // MARK: many at once, a copy (R25)

        // theirs: cli/src/__tests__/routines.test.ts › disableAllRoutinesInConfig › pauses only non-archived routines for the selected company
        TestCase("cli/routines :117 all paused, and all on again but the one the person had paused alone; a copy is paused and fires for nothing") { t in
            let p = TeamSuite.home()
            guard let d = R.desk(t, p), let a = try? R.make(d, "A"), let b = try? R.make(d, "B"), let c = try? R.make(d, "C"), let other = try? d.create(project: "docs", title: "D", text: nil, role: "qa", catchUp: .skip, inputs: RoutineInputs(), by: "you") else { return t.fail("not made") }
            _ = try? d.move(b.id, .pause, by: "you")
            _ = try? d.move(c.id, .archive, by: "you")
            func states() -> [String] { [a, b, c, other].map { (try? d.routine($0.id))?.state.rawValue ?? "" } }
            t.expectEqual(R.run(p, ["routine", "pause-all", "--project", "shop"]).code, 0)
            t.expectEqual(states(), ["paused", "paused", "archived", "active"])
            t.expectEqual(R.run(p, ["routine", "resume-all"]).code, 0)
            t.expectEqual(states(), ["active", "paused", "archived", "active"])
            t.expectEqual(R.run(p, ["routine", "resume-all"]).text, "nothing to resume")
            let copy = try? d.duplicate(a.id, by: "you")
            t.expectEqual(copy.map { "\($0.title) \($0.state.rawValue)" }, "A, copy paused")
            t.expectEqual((try? d.triggers(copy?.id ?? ""))?.count, 0)
        },

        // MARK: what became of them (R30, R14)

        // theirs: server/src/__tests__/routine-execution-status-worker.test.ts › reconstructs a backlog in bounded keyset pages while retaining a scoped hint behind the cursor
        // theirs: server/src/__tests__/routine-execution-status-worker.test.ts › retains startup and first work during drain without passive owner calls
        // theirs: server/src/__tests__/routines-service.test.ts › routine service live-execution coalescing › moves transient routine run failures into completion context
        TestCase("routine-execution-status :90 :50 and routines-service :712 a run is over when its item is, whoever looks and whenever: a page at a time, after a restart too, and never while a wake of it is still to be") { t in
            let p = TeamSuite.home(), hands = Hands()
            guard let d = R.desk(t, p), let r = try? R.make(d, "n {{n}}", declared: [RoutineVariable(name: "n", type: .number)]) else { return t.fail("not made") }
            var runs: [Engine.RoutineRun] = []
            for n in 0..<8 {
                guard let run = try? d.fire(r.id, key: nil, given: ["n": .number(Double(n))], by: "you"), let out = try? d.dispatch(run.id, hands.dispatch(p)) else { return t.fail("not made") }
                runs.append(out)
            }
            t.expectEqual((try? d.reconcile())?.changed.count, 0, "all live")
            t.expectEqual((try? d.page(r.id))?.history.map(\.word), Array(repeating: .running, count: 8))
            set(p, wake: runs[0].item!, .cancelled)
            // Cut short, and to be taken up again: not failed.
            set(p, wake: runs[1].item!, .returned)
            _ = try? Store.open(p).write { tx in
                try tx.query("UPDATE wakes SET state = 'delivered' WHERE id IN (?, ?)", [.text(runs[2].item!), .text(runs[3].item!)])
                try tx.insert(Engine.Work(item: runs[2].item!, project: "shop", role: "qa", state: .done, at: t0))
                try tx.insert(Engine.Work(item: runs[3].item!, project: "shop", role: "qa", state: .cancelled, at: t0))
            }
            // As the engine says: one ended well, one works, one failed and is tried again, one failed for good.
            engineRun(t, p, "ok", .succeeded, wake: runs[4].item!)
            engineRun(t, p, "works", .running, wake: runs[5].item!)
            engineRun(t, p, "again", .failed, wake: runs[6].item!, as: .returned)
            engineRun(t, p, "over", .failed, wake: runs[7].item!)
            // Another lampd, after a restart, two at a time.
            guard let again = try? RoutineDesk(paths: p, now: { t0 }) else { return }
            var changed: [Engine.RoutineRun] = [], after: String?, pages = 0
            repeat {
                guard let page = try? again.reconcile(after: after, page: 2) else { return t.fail("not read") }
                (changed, after, pages) = (changed + page.changed, page.next, pages + 1)
            } while after != nil && pages < 9
            t.expectEqual(pages, 4)
            let states = runs.map { run in (try? d.runs(r.id))?.first { $0.id == run.id }.map { "\($0.state.rawValue) \($0.error ?? "")" } }
            t.expectEqual(states, ["failed its wake was cancelled", "item_created ", "completed ", "failed cancelled", "completed ", "item_created ", "item_created ", "failed max_turns"])
            t.expectEqual(changed.count, 5)
            t.expectEqual((try? d.page(r.id))?.history.map(\.word).sorted { $0.rawValue < $1.rawValue }, [.failed, .failed, .failed, .finished, .finished, .running, .running, .running])
            t.expectEqual((try? again.reconcile())?.changed.count, 0, "once")
            // The one that failed for good is taken up by a person, and passes: it failed, and it passed.
            engineRun(t, p, "taken", .succeeded, wake: runs[7].item!)
            t.expectEqual((try? again.reconcile())?.changed.map(\.id), [runs[7].id])
            let shown = (try? d.page(r.id))?.history.first { $0.id == runs[7].id }
            t.expectEqual(shown?.word, .failed)
            t.expectEqual(shown?.detail, "max_turns")
            t.expectEqual(shown?.passedAt, t0)
            t.expectEqual((try? again.reconcile())?.changed.count, 0, "once")
        },

        // MARK: the offer (R19): routine-suggestions.test.ts

        // theirs: server/src/__tests__/routine-suggestions.test.ts › routine suggestions › lets the assigned agent offer once on a finished task, with a server-derived cadence
        // theirs: server/src/__tests__/routine-suggestions.test.ts › routine suggestions › never offers for a cancelled task
        // theirs: server/src/__tests__/routine-suggestions.test.ts › routine suggestions › only lets the task's own agent make the offer
        // theirs: server/src/__tests__/routine-suggestions.test.ts › routine suggestions › refuses work a routine created, including its subtasks
        // theirs: server/src/__tests__/routine-suggestions.test.ts › routine suggestions › declining is quiet and final
        TestCase("routine-suggestions :152 :194 :226 :244 :486 offered once, by the role that did it, for work that is done and no routine made; declined it is not offered again") { t in
            let p = TeamSuite.home()
            guard let d = R.desk(t, p), let cadence = try? RoutineCadence(.weekly, dayOfWeek: .monday, time: "09:00") else { return }
            let task = RoutineDesk.OfferedTask(id: "t1", project: "shop", role: "qa", end: .done), qa = RoutineAsker.role(project: "shop", role: "qa")
            let offer = RoutineDesk.Offer(title: "Broken links", instructions: "Check every link.", message: "I can do it every Monday.", cadence: cadence)
            for who in [RoutineAsker.person, .agent, .role(project: "shop", role: "dev"), .role(project: "docs", role: "qa")] { t.expectNotNil(why { try d.offer(task, offer, asker: who) }, "\(who)") }
            for (end, routine, first) in [(RoutineDesk.OfferedTask.End.cancelled, false, false), (.done, true, false), (.done, false, true)] {
                t.expectNotNil(why { try d.offer(.init(id: "t0", project: "shop", role: "qa", end: end, fromRoutine: routine, isFirst: first), offer, asker: qa) })
            }
            t.expectEqual(why { try d.offer(task, offer, asker: qa) }, nil)
            t.expectEqual(why { try d.offer(task, offer, asker: qa) }, "it was offered already")
            t.expectEqual((try? d.offers(project: "shop"))?.map { "\($0.title) \($0.cron) \($0.words)" }, ["Broken links 0 9 * * 1 Every Monday at 9 AM"])
            t.expectEqual((try? d.offers(project: "docs"))?.count, 0)
            t.expectNotNil(why { try d.decline("t1", asker: qa) }, "an agent does not answer for the person")
            t.expectEqual(why { try d.decline("t1", asker: .person) }, nil)
            t.expectEqual((try? d.offers())?.count, 0)
            t.expectEqual(why { _ = try d.accept(task, zone: "UTC", asker: .person) }, "it was declined")
            t.expectEqual(why { try d.offer(task, offer, asker: qa) }, "it was offered already")
            t.expectEqual((try? d.list(project: nil))?.count, 0)
        },
        // theirs: server/src/__tests__/routine-suggestions.test.ts › routine suggestions › holds an offer made before the task is done until it finishes successfully
        // theirs: server/src/__tests__/routine-suggestions.test.ts › routine suggestions › a person turns a task into a routine › makes one routine from a double submit
        // theirs: server/src/__tests__/routine-suggestions.test.ts › routine suggestions › a person turns a task into a routine › refuses work a routine created, the onboarding task, bar conversations, cancelled tasks, agents and the flag being off
        // theirs: server/src/__tests__/routine-suggestions.test.ts › routine suggestions › withdraws the offer when the task is cancelled
        // theirs: server/src/__tests__/routine-suggestions.test.ts › routine suggestions › reopens the offer when the routine cannot be created
        // theirs: server/src/__tests__/routine-suggestions.test.ts › routine suggestions › does not take over an accept that may still be running
        // theirs: server/src/__tests__/routine-suggestions.test.ts › routine suggestions › finishes an accept that a restart interrupted, archiving only the routine it had made
        TestCase("routine-suggestions :201 :546 :572 :599 :364 :456 :384 held until it is done; pressed twice it is one routine; what cannot be made leaves it open; one left half way is finished") { t in
            let p = TeamSuite.home(), clock = R.Clock()
            guard let d = R.desk(t, p, clock), let cadence = try? RoutineCadence(.daily, time: "09:00") else { return }
            let qa = RoutineAsker.role(project: "shop", role: "qa"), offer = RoutineDesk.Offer(title: "Links", instructions: "Check.", cadence: cadence)
            func task(_ id: String, _ end: RoutineDesk.OfferedTask.End = .done) -> RoutineDesk.OfferedTask { .init(id: id, project: "shop", role: "qa", end: end) }
            try? d.offer(task("a", .open), offer, asker: qa)
            t.expectEqual((try? d.offers(ended: { _ in false }))?.count, 0, "held")
            t.expectEqual(why { _ = try d.accept(task("a", .open), zone: "UTC", asker: .person) }, "it is not done yet")
            t.expectEqual(why { _ = try d.accept(task("a", .cancelled), zone: "UTC", asker: .person) }, "a cancelled task is not repeated")
            t.expectNotNil(why { _ = try d.accept(task("a"), zone: "UTC", asker: qa) })
            t.expectEqual(why { _ = try d.accept(task("a"), zone: "Nowhere/City", asker: .person) }, "Invalid timezone: Nowhere/City")
            t.expectEqual((try? d.offers())?.count, 1, "open again")
            t.expectEqual((try? d.list(project: "shop"))?.filter { $0.state != .archived }.count, 0, "and what was half made is put away")
            let made = try? d.accept(task("a"), zone: "Europe/Rome", asker: .person), twice = try? d.accept(task("a"), zone: "Europe/Rome", asker: .person)
            t.expectEqual(made?.id, twice?.id)
            t.expectEqual((try? d.triggers(made?.id ?? ""))?.map { "\($0.cron ?? "") \($0.timezone ?? "") \($0.label ?? "")" }, ["0 9 * * * Europe/Rome Every day at 9 AM"])
            t.expectEqual((try? d.routine(made?.id ?? ""))?.role, "qa")
            t.expectEqual((try? d.offers())?.count, 0)
            // Taken by another that may still be at it; once it is old, finished.
            try? d.offer(task("b"), offer, asker: qa)
            _ = try? Store.open(p).write { try $0.query("UPDATE routineOffers SET state = 'taken', takenAt = ? WHERE item = 'b'", [.text("2026-07-15T08:00:00.000Z")]) }
            t.expectEqual(why { _ = try d.accept(task("b"), zone: "UTC", asker: .person) }, "it is being accepted")
            clock.now = at(5)
            t.expectNotNil(try? d.accept(task("b"), zone: "UTC", asker: .person))
            try? d.offer(task("c"), offer, asker: qa)
            t.expectEqual(try? d.withdraw("c"), true)
            t.expectEqual((try? d.offers())?.count, 0)
        },

        // MARK: role timers (R28): agent-timer-deadlines.test.ts

        // theirs: server/src/__tests__/agent-timer-deadlines.test.ts › agent timer owned deadlines › claims a due timer only once and publishes its timestamp change at outer commit
        // theirs: server/src/__tests__/agent-timer-deadlines.test.ts › agent timer owned deadlines › dispatches at the saved deadline and reconstructs the following deadline after restart
        // theirs: server/src/__tests__/agent-timer-deadlines.test.ts › agent timer owned deadlines › disarms on pause and reactivates only after lifecycle resume completes
        TestCase("agent-timer-deadlines :485 :571 :505 due it is claimed once; after a restart from what is kept; held by STOP or a role that is gone it is not due") { t in
            let p = TeamSuite.home(), clock = R.Clock()
            team(p)
            guard let d = R.desk(t, p, clock) else { return }
            let utc = TimeZone(identifier: "UTC")!, timer = RoleTimer(enabled: true, every: 600)
            for who in [RoutineAsker.agent, .role(project: "shop", role: "qa")] { t.expectNotNil(why { try d.setTimer("shop", "qa", timer, asker: who) }, "a role gives itself nothing") }
            t.expectEqual(why { try d.setTimer("shop", "qa", timer, asker: .person) }, nil)
            func claim() -> [String] { ((try? d.claimTimers(zone: utc, workToDo: { _, _ in true })) ?? []).map(\.role) }
            clock.now = at(9)
            t.expectEqual(claim(), [])
            clock.now = at(10)
            let group = DispatchGroup(), box = Said()
            for _ in 0..<6 { DispatchQueue.global().async(group: group) { if let mine = try? RoutineDesk(paths: p, now: { at(10) }), let won = try? mine.claimTimers(zone: utc, workToDo: { _, _ in true }), !won.isEmpty { box.add("won") } } }
            group.wait()
            t.expectEqual(box.all, ["won"])
            guard let again = try? RoutineDesk(paths: p, now: { at(19) }) else { return }
            t.expectEqual((try? again.claimTimers(zone: utc, workToDo: { _, _ in true }))?.count, 0)
            clock.now = at(20)
            _ = TeamCommand.stop(paths: p, project: "shop", now: clock.now)
            t.expectEqual(claim(), [])
            _ = TeamCommand.resume(paths: p, project: "shop", now: clock.now)
            t.expectEqual(claim(), ["qa"])
            role(p, "qa", .terminated)
            clock.now = at(40)
            t.expectEqual(claim(), [])
            _ = try? Store.open(p).write { try $0.query("UPDATE roles SET state = 'ready'") }
            _ = try? Store.open(p).write { try $0.query("UPDATE routineTimers SET policy = '{\"enabled\":\"yes\"}'") }
            t.expectEqual(claim(), [], "one that cannot be read never wakes")
            t.expect(R.run(p, ["routine", "timers"]).text.hasPrefix("a role's clock is one: lampd work timer"), "the verb points to the one clock")
        },
        TestCase("agent-timer-deadlines: a role's timer wakes it with its standing checks, only with the switch on; the caps of the day count the engine's runs") { t in
            let p = TeamSuite.home(), clock = R.Clock()
            team(p)
            guard let d = R.desk(t, p, clock), let r = try? R.make(d, "Look"), (try? d.stand(r.id, label: nil, by: "you")) != nil else { return t.fail("not made") }
            // The engine's port, kept; the verb no longer arms a second clock (WakeRound.timers is the one).
            t.expectEqual(R.run(p, ["routine", "timer", "--role", "shop/qa", "--set", "-"], #"{"enabled":true,"every":600,"dailyRuns":1}"#, clock).code, 2)
            t.expectEqual(R.why { try d.setTimer("shop", "qa", RoleTimer(enabled: true, every: 600, dailyRuns: 1), asker: .person) }, nil)
            clock.now = at(30)
            var woken: [String] = []
            let round = RoutineRound(paths: p, wake: { woken.append("\($0)/\($1): \($2 ?? "")") }, zone: TimeZone(identifier: "UTC")!)
            _ = try? round.run(now: { clock.now })
            t.expectEqual(woken, [], "off")
            try? d.turn(true, by: .person)
            _ = try? round.run(now: { clock.now })
            t.expectEqual(woken.count, 1)
            t.expect(woken.first?.hasPrefix("shop/qa: Standing checks:") == true && woken.first?.contains("Look (\(r.id))") == true, woken.first ?? "")
            t.expectEqual((try? d.today("shop", "qa", since: at(-60)))?.runs, 0)
            engineRun(t, p, "one", .succeeded, started: at(31))
            engineRun(t, p, "other", .succeeded, role: "dev", started: at(31))
            t.expectEqual((try? d.today("shop", "qa", since: at(-60)))?.runs, 1)
            clock.now = at(60)
            _ = try? round.run(now: { clock.now })
            t.expectEqual(woken.count, 1, "its day's one run is done: not before tomorrow")
            clock.now = at(60 * 24 + 60)
            _ = try? round.run(now: { clock.now })
            t.expectEqual(woken.count, 2, "tomorrow")
            t.expectEqual(R.why { try d.setTimer("shop", "nobody", RoleTimer(enabled: true, every: 60), asker: .person) }, "cannot be given to nobody: shop has no role nobody")
            t.expectEqual(R.run(p, ["routine", "timer", "--role", "shop"]).code, 2)
        },
    ])
}
