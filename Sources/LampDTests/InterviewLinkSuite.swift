import Foundation
import LampBoardCore
import LampDKit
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
    ])
}
