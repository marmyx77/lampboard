import Foundation
import LampBoardCore
import LampDKit
import TestKit

/// `lampd interview`, and what a first task's run is refused (O03, O05–O07).
enum InterviewVerbSuite {

    static let t0 = RoutineSuite.t0
    static let ceo = RoutineAsker.role(project: "shop", role: "ceo")
    static func why(_ body: () throws -> Void) -> String? { RoutineSuite.why(body) }
    static func run(_ p: LampDPaths, _ args: [String], _ input: String = "", as asker: RoutineAsker = .person, task: String? = nil, at: Date = t0) -> (code: Int32, text: String) {
        if case .refused(let why, let code) = LampDArguments.check(args) { return (code, why) }
        if let why = asker.refusal(args) { return (1, why) }
        let out = InterviewCommand.run(args, paths: p, input: { Data(input.utf8) }, asker: asker, task: task, now: { at })
        return (out.code, out.text)
    }
    /// The person's message on the first task's item.
    static func say(_ p: LampDPaths, _ text: String, by: String = "you", item: String = "t", id: String, at: Date) {
        let store = RegistroStore(paths: p)
        if store.state().all.first(where: { $0.item.id == item }) == nil {
            try? store.append([RegistroEvent(at: t0, .created(RegistroItem(id: item, kind: .question, title: "First task", owner: ItemOwner(project: "shop", role: "ceo"), account: "default", author: "ceo",
                                                                          source: ItemSource(text: "x", via: "report"), createdAt: t0)))])
        }
        try? store.append([RegistroEvent(at: at, .said(item: item, message: ItemMessage(id: id, by: by, text: text, at: at), back: nil))])
    }
    static func gate(_ p: LampDPaths, _ args: [String], task: String? = "t") -> String? { InterviewDesk.refusal(args, task: task, paths: p) }

