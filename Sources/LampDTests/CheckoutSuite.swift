import Foundation
@testable import LampBoardCore
@testable import LampDKit
import TestKit

/// An item in one run's hands at a time (E-Q15, E-Q5): the rule, the store, and many
/// processes that ask at once.
enum CheckoutSuite {

    static let t0 = WorkF.t0
    static let project = "shop"
    typealias Machine = WorkF.Machine

    /// A team `shop` with a director and two roles, and items of it.
    static func team(_ p: LampDPaths, items: [String] = ["a", "b"]) {
        WorkF.shop(p)
        let known = TeamsConfig.load(p.teamsFile).projects["shop"]
        var team = known ?? .init(mode: .org, director: "ceo")
        team.roles = ["ceo", "cto", "qa"]
        try? TeamsConfig(projects: ["shop": team]).encoded().write(to: URL(fileURLWithPath: p.teamsFile))
        letRoles(p, team, ["cto", "qa"])
        for id in items { WorkF.item(p, id, at: t0) }
    }

    /// The person has let these roles be run by the team's agent (D262), as `lampd agents allow` does.
    static func letRoles(_ p: LampDPaths, _ team: TeamsConfig.Team, _ roles: [String]) {
        let grants = AgentGrants(paths: p)
        guard let adapter = team.adapter, let grant = grants.grant(team, adapter: adapter) else { return }
        for role in roles { try? grants.keep(AgentGrants.subject(project: "shop", role: role), fingerprint: grant.fingerprint, words: grant.words, by: "check", now: t0) }
    }

    /// A run of a role, going.
    @discardableResult
    static func going(_ p: LampDPaths, _ id: String, role: String, item: String? = nil, state: RunState = .running, n: Int = 1) -> Engine.Run {
        let spec = ExecutorSuite.spec(p, id: id)
        var run = Engine.Run(execution: id, n: n, project: "shop", role: role, state: state, unit: TaskExecutor.unitName(id), account: "default", at: t0)
        run.startedAt = t0
        try? Store.open(p).write { tx in
            if try tx.get(Engine.Execution.self, id) == nil {
                var row = Engine.Execution(id: id, origin: "auto", status: "ready", spec: spec, createdAt: t0, updatedAt: t0)
                row.project = "shop"
                row.role = role
                row.item = item
                try tx.insert(row)
            }
            try tx.insert(run)
        }
        return run
    }

    static func assign(_ p: LampDPaths, _ item: String, _ role: String, backlog: Bool = false) -> Int32 {
        WorkCommand.run(["assign", "--item", item, "--to", role] + (backlog ? ["--backlog"] : []), paths: p, caller: .person, now: t0 + 1).code
    }

    static func work(_ p: LampDPaths, _ args: [String], as run: Engine.Run? = nil, at: Date = t0 + 2) -> TeamCommand.Output {
        WorkCommand.run(args, paths: p, caller: run.map { .run(id: $0.id, project: $0.project ?? "", role: $0.role ?? "") } ?? .person, now: at)
    }

    static func row(_ p: LampDPaths, _ item: String) -> Engine.Work? { (try? Store.open(p).read { try $0.get(Engine.Work.self, item) }) ?? nil }
    static func said(_ p: LampDPaths, _ item: String) -> String { row(p, item).map { "\($0.state.rawValue) \($0.role ?? "-") \($0.run ?? "-")" } ?? "none" }

