import Foundation
import LampBoardCore
import TestKit

/// Recurring work on the screen (mock 6): the list, a routine's page, the sheet
/// that makes one. Sunday, 29 November 2026, 09:27 in Rome.
enum RecurringSuite {

    static let now = ISO8601DateFormatter().date(from: "2026-11-29T08:27:00Z")!
    static let rome = TimeZone(identifier: "Europe/Rome")!
    static func at(_ s: String) -> Date { ISO8601DateFormatter().date(from: s)! }
    static func id(_ n: Int) -> String { "routine-00000000-0000-4000-8000-" + String(format: "%012d", n) }

    static func routine(_ n: Int = 1, _ title: String = "Check every link", project: String = "docs-site", role: String? = "docs", cron: String? = "0 9 * * 1",
                        state: RoutineWire.State = .active, last: RoutineRunWire.State? = nil, why: String? = nil, text: String = "Open every link.") -> RoutineWire {
        RoutineWire(id: id(n), project: project, title: title, text: text, role: role, state: state,
                    triggers: cron.map { [RoutineTriggerWire(id: "trigger-00000000-0000-4000-8000-" + String(format: "%012d", n), cron: $0, zone: "Europe/Rome", next: at("2026-11-30T08:00:00Z"))] } ?? [],
                    last: last.map { RoutineRunWire(id: "run", state: $0, at: at("2026-11-27T08:00:00Z"), why: why) })
    }
    static let can = ["list", "history", "create", "reschedule", "pause", "resume", "archive", "restore", "run"]
    static func machine(_ routines: [RoutineWire], host: String = "lab", reachable: Bool = true, at: Date = now, timer: Bool = true, can: [String] = can,
                        stopped: [String] = [], broken: String? = nil) -> RecurringMachine {
        RecurringMachine(host: host, wire: RoutinesWire(at: at, can: can, timer: timer, carries: timer, routines: routines, stopped: stopped, broken: broken), reachable: reachable)
    }
    static func list(_ m: [RecurringMachine], _ look: RecurringList.Look = .init()) -> RecurringList { .make(m, look: look, now: now, here: rome) }
    static func page(_ m: RecurringMachine, _ r: RoutineWire) -> RecurringPage { .make(m, r, now: now, here: rome) }