    static let suite = TestSuite("lampd: interview", [

        TestCase("first-task-admission :62 :480 :739 by the verb: opened by the person alone; its run makes nothing before the yes, an ordinary one is not held, though it names the skill") { t in
            let p = TeamSuite.home()
            t.expectNil(gate(p, ["task", "run"]), "no interview, no store")
            t.expect(!Store.exists(p), "and none was made")
            t.expectNotNil(why { _ = try InterviewDesk(paths: p, now: { t0 }).open(task: "t", project: "shop", role: "ceo", mode: .plan, asker: ceo) })
            let opened = run(p, ["interview", "open", "--task", "t", "--project", "shop", "--role", "ceo", "--plan"])
            t.expectEqual(opened.text, FirstTaskBrief.text(.plan))
            t.expectEqual(run(p, ["interview", "open", "--task", "t", "--project", "shop", "--role", "ceo"]).code, 1, "the mode is as it was made")
            for makes in [["task", "run"], ["team", "apply"], ["team", "install"], ["team", "wake"], ["routine", "new"], ["skill", "add"]] { t.expectEqual(gate(p, makes), FirstTaskGate.acceptanceRequired, "\(makes)") }
            // T-O05: an item of work is made; a question to the person is not.
            for free in [["item", "new", "--kind", "question"], ["team", "check"], ["interview", "propose"], ["routine", "list"], ["task"]] { t.expectNil(gate(p, free), "\(free)") }
            t.expectNil(gate(p, ["task", "run"], task: "ordinary"), "another task")
            t.expectNil(gate(p, ["task", "run"], task: nil), "the person")
            t.expectEqual(run(p, ["interview", "propose", "--task", "t", "--kind", "confirmation", "--title", "Do it", "--text", "The scope."], as: .role(project: "shop", role: "qa")).code, 1, "another role")
            t.expectEqual(run(p, ["interview", "propose", "--task", "t", "--kind", "confirmation", "--title", "Do it", "--text", "The scope."], as: ceo, task: "t").text, "proposal 1, waiting for the person")
            t.expectNotNil(gate(p, ["task", "run"]))
            t.expectEqual(run(p, ["interview", "resolve", "--task", "t", "--proposal", "1", "--accept"], as: ceo, task: "t").code, 1, "an agent's own yes")
            t.expectNotNil(gate(p, ["task", "run"]))
            t.expectEqual(run(p, ["interview", "resolve", "--task", "t", "--proposal", "1", "--accept"]).text, "proposal 1 accepted")
            t.expectNil(gate(p, ["task", "run"]))
            t.expectEqual(run(p, ["interview", "resolve", "--task", "t", "--proposal", "1", "--reject"]).code, 1, "it was accepted already")
            t.expectEqual(run(p, ["interview", "resolve", "--task", "t", "--proposal", "1", "--accept"]).code, 0, "the same again")
        },
        TestCase("first-task-admission :487 :534 by the verb: the message must be the person's, on this task, after it was asked; a role cannot open, dismiss or write one for them") { t in
            let p = TeamSuite.home()
            _ = run(p, ["interview", "open", "--task", "t", "--project", "shop", "--role", "ceo"])
            say(p, "An old yes.", id: "old", at: t0)
            _ = run(p, ["interview", "propose", "--task", "t", "--kind", "confirmation", "--title", "Do it", "--text", "The scope."], as: ceo, task: "t", at: t0.addingTimeInterval(10))
            say(p, "I said yes for them.", by: "agent", id: "agents", at: t0.addingTimeInterval(20))
            say(p, "Yes.", item: "elsewhere", id: "foreign", at: t0.addingTimeInterval(20))
            say(p, "Yes, do that.", id: "good", at: t0.addingTimeInterval(20))
            func accept(_ message: String?, as asker: RoutineAsker = ceo, run task: String? = "t") -> Int32 {
                run(p, ["interview", "resolve", "--task", "t", "--proposal", "1", "--accept"] + (message.map { ["--message", $0] } ?? []), as: asker, task: task).code
            }
            for bad in [nil, "old", "agents", "foreign", "none"] as [String?] {
                t.expectEqual(accept(bad), 1, bad ?? "no message")
                t.expectNotNil(gate(p, ["task", "run"]), bad ?? "no message")
            }
            t.expectEqual(accept("good", as: .agent), 1, "no role's run")
            t.expectEqual(accept("good", as: .role(project: "docs", role: "ceo")), 1)
            t.expectEqual(accept("good", run: nil), 1, "no run")
            t.expectEqual(accept("good"), 0)
            t.expectNil(gate(p, ["task", "run"]))
            t.expectEqual(run(p, ["interview", "dismiss", "--task", "t", "--proposal", "1"], as: ceo).code, 1)
        },
        TestCase("first-task-admission :576 :613 :675 :452 by the verb: the plan's words are what is approved; changed they wait for another yes; refused it closes and makes nothing") { t in
            let p = TeamSuite.home()
            _ = run(p, ["interview", "open", "--task", "t", "--project", "shop", "--role", "ceo", "--plan"])
            let propose = ["interview", "propose", "--task", "t", "--kind", "checkbox", "--title", "Plan", "--text", "Which?", "--option", "discovery=Read-only discovery", "--option", "build=Change it", "--key", "k1"]
            t.expectEqual(run(p, propose, as: ceo, task: "t").text, "save the plan first: a checkbox proposal is of its words")
            t.expectEqual(run(p, ["interview", "plan", "--task", "t", "--text", "-"], "First: look.", as: ceo).code, 0)
            t.expectEqual(run(p, propose, as: ceo, task: "t").text, "proposal 1, waiting for the person")
            t.expectEqual(run(p, propose, as: ceo, task: "t").text, "proposal 1, waiting for the person", "the same key is the same one")
            t.expectEqual(run(p, ["interview", "resolve", "--task", "t", "--proposal", "1", "--accept"]).text, "say which of its options: discovery, build")
            t.expectEqual(run(p, ["interview", "resolve", "--task", "t", "--proposal", "1", "--accept", "--option", "other"]).code, 1)
            t.expectEqual(run(p, ["interview", "resolve", "--task", "t", "--proposal", "1", "--accept", "--option", "discovery"]).code, 0)
            t.expectNil(gate(p, ["task", "run"]))
            t.expect(run(p, ["interview", "show", "--task", "t"]).text.contains("\"decision\" : \"accepted\""), run(p, ["interview", "show", "--task", "t"]).text)
            t.expectEqual(run(p, ["interview", "plan", "--task", "t", "--text", "-"], "First: look. Then: build it all.", as: ceo).code, 0)
            t.expectNotNil(gate(p, ["task", "run"]), "other words")
            t.expectEqual(run(p, ["interview", "close", "--task", "t"], as: ceo).code, 1)
            _ = run(p, ["interview", "propose", "--task", "t", "--kind", "checkbox", "--title", "Plan", "--text", "Which?", "--option", "a=b", "--key", "k2"], as: ceo, task: "t", at: t0.addingTimeInterval(5))
            t.expectEqual(run(p, ["interview", "resolve", "--task", "t", "--proposal", "2", "--reject", "--reason", "Smaller."]).text, "proposal 2 rejected")
            t.expectNotNil(gate(p, ["task", "run"]), "refused")
            t.expectEqual(run(p, ["interview", "close", "--task", "t"], as: ceo).text, "closed")
            t.expectEqual(run(p, ["interview", "propose", "--task", "t", "--kind", "confirmation", "--title", "x", "--text", "y"], as: ceo).text, "the interview is closed")
            t.expectEqual(run(p, ["interview", "skill"]).text, FirstTaskSkill.markdown)
        },
        TestCase("by the binary: a run of a first task, told by its own unit, is refused what it may not make; the words of a task do not make one") { t in
            t.expectEqual(RoutineAsker.task(cgroup: "0::/user.slice/lampboard-task-abc.service\n"), "abc")
            t.expectNil(RoutineAsker.task(cgroup: "0::/user.slice/session.scope\n"))
            let home = RoutineMoreSuite.binaryHome()
            _ = run(home.p, ["interview", "open", "--task", "t", "--project", "shop", "--role", "ceo"])
            t.expectEqual(RoutineMoreSuite.binary(t, home.environment, ["interview", "show", "--task", "t"]).first?.code, 0)
            t.expectEqual(RoutineMoreSuite.binary(t, home.environment, ["interview", "propose", "--task", "t", "--kind", "confirmation", "--title", "x", "--text", "y"]).first?.code, 1, "the person is no role")
            t.expectEqual(RoutineMoreSuite.binary(t, home.environment.merging(["CLAUDECODE": "1"]) { $1 }, ["interview", "resolve", "--task", "t", "--proposal", "1", "--accept"]).first?.code, 1)
        },
    ])
}
