import Foundation
import LampBoardCore
import LampDKit
import TestKit

/// The conversation of a first task as the person has it (mock 7, O03–O07): started,
/// asked, answered or skipped, proposed, chosen, changed, refused or put away; every
/// verb of the person's asks who sends it (D307).
enum InterviewTalkSuite {

    typealias I = InterviewVerbSuite
    static let ceo = I.ceo

    static func home() -> LampDPaths {
        let p = TeamSuite.home()
        TeamSuite.teams(p, #"{"shop": {"mode": "org", "folder": "\#(p.home)/shop", "director": "ceo", "roles": ["ceo", "coder"], "account": "work"}}"#)
        return p
    }
    static func desk(_ p: LampDPaths, at: Date = I.t0) -> InterviewDesk? { try? InterviewDesk(paths: p, now: { at }) }
    static func started(_ t: Assertions, _ p: LampDPaths, way: InterviewWire.Way = .ask, words: String? = nil) -> (InterviewDesk, String, TaskSpec?)? {
        var spec: TaskSpec?
        guard let d = desk(p) else {
            t.fail("no desk")
            return nil
        }
        let made: (wire: InterviewWire, line: String)
        do { made = try d.start(project: "shop", role: nil, way: way, words: words, asker: .person, launch: { s, team in spec = s; return "started \(team.project)/\(team.role)" }) } catch {
            t.fail("not started: \(error)")
            return nil
        }
        return (d, made.wire.task, spec)
    }
    static let three = [InterviewWire.Question(id: "q1", text: "Who sells today?", options: ["The shops, by phone", "Nobody yet"]),
                        InterviewWire.Question(id: "q2", text: "What must never happen?", options: ["A wrong allergen", "A late delivery", "Both"])]
    static func propose(_ d: InterviewDesk, _ task: String, key: String) -> FirstTaskProposal? {
        _ = try? d.plan(task, "First the order page, then the allergens. \(key)", asker: ceo)
        return try? d.propose(task, .init(kind: .checkbox, title: "Proposal", text: "An order page for three bakeries.",
                                          options: [.init(id: "r1", label: "Chief", detail: "keeps the plan", kind: "role"), .init(id: "t1", label: "Order page", detail: nil, kind: "task")], key: key), asker: ceo)
    }

    static let suite = TestSuite("lampd: an interview, talked", [

        // theirs: server/src/__tests__/issue-onboarding-first-task-routes.test.ts › issue create onboarding first-task routes › stores the server-selected skill invocation and ignores the client description
        TestCase("started by the person: the chief's first task, its conversation in the Registro, its run asked for with the brief and their words; nobody else starts one") { t in
            let p = home()
            guard let (d, task, spec) = started(t, p, way: .task, words: "  Make the order page.  ") else { return }
            let wire = try? d.wire(task)
            t.expectEqual(wire?.stage, .open)
            t.expectEqual(wire.map { "\($0.project) \($0.role) \($0.way?.rawValue ?? "") \($0.words ?? "")" }, "shop ceo task Make the order page.")
            t.expectEqual(spec?.folder, p.home + "/shop")
            t.expect(spec?.instructions.contains(FirstTaskBrief.text(.plan)) == true && spec?.instructions.hasSuffix("Make the order page.") == true, spec?.instructions ?? "")
            let item = RegistroStore(paths: p).state().all.first { $0.item.id == task }?.item
            t.expectEqual(item.map { "\($0.owner.project)/\($0.owner.role ?? "") \($0.author) \($0.account)" }, "shop/ceo you work")
            for (way, caller, door) in AskerSuite.ways {
                let who = AskerSuite.asker(caller, door)
                t.expectEqual(I.why { _ = try d.start(project: "shop", role: nil, way: .ask, words: nil, asker: who, launch: { _, _ in "" }) }, "only the person starts a project's first task", way)
            }
            t.expectEqual(I.why { _ = try d.start(project: "shop", role: nil, way: .task, words: " ", asker: .person, launch: { _, _ in "" }) }, "write the task")
            t.expectEqual(I.why { _ = try d.start(project: "nowhere", role: nil, way: .ask, words: nil, asker: .person, launch: { _, _ in "" }) }, "nowhere has no team in teams.json")
            t.expectEqual(I.why { _ = try d.start(project: "shop", role: "stranger", way: .ask, words: nil, asker: .person, launch: { _, _ in "" }) }, "stranger is no role of shop")
        },
        TestCase("the role's questions, in one go; the person answers each with one of its options, or skips them; what the role reads is the person's message on the task") { t in
            let p = home()
            guard let (d, task, _) = started(t, p) else { return }
            t.expectEqual(I.why { try d.ask(task, three, asker: .person) }, "only the role whose first task it is does this")
            t.expectEqual(I.why { try d.ask(task, [InterviewWire.Question(id: "q", text: "x", options: ["only one"])], asker: ceo) }?.components(separatedBy: "\n").first, "one to six questions, each with an id of its own, its words and two to six options")
            t.expectNil(I.why { try d.ask(task, three, asker: ceo) })
            t.expectEqual((try? d.wire(task))?.stage, .questions)
            t.expectEqual((try? d.wire(task))?.questions.map(\.id), ["q1", "q2"])
            t.expectEqual(I.why { try d.answer(task, ["q1": 0], asker: .person) }, "answer every question with one of its options: q2")
            t.expectEqual(I.why { try d.answer(task, ["q1": 0, "q2": 3], asker: .person) }, "answer every question with one of its options: q2")
            t.expectEqual(I.why { try d.answer(task, ["q1": 0, "q2": 2, "q9": 0], asker: .person) }, "those are not the questions asked")
            t.expectEqual(I.why { try d.answer(task, ["q1": 0, "q2": 2], asker: ceo) }, "only the person does this")
            t.expectNil(I.why { try d.answer(task, ["q1": 0, "q2": 2], asker: .person) })
            t.expectEqual((try? d.wire(task))?.stage, .open)
            t.expectEqual((try? d.wire(task))?.answers, ["q1": 0, "q2": 2])
            t.expectEqual(I.why { try d.skip(task, asker: .person) }, "no questions wait for an answer", "answered already")
            let said = RegistroStore(paths: p).state().all.first { $0.item.id == task }?.thread.map(\.message).last
            t.expectEqual(said.map { "\($0.by) \($0.what ?? "") \($0.text)" }, "you answer Who sells today? The shops, by phone\nWhat must never happen? Both")
            t.expect((try? d.context(task))?.message(said?.id ?? "")?.isPersons == true, "the gate reads it as theirs")
            // Skipped, in another.
            guard let (_, other, _) = started(t, p) else { return }
            _ = try? d.ask(other, three, asker: ceo)
            t.expectNil(I.why { try d.skip(other, asker: .person) })
            t.expectEqual((try? d.wire(other)).map { "\($0.stage.rawValue) \($0.skipped)" }, "open true")
            _ = propose(d, other, key: "a")
            t.expectEqual(I.why { try d.ask(other, three, asker: ceo) }, "it proposed already: the questions came before")
        },
        // theirs: server/src/__tests__/onboarding-first-task-admission.test.ts › onboarding first-task execution admission › a later accepted proposal cannot replace %s plan approval
        TestCase("a proposal: its rows with what each is; later puts it aside, a yes is for its version and what was chosen, a change says no with the words and waits for another") { t in
            let p = home()
            guard let (d, task, _) = started(t, p) else { return }
            t.expectEqual(I.why { _ = try d.choose(task, version: 1, rows: ["r1"], asker: .person) }, "nothing is proposed yet")
            _ = propose(d, task, key: "v1")
            var wire = try? d.wire(task)
            t.expectEqual(wire.map { "\($0.stage.rawValue) \($0.version ?? 0)" }, "proposal 1")
            t.expectEqual(wire?.rows, [InterviewWire.Row(id: "r1", name: "Chief", about: "keeps the plan", kind: "role"), InterviewWire.Row(id: "t1", name: "Order page", about: nil, kind: "task")])
            t.expectNil(I.why { try d.later(task, version: 1, asker: .person) })
            t.expectEqual((try? d.wire(task))?.stage, .aside)
            t.expectNil(I.why { try d.change(task, version: 1, words: "Smaller: one bakery first.", asker: .person) })
            t.expectEqual((try? d.wire(task))?.stage, .refused)
            t.expectEqual(RoutineAsker.agent.refusal(["interview", "change"]), "only the person does this: interview change. Run it in a terminal of yours, or answer it in the Inbox")
            _ = propose(d, task, key: "v2")
            t.expectEqual((try? d.wire(task)).map { "\($0.stage.rawValue) \($0.version ?? 0)" }, "proposal 2")
            t.expectEqual(I.why { _ = try d.choose(task, version: 1, rows: ["r1"], asker: .person) }, "the proposal is version 2 now: answer that one")
            t.expectEqual(I.why { _ = try d.choose(task, version: 2, rows: ["r1"], asker: ceo) }, "only the person does this")
            t.expectNil(I.why { _ = try d.choose(task, version: 2, rows: ["t1"], asker: .person) })
            wire = try? d.wire(task)
            t.expectEqual(wire.map { "\($0.stage.rawValue) \($0.chosen)" }, "making [\"t1\"]")
            t.expectEqual((try? d.context(task)).flatMap { FirstTaskGate.approvedPlan($0)?.options.map(\.id) }, ["t1"])
            t.expectNil(I.why { try d.close(task, asker: .person) })
            t.expectEqual((try? d.wire(task))?.stage, .made)
            t.expectEqual(I.why { try d.say(task, "more", asker: .person) }, "the interview is closed")
        },
        TestCase("its first task done, the wire says made with the files it handed over, though its role never closed the interview") { t in
            // Real use, 4 December 2026: docs/proposta.md written, the card on «Creating what you approved» for ever.
            let p = home()
            guard let (d, task, _) = started(t, p) else { return }
            _ = propose(d, task, key: "v1")
            t.expectNil(I.why { _ = try d.choose(task, version: 1, rows: ["t1"], asker: .person) })
            t.expectEqual((try? d.wire(task))?.stage, .making)
            // Item 111: handed over for the person's look, the card says so, not «Creating».
            t.expectEqual((try? d.wire(task))?.inReview, false)
            try? Store.open(p).write { tx in
                if var row = try tx.get(Engine.Work.self, task) { row.state = .inReview; try tx.save(row) }
                else { try tx.insert(Engine.Work(item: task, project: "shop", role: "ceo", state: .inReview, at: I.t0)) }
            }
            t.expectEqual((try? d.wire(task))?.madeCard.title, "Ready for your review")
            let folder = p.home + "/shop"
            try? FileManager.default.createDirectory(atPath: folder + "/docs", withIntermediateDirectories: true)
            _ = FileManager.default.createFile(atPath: folder + "/docs/proposta.md", contents: Data("# Proposal\n".utf8))
            let delivered = try? ProductDesk(paths: p).deliver(folder + "/docs/proposta.md", title: nil, summary: nil, item: task, folder: folder, run: nil,
                                                               by: RequestAsker(isPerson: true), now: I.t0)
            t.expect(delivered != nil, "delivered")
            try? RegistroStore(paths: p).append([RegistroEvent(at: I.t0.addingTimeInterval(60), .resolved(item: task, by: "ceo", result: "docs/proposta.md written"))])
            let wire = try? d.wire(task)
            t.expectEqual(wire?.stage, .made, "done with its first task")
            t.expectEqual(wire?.madeFiles.map(\.path), [folder + "/docs/proposta.md"], "\(String(describing: wire?.made)) \(String(describing: wire?.folder))")
            t.expectEqual(wire?.madeCard.title, "Done")
        },
        TestCase("no is no; said again it is the same; and over the Mac's link each verb is the same verb, refused to whoever is not the person") { t in
            let p = home()
            guard let (d, task, _) = started(t, p) else { return }
            _ = propose(d, task, key: "v1")
            let no = InterviewAction(verb: .no, task: task, version: 1)
            guard let sent = try? JSONEncoder().encode(no), let read = try? JSONDecoder().decode(InterviewAction.self, from: sent) else { return t.fail("not sent") }
            t.expectEqual(I.why { _ = try d.apply(read, asker: .agent, launch: { _, _ in "" }) }, "only the person does this")
            t.expectEqual((try? d.apply(read, asker: .person, launch: { _, _ in "" }))?.stage, .refused)
            t.expectEqual((try? d.apply(read, asker: .person, launch: { _, _ in "" }))?.stage, .refused, "the same again")
            t.expectEqual(I.why { _ = try d.apply(InterviewAction(verb: .choose, task: task, rows: ["r1"]), asker: .person, launch: { _, _ in "" }) }, "which version of the proposal")
            t.expectEqual((try? d.apply(InterviewAction(verb: .say, task: task, words: "Try again, smaller."), asker: .person, launch: { _, _ in "" }))?.stage, .refused)
            var launched: TaskSpec?
            let made = try? d.apply(InterviewAction(verb: .start, project: "shop", way: .task, words: "The price list."), asker: .person, launch: { s, _ in launched = s; return "" })
            t.expectEqual(made?.stage, .open)
            t.expectEqual(launched?.id, made?.task)
        },
        TestCase("who asks is asked before a byte of what it sends is read (verifier three)") { t in
            let p = home()
            guard let (_, task, _) = started(t, p) else { return }
            for (args, who) in [(["interview", "start", "--project", "shop", "--way", "task", "--words", "-"], RoutineAsker.agent),
                                (["interview", "answer", "--task", task, "--answers", "-"], ceo), (["interview", "say", "--task", task, "--words", "-"], .agent),
                                (["interview", "change", "--task", task, "--version", "1", "--words", "-"], ceo), (["interview", "ask", "--task", task, "--questions", "-"], .person),
                                (["interview", "ask", "--task", task, "--questions", "-"], .role(project: "shop", role: "coder"))] {
                var read = false
                let out = InterviewCommand.run(args, paths: p, input: { read = true; return Data("{}".utf8) }, asker: who, now: { I.t0 })
                t.expectEqual(out.code, 1, "\(args): \(out.text)")
                t.expect(!read, "\(args) \(who): read before it was asked who")
            }
        },
        TestCase("a run of the first task is held, whatever the task is called; another task's run is not (a planted fault survived here)") { t in
            let p = home()
            guard let (_, task, _) = started(t, p) else { return }
            t.expectNotNil(InterviewDesk.refusal(["task", "run"], task: task, paths: p), task)
            t.expectNil(InterviewDesk.refusal(["task", "run"], task: "another", paths: p))
            t.expectNil(InterviewDesk.refusal(["routine", "list"], task: task, paths: p), "what makes nothing")
        },
        TestCase("the binary itself: started under a program called claude it is refused and nothing is made; the state is read by anybody") { t in
            let home = RoutineMoreSuite.binaryHome()
            try? FileManager.default.createDirectory(atPath: home.p.configDirectory, withIntermediateDirectories: true)
            TeamSuite.teams(home.p, #"{"shop": {"mode": "org", "folder": "\#(home.p.home)/shop", "director": "ceo"}}"#)
            let bin = home.p.home + "/bin"
            try? FileManager.default.createDirectory(atPath: bin, withIntermediateDirectories: true)
            _ = FileManager.default.createFile(atPath: bin + "/claude", contents: Data("#!/bin/sh\nexec \"$@\"\n".utf8), attributes: [.posixPermissions: 0o755])
            let here = URL(fileURLWithPath: CommandLine.arguments[0]).deletingLastPathComponent().appendingPathComponent("LampD").path
            let lampd = ProcessInfo.processInfo.environment["LAMPD_BIN"] ?? here
            func run(_ way: [String], _ args: [String]) -> (Int32, String) {
                let process = Process(), out = Pipe()
                process.executableURL = URL(fileURLWithPath: bin + "/claude")
                process.arguments = way + [lampd] + args
                process.environment = home.environment.merging(["CLAUDECODE": "1"]) { $1 }
                (process.standardOutput, process.standardError, process.standardInput) = (out, out, FileHandle.nullDevice)
                guard (try? process.run()) != nil else { return (-1, "") }
                let text = String(decoding: out.fileHandleForReading.readDataToEndOfFile(), as: UTF8.self)
                process.waitUntilExit()
                return (process.terminationStatus, text)
            }
            for way in [["/usr/bin/env", "-u", "CLAUDECODE"], ["/usr/bin/env", "-i", "LAMPBOARD_HOME=\(home.p.home)", "HOME=\(home.p.home)"], ["/usr/bin/setsid", "-w"]] {
                let out = run(way, ["interview", "start", "--project", "shop", "--way", "ask"])
                t.expectEqual(out.0, 1, "\(way): \(out.1)")
                t.expect(out.1.contains("only the person"), "\(way): \(out.1)")
            }
            t.expectEqual((try? Store.open(home.p).read { try $0.query("SELECT count(*) AS n FROM interviews").first?["n"]?.int }) ?? -1, 0, "nothing made")
            guard let d = desk(home.p) else { return t.fail("no desk") }
            let made: (wire: InterviewWire, line: String)
            do { made = try d.start(project: "shop", role: nil, way: .ask, words: nil, asker: .person, launch: { _, _ in "" }) } catch { return t.fail("not started: \(error)") }
            let out = run(["/usr/bin/env"], ["interview", "state", "--task", made.wire.task])
            t.expectEqual(out.0, 0, out.1)
            t.expect(out.1.contains("\"stage\" : \"open\""), out.1)
        },
    ])
}
