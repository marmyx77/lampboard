import Foundation
import LampBoardCore
import LampDKit
import TestKit

/// The recurring work on the Mac's link: what is said and what is asked, by the
/// desk and by the real `lampd mac-link`.
enum RoutineLinkSuite {

    static func draft(_ title: String = "Check every link", role: String? = "docs", cron: String? = "0 9 * * 1", zone: String = "Europe/Rome",
                      variables: [RoutineVariable] = [], text: String = "Open every link.") -> RoutineDraftWire {
        RoutineDraftWire(project: "docs-site", title: title, text: text, role: role, variables: variables, cron: cron, zone: zone)
    }

    static let iso = ISO8601DateFormatter()
    static func link(_ p: LampDPaths, _ clock: RoutineSuite.Clock = .init()) -> RoutineLink { RoutineLink(paths: p, asker: .person, now: { clock.now }) }
    static func ask(_ verb: RoutineAction.Verb, _ id: String? = nil, draft: RoutineDraftWire? = nil, trigger: String? = nil, cron: String? = nil,
                    seen: Date? = nil, values: [String: String]? = nil, name: String = "q1", limit: Int? = nil) -> RoutineAction {
        RoutineAction(ask: name, verb: verb, routine: id, draft: draft, trigger: trigger, cron: cron, seen: seen, values: values, limit: limit)
    }

    /// A `lampd mac-link` of its own home, its lines one by one.
    final class Link {
        let process = Process(), up = Pipe(), down = Pipe()
        private var buffer = Data()

        init?(_ t: Assertions, home: String) {
            let here = URL(fileURLWithPath: CommandLine.arguments[0]).deletingLastPathComponent().appendingPathComponent("LampD").path
            process.executableURL = URL(fileURLWithPath: ProcessInfo.processInfo.environment["LAMPD_BIN"] ?? here)
            process.arguments = ["mac-link"]
            process.environment = ["HOME": home, ClaudeEngine.machineVariable: "cli", "LAMPBOARD_HOME": home, "PATH": "/nowhere"]
            process.standardInput = down
            process.standardOutput = up
            process.standardError = FileHandle.nullDevice
            do { try process.run() } catch {
                t.fail("no lampd to run: build the LampD product")
                return nil
            }
        }

        func say(_ line: MacToNode) {
            guard let text = MacNodeLink.encode(line) else { return }
            down.fileHandleForWriting.write(Data((text + "\n").utf8))
        }

        /// The first line that is wanted, within ten seconds.
        func next(_ wanted: (NodeToMac) -> Bool) -> NodeToMac? {
            let end = Date().addingTimeInterval(10)
            while Date() < end {
                while let newline = buffer.firstIndex(of: 0x0A) {
                    let line = String(decoding: buffer[buffer.startIndex..<newline], as: UTF8.self)
                    buffer.removeSubrange(buffer.startIndex...newline)
                    if let said = MacNodeLink.decode(NodeToMac.self, line), wanted(said) { return said }
                }
                let more = up.fileHandleForReading.availableData
                if more.isEmpty { return nil }
                buffer.append(more)
            }
            return nil
        }

        func end() {
            try? down.fileHandleForWriting.close()
            process.waitUntilExit()
        }
    }

