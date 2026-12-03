import Foundation
@testable import LampBoardCore
@testable import LampDKit
import TestKit

/// A project's first conversation on the Mac's link (mock 7): what the person does
/// there, and what the role's side makes of it, through the same desk.
enum InterviewLinkSuite {

    static let t0 = RoutineSuite.t0
    static func home() -> LampDPaths {
        let p = TeamSuite.home()
        try? FileManager.default.createDirectory(atPath: p.home + "/bakery", withIntermediateDirectories: true)
        TeamSuite.teams(p, #"{"bakery":{"mode":"org","director":"chief","folder":"\#(p.home)/bakery","roles":["chief"]}}"#)
        return p
    }
    final class Launched: @unchecked Sendable { var specs: [String] = [] }
    static func link(_ p: LampDPaths, _ launched: Launched = Launched(), as asker: RoutineAsker = .person) -> InterviewLink {
        InterviewLink(paths: p, asker: asker, launch: { spec, team in launched.specs.append("\(spec.id) \(team.project)/\(team.role)"); return "started" }, now: { t0 })
    }
    static func act(_ p: LampDPaths, _ a: InterviewAction, as asker: RoutineAsker = .person) -> InterviewAnswer { link(p, as: asker).act(InterviewAsk(ask: "q", action: a)) }
    static func state(_ p: LampDPaths, _ task: String) -> InterviewWire? { link(p).act(InterviewAsk(ask: "s", task: task)).wire }
    static let chief = RoutineAsker.role(project: "bakery", role: "chief")

    static let suite = TestSuite("lampd: the first conversation on the Mac's link", [

        TestCase("Started by the person: its task made once, its run asked of the executor, and the stage moves with what is said and decided") { t in
            let p = home(), launched = Launched()
            let started = link(p, launched).act(InterviewAsk(ask: "a", action: InterviewAction(verb: .start, project: "bakery", way: .ask)))
            t.expectNil(started.why)
            guard let task = started.wire?.task, let desk = try? InterviewDesk(paths: p, now: { t0 }) else { return t.fail("not started") }
            t.expectEqual(launched.specs, ["\(task) bakery/chief"])
            t.expectEqual(started.wire?.stage, .open)
            let qs = [InterviewWire.Question(id: "q1", text: "Who sells today?", options: ["The shops", "Nobody yet"]), InterviewWire.Question(id: "q2", text: "Never?", options: ["Allergen", "Late"])]
            t.expectNil(RoutineSuite.why { try desk.ask(task, qs, asker: chief) })
            t.expectEqual(state(p, task)?.stage, .questions)
            t.expectNotNil(act(p, InterviewAction(verb: .answer, task: task, answers: ["q1": 0])).why, "every question")
            t.expectNil(act(p, InterviewAction(verb: .answer, task: task, answers: ["q1": 0, "q2": 1])).why)
            let draft = InterviewDesk.Draft(kind: .checkbox, title: "Proposal", text: "An order page.",
                                            options: [.init(id: "r1", label: "Chief", detail: "keeps the plan", kind: "role"), .init(id: "t1", label: "Order page", kind: "task")])
            t.expectNil(RoutineSuite.why { _ = try desk.plan(task, draft.text, asker: chief); _ = try desk.propose(task, draft, asker: chief) })
            guard let one = state(p, task) else { return t.fail("no state") }
            t.expectEqual([one.stage.rawValue, "\(one.version ?? 0)"], ["proposal", "1"])
            t.expectEqual(one.rows.map(\.kind), ["role", "task"])
            t.expectNil(act(p, InterviewAction(verb: .later, task: task, version: 1)).why)
            t.expectEqual(state(p, task)?.stage, .aside)
            t.expectNil(act(p, InterviewAction(verb: .change, task: task, words: "Somebody for the bakeries", version: 1)).why)
            var two = draft
            two.key = "v2"
            two.text = "An order page, and a desk for the bakeries."
            t.expectNil(RoutineSuite.why { _ = try desk.plan(task, two.text, asker: chief); _ = try desk.propose(task, two, asker: chief) })
            t.expectEqual(state(p, task)?.version, 2)
            t.expectEqual(act(p, InterviewAction(verb: .choose, task: task, version: 1, rows: ["r1"])).why, "the proposal is version 2 now: answer that one")
            t.expectNil(act(p, InterviewAction(verb: .choose, task: task, version: 2, rows: ["r1"])).why)
            let made = state(p, task)
            t.expectEqual(made?.stage, .making)
            t.expectEqual(made?.chosen, ["r1"])
        },
        TestCase("Read by anybody's link, done only for the person; a word that is a path or an option is refused before the store is opened") { t in
            let p = home()
            t.expectEqual(act(p, InterviewAction(verb: .start, project: "bakery", way: .ask), as: .agent).why, "only the person does this from the Mac")
            t.expect(!Store.exists(p), "nothing was made")
            t.expectNotNil(act(p, InterviewAction(verb: .start, project: "../etc", way: .ask)).why)
            t.expectNotNil(act(p, InterviewAction(verb: .say, task: "-x", words: "hi")).why)
            t.expectNotNil(act(p, InterviewAction(verb: .start, project: "nowhere", way: .ask)).why, "a project with no team")
            t.expectNotNil(act(p, InterviewAction(verb: .start, project: "bakery", way: .task, words: "  ")).why, "a task with no words")
            guard let task = act(p, InterviewAction(verb: .start, project: "bakery", way: .task, words: "An order page")).wire?.task else { return t.fail("not started") }
            t.expectEqual(link(p, as: .agent).act(InterviewAsk(ask: "s", task: task)).wire?.words, "An order page")
            t.expectEqual(act(p, InterviewAction(verb: .say, task: task, words: "Hello"), as: .agent).why, "only the person does this from the Mac")
        },
        TestCase("By the binary: the link answers a question about an interview by its name, and says why a start from no login is refused") { t in
            let p = home()
            guard let task = act(p, InterviewAction(verb: .start, project: "bakery", way: .ask)).wire?.task else { return t.fail("not started") }
            let paths = LampDPaths(home: p.home, stateDirectory: p.home + "/.local/state/lampd", configDirectory: p.home + "/.config/lampd", runtimeDirectory: p.home + "/.local/state/lampd/run/lampd")
            _ = paths
            guard let wire = RoutineLinkSuite.Link(t, home: p.home) else { return }
            defer { wire.end() }
            wire.say(MacToNode(interview: InterviewAsk(ask: "read", task: task), at: Date()))
            let read = wire.next { $0.interview?.ask == "read" }?.interview
            t.expect(read?.why != nil || read?.wire?.task == task, "\(String(describing: read))")
            wire.say(MacToNode(interview: InterviewAsk(ask: "go", action: InterviewAction(verb: .start, project: "bakery", way: .ask)), at: Date()))
            t.expectEqual(wire.next { $0.interview?.ask == "go" }?.interview?.why, "only the person does this from the Mac")
        },
        // J7 (the owner's run of 3 December): a second try opened a second first task, and the chat said «reading» on a held run.
        TestCase("J7: a second start of the same project is its first conversation still open: one task, one run, the new words said on it") { t in
            let p = home(), launched = Launched()
            guard let first = link(p, launched).act(InterviewAsk(ask: "a", action: InterviewAction(verb: .start, project: "bakery", way: .ask))).wire?.task else { return t.fail("not started") }
            let again = link(p, launched).act(InterviewAsk(ask: "b", action: InterviewAction(verb: .start, project: "bakery", way: .task, words: "An order page")))
            t.expectNil(again.why)
            t.expectEqual(again.wire?.task, first, "the same one")
            t.expectEqual(launched.specs.count, 1, "one run asked: \(launched.specs)")
            let firsts = RegistroStore(paths: p).state().all.filter { $0.item.title == "First task of bakery" }
            t.expectEqual(firsts.count, 1, "one first task in the Registro")
            t.expect(RegistroStore(paths: p).state()[first]?.thread.contains { $0.message.text == "An order page" } == true, "the words of the second try are said on it")
        },
        TestCase("J7: a first task held on a spent week says so, with when it goes on; on another registered account it goes on, signing in from that account") { t in
            let p = home()
            // The chief's team, as New project writes it.
            let draft = TeamDraft.chief(name: "bakery")
            t.expectEqual(TeamCommand.apply(paths: p, folder: p.home + "/bakery", change: .init(files: draft.files(slug: "bakery")), now: t0).code, 0)
            guard let task = act(p, InterviewAction(verb: .start, project: "bakery", way: .ask)).wire?.task else { return t.fail("not started") }
            t.expectNil(state(p, task)?.hold, "reading: nothing holds it")
            // lampd parks it on the week, as the executor's admission does.
            let back = t0.addingTimeInterval(3 * 3600)
            try? LampDPaths.makeDirectory(p.stateDirectory)
            ExecutorWindows.save(.read(session: nil, week: .init(percent: 100, resetsAt: back)), at: t0, to: ExecutorWindows.file(p, account: "claude:default"))
            try? Store.open(p).write { tx in
                try tx.put(TaskRecord(id: task, spec: TaskSpec(id: task, adapter: .claude, folder: p.home + "/bakery", instructions: "x"), origin: .person,
                                      team: .init(project: "bakery", role: "chief"), status: .suspended, reason: "the account's week is at 100%", at: t0))
            }
            let held = state(p, task)?.hold
            t.expectEqual(held?.kind, .quota)
            t.expectEqual(held?.resumesAt, back)
            // Another account, not registered: said, nothing changed.
            t.expectEqual(act(p, InterviewAction(verb: .account, task: task, words: "work")).why, "work is not registered here: lampd team account --name work --folder <its Claude folder>")
            let work = p.home + "/.claude-work"
            try? FileManager.default.createDirectory(atPath: work, withIntermediateDirectories: true)
            t.expectEqual(TeamAccount.set(paths: p, name: "work", folder: work, forget: false, caller: .person).code, 0)
            final class Resumed: @unchecked Sendable { var ids: [String] = [] }
            let resumed = Resumed()
            let moved = InterviewLink(paths: p, asker: .person, launch: { _, _ in "started" }, resume: { resumed.ids.append($0) }, now: { t0 })
                .act(InterviewAsk(ask: "c", action: InterviewAction(verb: .account, task: task, words: "work")))
            t.expectNil(moved.why)
            t.expectEqual(resumed.ids, [task], "its held run goes on")
            t.expectEqual(TeamsConfig.load(p.teamsFile).projects["bakery"]?.account, "work")
            t.expectEqual(((try? Store.open(p).read { try $0.record(task) }) ?? nil)?.spec.configDir, work, "it signs in from the new account")
            t.expect(TeamFolder.read(folder: p.home + "/bakery").files[".lampboard.yaml"]?.contains("account: work") == true, "the team's file says it")
            // Paused, or STOP: said too.
            try? Store.open(p).write { tx in
                guard var r = try tx.record(task) else { return }
                r.status = .ready
                r.reason = nil
                try tx.put(r)
            }
            _ = FileManager.default.createFile(atPath: p.stopFile, contents: Data())
            t.expectEqual(state(p, task)?.hold?.kind, .stopped)
        },
        TestCase("J7: an existing project put on another account by the person's word: its file and teams.json say it, and what the old one's quota held goes on signing in from the new one") { t in
            let p = home()
            t.expectEqual(TeamCommand.apply(paths: p, folder: p.home + "/bakery", change: .init(files: TeamDraft.chief(name: "bakery").files(slug: "bakery")), now: t0).code, 0)
            let work = p.home + "/.claude-work"
            try? FileManager.default.createDirectory(atPath: work, withIntermediateDirectories: true)
            t.expectEqual(TeamAccount.set(paths: p, name: "work", folder: work, forget: false, caller: .person).code, 0)
            func record(_ id: String, _ reason: String) -> TaskRecord {
                TaskRecord(id: id, spec: TaskSpec(id: id, adapter: .claude, folder: p.home + "/bakery", instructions: "x"), origin: .auto,
                           team: .init(project: "bakery", role: "chief"), status: .suspended, reason: reason, at: t0)
            }
            try? Store.open(p).write { tx in
                try tx.put(record("on-week", "the account's week is at 100%"))
                try tx.put(record("on-cap", "stopped at its cap: 300,000 tokens a week"))
            }
            final class Resumed: @unchecked Sendable { var ids: [String] = [] }
            let resumed = Resumed()
            t.expectEqual(TeamAccount.use(paths: p, project: "bakery", name: "work", caller: .agent("x"), resume: { resumed.ids.append($0) }, now: t0).code, 2, "the person's to say")
            t.expectEqual(TeamAccount.use(paths: p, project: "bakery", name: "studio", caller: .person, resume: { resumed.ids.append($0) }, now: t0).code, 2, "not registered")
            let out = TeamAccount.use(paths: p, project: "bakery", name: "work", caller: .person, resume: { resumed.ids.append($0) }, now: t0)
            t.expectEqual(out.code, 0, out.text)
            t.expectEqual(resumed.ids, ["on-week"], "the quota's hold goes on; a cap's stays the person's")
            t.expectEqual(TeamsConfig.load(p.teamsFile).projects["bakery"]?.account, "work")
            t.expect(TeamFolder.read(folder: p.home + "/bakery").files[".lampboard.yaml"]?.contains("account: work") == true)
            let records = (try? Store.open(p).read { try $0.tasks() })?.tasks ?? [:]
            t.expectEqual(records["on-week"]?.spec.configDir, work)
            t.expectNil(records["on-cap"]?.spec.configDir)
        },
    ])
}
