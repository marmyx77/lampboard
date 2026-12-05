import Foundation
import LampBoardCore
@testable import LampDKit
import TestKit

/// What the person said yes to runs though the team's roles do not start by themselves (J2, J4):
/// a flat team, its chief the primary, roles off, no config.json. The work the chief makes of the
/// yes is assigned to it, its wake is admitted, its run goes once, and what it made comes back to
/// the person. Work of nobody's yes is held as before.
enum PersonsYesRunSuite {

    typealias R = InterviewRoundSuite
    static let t0 = R.t0

    static func flat() -> (LampDPaths, [String: String]) {
        let p = TeamSuite.home(), env = R.overSSH(p)
        try? FileManager.default.createDirectory(atPath: p.home + "/bakery", withIntermediateDirectories: true)
        TeamSuite.teams(p, #"{"bakery":{"mode":"flat","primary":"chief","folder":"\#(p.home)/bakery","roles":["chief","baker"]}}"#)
        return (p, env)
    }

    static func due(_ p: LampDPaths, at s: Double) { EngineClock.due(p, now: t0.addingTimeInterval(s), executor: RetryChild.executor(p)) }

    static func chief(_ run: String) -> WorkCaller { .run(id: run, project: "bakery", role: "chief") }

    /// `lampd item new` from a run, with the origin lampd reads from its own record of that run.
    static func made(_ p: LampDPaths, _ id: String, run: String?, at s: Double) -> String? {
        let words = ["new", "--kind", "decided", "--project", "bakery", "--role", "chief", "--title", "Make the price list PDF", "--id", id]
        guard case .wrote(let events, _) = RegistroCommand.voce(words, now: t0.addingTimeInterval(s), origin: run.flatMap { PersonsYes.origin(ofRun: $0, paths: p) }) else { return nil }
        try? RegistroStore(paths: p).append(events)
        if case .created(let item)? = events.first?.change { return item.origin ?? "" }
        return nil
    }

    /// A run's process starts, and takes what it woke for, as its claim writes it.
    static func claim(_ p: LampDPaths, _ run: Engine.Run) {
        _ = try? Store.open(p).write { tx in
            _ = try tx.move(Engine.Run.self, run.id, seen: .launched, event: .claim, by: "check")
            guard let now = try tx.get(Engine.Run.self, run.id), let record = try tx.record(run.execution) else { return }
            try CheckoutDesk(paths: p).claimed(tx, now, record)
        }
    }

    /// That run ends well, and lets go of what it held.
    static func endClaimed(_ p: LampDPaths, _ run: Engine.Run) {
        _ = try? Store.open(p).write { tx in
            _ = try tx.move(Engine.Run.self, run.id, seen: .running, event: .exited, by: "check")
            _ = try tx.move(Engine.Run.self, run.id, seen: .settling, event: .succeed, by: "check") { $0.endedAt = tx.at }
            guard let now = try tx.get(Engine.Run.self, run.id) else { return }
            try CheckoutDesk(paths: p).ended(tx, now, well: true)
        }
    }

    /// A `claude` that does `during`, then says it is done, line by line as the real one does.
    struct Claude: TaskProcess {
        let during: () -> Void
        func run(_ invocation: TaskInvocation, deadline: TimeInterval, line: @escaping (String) -> Bool) throws -> TaskProcessOutput {
            during()
            let lines = [FakeClaude.opening(), FakeClaude.result("Done.")]
            for each in lines { _ = line(each) }
            return TaskProcessOutput(status: 0, stdout: lines.joined(separator: "\n") + "\n", stderr: "")
        }
    }

    /// A run as its exec runs it: claimed with what woke it, `during` while it works, ended well.
    static func exec(_ p: LampDPaths, _ run: Engine.Run, at s: Double, during: @escaping () -> Void = {}) {
        let process = Claude(during: during)
        RetryChild.executor(p).exec(id: run.execution, run: run.n, process: process, claude: "/bin/true", home: p.home, now: { t0.addingTimeInterval(s) })
    }

    static func wakes(_ p: LampDPaths, key: String) -> [Engine.Wake] {
        ((try? Store.open(p).read { try $0.all(Engine.Wake.self, where: "idempotencyKey = ?", [.text(key)]) }) ?? nil) ?? []
    }

    static func runsOf(_ p: LampDPaths, item: String) -> [Engine.Run] {
        ((try? Store.open(p).read { tx in
            try tx.all(Engine.Run.self, order: "rowid").filter { run in
                try tx.get(Engine.Execution.self, run.execution)?.item == item || !tx.all(Engine.Wake.self, where: "run = ? AND item = ?", [.text(run.id), .text(item)]).isEmpty
            }
        }) ?? nil) ?? []
    }

    /// The first conversation to the person's yes, and the run the yes starts: its id.
    static func toTheYes(_ t: Assertions, _ p: LampDPaths, _ env: [String: String]) -> (task: String, run: Engine.Run)? {
        guard let task = R.act(p, env, InterviewAction(verb: .start, project: "bakery", way: .ask)).wire?.task else { t.fail("not started"); return nil }
        let desk = try? InterviewDesk(paths: p, now: { t0 })
        due(p, at: 5)
        guard let first = R.runs(p, task).first else { t.fail("no first run"); return nil }
        // Each run as its exec runs it: it takes what woke it, and ends well.
        exec(p, first, at: 6) {
            t.expectNil(RoutineSuite.why { try desk?.ask(task, [InterviewWire.Question(id: "q1", text: "Who sells?", options: ["Shops", "Nobody"])], asker: InterviewLinkSuite.chief) })
        }
        t.expectNil(R.act(p, env, InterviewAction(verb: .answer, task: task, answers: ["q1": 0])).why)
        due(p, at: 10)
        guard R.runs(p, task).count == 2 else { t.fail("the answers started nothing: \(R.runs(p, task).map(\.state))"); return nil }
        let second = R.runs(p, task)[1]
        var proposed: FirstTaskProposal?
        exec(p, second, at: 11) {
            t.expectNil(RoutineSuite.why { _ = try desk?.plan(task, "Step 1: the price list.\nDone when the shops have it.", asker: InterviewLinkSuite.chief) })
            proposed = try? desk?.propose(task, .init(kind: .checkbox, title: "Price list", text: "Approve this plan and start the described work.",
                                                      options: [.init(id: "t1", label: "Price list", kind: "task")], key: "k"), asker: InterviewLinkSuite.chief, run: task)
        }
        guard let n = proposed?.n else { t.fail("no proposal"); return nil }
        // «Yes, create these».
        t.expectNil(R.act(p, env, InterviewAction(verb: .choose, task: task, version: n, rows: ["t1"])).why)
        due(p, at: 15)
        guard R.runs(p, task).count == 3 else { t.fail("the yes started nothing: \(R.runs(p, task).map(\.state))"); return nil }
        t.expectEqual(RetryChild.launched(p).count, 3, "#1, #2, and the yes's #3")
        return (task, R.runs(p, task)[2])
    }

    static let suite = TestSuite("lampd: what the person said yes to runs, roles off", [

        TestCase("J2/J4: flat team, roles off, no config.json: the yes's child is made, assigned, its wake admitted, its run goes once, and it comes back to the person with the file") { t in
            let (p, env) = flat()
            t.expect(!FileManager.default.fileExists(atPath: p.configFile), "no config.json at all")
            guard let (task, third) = toTheYes(t, p, env) else { return }
            // Run #3 makes the work it names, as the yes told it, and gives it to itself.
            exec(p, third, at: 16) {
                t.expectEqual(made(p, "price-list", run: third.id, at: 16), task, "the person's yes is written on it, from lampd's record of the run")
                for words in [["part", "--item", "price-list", "--of", task], ["assign", "--item", "price-list", "--to", "chief"], ["depends", "--item", task, "--on", "price-list"]] {
                    let out = WorkCommand.run(words, paths: p, caller: chief(third.id), now: t0.addingTimeInterval(17))
                    t.expectEqual(out.code, 0, out.text)
                }
                let wake = wakes(p, key: "created-child:price-list")
                t.expectEqual(wake.map { "\($0.role) \($0.source) \($0.state.rawValue) \($0.holdReason ?? "-")" }, ["chief assignment requested -"], "admitted, never held automatic_off")
            }
            // Its role's gathering and spacing of wakes, as for any role's: then it goes.
            due(p, at: 20)
            due(p, at: 90)
            due(p, at: 200)
            let child = runsOf(p, item: "price-list")
            t.expectEqual(child.count, 1, "its run: \(child.map(\.id))")
            t.expectEqual(RetryChild.launched(p).count, 4, "launched: \(RetryChild.launched(p))")
            due(p, at: 210)
            due(p, at: 400)
            t.expectEqual(RetryChild.launched(p).count, 4, "exactly once")
            guard let run = child.first else { return }
            // Its run starts and takes it, makes the file, and hands it to the person for their look.
            claim(p, run)
            FromYourYesCircuitSuite.deliver(p, "price-list", run: run.id, at: t0.addingTimeInterval(401))
            let review = WorkCommand.run(["review", "--item", "price-list"], paths: p, caller: chief(run.id), now: t0.addingTimeInterval(402))
            t.expectEqual(review.code, 0, review.text)
            endClaimed(p, run)
            let shown = ItemReach.payload(paths: p, state: RegistroStore(paths: p).state(), now: t0.addingTimeInterval(410), heartbeat: t0.addingTimeInterval(410)).rows.first { $0.id == "price-list" }
            t.expectEqual([shown?.place?.view, shown?.section], ["todo", "needsYou"])
            t.expectEqual(shown?.facts?.fromYou, task)
            t.expectEqual(shown?.facts?.review?.products.map(\.title), ["price-list.pdf"])
            t.expectEqual(TeamWaker.runsRoles(p, project: "bakery"), false, "the team's roles still do not start by themselves")
            t.expect(!FileManager.default.fileExists(atPath: p.configFile), "and nothing was switched on")
        },

        // The 3.0.99 retest (97): chief did the first task itself, delivered the file and sent it to review as its manual says,
        // and was refused «nobody would look at it», so it asked for verdicts on a card with no file and no Approve.
        TestCase("97: the first task done by its own run, its file delivered, goes to the person's look: review is taken, and its row offers the file") { t in
            let (p, env) = flat()
            guard let (task, third) = toTheYes(t, p, env) else { return }
            claim(p, third)
            FromYourYesCircuitSuite.deliver(p, task, run: third.id, at: t0.addingTimeInterval(16))
            let review = WorkCommand.run(["review", "--item", task], paths: p, caller: chief(third.id), now: t0.addingTimeInterval(17))
            t.expectEqual(review.code, 0, review.text)
            endClaimed(p, third)
            let shown = ItemReach.payload(paths: p, state: RegistroStore(paths: p).state(), now: t0.addingTimeInterval(20), heartbeat: t0.addingTimeInterval(20)).rows.first { $0.id == task }
            t.expectEqual(shown?.facts?.review?.products.isEmpty, false, "its file goes with its Approve")
        },

        TestCase("J4 control: work a role made that is NOT of the person's yes stays held automatic_off, and nothing runs it") { t in
            let (p, env) = flat()
            guard let (task, third) = toTheYes(t, p, env) else { return }
            // Made by the role with no yes behind it, and given to it by the person's own hand: an assignment
            // by a run of no first task would be refused, so it comes as the person's gift of a role's item.
            t.expectEqual(made(p, "chores", run: nil, at: 16), "", "nobody's yes")
            t.expectNil(PersonsYes.origin("chores", paths: p))
            _ = try? Store.open(p).write { tx in
                guard let row = try? CheckoutDesk.assign(tx, "chores", to: "chief", by: .agent("given"), state: RegistroStore(paths: p).state()).row else { return }
                _ = try InterviewDesk.childWoken(tx, row, by: "bakery/chief")
            }
            t.expectEqual(wakes(p, key: "created-child:chores").map { "\($0.state.rawValue) \($0.holdReason ?? "-")" }, ["held automatic_off"])
            exec(p, third, at: 17)
            due(p, at: 20)
            due(p, at: 90)
            due(p, at: 200)
            due(p, at: 400)
            t.expectEqual(runsOf(p, item: "chores").count, 0, "nothing runs it")
            t.expectEqual(RetryChild.launched(p).count, 3, "nothing more launched")
            t.expectEqual(wakes(p, key: "created-child:chores").map { "\($0.state.rawValue) \($0.holdReason ?? "-")" }, ["held automatic_off"], "still held")
            _ = task
        },
    ])
}