    static let suite = TestSuite("lampd: an item in one run's hands", [

        // theirs: server/src/__tests__/heartbeat-auto-checkout.test.ts › shouldAutoCheckoutIssueForWake › does not grant an automatic checkout outside the eligible assigned wake: %j
        TestCase("no automatic checkout outside the eligible assigned wake") { t in
            func auto(_ reason: String? = "issue_assigned", _ state: WorkState = .todo, owner: String = "cto", ready: Bool = true) -> Bool {
                Checkout.auto(reason: reason, state: state, owner: owner, role: "cto", ready: ready)
            }
            t.expect(auto(), "the base")
            t.expect(!auto(owner: "qa"), "another's")
            t.expect(!auto(ready: false), "its dependencies")
            for state in [WorkState.done, .cancelled, .inReview] { t.expect(!auto("issue_assigned", state), state.rawValue) }
            t.expect(!auto(nil), "no reason")
            for reason in ["issue_comment_mentioned", "source_scoped_recovery_action", "execution_resumed", "context_compaction"] { t.expect(!auto(reason), reason) }
        },
        // theirs: server/src/__tests__/heartbeat-auto-checkout.test.ts › shouldAutoCheckoutIssueForWake › auto-checks out an assigned todo issue for an actionable wake
        TestCase("an assigned item to be done is checked out for the wake") { t in
            t.expect(Checkout.auto(reason: "issue_assigned", state: .todo, owner: "cto", role: "cto", ready: true))
        },
        // theirs: server/src/__tests__/heartbeat-auto-checkout.test.ts › shouldAutoCheckoutIssueForWake › leaves an idle review issue in review without an actionable wake
        TestCase("an item in review, with no wake of its own, stays in review") { t in
            t.expect(!Checkout.auto(reason: nil, state: .inReview, owner: "cto", role: "cto", ready: true))
        },
        // theirs: server/src/__tests__/heartbeat-auto-checkout.test.ts › shouldAutoCheckoutIssueForWake › does not auto-checkout pending execution-review state even if the row status is todo
        TestCase("a review that is pending is not checked out, even where the row says to be done") { t in
            t.expect(!Checkout.auto(reason: "issue_recovery_action_restored", state: .todo, owner: "qa", role: "qa", ready: true, reviewPending: true))
        },

        TestCase("the answers of a checkout: paused, blocked, a conflict, an ended holder adopted, its own again") { t in
            func ask(_ found: Checkout.Found?, expected: [WorkState] = Checkout.expected) -> Checkout.Answer { Checkout.decide(found, role: "cto", expected: expected) }
            t.expectEqual(ask(nil), .refused(.noItem))
            t.expectEqual(ask(.init(state: .todo, role: "cto", paused: "STOP")), .refused(.paused("STOP")))
            t.expectEqual(ask(.init(state: .todo, role: "cto", blockers: ["b"])), .refused(.blocked(["b"])))
            t.expectEqual(ask(.init(state: .todo)), .take(from: nil), "nobody's")
            t.expectEqual(ask(.init(state: .todo, role: "cto")), .take(from: nil))
            t.expectEqual(ask(.init(state: .todo, role: "qa")), .refused(.conflict(state: .todo, role: "qa", run: nil)))
            t.expectEqual(ask(.init(state: .inProgress, role: "cto", holder: .live("r"))), .refused(.conflict(state: .inProgress, role: "cto", run: "r")))
            t.expectEqual(ask(.init(state: .todo, role: "cto", holder: .live("r"))), .refused(.conflict(state: .todo, role: "cto", run: "r")), "still let go of")
            t.expectEqual(ask(.init(state: .inProgress, role: "cto", holder: .over("r")), expected: [.todo]), .take(from: "r"), "adopted")
            t.expectEqual(ask(.init(state: .inProgress, role: "qa", holder: .over("r"))), .refused(.conflict(state: .inProgress, role: "qa", run: "r")), "another's is not")
            t.expectEqual(ask(.init(state: .inProgress, role: "cto", holder: .mine)), .mine)
            t.expectEqual(ask(.init(state: .inProgress, role: "cto"), expected: [.todo]), .take(from: nil), "in progress with nobody on it")
            t.expectEqual(ask(.init(state: .inReview, role: "cto")), .refused(.conflict(state: .inReview, role: "cto", run: nil)), "not expected")
            t.expectEqual(ask(.init(state: .inReview, role: "cto"), expected: Checkout.expectedOfAnswer), .take(from: nil))
            t.expectEqual(ask(.init(state: .done, role: "cto")), .refused(.conflict(state: .done, role: "cto", run: nil)))
        },

        TestCase("two roles ask for one item: one has it, the other is told who; the hold goes with the run, and the state its agent left stays") { t in
            WorkF.with(t) { p in
                team(p)
                t.expectEqual(assign(p, "a", "cto"), 0)
                let one = going(p, "one", role: "cto"), other = going(p, "other", role: "qa"), again = going(p, "again", role: "cto")
                t.expectEqual(work(p, ["take", "--item", "a"], as: one).code, 0)
                t.expectEqual(said(p, "a"), "in_progress cto one#1")
                t.expectEqual(work(p, ["take", "--item", "a"], as: one).text, "a is in your hands already")
                let lost = work(p, ["take", "--item", "a"], as: other)
                t.expectEqual(lost.code, 3)
                t.expect(lost.text.contains("item_checkout_conflict") && lost.text.contains("cto, in its run one#1"), lost.text)
                t.expectEqual(work(p, ["take", "--item", "a"], as: again).code, 3, "nor another run of the same role while it lives")
                t.expectEqual(work(p, ["release", "--item", "a"], as: other).code, 3, "and nobody lets go of another's")
                try Store.open(p).write { tx in
                    _ = try tx.move(Engine.Run.self, "one#1", seen: .running, event: .exited, by: "check")
                    _ = try tx.move(Engine.Run.self, "one#1", seen: .settling, event: .succeed, by: "check")
                }
                t.expectEqual(work(p, ["take", "--item", "a"], as: other).code, 3, "still its role's")
                let adopted = work(p, ["take", "--item", "a"], as: again)
                t.expectEqual([adopted.text, said(p, "a")], ["a is in your hands (one#1 had it, and ended)", "in_progress cto again#1"])
                // In review only where somebody has the next step (A-M07): refused, then a check set on it.
                let nobody = work(p, ["review", "--item", "a"], as: again)
                t.expect(nobody.code == 3 && nobody.text.hasPrefix("invalid_issue_disposition") && nobody.text.contains("lampd item monitor"), nobody.text)
                t.expectEqual(said(p, "a"), "in_progress cto again#1")
                _ = try MonitorDesk(paths: p).set(ItemMonitor(item: "a", project: "shop", role: "cto", nextAt: Date().addingTimeInterval(3600), setBy: "shop/cto"), now: Date())
                t.expectEqual(work(p, ["review", "--item", "a"], as: again).code, 0)
                t.expectEqual(said(p, "a"), "in_review cto -")
            }
        },

        TestCase("taken by a run alone; whose work it is, by the person or that team's director; never across teams") { t in
            WorkF.with(t) { p in
                team(p)
                t.expectEqual(WorkCommand.run(["take", "--item", "a"], paths: p, caller: .person, now: t0).code, 2)
                t.expectEqual(WorkCommand.run(["take", "--item", "a"], paths: p, caller: .agent("x"), now: t0).code, 2)
                for (caller, code) in [(WorkCaller.agent("x"), Int32(2)), (.run(id: "r#1", project: "shop", role: "qa"), 2), (.run(id: "r#1", project: "other", role: "ceo"), 2),
                                       (.run(id: "r#1", project: "shop", role: "ceo"), 0), (.person, 0)] {
                    t.expectEqual(WorkCommand.run(["assign", "--item", "a", "--to", "cto"], paths: p, caller: caller, now: t0 + 1).code, code, "\(caller)")
                    t.expectEqual(WorkCommand.run(["depends", "--item", "a", "--on", "b"], paths: p, caller: caller, now: t0 + 1).code, code, "\(caller)")
                }
                t.expectEqual(WorkCommand.run(["assign", "--item", "a", "--to", "nobody"], paths: p, caller: .person, now: t0).code, 2)
                let outside = going(p, "out", role: "cto")
                try Store.open(p).write { try $0.query("UPDATE runs SET project = 'other' WHERE id = 'out#1'") }
                t.expectEqual(WorkCommand.run(["take", "--item", "a"], paths: p, caller: .run(id: outside.id, project: "other", role: "cto"), now: t0).code, 3, "another team's run")
            }
        },

        TestCase("what it waits for holds it: not ended, cancelled, unknown; a ring is refused; nothing of another team") { t in
            WorkF.with(t) { p in
                team(p, items: ["a", "b", "c"])
                TeamSuite.write(p, ["new", "--kind", "question", "--project", "other", "--title", "x?", "--id", "far"], at: t0)
                t.expectEqual(assign(p, "a", "cto"), 0)
                t.expectEqual(work(p, ["depends", "--item", "a", "--on", "b"]).code, 0)
                t.expectEqual(work(p, ["depends", "--item", "b", "--on", "a"]).code, 2, "a ring")
                t.expectEqual(work(p, ["depends", "--item", "b", "--on", "c"]).code, 0)
                t.expectEqual(work(p, ["depends", "--item", "c", "--on", "a"]).code, 2, "a longer one")
                t.expectEqual(work(p, ["depends", "--item", "a", "--on", "a"]).code, 2)
                t.expectEqual(work(p, ["depends", "--item", "a", "--on", "b,far"]).code, 2, "another team's")
                t.expectEqual(work(p, ["part", "--item", "a", "--of", "b"]).code, 0)
                t.expectEqual(work(p, ["part", "--item", "b", "--of", "a"]).code, 2)
                let run = going(p, "one", role: "cto")
                t.expect(work(p, ["take", "--item", "a"], as: run).text.hasPrefix("item_dependencies_blocked: a waits for b"))
                try RegistroStore(paths: p).append([RegistroEvent(at: t0 + 3, .withdrawn(item: "b", by: "qa"))])
                try RegistroStore(paths: p).append([RegistroEvent(at: t0 + 3, .resolved(item: "c", by: "qa", result: nil))])
                _ = work(p, ["take", "--item", "a"], as: run, at: t0 + 4)
                t.expectEqual([row(p, "b")?.state, row(p, "c")?.state], [.cancelled, .done])
            }
        },

        TestCase("a piece of work follows the Registro: closed there is done here, once; open again, it is to be done") { t in
            WorkF.with(t) { p in
                team(p)
                t.expectEqual(assign(p, "a", "cto"), 0)
                WorkF.answer(p, "a", at: t0 + 2)
                let state = RegistroStore(paths: p).state()
                t.expectEqual(try Store.open(p).write { try CheckoutDesk.follow($0, state) }, ["a"])
                t.expectEqual(try Store.open(p).write { try CheckoutDesk.follow($0, state) }, [])
                t.expectEqual(said(p, "a"), "done cto -")
                let run = going(p, "one", role: "cto")
                t.expectEqual(work(p, ["take", "--item", "a"], as: run).code, 3)
            }
        },

        TestCase("who works is told by the processes above it and the unit it is in, never by a variable: a run that shed both is no run") { t in
            WorkF.with(t) { p in
                let run = going(p, "one", role: "cto")
                let me = RunIdentity.of(getpid())
                try Store.open(p).write { try $0.query("UPDATE runs SET pid = ?, processStart = ? WHERE id = ?", [.int(Int64(me.pid)), .text(me.column ?? ""), .text(run.id)]) }
                func of(_ cgroup: String = "", _ above: [Int32] = []) -> WorkCaller { WorkCaller.of(why: "x", cgroup: cgroup, ancestors: above, paths: p) }
                t.expectEqual(of("", [getpid()]), .run(id: "one#1", project: "shop", role: "cto"))
                t.expectEqual(of("0::/user.slice/lampboard-task-one.service", []), .run(id: "one#1", project: "shop", role: "cto"))
                t.expectEqual(of("", []), .agent("x"))
                t.expectEqual(of("", [getpid() + 1_000_000]), .agent("x"))
                try Store.open(p).write { try $0.query("UPDATE runs SET processStart = ? WHERE id = ?", [.text("1 " + (me.column ?? "").split(separator: " ").dropFirst().joined(separator: " ")), .text(run.id)]) }
                t.expectEqual(of("", [getpid()]), .agent("x"), "a number that was another's")
                t.expect(WorkCaller.pids(above: getpid()).first == getppid(), "its parent first")
                // Its exec, written in the claim before anything is spawned: known before the recorder writes a thing.
                let two = going(p, "two", role: "qa")
                try Store.open(p).write { tx in
                    try tx.query("UPDATE runs SET pid = NULL, processStart = NULL")
                    try WorkCaller.exec(tx, two)
                }
                t.expectEqual(of("", [getpid()]), .run(id: "two#1", project: "shop", role: "qa"))
                let another = RunIdentity.Seen(space: RunIdentity.spaceNow(), exists: { _ in true }, start: { _ in "another" })
                t.expectEqual(WorkCaller.of(why: "x", cgroup: "", ancestors: [getpid()], paths: p, seen: another), .agent("x"), "an exec whose number is another's now")
            }
        },

        // theirs: server/src/__tests__/heartbeat-auto-checkout.test.ts › shouldAutoCheckoutIssueForWake › does not grant an automatic checkout outside the eligible assigned wake: %j
        TestCase("a run woken for an item by a reason that is no work of its own does not take it: the claim checks out only what the rule says") { t in
            for reason in [WakeReason.reviewRequested, .approvalRequested, .changesRequested, .assigned] {
                WorkF.with(t) { p in
                    team(p)
                    t.expectEqual(assign(p, "a", "ceo", backlog: true), 0)
                    _ = try? Store.open(p).write { try $0.query("UPDATE work SET state = 'todo'") }
                    let m = Machine(p)
                    let at = t0 + 200
                    let one = WakeDesk.make(.init(project: "shop", role: "ceo"), reason, source: .onDemand, item: "a", payload: .object(["text": .string("Look.")]), by: .person, "you", at: at)
                    _ = m.waker.wake(project: "shop", team: TeamsConfig.load(p.teamsFile).projects["shop"]!, director: "ceo", asked: [one], now: at)
                    if m.launcher.units.isEmpty { m.look(at + 200) }
                    var during = ""
                    _ = m.run(at + 201, during: { during = said(p, "a") })
                    let taken = reason == .assigned
                    t.expect(during.hasPrefix(taken ? "in_progress ceo " : "todo ceo -"), "\(reason.rawValue): \(during)")
                }
            }
        },

        TestCase("from a wake to the end: checked out for the run by its claim, told to it, let go by its end; given back when nothing of it worked") { t in
            WorkF.with(t) { p in
                team(p)
                t.expectEqual(assign(p, "a", "ceo"), 0)
                let m = Machine(p)
                func wake(_ at: Date) -> TeamWaker.Wake {
                    let one = WakeDesk.make(.init(project: "shop", role: "ceo"), .assigned, source: .assignment, item: "a", by: .person, "person", at: at)
                    return m.waker.wake(project: "shop", team: TeamsConfig.load(p.teamsFile).projects["shop"]!, director: "ceo", asked: [one], now: at)
                }
                _ = wake(t0 + 200)
                if m.launcher.units.isEmpty { m.look(t0 + 400) }
                var during = ""
                let read = m.run(t0 + 401, during: { during = said(p, "a") })
                let id = m.runs().last?.id ?? "?"
                t.expectEqual(during, "in_progress ceo \(id)", m.said().joined(separator: " "))
                t.expect(read?.contains("It was checked out for you, by this run") == true, read ?? "nothing read")
                t.expectEqual(said(p, "a"), "in_progress ceo -", "let go; where it stands is what its agent said")
                // And one that ends before anything of it works.
                try Store.open(p).write { _ = try $0.move(Engine.Work.self, "a", seen: .inProgress, event: .release, by: "check") }
                _ = wake(t0 + 4000)
                if m.launcher.units.count < 2 { m.look(t0 + 4200) }
                t.expectEqual(m.launcher.units.count, 2, m.said().joined(separator: " "))
                let last = m.runs().last!
                try RegistroSwitches(paths: p).setStopped(true)
                t.expect(m.run(t0 + 4201) == nil, "STOP before it starts")
                t.expectEqual(m.runs().first { $0.id == last.id }?.state, .cancelled)
                t.expectEqual(said(p, "a"), "todo ceo -", "nothing of it was done")
            }
        },
    ])