    static let suite = TestSuite("Recurring work", [

        // MARK: words

        TestCase("A schedule in words: day, weekday, a day of the week, of the month, minutes, hours, and its own times") { t in
            let said = ["0 9 * * *": "Every day at 09:00", "0 8 * * 1-5": "Every weekday at 08:00", "0 9 * * 1": "Every Monday at 09:00", "5 17 * * 0": "Every Sunday at 17:05",
                        "0 9 3 * *": "Every month on day 3 at 09:00", "*/15 * * * *": "Every 15 minutes", "0 */4 * * *": "Every 4 hours",
                        "0 9 * 2 1": "At its own times", "0 9,17 * * *": "At its own times", "0 9 * *": ""]
            for (cron, words) in said { t.expectEqual(RecurringWords.schedule(cron), words, cron) }
            t.expectEqual(RecurringWords.city("America/New_York"), "New York")
            t.expectEqual(RecurringWords.city("UTC"), "UTC")
        },
        TestCase("The past, as the history says it: today, yesterday, this month, another, another year") { t in
            for (date, words) in ["2026-11-29T07:58:00Z": "Today 08:58", "2026-11-28T17:02:00Z": "Yesterday 18:02", "2026-11-27T08:00:00Z": "Fri 27, 09:00",
                                  "2026-10-31T14:20:00Z": "Sat 31 Oct, 15:20", "2025-11-03T08:00:00Z": "Mon 3 Nov 2025, 09:00"] {
                t.expectEqual(RecurringWords.past(at(date), now: now, zone: rome), words)
            }
        },
        TestCase("The words of a routine, the names in braces apart; braces that are no name stay words") { t in
            let p = RecurringWords.pieces("Open {{site}}. Say {{ how_many }} of {{2}} {{")
            t.expectEqual(p.map(\.text), ["Open ", "site", ". Say ", "how_many", " of {{2}}", " {{"])
            t.expectEqual(p.map(\.isName), [false, true, false, true, false, false])
        },

        // MARK: the list

        TestCase("The list, by project, each row with its time, who does it, its next moment and what came of it") { t in
            let l = list([machine([routine(last: .finished, why: "3 broken of 1,480, fixed"), routine(2, "Weekly sales note", project: "shop", role: "writer", cron: "0 17 * * 5")])])
            t.expectEqual(l.shape, .list)
            t.expectEqual(l.sections.map(\.project), ["docs-site", "shop"])
            let row = l.sections.first?.rows.first
            t.expectEqual(row?.sub, "Every Monday at 09:00 · docs")
            t.expectEqual(row?.next, "Mon 30 Nov, 09:00")
            t.expectEqual(row?.last, "3 broken of 1,480, fixed")
            t.expectEqual(row?.tone, .good)
            t.expectEqual(l.sections.last?.rows.first?.next, "Fri 4 Dec, 17:00")
            t.expectEqual(l.notes, [])
            t.expectEqual(l.projects, ["docs-site", "shop"])
        },
        TestCase("The right of a row: draft, paused, off, project paused, never, running now; its lamp with it") { t in
            func row(_ r: RoutineWire, _ stopped: [String] = []) -> RecurringList.Row { RecurringList.row(machine([r], stopped: stopped), r, now: now) }
            t.expectEqual(row(routine(role: nil, state: .paused)).next, "draft")
            t.expectEqual(row(routine(role: nil, state: .paused)).lamp, .draft)
            t.expectEqual(row(routine(role: nil)).last, "No role yet")
            t.expectEqual(row(routine(state: .paused)).next, "paused")
            t.expectEqual(row(routine(state: .paused)).lamp, .paused)
            t.expectEqual(row(routine(), ["docs-site"]).next, "project paused")
            t.expectEqual(row(routine(), ["shop"]).next, "Mon 30 Nov, 09:00")
            t.expectEqual(row(routine(cron: "0 9 30 2 *")).next, "never")
            t.expectEqual(row(routine(cron: nil)).sub, "Only when you run it · docs")
            var off = routine()
            off.triggers[0].on = false
            t.expectEqual(row(off).next, "paused")
            var live = routine()
            live.live = RoutineRunWire(id: "r", state: .running, at: now)
            t.expectEqual(row(live).next, "running now")
            t.expectEqual(row(live).lamp, .working)
            t.expectEqual(row(routine(last: .notStarted, why: "The task could not be given to docs")).lamp, .stopped)
            t.expectEqual(row(routine(last: .received)).last, "Received, waiting", "received is not running")
            t.expectEqual(row(routine(last: .received)).lamp, .idle)
            t.expectEqual(row(routine(last: .received)).next, "Mon 30 Nov, 09:00")
        },
        TestCase("Skipped because of STOP is said as the project's pause; a failure is a warning, what was not started is not fine") { t in
            t.expectEqual(RecurringWords.last(routine(last: .skipped, why: "stopped")).text, "Skipped: the project was paused")
            t.expectEqual(RecurringWords.last(routine(last: .skipped, why: "Nothing changed")).text, "Skipped: nothing changed")
            t.expectEqual(RecurringWords.last(routine(last: .failed, why: "Site down")).tone, .warn)
            t.expectEqual(RecurringWords.last(routine(last: .refused, why: "Wrong signature")).text, "Refused: wrong signature")
        },
        TestCase("Search, project, on, paused, not fine; put away is in none of them; no match is not an empty list") { t in
            let m = [machine([routine(1, "Alpha", project: "shop", role: "writer"), routine(2, "Beta", state: .paused), routine(3, "Gamma", role: nil, state: .paused),
                              routine(4, "Delta", last: .failed), routine(5, "Gone", state: .archived)])]
            func names(_ look: RecurringList.Look) -> [String] { list(m, look).sections.flatMap { $0.rows.map(\.name) } }
            t.expectEqual(names(.init()), ["Alpha", "Beta", "Gamma", "Delta"])
            t.expectEqual(names(.init(query: " ALPH ")), ["Alpha"])
            t.expectEqual(names(.init(query: "writer")), ["Alpha"])
            t.expectEqual(names(.init(project: "shop")), ["Alpha"])
            t.expectEqual(names(.init(filter: .on)), ["Alpha", "Delta"])
            t.expectEqual(names(.init(filter: .paused)), ["Beta"])
            t.expectEqual(names(.init(filter: .bad)), ["Delta"])
            t.expectEqual(list(m, .init(query: "zzz")).shape, .list)
            t.expectEqual(list(m, .init(query: "zzz")).sections, [])
            t.expectEqual(list([machine([routine(5, "Gone", state: .archived)])]).shape, .empty)
        },
        TestCase("Loading, empty, unreachable, stale, broken: each is said, and the rows last sent stay, faded") { t in
            t.expectEqual(list([RecurringMachine(host: "lab", wire: nil, reachable: true)]).shape, .loading)
            let none = RecurringList.make([], now: now, here: rome, waited: true)
            t.expectEqual(none.shape, .list, "a machine that says nothing has no empty list")
            t.expectEqual(none.notes.first?.title, "No machine keeps recurring work here")
            t.expectEqual(list([]).shape, .loading)
            t.expectEqual(list([machine([])]).shape, .empty)
            let off = list([machine([routine()], reachable: false)])
            t.expectEqual(off.notes.first?.title, "lab does not answer")
            t.expectEqual(off.notes.first?.text, "Its recurring work runs on lab by itself. You cannot change it from here now.")
            t.expectEqual(off.sections.first?.rows.first?.faded, true)
            let stale = list([machine([routine()], at: now.addingTimeInterval(-200))])
            t.expectEqual(stale.notes.first?.title, "As of 09:23")
            t.expectEqual(stale.notes.first?.text, "lab has sent nothing for 3 min.")
            t.expectEqual(stale.sections.first?.rows.first?.faded, true)
            t.expectEqual(RecurringList.toPause([machine([routine()], at: now.addingTimeInterval(-200))], now: now), [], "nothing is asked of it")
            let broken = list([machine([], broken: "not a store")])
            t.expectEqual(broken.shape, .list, "a store that cannot be read is no empty list")
            t.expectEqual(broken.notes.first?.title, "The list could not be read")
            t.expectEqual(broken.notes.first?.again, true)
        },
        TestCase("While nothing looks at the times it is said, and no note claims it runs by itself") { t in
            let l = list([machine([routine()], timer: false)])
            t.expectEqual(l.notes.map(\.title), ["Nothing starts by itself yet"])
            t.expectEqual(l.notes.first?.text, "lab keeps these times and no timer looks at them. Run now is kept and waits.")
            t.expectEqual(list([machine([routine()], reachable: false, timer: false)]).notes.first?.text, "You cannot change it from here now.")
            t.expectEqual(list([machine([], timer: false)]).notes, [], "nothing to say of nothing")
        },
        TestCase("Five hundred: the first sixty are drawn, and how many more is said") { t in
            let m = [machine((1...500).map { routine($0) })]
            t.expectEqual(list(m).sections.reduce(0) { $0 + $1.rows.count }, 60)
            t.expectEqual(list(m).more, 440)
            t.expectEqual(list(m, .init(all: true)).sections.reduce(0) { $0 + $1.rows.count }, 500)
        },
        TestCase("Pause all asks the ones on where the machine answers; Resume all only the ones it paused") { t in
            let m = [machine([routine(1), routine(2, state: .paused), routine(3, role: nil)]), machine([routine(4)], host: "far", reachable: false)]
            t.expectEqual(RecurringList.toPause(m, now: now), [RecurringRef(host: "lab", id: id(1))])
            let after = [machine([routine(1, state: .paused), routine(2, state: .paused)])]
            t.expectEqual(RecurringList.toResume(after, paused: [RecurringRef(host: "lab", id: id(1))], now: now), [RecurringRef(host: "lab", id: id(1))])
        },

        // MARK: a page

        TestCase("A page: its line, its next five times, and what each button asks") { t in
            let r = routine(), p = page(machine([r]), r)
            t.expectEqual(p.meta, ["Every Monday at 09:00, Rome time", "docs in docs-site"])
            t.expectEqual(p.times, ["Mon 30 Nov, 09:00", "Mon 7 Dec, 09:00", "Mon 14 Dec, 09:00", "Mon 21 Dec, 09:00", "Mon 28 Dec, 09:00"])
            t.expectEqual(p.run.enabled, true)
            t.expectEqual([p.toggle.title, p.put.title, p.copy.title], ["Pause", "Put it away", "Duplicate"])
            t.expectEqual(p.toggle.act, .verb(.pause))
            t.expectEqual(p.notes, [])
        },
        TestCase("Paused, a draft, put away, never: what the page says instead of the times") { t in
            let paused = routine(state: .paused)
            t.expectEqual(page(machine([paused]), paused).noTimes, "Paused. Nothing comes until you resume.")
            t.expectEqual(page(machine([paused]), paused).toggle, .init("Resume", .verb(.resume)))
            t.expectEqual(page(machine([paused]), paused).meta.last, "paused")
            let draft = routine(role: nil, state: .paused), d = page(machine([draft]), draft)
            t.expectEqual(d.noTimes, "Not on yet.")
            t.expectEqual(d.run.why, "No role does it")
            t.expectEqual(d.notes.first?.note.title, "No role does it")
            t.expectEqual(d.meta, ["Every Monday at 09:00, Rome time", "no role in docs-site"])
            let gone = routine(state: .archived), g = page(machine([gone]), gone)
            t.expectEqual(g.gone, true)
            t.expectEqual(g.notes.first?.button, .init("Bring it back", .verb(.restore)))
            let never = routine(cron: "0 9 30 2 *")
            t.expectEqual(page(machine([never]), never).never, true)
        },
        TestCase("A machine that does not answer, or does not do it yet: the button is off and says why") { t in
            let r = routine()
            let far = page(machine([r], reachable: false), r)
            t.expectEqual(far.run.why, "lab does not answer now")
            t.expectEqual(far.notes.first?.note.title, "As of 09:27")
            t.expectEqual(far.notes.first?.note.text, "lab does not answer. It still runs there by itself.")
            let old = page(machine([r], can: ["history"]), r)
            t.expectEqual(old.run.why, "lampd on lab does not do this yet")
            t.expectEqual(old.toggle.why, "lampd on lab does not do this yet")
        },
        TestCase("Not started is said with its reason, and the project's pause with what it does to the times") { t in
            let r = routine(last: .notStarted, why: "docs has no boss in the team")
            let p = page(machine([r], stopped: ["docs-site"]), r)
            t.expectEqual(p.notes.map(\.note.title), ["Cannot be given to docs", "Project paused"])
            t.expectEqual(p.notes.first?.note.text, "docs has no boss in the team.")
            t.expectEqual(p.notes.first?.button?.title, "Choose another")
        },
        TestCase("Failed, then passed is said of a run that did, and it is a warning still; a role it cannot be given to is said before any run") { t in
            var r = routine(last: .failed, why: "The site did not answer")
            r.last?.passed = now
            t.expectEqual(RecurringWords.last(r).text, "Failed, then passed")
            t.expectEqual(RecurringWords.last(r).tone, .warn)
            r.refused = "docs-site has no role docs"
            t.expectEqual(page(machine([r]), r).notes.first?.note.title, "Cannot be given to docs")
        },
        TestCase("Running is said only of a run whose task was made, with the sentence that says so") { t in
            var r = routine(last: .received)
            t.expectNil(page(machine([r]), r).live)
            r.live = RoutineRunWire(id: "r", state: .running, at: at("2026-11-29T08:20:00Z"))
            t.expectEqual(page(machine([r]), r).live?.since, "since 09:20")
        },
        TestCase("Run now: the fields, what is needed, a number that is none, a date that is none") { t in
            var r = routine()
            r.variables = [RoutineVariable(name: "week", type: .number), RoutineVariable(name: "reader", type: .select, options: ["me", "the team"]),
                           RoutineVariable(name: "site", defaultValue: .text("docs.example.com")), RoutineVariable(name: "startDate", type: .date, required: false)]
            let f = RecurringPage.fields(r)
            t.expectEqual(f.map(\.label), ["week (needed)", "reader (needed)", "site", "startDate"])
            t.expectEqual(f.map(\.usual), ["", "", "docs.example.com", ""])
            t.expectEqual(RecurringPage.wrong(f[0], "x"), "A number.")
            t.expectNil(RecurringPage.wrong(f[0], "48"))
            t.expectEqual(RecurringPage.wrong(f[3], "soon"), "A date, like 2026-12-01.")
            t.expectEqual(RecurringPage.ready(r, [:]), false)
            t.expectEqual(RecurringPage.ready(r, ["week": "48", "reader": "me"]), true)
            t.expectEqual(RecurringPage.ready(r, ["week": "x", "reader": "me"]), false)
            t.expectEqual(RecurringPage.ready(r, ["week": "48", "reader": "me", "startDate": "soon"]), false)
        },
        TestCase("The history: when, what, and its tag; by hand with its values; filtered by its tag") { t in
            let runs = [RoutineRunWire(id: "1", state: .finished, at: at("2026-10-31T14:20:00Z"), by: "you", values: ["site": "help.example.com"]),
                        RoutineRunWire(id: "2", state: .skipped, at: at("2026-11-09T08:00:00Z"), why: "stopped"),
                        RoutineRunWire(id: "3", state: .joined, at: at("2026-11-16T08:00:00Z")),
                        RoutineRunWire(id: "4", state: .notStarted, at: at("2026-11-23T08:00:00Z"), why: "The task could not be given to docs"),
                        RoutineRunWire(id: "5", state: .received, at: at("2026-11-29T07:58:00Z"))]
            let l = RecurringPage.lines(runs, only: nil, now: now, here: rome)
            t.expectEqual(l.map(\.when), ["Sat 31 Oct, 15:20", "Mon 9, 09:00", "Mon 16, 09:00", "Mon 23, 09:00", "Today 08:58"])
            t.expectEqual(l.map(\.text), ["Run by you, with site = help.example.com", "The project was paused", "The one before was still going",
                                          "The task could not be given to docs", "Waits to be carried out"])
            t.expectEqual(l.map(\.tag), ["Finished", "Skipped", "Joined", "Not started", "Received"])
            t.expectEqual(RecurringPage.lines(runs, only: "Joined", now: now, here: rome).map(\.id), ["3"])
        },

        // MARK: the sheet

        TestCase("A new one starts on Mondays at nine, with no role, and Save makes it") { t in
            var f = RecurringForm(project: "shop", zone: "Europe/Rome")
            t.expectEqual(f.cron, "0 9 * * 1")
            t.expectEqual(f.problems(now: now), [])
            t.expectEqual(f.moments(now: now).first, "Mon 30 Nov, 09:00")
            f.name = "  Spelling "
            f.role = "writer"
            let a = f.actions()
            t.expectEqual(a.map(\.verb), [.create])
            t.expectEqual(a.first?.draft, RoutineDraftWire(project: "shop", title: "Spelling", role: "writer", cron: "0 9 * * 1", zone: "Europe/Rome"))
            f.name = " "
            t.expectEqual(f.problems(now: now), ["It needs a name."])
        },
        TestCase("Each way of repeating is the expression it says, and an expression is read back into it") { t in
            var f = RecurringForm(project: "shop", zone: "UTC")
            f.at = "17:05"
            f.weekday = 5
            f.monthDay = "3"
            for (way, cron) in [(RecurringForm.Repeat.day, "5 17 * * *"), (.weekdays, "5 17 * * 1-5"), (.week, "5 17 * * 5"), (.month, "5 17 3 * *")] {
                f.repeats = way
                t.expectEqual(f.cron, cron)
                let back = RecurringForm(routine(cron: cron), zone: "UTC")
                t.expectEqual(back.repeats, way)
                t.expectEqual(back.cron, cron)
            }
            f.repeats = .own
            f.own = " 0  9 * * 1 "
            t.expectEqual(f.cron, "0 9 * * 1")
            t.expectEqual(RecurringForm(routine(cron: "0 9,17 * * *"), zone: "UTC").repeats, .own)
        },
        TestCase("Own times that are none, and a date that never comes, stop Save with the sheet's words") { t in
            var f = RecurringForm(project: "shop", zone: "Europe/Rome")
            f.repeats = .own
            f.own = "0 9 * *"
            t.expectEqual(f.timeProblem(now: now), "Five parts, like 0 9 * * 1. The last one is the weekday, 0 to 6.")
            f.own = "0 9 30 2 *"
            t.expectEqual(f.timeProblem(now: now), "That date does not exist in the next 5 years.")
            t.expectEqual(f.problems(now: now), ["That date does not exist in the next 5 years."])
            f.repeats = .month
            f.monthDay = "32"
            t.expectEqual(f.timeProblem(now: now), "A day of the month, 1 to 31.")
            f.repeats = .day
            f.at = "25:00"
            t.expectEqual(f.timeProblem(now: now), "A time, like 09:00.")
        },
        TestCase("The hour the clocks jump over is said, with when it runs instead; another hour is not") { t in
            var f = RecurringForm(project: "shop", zone: "Europe/Rome")
            f.repeats = .day
            f.at = "02:30"
            t.expectEqual(f.jump(now: now), "On 28 March 02:30 does not exist in Rome: it runs at 03:00. In October it runs once.")
            f.at = "03:00"
            t.expectNil(f.jump(now: now))
            f.at = "02:30"
            f.zone = "UTC"
            t.expectNil(f.jump(now: now))
        },
        TestCase("The words in braces become lines: built in, with a usual value, and needed with nobody there to say it") { t in
            var f = RecurringForm(project: "shop", zone: "UTC")
            f.text = "Write on week {{week}} for {{reader}}, {{date}}."
            t.expectEqual(f.lines.map(\.name), ["week", "reader", "date"])
            t.expectEqual(f.lines[0].said, "needed, and at that time nobody is there to say it")
            t.expectEqual(f.lines[0].wrong, "Give it a usual value, or it cannot run by the clock.")
            t.expectEqual(f.lines[2].said, "filled in by itself")
            t.expectEqual(f.problems(now: now), ["Give it a usual value, or it cannot run by the clock."])
            var week = f.variable("week"), reader = f.variable("reader")
            week.kind = .number
            week.usual = "48"
            reader.kind = .select
            reader.usual = "me, the team"
            f.set(week)
            f.set(reader)
            t.expectEqual(f.lines.map(\.said), ["when nobody says: 48", "when nobody says: me", "filled in by itself"])
            t.expectEqual(f.problems(now: now), [])
            t.expectEqual(f.declared.map(\.type), [.number, .select])
            t.expectEqual(f.declared[1].options, ["me", "the team"])
            week.usual = "many"
            f.set(week)
            t.expectEqual(f.problems(now: now), ["Variable \"week\" must be a number"])
            f.timed = false
            week.usual = ""
            f.set(week)
            t.expectEqual(f.lines[0].said, "needed")
            t.expectNil(f.lines[0].wrong)
        },
        TestCase("A change of the time asks for it alone, against what was seen; a change of words asks for an edit; none asks nothing") { t in
            let r = routine()
            var f = RecurringForm(r, zone: "Europe/Rome")
            t.expectEqual(f.actions(), [])
            f.at = "08:00"
            let a = f.actions()
            t.expectEqual(a.map(\.verb), [.reschedule])
            t.expectEqual(a.first?.cron, "0 8 * * 1")
            t.expectEqual(a.first?.seen, r.schedule?.next)
            f.text = "Other words."
            t.expectEqual(f.actions().map(\.verb), [.edit, .reschedule])
            t.expectEqual(f.actions().first?.version, r.version)
            t.expectEqual(f.actions(edits: true).map(\.verb), [.edit], "one change, all of it or none")
            t.expectEqual(f.actions(edits: true).first?.draft?.cron, "0 8 * * 1")
            t.expectEqual(RecurringForm(r, zone: "Europe/Rome").actions(edits: true), [])
        },
        TestCase("Saved in part is said part by part; a change meanwhile is told from a refusal; mine is kept over theirs") { t in
            t.expectEqual(RecurringForm.partly(kept: ["text"], missing: ["time"], why: "The machine did not answer"),
                          .init(tone: .warn, icon: .know, title: "One of two saved", text: "Text is saved. The time is not: the machine did not answer."))
            t.expectEqual(RecurringForm.isConflict("it fired meanwhile: read it again"), true)
            t.expectEqual(RecurringForm.isConflict("0 9 30 2 * never comes"), false)
            var mine = RecurringForm(routine(), zone: "Europe/Rome"), theirs = routine(cron: "0 10 * * 1")
            mine.at = "08:00"
            theirs.version = 2
            let kept = mine.against(theirs)
            t.expectEqual(kept.cron, "0 8 * * 1")
            t.expectEqual(kept.of?.version, 2)
        },
        TestCase("A copy is a new one with another name; a secret that is no name stops it") { t in
            var f = RecurringForm(copyOf: routine(), zone: "UTC")
            t.expectNil(f.of)
            t.expectEqual(f.name, "Check every link, copy")
            t.expectEqual(f.zone, "Europe/Rome")
            f.env = "SHOP_TOKEN, 2BAD"
            t.expectEqual(f.problems(now: now), ["2BAD is not a secret's name."])
            t.expectEqual(RecurringForm.zones(here: "Asia/Tokyo", own: "Europe/Rome"), ["Europe/Rome", "Asia/Tokyo", "Europe/London", "America/New_York", "UTC"])
        },
        TestCase("The offer says when it would come back; what travels is read by a Mac that knows less, and by one that knows more") { t in
            let o = RecurringList.offer(RoutineOffer(id: "o", project: "docs-site", role: "docs", title: "Broken links", cron: "0 9 * * 1", zone: "Europe/Rome"))
            t.expectEqual(o.title, "docs offers to repeat \"Broken links\"")
            t.expectEqual(o.text, "It is done. It can come back every Monday at 09:00. Offered once.")
            let old = #"{"at":"2026-11-29T08:27:00Z","routines":[{"id":"r","project":"p","title":"t","state":"paused","new":1}],"later":true}"#
            let wire = MacNodeLink.decode(RoutinesWire.self, old)
            t.expectEqual(wire?.routines.first?.busy, .join)
            t.expectEqual(wire?.timer, false, "what is not said is not so")
            t.expectEqual(wire?.can, [])
            t.expectNil(wire?.calls, "nor a road for calls")
        },
        TestCase("A call's address: whole where its machine hears calls from outside, its path alone where only the machine can call it; who can reach it, said (R08)") { t in
            t.expectEqual(RecurringWords.callAddress("/r/abc", road: nil), "/r/abc")
            t.expectEqual(RecurringWords.callAddress("/r/abc", road: "192.0.2.7:31010"), "http://192.0.2.7:31010/r/abc")
            t.expectEqual(RecurringWords.callReach(road: nil, machine: "demo-node"), "Only demo-node itself can call it: calls from outside are off there (routineCalls in lampd's configuration).")
            t.expectEqual(RecurringWords.callReach(road: "192.0.2.7:31010", machine: "demo-node"), "Heard on 192.0.2.7 only.")
            t.expect(RecurringWords.anyoneCalls(road: nil).hasPrefix("Anything on its machine"), "nobody outside")
            t.expect(RecurringWords.anyoneCalls(road: "192.0.2.7:31010").hasPrefix("Anyone who can reach"), "anyone who reaches it")
            var wire = RoutinesWire(at: Date(timeIntervalSince1970: 0), carries: true)
            wire.calls = "192.0.2.7:31010"
            let read = (try? JSONEncoder().encode(wire)).flatMap { try? JSONDecoder().decode(RoutinesWire.self, from: $0) }
            t.expectEqual([read?.calls, read?.carries == true ? "carries" : "waits"], ["192.0.2.7:31010", "carries"])
        },
        TestCase("The routine clock of each machine that answers: what it does, and the one button that turns it; a lampd that does not take it from here is said (D300)") { t in
            var on = RoutinesWire(at: Date(timeIntervalSince1970: 0), can: ["clock"], timer: true)
            on.carries = true
            let off = RoutinesWire(at: Date(timeIntervalSince1970: 0), can: [], timer: false)
            let clocks = RecurringList.clocks([RecurringMachine(host: "demo-node", wire: on, reachable: true), RecurringMachine(host: "older", wire: off, reachable: true),
                                               RecurringMachine(host: "silent", wire: nil, reachable: false)])
            t.expectEqual(clocks.map { "\($0.host) \($0.words) \($0.button) \($0.can)" }, [
                "demo-node The clock is on: due times start by themselves on demo-node. Turn the clock off true",
                "older The clock is off: older keeps these times and starts nothing by itself. Turn the clock on false",
            ])
            t.expectEqual(RoutineAction(verb: .clock).problem, "the clock is turned on or off")
            t.expectNil(RoutineAction(verb: .clock, yes: true).problem)
        },
    ])
}
