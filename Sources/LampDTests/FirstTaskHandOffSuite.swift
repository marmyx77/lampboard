import Foundation
import LampBoardCore
@testable import LampDKit
import TestKit

/// After the person's yes, the first task of a role that is not the director (T-O14), as the
/// collaudo of 01/12 ran it with `interview start --role writer` and the roles on: what the yes
/// tells the role its run may do, in which conversation, with which words; which runs are the
/// first task's; and the person's word on it, by either verb.
enum FirstTaskHandOffSuite {

    static let t0 = WorkF.t0
    static let writer = RoutineAsker.role(project: "shop", role: "writer")
    static let plan = "Step 1: the order page.\n## Step 2\nThe allergens, in ```code``` too.\nDone when three bakeries order online."

    /// A team whose director is ceo, and whose writer lampd runs (the roles on, D404) by a command.
    static func machine(_ p: LampDPaths) -> WorkF.Machine {
        ExecutorSuite.config(p, #"{"executor":true,"registro":true,"teams":["shop"]}"#)
        TeamSuite.teams(p, #"{"shop":{"mode":"org","director":"ceo","roles":["ceo","writer"],"account":"default","folder":"\#(ExecutorSuite.folder(p))","adapter":"command","command":"\#(ExecutorSuite.adapter(p))"}}"#)
        AgentGrants(paths: p).seed(now: t0)
        _ = try? Store.open(p).write { try $0.set(RoleSwitch.name, to: RoleSwitch.on, by: "check") }
        if let team = TeamsConfig.load(p.teamsFile).projects["shop"] { CheckoutSuite.letRoles(p, team, ["writer"]) }
        return WorkF.Machine(p)
    }

    /// The person starts writer's first task; its run is asked of the executor as lampd asks it.
    static func start(_ t: Assertions, _ m: WorkF.Machine) -> (InterviewDesk, String)? {
        guard let d = try? InterviewDesk(paths: m.p, now: { t0 }) else { t.fail("no desk"); return nil }
        do {
            let made = try d.start(project: "shop", role: "writer", way: .task, words: "An order page for three bakeries.", asker: .person,
                                   launch: InterviewDesk.launch({ m.executor }, now: { t0 }))
            return (d, made.wire.task)
        } catch { t.fail("not started: \(error)"); return nil }
    }

    /// The plan saved, proposed by writer, and the person's yes to it.
    static func yes(_ t: Assertions, _ d: InterviewDesk, _ task: String, run: String? = nil) {
        do {
            _ = try d.plan(task, plan, asker: writer)
            let p = try d.propose(task, .init(kind: .checkbox, title: "Order page", text: "Approve this plan and start the described work.",
                                              options: [.init(id: "t1", label: "Order page", detail: nil, kind: "task")], key: "k"), asker: writer, run: run)
            _ = try d.choose(task, version: p.n, rows: ["t1"], asker: .person)
        } catch { t.fail("no yes: \(error)") }
    }

    /// A piece of work a role made, as `lampd item new --kind decided` makes it.
    static func made(_ p: LampDPaths, _ id: String, role: String = "writer", at: Date) {
        let item = RegistroItem(id: id, kind: .decided, title: "Order page", owner: ItemOwner(project: "shop", role: role), account: "default", author: role,
                                source: ItemSource(text: "Order page", via: "lampd item"), createdAt: at)
        try? RegistroStore(paths: p).append([RegistroEvent(at: at, .created(item))])
    }

    static func work(_ p: LampDPaths, _ args: [String], run: String, role: String = "writer", at: Date) -> TeamCommand.Output {
        WorkCommand.run(args, paths: p, caller: .run(id: run, project: "shop", role: role), now: at)
    }

    /// An adapter that does `during` as its agent would, then answers with its session.
    final class Agent: TaskProcess {
        let session: String
        let during: (String) -> Void
        private(set) var given: TaskSpec?
        init(session: String, during: @escaping (String) -> Void) { (self.session, self.during) = (session, during) }
        func run(_ invocation: TaskInvocation, deadline: TimeInterval, line: @escaping (String) -> Bool) throws -> TaskProcessOutput {
            given = try? TaskContract.decoder.decode(TaskSpec.self, from: invocation.input)
            let answer = ExecutorSuite.answer(given?.id ?? "?", session: session)
            during(given?.id ?? "?")
            _ = line(answer)
            return TaskProcessOutput(status: 0, stdout: answer + "\n", stderr: "")
        }
    }

    /// The last unit asked for, run: the execution and the spec it was given.
    @discardableResult
    static func exec(_ m: WorkF.Machine, session: String, at: Date, during: @escaping (String) -> Void = { _ in }) -> (id: String, spec: TaskSpec?)? {
        guard let unit = m.launcher.units.last, unit.command.count > 6, let n = Int(unit.command[6]) else { return nil }
        let id = unit.command[4], agent = Agent(session: session, during: { during($0 + "#\(n)") })
        m.executor.exec(id: id, run: n, process: agent, claude: nil, home: m.p.home, now: { at })
        m.control.states[unit.name] = .inactive
        return (id, agent.given)
    }

    static func row(_ p: LampDPaths, _ item: String) -> Engine.Work? { (try? Store.open(p).read { try $0.get(Engine.Work.self, item) }) ?? nil }
    static func execution(_ p: LampDPaths, _ id: String) -> Engine.Execution? { (try? Store.open(p).read { try $0.get(Engine.Execution.self, id) }) ?? nil }

    static let suite = TestSuite("lampd: a first task after the yes, of a role that is no director", [

        // theirs (adapted): server/src/__tests__/onboarding-first-task-admission.test.ts › onboarding first-task execution admission › executes the shipped handoff recipe with exact inputs and the child blocking its parent
        TestCase("T-O14 the run of a non-director's first task may do what its yes says: give the work it made to its own role, make it part of the first task, and make the first task wait for it; nothing before the yes, and nothing that is the director's") { t in
            WorkF.with(t) { p in
                let m = machine(p)
                guard let (d, task) = start(t, m) else { return }
                let own = task + "#1"
                made(p, "s-child", at: t0 + 1)
                t.expectEqual(work(p, ["assign", "--item", "s-child", "--to", "writer"], run: own, at: t0 + 2).text, FirstTaskGate.acceptanceRequired, "nothing before the yes")
                yes(t, d, task)
                let given = work(p, ["assign", "--item", "s-child", "--to", "writer"], run: own, at: t0 + 3)
                t.expectEqual(given.text, "s-child is writer's", "the collaudo's own words were refused: writer is not the director of shop")
                t.expectEqual(work(p, ["part", "--item", "s-child", "--of", task], run: own, at: t0 + 4).text, "s-child is part of \(task)")
                t.expectEqual(work(p, ["depends", "--item", task, "--on", "s-child"], run: own, at: t0 + 5).text, "\(task) waits for s-child")
                // Made new and its own, the child is woken all the same, as Paperclip's created child.
                t.expectEqual(m.wakes().filter { $0.idempotencyKey == "created-child:s-child" }.map { "\($0.role) \($0.reason)" }, ["writer \(WakeReason.assigned.rawValue)"])
                // Never the child waiting for the first task; never the director's part.
                t.expect(work(p, ["depends", "--item", "s-child", "--on", task], run: own, at: t0 + 6).text.contains("cannot be blocked by their onboarding task"), "backwards")
                made(p, "s-two", at: t0 + 7)
                made(p, "q-other", role: "ceo", at: t0 + 7)
                t.expect(work(p, ["assign", "--item", "s-two", "--to", "ceo"], run: own, at: t0 + 8).text.contains("the director gives it"), "to another role")
                t.expectEqual(work(p, ["assign", "--item", "q-other", "--to", "writer"], run: own, at: t0 + 8).code, 2, "what another role made")
                t.expectEqual(work(p, ["part", "--item", "s-two", "--of", "q-other"], run: own, at: t0 + 8).code, 2, "part of anything else")
                t.expectEqual(work(p, ["assign", "--item", task, "--to", "writer"], run: own, at: t0 + 8).code, 2, "the first task itself")
                t.expectEqual(work(p, ["assign", "--item", "s-two", "--to", "writer"], run: "shop-writer-x#1", at: t0 + 8).text, "writer is not the director of shop", "a run of no first task")
                // What the yes tells the role is what its run may do: its kind of work, its own role named.
                guard let yes = m.wakes().last(where: { $0.reason == WakeReason.interactionResolved.rawValue }), case .object(let fields)? = yes.payload,
                      case .string(let text)? = fields["text"] else { return t.fail("no yes said to writer") }
                for said in ["lampd item new --kind decided --project shop --role writer", "lampd work part --item <child> --of \(task)",
                             "lampd work assign --item <child> --to writer", "lampd work depends --item \(task) --on <child>"] { t.expect(text.contains(said), said) }
                t.expect(!text.contains("--to <role>"), "no other role is writer's to give work to")
            }
        },

        TestCase("T-O14 a run woken about the first task is its run, by the work it carries or by its wake: it reads the interview, its proposal counts, and the gate is its; another role's or task's is not") { t in
            WorkF.with(t) { p in
                let m = machine(p)
                guard let (d, task) = start(t, m) else { return }
                try Store.open(p).write { tx in
                    try tx.insert(Engine.Execution(id: "w-item", item: task, project: "shop", role: "writer", origin: "auto", status: "ready", spec: StoreChild.spec("w-item"), createdAt: t0, updatedAt: t0))
                    try tx.insert(Engine.Execution(id: "w-wake", project: "shop", role: "writer", origin: "auto", status: "ready", spec: StoreChild.spec("w-wake"), createdAt: t0, updatedAt: t0))
                    try tx.insert(Engine.Run(execution: "w-wake", n: 1, project: "shop", role: "writer", state: .running, unit: "u", account: "a", at: t0))
                    var wake = WakeDesk.make(.init(project: "shop", role: "writer"), .interactionResolved, source: .onDemand, item: task, by: .person, "you", key: "w", at: t0)
                    (wake.run, wake.state) = ("w-wake#1", .claimed)
                    try tx.insert(wake)
                    try tx.insert(Engine.Execution(id: "c-item", item: task, project: "shop", role: "ceo", origin: "auto", status: "ready", spec: StoreChild.spec("c-item"), createdAt: t0, updatedAt: t0))
                }
                for run in ["w-item", "w-wake"] {
                    let shown = InterviewCommand.run(["interview", "show", "--task", task], paths: p, input: { Data() }, asker: writer, task: run)
                    t.expectEqual(shown.code, 0, "\(run): \(shown.text)")
                }
                t.expect(InterviewCommand.run(["interview", "show", "--task", task], paths: p, input: { Data() }, asker: .role(project: "shop", role: "ceo"), task: "c-item").text.contains("only the run of"), "another role's")
                t.expect(InterviewCommand.run(["interview", "show", "--task", task], paths: p, input: { Data() }, asker: writer, task: "w-none").text.contains("only the run of"), "another task's")
                t.expectEqual(InterviewDesk.refusal(["work", "assign"], task: "w-wake", paths: p), FirstTaskGate.acceptanceRequired, "the gate is the woken run's too")
                // Proposed by the woken run, said yes to by the person: it counts.
                yes(t, d, task, run: "w-wake")
                t.expectNil(InterviewDesk.refusal(["work", "assign"], task: "w-item", paths: p), "after the yes to its own proposal")
                t.expect(InterviewDesk.refusal(["work", "depends", "--item", "c", "--on", task], task: "w-wake", paths: p)?.contains("cannot be blocked") == true, "never the child waiting for it")
                t.expectNil(InterviewDesk.refusal(["work", "assign"], task: "c-item", paths: p), "ceo's run about it is no run of writer's first task")
            }
        },

        // theirs (adapted): tests/runner-e2e/product-journeys/onboarding-first-task.test.ts › Cloud canonical onboarding first task › answers the opening and approves one child, including plan mode %s
        TestCase("T-O14 the yes wakes writer in its first task's own conversation, told the plan it said yes to; the child runs; its end wakes the first task again, in the same conversation; a run of writer about nothing keeps its own") { t in
            WorkF.with(t) { p in
                let m = machine(p)
                guard let (d, task) = start(t, m) else { return }
                t.expectEqual(execution(p, task)?.item, task, "the first task's own run carries it")
                exec(m, session: "ses-first", at: t0 + 10)
                t.expectEqual(SessionSuite.scope(p, "shop/writer#\(task)")?.session, "ses-first", "the first task's conversation is kept as its own")
                // writer is woken about nothing in particular, and starts a conversation of its own.
                let asked = WakeDesk.make(.init(project: "shop", role: "writer"), .personMessage, source: .onDemand, payload: .object(["text": .string("How is it going?")]), by: .person, "you", key: "pm-1", at: t0 + 20)
                _ = try TaskLedger(paths: p).transact(now: t0 + 20) { tx in try WakeDesk.request(tx, asked) }
                m.look(t0 + 30)
                exec(m, session: "ses-other", at: t0 + 40)
                yes(t, d, task)
                m.look(t0 + 50)
                // The run makes its child, as the yes told it; the child runs in a conversation of its own.
                let woken = exec(m, session: "ses-first", at: t0 + 60) { run in
                    made(p, "s-child", at: t0 + 61)
                    for words in [["part", "--item", "s-child", "--of", task], ["assign", "--item", "s-child", "--to", "writer"], ["depends", "--item", task, "--on", "s-child"]] {
                        let out = work(p, words, run: run, at: t0 + 62)
                        t.expectEqual(out.code, 0, "\(words): \(out.text)")
                    }
                }
                guard let woken else { return t.fail("the yes woke nobody: \(m.said())") }
                t.expectEqual(execution(p, woken.id)?.item, task, "the woken run carries the first task")
                t.expectEqual(woken.spec?.session, "ses-first", "it goes on in the first task's conversation, not in ses-other")
                t.expect(woken.spec?.instructions.contains(Untrusted.fence(plan)) == true, "the accepted plan's words, fenced: \(woken.spec?.instructions ?? "")")
                m.look(t0 + 300)
                guard let child = exec(m, session: "ses-child", at: t0 + 310) else { return t.fail("the child never ran: \(m.said())") }
                t.expectEqual(execution(p, child.id)?.item, "s-child", (m.said() + m.wakes().map { $0.idempotencyKey ?? "-" }).joined(separator: "; "))
                t.expect(child.spec?.session != "ses-first", "the child's conversation is its own")
                // Its own wake, and the gift's where a conversation of writer's is known, in one run.
                t.expect(m.wakes().filter { $0.item == "s-child" }.allSatisfy { $0.state == .delivered && $0.run == child.id + "#1" }, m.said().joined(separator: "; "))
                t.expectEqual(m.runs().filter { execution(p, $0.execution)?.item == "s-child" }.count, 1, "one run of the child")
                try RegistroStore(paths: p).append([RegistroEvent(at: t0 + 400, .closed(item: "s-child", reason: .done, by: "writer"))])
                m.look(t0 + 410)
                m.look(t0 + 700)
                t.expectEqual(row(p, "s-child")?.state, .done)
                guard let back = exec(m, session: "ses-first", at: t0 + 710) else { return t.fail("the first task was not woken by its child's end: \(m.said())") }
                t.expectEqual(execution(p, back.id)?.item, task)
                t.expectEqual(back.spec?.session, "ses-first", "and goes on in its own conversation")
            }
        },

        // theirs: server/src/__tests__/issue-onboarding-first-task-routes.test.ts › issue create onboarding first-task routes › does not queue an assignment wake for the onboarding first task
        TestCase("T-O14 the first task is its role's work from the start, with no wake of its own; the person's word on it, by item say or interview say, wakes the role once a word; both verbs are in the usage") { t in
            WorkF.with(t) { p in
                let m = machine(p)
                guard let (d, task) = start(t, m) else { return }
                t.expectEqual(row(p, task).map { "\($0.role ?? "nobody") \($0.state.rawValue)" }, "writer todo")
                t.expectEqual(m.wakes().filter { $0.item == task }.count, 0, "no assignment wake")
                func commented() -> [String] { m.wakes().filter { $0.item == task && $0.reason == WakeReason.commented.rawValue }.map { "\($0.role) \(WakeDesk.words($0) ?? "")" }.sorted() }
                // item say: the person's message as ItemDesk writes it.
                try RegistroStore(paths: p).append([RegistroEvent(at: t0 + 5, .said(item: task, message: ItemMessage(id: "m-say", by: "you", text: "Smaller, please.", at: t0 + 5), back: nil))])
                m.look(t0 + 6)
                t.expectEqual(commented(), ["writer Smaller, please."], "the collaudo's item say woke nobody")
                // interview say: one word, one wake, though the look derives it too.
                try d.say(task, "Only one page.", asker: .person)
                m.look(t0 + 7)
                t.expectEqual(commented(), ["writer Only one page.", "writer Smaller, please."])
                guard let lampd = RealLampD(t) else { return }
                t.expect(lampd.run(["--help"]).out.contains("| interview |"), "lampd's usage names interview")
                let verbs = lampd.run(["interview"])
                t.expect((verbs.out + verbs.err).contains("lampd interview say --task t --words -"), verbs.out + verbs.err)
            }
        },
    ])
}