    static let races = TestSuite("lampd: an item, asked for by many at once", [

        TestCase("fifty processes, each a run, ask for one item at once, ten times: one has it and forty-nine are told who") { t in
            WorkF.with(t) { p in
                team(p, items: (0..<10).map { "i\($0)" })
                let runs = (0..<50).map { going(p, "r\($0)", role: "cto") }
                for round in 0..<10 {
                    t.expectEqual(assign(p, "i\(round)", "cto"), 0)
                    try? FileManager.default.removeItem(atPath: p.home + "/go")
                    try? FileManager.default.removeItem(atPath: p.home + "/took.log")
                    let all = runs.map { WorkChild.spawn(["take", p.home, "\(t0.timeIntervalSince1970 + 10)", "i\(round)", $0.id]) }
                    _ = FileManager.default.createFile(atPath: p.home + "/go", contents: nil)
                    all.forEach { $0.waitUntilExit() }
                    let lines = ((try? String(contentsOfFile: p.home + "/took.log", encoding: .utf8)) ?? "").split(separator: "\n")
                    let won = lines.filter { $0.hasSuffix(" 0") }.compactMap { $0.split(separator: " ").first.map(String.init) }
                    t.expectEqual([lines.count, won.count, lines.filter { $0.hasSuffix(" 3") }.count], [50, 1, 49])
                    t.expectEqual(row(p, "i\(round)")?.run, won.first)
                }
            }
        },

        TestCase("two runs of two roles for one item, claimed by their units at once: one starts; the other ends before a token, and its wake is not lost") { t in
            WorkF.with(t) { p in
                team(p)
                t.expectEqual(assign(p, "a", "ceo"), 0)
                let m = Machine(p)
                // Launched both, as two launches that raced: the gate before the launch is asked of one at a time.
                let one = going(p, "one", role: "ceo", item: "a", state: .launched), two = going(p, "two", role: "ceo", item: "a", state: .launched)
                try Store.open(p).write { tx in
                    for run in [one, two] {
                        var wake = WakeDesk.make(.init(project: "shop", role: "ceo"), .assigned, source: .assignment, item: "a", by: .person, "person", key: run.id, at: t0)
                        wake.state = .queued
                        wake.run = run.id
                        try tx.insert(wake)
                    }
                    try tx.query("UPDATE runs SET startedAt = NULL")
                }
                let first = WorkF.Process(line: ExecutorSuite.answer("one"), during: {
                    let second = WorkF.Process(line: ExecutorSuite.answer("two"), during: {})
                    m.executor.exec(id: "two", run: 1, process: second, claude: nil, home: p.home, now: { t0 + 6 })
                    t.expect(second.read == nil, "the second spawned nothing")
                    t.expectEqual(said(p, "a"), "in_progress ceo one#1")
                })
                m.executor.exec(id: "one", run: 1, process: first, claude: nil, home: p.home, now: { t0 + 5 })
                t.expect(first.read != nil, "the first ran: \(m.runs().map { "\($0.id) \($0.state) \($0.errorCode ?? "-") \($0.failure?.detail ?? "-")" })")
                let lost = m.runs().first { $0.id == "two#1" }
                t.expectEqual([lost?.state.rawValue, lost?.errorCode], ["cancelled", "item_checkout_conflict"])
                t.expectEqual(said(p, "a"), "in_progress ceo -")
                t.expectEqual(m.wakes().filter { $0.run == "two#1" || $0.state == .returned || $0.state == .held }.map(\.state.rawValue).sorted(), ["returned"], m.said().joined(separator: " "))
            }
        },
    ])
}