    static let suite = TestSuite("lampd: recurring work on the Mac's link", [

        TestCase("Nothing is made by being looked at: a machine with no store says it has none, and has none after") { t in
            let p = TeamSuite.home()
            let wire = link(p).wire()
            t.expectEqual(wire.routines, [])
            t.expectNil(wire.broken)
            t.expect(!FileManager.default.fileExists(atPath: p.stateDirectory + "/engine.db"), "no store was made")
        },
        TestCase("What it does is said: what is not in it answers that it is not there yet, and nothing starts by itself") { t in
            let p = TeamSuite.home()
            let wire = link(p).wire()
            t.expectEqual(wire.can, ["list", "history", "create", "reschedule", "pause", "resume", "archive", "restore", "run", "edit", "back", "key", "test", "live", "trust", "offer", "pauseAll", "resumeAll", "call", "clock",
                                      "run.once", "create.way"])
            t.expectEqual(wire.timer, false)
            t.expectEqual(wire.carries, false)
            let made = link(p).act(ask(.create, draft: draft()))
            for verb in [RoutineAction.Verb.stop] {
                t.expectEqual(link(p).act(ask(verb, made.routine, trigger: RoutineID.make("trigger"))).why, "lampd on this machine does not do this yet", verb.rawValue)
            }
        },
        TestCase("Made from the Mac it is whole and off: paused, its next time worked out, and no tick takes it") { t in
            let p = TeamSuite.home(), clock = RoutineSuite.Clock()
            let answer = link(p, clock).act(ask(.create, draft: draft()))
            t.expectNil(answer.why)
            guard let r = link(p, clock).wire().routines.first else { return t.fail("not made") }
            t.expectEqual(r.id, answer.routine)
            t.expectEqual([r.project, r.title, r.text, r.role], ["docs-site", "Check every link", "Open every link.", "docs"])
            t.expectEqual(r.state, .paused)
            t.expectEqual(r.schedule?.cron, "0 9 * * 1")
            t.expectEqual(r.schedule?.zone, "Europe/Rome")
            t.expectEqual(r.schedule?.next.map { RoutineLinkSuite.iso.string(from: $0) }, "2026-07-20T07:00:00Z")
            clock.now = RoutineSuite.at(60 * 24 * 30)
            t.expectEqual((try? RoutineSuite.desk(t, p, clock)?.tick())?.received.count, 0, "paused: nothing is due")
            RoutineSuite.idle(t, p)
        },
        TestCase("A draft with no role is made, and cannot be turned on") { t in
            let p = TeamSuite.home()
            let answer = link(p).act(ask(.create, draft: draft(role: nil)))
            t.expectNil(answer.why)
            t.expectEqual(link(p).wire().routines.first?.isDraft, true)
            t.expectEqual(link(p).act(ask(.resume, answer.routine)).why, "cannot be given to nobody: a routine with no role is a draft: it runs for nobody")
        },
        TestCase("What cannot run by the clock is refused before anything is written: a date that never comes, words that are no time, a needed value") { t in
            let p = TeamSuite.home()
            t.expectEqual(link(p).act(ask(.create, draft: draft(cron: "0 9 30 2 *"))).why, "0 9 30 2 * never comes")
            t.expectNotNil(link(p).act(ask(.create, draft: draft(cron: "0 9 * *"))).why)
            t.expectNotNil(link(p).act(ask(.create, draft: draft(zone: "Nowhere/None"))).why)
            t.expectEqual(link(p).act(ask(.create, draft: draft(text: "Week {{week}}"))).why, "Scheduled routines require defaults for required variables: week")
            t.expectEqual(link(p).act(ask(.create, draft: RoutineDraftWire(project: "../x", title: "t"))).why, "a routine names its project by its folder's name")
            t.expectEqual(link(p).wire().routines, [])
        },
        TestCase("Paused, turned on, put away, brought back off: each is what the engine says, and an id that is none is refused") { t in
            let p = TeamSuite.home()
            guard let id = link(p).act(ask(.create, draft: draft())).routine else { return t.fail("not made") }
            func state() -> RoutineWire.State? { link(p).wire().routines.first?.state }
            t.expectNil(link(p).act(ask(.resume, id)).why)
            t.expectEqual(state(), .active)
            t.expectNil(link(p).act(ask(.pause, id)).why)
            t.expectEqual(state(), .paused)
            t.expectNil(link(p).act(ask(.archive, id)).why)
            t.expectEqual(state(), .archived)
            t.expectNotNil(link(p).act(ask(.resume, id)).why, "put away: it is brought back first")
            t.expectNil(link(p).act(ask(.restore, id)).why)
            t.expectEqual(state(), .paused, "back, and off")
            t.expectEqual(link(p).act(ask(.pause, "routine-x")).why, "not a routine's id")
            t.expectNotNil(link(p).act(ask(.pause, RoutineID.make("routine"))).why)
            t.expectEqual(link(p).act(ask(.pause)).why, "a routine action names its routine")
        },
        TestCase("A run asked for is received once whatever is sent twice, with its values, and nothing is started") { t in
            let p = TeamSuite.home()
            let week = RoutineVariable(name: "week", type: .number)
            guard let id = link(p).act(ask(.create, draft: draft(cron: nil, variables: [week], text: "Week {{week}}"))).routine else { return t.fail("not made") }
            t.expectEqual(link(p).act(ask(.run, id, name: "r0")).why, "Missing routine variables: week")
            let one = link(p).act(ask(.run, id, values: ["week": "48"], name: "r1")), two = link(p).act(ask(.run, id, values: ["week": "48"], name: "r1"))
            t.expectEqual(one.runs?.first?.state, .received)
            t.expectEqual(one.runs?.first?.id, two.runs?.first?.id, "the same question is the same run")
            t.expectEqual(one.runs?.first?.values, ["week": "48"])
            let history = link(p).act(ask(.history, id))
            t.expectEqual(history.runs?.count, 1)
            t.expectEqual(history.more, false)
            t.expectEqual(link(p).wire().routines.first?.live, nil, "received is not running")
            RoutineSuite.idle(t, p)
        },
        TestCase("The history is as long as was asked, says there is more, and names each end: not started, and not running while nothing of it is live") { t in
            let p = TeamSuite.home(), clock = RoutineSuite.Clock()
            guard let id = link(p, clock).act(ask(.create, draft: draft(cron: nil))).routine, let d = RoutineSuite.desk(t, p, clock) else { return t.fail("not made") }
            for n in 0..<3 {
                clock.now = RoutineSuite.at(Double(n))
                _ = link(p, clock).act(ask(.run, id, name: "r\(n)"))
            }
            struct No: Error, CustomStringConvertible { var description: String { "could not be given to docs" } }
            let runs = (try? d.runs(id)) ?? []
            _ = try? d.dispatch(runs[0].id, .init(make: { _, _, _, _ in throw No() }, wake: { _ in }, unmake: { _ in }))
            _ = try? d.dispatch(runs[1].id, .init(make: { _, _, _, _ in "item-1" }, wake: { _ in }, unmake: { _ in }))
            let page = link(p, clock).act(ask(.history, id, limit: 2))
            // Its item is made and no task of it is live: that is not running.
            t.expectEqual(page.runs?.map(\.state), [.notStarted, .received])
            t.expectEqual(page.runs?.first?.why, "could not be given to docs")
            t.expectEqual(page.more, true)
            t.expectNil(link(p, clock).wire().routines.first?.live)
        },
        TestCase("Another time is worked out again; one that fired since it was seen is read again, and nothing is changed") { t in
            let p = TeamSuite.home(), clock = RoutineSuite.Clock()
            _ = link(p, clock).act(ask(.create, draft: draft()))
            guard let time = link(p, clock).wire().routines.first?.schedule else { return t.fail("not made") }
            t.expectEqual(link(p, clock).act(ask(.reschedule, trigger: time.id, cron: "0 8 * * 1", seen: time.next?.addingTimeInterval(-3600))).why, "it changed meanwhile: read it again")
            t.expectEqual(link(p, clock).wire().routines.first?.schedule?.cron, "0 9 * * 1")
            t.expectNil(link(p, clock).act(ask(.reschedule, trigger: time.id, cron: "0 8 * * 1", seen: time.next)).why)
            let after = link(p, clock).wire().routines.first?.schedule
            t.expectEqual(after?.cron, "0 8 * * 1")
            t.expectEqual(after?.zone, "Europe/Rome")
            t.expectEqual(after?.next.map { RoutineLinkSuite.iso.string(from: $0) }, "2026-07-20T06:00:00Z")
        },
        TestCase("A project STOP holds is said, and a store that cannot be read is said and not an empty list") { t in
            let p = TeamSuite.home()
            _ = link(p).act(ask(.create, draft: draft()))
            t.expectEqual(link(p).wire().stopped, [])
            try? RegistroSwitches(paths: p).setStopped(true)
            t.expectEqual(link(p).wire().stopped, ["docs-site"])
            try? Data("not a store".utf8).write(to: URL(fileURLWithPath: p.stateDirectory + "/engine.db"))
            try? FileManager.default.removeItem(atPath: p.stateDirectory + "/engine.db-wal")
            t.expectNotNil(link(p).wire().broken)
        },
        TestCase("A line always fits: too many routines for one are halved, and how many are left out is said") { t in
            let p = TeamSuite.home()
            guard let d = RoutineSuite.desk(t, p) else { return }
            for n in 0..<40 { _ = try? RoutineSuite.make(d, "n\(n)", text: String(repeating: "w", count: 60_000)) }
            guard let line = link(p).line(), let wire = MacNodeLink.decode(NodeToMac.self, line)?.routines else { return t.fail("no line") }
            t.expect(line.utf8.count < MacNodeLink.maxLine, "\(line.utf8.count)")
            t.expectEqual(wire.routines.count + wire.left, 40)
            t.expect(!wire.routines.isEmpty, "some of them")
        },
        TestCase("By the binary, with no login of the person's above it: it says the work, answers by name, reads the history, and changes nothing (D307)") { t in
            let home = F.home("routine-link").home
            defer { try? FileManager.default.removeItem(atPath: home) }
            let paths = LampDPaths(home: home, stateDirectory: home + "/.local/state/lampd", configDirectory: home + "/.config/lampd", runtimeDirectory: home + "/.local/state/lampd/run/lampd")
            let person = RoutineLink(paths: paths, asker: .person)
            let made = person.act(ask(.create, draft: draft(), name: "make"))
            _ = person.act(ask(.run, made.routine, name: "go"))
            guard let link = Link(t, home: home) else { return }
            defer { link.end() }
            let said = link.next { $0.routines != nil }?.routines?.routines.first
            t.expectEqual(said?.id, made.routine)
            t.expectEqual(said?.state, .paused)
            t.expectEqual(said?.last?.state, .received)
            link.say(MacToNode(routine: ask(.history, made.routine, name: "read"), at: Date()))
            t.expectEqual(link.next { $0.routine?.ask == "read" }?.routine?.runs?.first?.state, .received)
            link.say(MacToNode(routine: ask(.resume, made.routine, name: "on"), at: Date()))
            t.expectEqual(link.next { $0.routine?.ask == "on" }?.routine?.why, "only the person does this from the Mac")
            link.say(MacToNode(routine: ask(.list, name: "again"), at: Date()))
            t.expectNil(link.next { $0.routine?.ask == "again" }?.routine?.why)
            t.expectEqual(link.next { $0.routines != nil }?.routines?.routines.count, 1, "the whole, said again without a change")
            link.say(MacToNode(routine: ask(.stop, made.routine, name: "no"), at: Date()))
            t.expectEqual(link.next { $0.routine?.ask == "no" }?.routine?.why, "lampd on this machine does not do this yet")
            // A run's Stop (D334) is lane run's: here it is answered, by its task, as nothing stopped, and the screen's Stop is off.
            link.say(MacToNode(stop: MacRunStop(task: "task-1", reason: "Stop"), at: Date()))
            let stopped = link.next { $0.stopped != nil }?.stopped
            t.expectEqual(stopped?.task, "task-1")
            t.expectEqual(stopped?.outcome, "refused")
            t.expect(stopped?.words.contains("nothing was stopped") == true, stopped?.words ?? "no answer")
        },
        TestCase("A machine that stops runs says so in what it does, and only then") { t in
            let p = TeamSuite.home()
            t.expect(!link(p).wire().can.contains("stop"), "off by default")
            t.expect(RoutineLink(paths: p, asker: .person, stops: true).wire().can.contains("stop"), "on where lampd stops a run")
        },
        TestCase("An edit is words and time in one change, against what was read; a stale one writes nothing, and going back is a new change") { t in
            let p = TeamSuite.home()
            guard let id = link(p).act(ask(.create, draft: draft())).routine, let was = link(p).wire().routines.first else { return t.fail("not made") }
            var d = draft("Check them all", role: "docs", cron: "0 8 * * 1", text: "Every page.")
            d.busy = .skip
            d.gate = .project
            d.catchUp = .each
            let edit = RoutineAction(ask: "e", verb: .edit, routine: id, draft: d, version: was.version)
            t.expectNil(link(p).act(edit).why)
            guard let now = link(p).wire().routines.first else { return t.fail("gone") }
            t.expectEqual([now.title, now.text, now.schedule?.cron], ["Check them all", "Every page.", "0 8 * * 1"])
            t.expectEqual([now.busy.rawValue, now.gate.rawValue, now.catchUp.rawValue], ["skip", "project", "each"])
            t.expectEqual(now.state, .paused, "an edit turns nothing on")
            t.expect(now.version > was.version, "\(now.version)")
            t.expect(RecurringForm.isConflict(link(p).act(edit).why ?? ""), "the same again is against an old one")
            t.expectEqual(link(p).wire().routines.first?.version, now.version)
            let changes = link(p).act(ask(.history, id)).changes ?? []
            t.expectEqual(changes.first?.revision, now.version)
            t.expect(changes.first?.lines.contains { $0.hasPrefix("+ ") } == true, "\(changes.first?.lines ?? [])")
            t.expectNil(link(p).act(RoutineAction(ask: "b", verb: .back, routine: id, version: was.version)).why)
            t.expectEqual(link(p).wire().routines.first?.title, "Check every link")
            t.expect((link(p).wire().routines.first?.version ?? 0) > now.version, "back is a new change")
        },
        TestCase("For one run: another role and words beside its own, kept with the run and not with the routine") { t in
            let p = TeamSuite.home()
            guard let id = link(p).act(ask(.create, draft: draft(cron: nil))).routine else { return t.fail("not made") }
            t.expectNil(link(p).act(RoutineAction(ask: "r", verb: .run, routine: id, role: "qa", say: "Only the index.")).why)
            t.expectEqual(link(p).wire().routines.first?.role, "docs")
            t.expectEqual(link(p).wire().routines.first?.text, "Open every link.")
            t.expectEqual(link(p).act(ask(.history, id)).runs?.first?.by, "you")
            RoutineSuite.idle(t, p)
        },
        TestCase("A call from outside: its address without its key, its test and its refusals; another key is shown once, and is in no list") { t in
            let p = TeamSuite.home()
            guard let id = link(p).act(ask(.create, draft: draft(cron: nil))).routine, let d = RoutineSuite.desk(t, p), let hooked = try? d.hook(id, mode: .bearer, label: nil, asker: .person) else { return t.fail("not made") }
            guard let hook = link(p).wire().routines.first?.hook else { return t.fail("no call") }
            t.expectEqual(hook.address, "/r/\(hooked.key.publicId)")
            t.expectEqual([hook.test, hook.trust == .key], [true, true])
            t.expect(!(link(p).line() ?? "").contains(hooked.key.key), "the key does not travel")
            let fresh = link(p).act(RoutineAction(ask: "k", verb: .key, routine: id, trigger: hook.trigger)).keys?.first
            t.expectNotNil(fresh)
            t.expect(fresh != hooked.key.key, "another")
            t.expect(!(link(p).line() ?? "").contains(fresh ?? "-"), "nor does that one again")
            t.expectNil(link(p).act(RoutineAction(ask: "s", verb: .call, routine: id, trigger: hook.trigger)).why, "a test sent, in test")
            t.expectNotNil(link(p).wire().routines.first?.hook?.received, "and shown, as received")
            RoutineSuite.idle(t, p)
            t.expectNil(link(p).act(RoutineAction(ask: "l", verb: .live, routine: id, trigger: hook.trigger)).why)
            t.expectEqual(link(p).wire().routines.first?.hook?.test, false)
            t.expectNotNil(link(p).act(RoutineAction(ask: "s2", verb: .call, routine: id, trigger: hook.trigger)).why, "live: no test is sent")
            t.expectNil(link(p).act(RoutineAction(ask: "t", verb: .trust, routine: id, trigger: hook.trigger, trust: .signature)).why)
            t.expectEqual(link(p).wire().routines.first?.hook?.trust, .signature)
        },
        TestCase("Pause all pauses the ones on, and Resume all those alone: the machine remembers which") { t in
            let p = TeamSuite.home()
            for n in 0..<3 { _ = link(p).act(ask(.create, draft: draft("n\(n)"), name: "c\(n)")) }
            let ids = link(p).wire().routines.map(\.id)
            for id in ids.prefix(2) { _ = link(p).act(ask(.resume, id)) }
            t.expectEqual(Set(link(p).act(ask(.pauseAll)).moved ?? []), Set(ids.prefix(2)))
            t.expect(link(p).wire().routines.allSatisfy { $0.state == .paused }, "all")
            t.expectEqual(Set(link(p).act(ask(.resumeAll)).moved ?? []), Set(ids.prefix(2)))
            t.expectEqual(link(p).wire().routines.filter { $0.state == .active }.count, 2)
        },
        TestCase("An agent's own lampd mac-link reads and changes nothing; a role that is not there is refused before anything is written, and said on the page") { t in
            let p = TeamSuite.home()
            guard let id = link(p).act(ask(.create, draft: draft())).routine else { return t.fail("not made") }
            for asker in [RoutineAsker.agent, .role(project: "docs-site", role: "docs")] {
                let theirs = RoutineLink(paths: p, asker: asker, now: { RoutineSuite.t0 })
                for verb in [RoutineAction.Verb.create, .pause, .resume, .archive, .run, .pauseAll] { t.expectEqual(theirs.act(ask(verb, id, draft: draft())).why, "only the person does this from the Mac", verb.rawValue) }
                t.expectNil(theirs.act(ask(.history, id)).why)
            }
            var teams = TeamsConfig()
            teams.projects["docs-site"] = TeamsConfig.Team(mode: .flat, director: nil, roles: ["qa"])
            try? FileManager.default.createDirectory(atPath: (p.teamsFile as NSString).deletingLastPathComponent, withIntermediateDirectories: true)
            try? teams.encoded().write(to: URL(fileURLWithPath: p.teamsFile))
            t.expectEqual(link(p).wire().routines.first?.refused, "docs-site has no role docs")
            t.expectEqual(link(p).act(ask(.create, draft: draft("Two"))).why, "docs-site has no role docs")
            t.expectEqual(link(p).wire().routines.count, 1)
        },
        TestCase("A field the machine does not know, on an action, does nothing") { t in
            let odd = #"{"ask":"q","verb":"pause","routine":"routine-00000000-0000-0000-0000-000000000000","only":"mondays"}"#
            t.expectNil(try? JSONDecoder().decode(RoutineAction.self, from: Data(odd.utf8)))
        },
    ])
}
