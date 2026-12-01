import Foundation
import LampBoardCore
@testable import LampDKit
import TestKit

/// A run's token, the whole circuit (E-P5): made by `lampd task exec`, told to the run,
/// held against what `lampd item` says of its writer. The real `lampd`, a command that is a
/// script in place of the agent.
enum RunTokenCircuitSuite {

    /// A run going on, with a token.
    static func running(_ p: LampDPaths, _ id: String = "t1", role: String? = "qa") -> (token: String, run: RunName)? {
        let ex = ExecutorSuite.executor(p, ExecutorSuite.FakeLauncher(paths: p))
        _ = ex.start(ExecutorSuite.spec(p, id: id), origin: .person, team: role.map { .init(project: "shop", role: $0) }, now: Date())
        if var run = ex.ledger.snapshot().lastRun(id) {
            run.phase = .started
            try? ex.ledger.write(runs: [run])
        }
        let run = RunName(execution: id, n: 1)
        // Not this process's: the cases say which is.
        let elsewhere = RunIdentity(pid: 4_000_001, start: "1", space: RunIdentity.spaceNow())
        return (try? RunTokens(paths: p).issue(run, project: "shop", role: role, process: elsewhere, now: Date())).map { ($0, run) }
    }

    static func seen(token: String? = nil, unit: String? = nil, above: [RunIdentity] = [], apart: Bool = false) -> RunBinding.Seen {
        .init(environment: token.map { [RunToken.variable: $0] } ?? [:], unit: unit, above: above, isApart: apart)
    }

    /// Why a command's words are not taken, as `lampd` asks: whose the run is, what a run may call, its token.
    static func check(_ p: LampDPaths, _ words: String, _ seen: RunBinding.Seen, told: RunScope? = nil, now: Date = Date()) -> String? {
        let arguments = words.split(separator: " ").map(String.init), binding = RunBinding(paths: p)
        let scope = binding.scope(seen.unit.map { RunScope.of(task: $0, paths: p) ?? RunScope(project: "") } ?? told, seen, now: now)
        return scope?.refusal(arguments, state: { RegistroStore(paths: p).state() }, product: { _ in nil }) ?? binding.refusal(arguments, scope: scope, seen, now: now)
    }

    /// The run's process on its row, as exec writes it.
    static func identify(_ p: LampDPaths, _ run: RunName, _ identity: RunIdentity) {
        _ = try? Store.open(p).write { tx in
            try tx.query("UPDATE runs SET pid = ?, pgid = ?, processStart = ? WHERE id = ?",
                         [.int(Int64(identity.pid)), .int(Int64(identity.pid)), identity.column.map(SQLValue.text) ?? .null, .text(run.text)])
        }
    }

    static func end(_ p: LampDPaths, _ id: String = "t1") {
        let ledger = ExecutorSuite.executor(p, ExecutorSuite.FakeLauncher(paths: p)).ledger
        if var run = ledger.snapshot().lastRun(id) {
            run.phase = .finished
            run.outcome = .pass
            try? ledger.write(runs: [run])
        }
    }

    static let words = "item new --project shop --title x --kind blocked"
    static let outside = "the token is of another run, or is used outside its own"

    static let suite = TestSuite("lampd: a run's token", [
        TestCase("its own token in its own unit: its project's items, and nothing of the person's, whatever it signs (verify2, V/tok2.sh)") { t in
            let p = ExecutorSuite.home()
            defer { try? FileManager.default.removeItem(atPath: p.home) }
            guard let (token, _) = running(p) else { return t.fail("no token") }
            let own = seen(token: token, unit: "t1")
            t.expectNil(check(p, words, own))
            t.expectEqual(check(p, "item new --project blog --title x --kind blocked", own), "this run is shop's: blog is another project")
            for verb in ["item say --item q --text x --device iphone", "item note --item q --text x --device iphone", "item resolve --item q --device iphone", "item answer --item q --option a --device iphone", "item close --item q --reason answered", "item give --item q --to shop/qa", "item did --item q --device iphone", "item settle --item q",
                         "item snooze --item q --until +5m", "item relink --from a --to b", "item respond --item q --response {}", "stop", "away on", "task start --spec f", "agents allow --project shop --role qa",
                         "role resume --project shop --role qa"] {
                t.expect(check(p, verb, own) != nil, verb)
            }
        },
        TestCase("a token taken from another run, in one's own unit or in none, is not good; nor another lampd's, nor one that is none, nor one whose run ended") { t in
            let p = ExecutorSuite.home(), other = ExecutorSuite.home()
            defer { for q in [p, other] { try? FileManager.default.removeItem(atPath: q.home) } }
            guard let (token, run) = running(p), let (stolen, _) = running(p, "t2", role: "director"), let (foreign, _) = running(other) else { return t.fail("no token") }
            t.expectEqual(check(p, words, seen(token: stolen, unit: "t1")), outside)
            t.expectEqual(check(p, words, seen(token: stolen)), outside, "in a process of no run: lifted from an environment")
            t.expectEqual(check(p, words, seen(token: token)), outside, "its own, outside its run")
            t.expectEqual(check(p, words, seen(token: foreign, unit: "t1")), "the token of this run is not good: no run here has it")
            t.expectEqual(check(p, words, seen(token: "lbrt_x", unit: "t1")), "the token of this run is not good: it is no token of a run")
            let kept = (try? Store.open(p).read { try $0.query("SELECT * FROM runTokens") }) ?? []
            t.expect(kept.count == 2 && !"\(kept)".contains(token), "only its digest is kept")
            let again = try? RunTokens(paths: p).issue(run, project: "shop", role: "qa", process: RunIdentity(pid: 4_000_001, start: "1", space: nil), now: Date())
            t.expect(check(p, words, seen(token: token, unit: "t1")) != nil, "a run has one")
            t.expectNil(check(p, words, seen(token: again, unit: "t1")))
            end(p)
            t.expectEqual(check(p, words, seen(token: again, unit: "t1")), "the token of this run is not good: its run has ended")
        },
        TestCase("with no unit to read, the run is the process above: its scope without a word told, its token and no other; a number another process has now is not it") { t in
            let p = ExecutorSuite.home()
            defer { try? FileManager.default.removeItem(atPath: p.home) }
            guard let (token, run) = running(p), let (stolen, second) = running(p, "t2", role: "director") else { return t.fail("no token") }
            let me = RunIdentity.of(ProcessInfo.processInfo.processIdentifier)
            identify(p, run, me)
            identify(p, second, RunIdentity(pid: 4_000_000, start: "1", space: me.space))
            t.expectNil(check(p, words, seen(token: token, above: [me])))
            t.expectEqual(check(p, words, seen(above: [me])), "what a run writes carries its token (LAMPBOARD_RUN_TOKEN), and this does not")
            t.expectEqual(check(p, words, seen(token: stolen, above: [me])), outside)
            t.expectEqual(check(p, "item answer --item q --option a --device iphone", seen(above: [me])), "item answer is not a run's: it is the person's, or the machine's")
            t.expectEqual(check(p, "item new --project vic --title x --kind blocked", seen(token: token, above: [me]), told: RunScope(project: "vic", role: "ceo")),
                          "this run is shop's: vic is another project", "what its environment says is not heard over the process above")
            // The unit's own process, as the token was made by it: what is below it is the run.
            let exec = RunIdentity(pid: 4_000_001, start: "1", space: me.space)
            t.expectNil(check(p, words, seen(token: token, above: [RunIdentity(pid: 7, start: "2", space: me.space), exec])))
            var later = me
            later.start = "1"
            t.expectNil(check(p, words, seen(above: [later])), "the number, and another process")
            end(p)
            t.expectNil(check(p, words, seen(above: [me])), "a run that ended is nobody's")
            t.expectNil(check(p, "item answer --item q --option a --device iphone", seen(above: [me])), "what is below a process that had one is the person's again")
            t.expect(!RunTokens(paths: p).wasGiven(task: "t1") && RunTokens(paths: p).wasGiven(task: "t2"))
        },
        TestCase("which run asks is proved by its parents, never by a cgroup's name: one named after another run, or after one that ended, proves nothing (verify7, forge.py; lane roles' RoleAssignDesk.actor)") { t in
            let p = ExecutorSuite.home()
            defer { try? FileManager.default.removeItem(atPath: p.home) }
            guard let (token, _) = running(p, "t1", role: "qa") else { return t.fail("no token") }
            let tester = RunIdentity(pid: 4_000_001, start: "1", space: RunIdentity.spaceNow()), worker = RunIdentity(pid: 4_000_002, start: "1", space: RunIdentity.spaceNow())
            let binding = RunBinding(paths: p)
            t.expectEqual(binding.proved(seen(token: token, unit: "t1", above: [tester]), now: Date())?.role, "qa", "the tester's own process, below the unit's")
            t.expectEqual(binding.proved(seen(unit: "t1", above: [tester]), now: Date())?.role, "qa", "its token cleaned away: its parents say it")
            t.expectNil(binding.proved(seen(unit: "t1", above: [worker]), now: Date()), "a cgroup named after the tester's unit, by a worker")
            t.expectNil(binding.proved(seen(token: token, unit: "w1", above: [worker]), now: Date()), "the tester's token, stolen")
            t.expectNil(binding.proved(seen(token: token, unit: "w1", above: [tester]), now: Date()), "a unit's name that is not the proved run's")
            t.expectNil(binding.proved(seen(unit: "t1"), now: Date()), "nothing above to read")
            // The tester's run ends: its unit's name proves nothing after.
            _ = try? Store.open(p).write { tx in try tx.query("UPDATE runs SET state = 'succeeded' WHERE execution = 't1'") }
            t.expectNil(binding.proved(seen(token: token, unit: "t1", above: [tester]), now: Date()), "a run that ended")
        },
        TestCase("G2: director run writes only_you with --role director: in bubblewrap its parents are cut, its token in its own unit proves it; stolen, in no unit, or after its run, it does not") { t in
            let p = ExecutorSuite.home()
            defer { try? FileManager.default.removeItem(atPath: p.home) }
            guard let (token, _) = running(p, "d1", role: "director"), let (other, _) = running(p, "q1", role: "qa") else { return t.fail("no token") }
            let binding = RunBinding(paths: p)
            // bwrap --unshare-pid: a user namespace of its own, and above it only the namespace's first process.
            let inside = seen(token: token, unit: "d1", above: [RunIdentity(pid: 2, start: "9", space: nil)], apart: true)
            t.expectEqual(binding.proved(inside, now: Date())?.role, "director", "its token, in its unit")
            t.expectEqual(binding.proved(inside, now: Date())?.project, "shop")
            t.expectNil(binding.proved(seen(unit: "d1", apart: true), now: Date()), "no token: nothing above proves it")
            t.expectNil(binding.proved(seen(token: token, apart: true), now: Date()), "a token in no unit")
            t.expectNil(binding.proved(seen(token: token, unit: "q1", apart: true), now: Date()), "the director's token in the qa's unit")
            t.expectNil(binding.proved(seen(token: other, unit: "d1", apart: true), now: Date()), "the qa's token in the director's unit")
            t.expectNil(binding.proved(seen(token: "lbrt_forged", unit: "d1", apart: true), now: Date()), "a word that is no token")
            // The role, as `lampd item new` asks it, and what it lets through.
            let cgroup = "0::/user.slice/user-1000.slice/user@1000.service/app.slice/\(TaskExecutor.unitName("d1")).service\n"
            let actor = RoleAssignDesk.actor(paths: p, caller: .agent("claude"), cgroup: cgroup, session: nil,
                                             proved: { binding.proved(inside, now: Date()).map { ($0.project, $0.role) } })
            t.expectEqual(actor, .agent(role: "shop/director"))
            let desk = RoleAssignDesk(paths: p)
            for kind in ["only_you", "question", "decided"] {
                t.expectNil(desk.refusal(["item", "new", "--kind", kind, "--project", "shop", "--role", "director", "--title", "t"], by: actor), kind)
            }
            let stranger = RoleAssignDesk.actor(paths: p, caller: .agent("claude"), cgroup: cgroup, session: nil,
                                                proved: { binding.proved(seen(unit: "d1", apart: true), now: Date()).map { ($0.project, $0.role) } })
            t.expect(desk.refusal(["item", "new", "--kind", "only_you", "--project", "shop", "--role", "director", "--title", "t"], by: stranger)?
                .contains("whose role this is is not known") == true, "without its token, as in the rehearsal")
            end(p, "d1")
            t.expectNil(binding.proved(inside, now: Date()), "its run ended")
        },
        TestCase("in a namespace of its own making, with no unit and no run above to read, nothing is its own; a container's user namespace of its own is one too") { t in
            let p = ExecutorSuite.home()
            defer { try? FileManager.default.removeItem(atPath: p.home) }
            guard let (token, _) = running(p) else { return t.fail("no token") }
            for s in [seen(apart: true), seen(token: token, apart: true)] {
                t.expectEqual(check(p, words, s, told: RunScope(project: "vic", role: "ceo")), "this run is not known here: nothing of the Registro is its own")
            }
            t.expectNil(check(p, words, seen(token: token, unit: "t1", apart: true)), "its unit is read all the same: a sandbox has a namespace too")
            t.expectNil(check(p, "version", seen(apart: true)))
            t.expect(!RunBinding.isApart(map: "         0          0 4294967295\n", own: "a", first: nil), "the machine's own")
            t.expect(!RunBinding.isApart(map: nil, own: nil, first: nil), "a Mac")
            // A map of its own with a first process in it is unshare -Urpf --mount-proc as much as a rootless container: apart (verify3).
            t.expect(RunBinding.isApart(map: "0 1000 1", own: "user:[1]", first: "user:[1]"))
            t.expect(RunBinding.isApart(map: "0 1000 1", own: "user:[2]", first: "user:[1]") && RunBinding.isApart(map: "1000 1000 1", own: "user:[2]", first: nil))
            t.expect(RunBinding.isApart(map: "0 1000 1", own: nil, first: nil) && RunBinding.isApart(map: "0 1000 1", own: nil, first: "user:[1]"), "what cannot be read is not the machine's own")
        },
        TestCase("what only reads asks no token; every other verb a run has does; inside a unit that was given none it is as before; a run that ended is asked for none") { t in
            let p = ExecutorSuite.home()
            defer { try? FileManager.default.removeItem(atPath: p.home) }
            guard running(p) != nil else { return t.fail("no token") }
            t.expect(RunBinding.writes(["item", "tidy", "archive", "--item", "x"]) && RunBinding.writes(["item", "tidy", "propose"]), "tidying writes")
            t.expect(!RunBinding.writes(["item", "tidy", "policy"]) && !RunBinding.writes(["item", "tidy", "candidates"]), "its policy and its scan read")
            for verb in RunScope.itemVerbs where verb != "product" && verb != "tidy" {
                let reads = ["list", "show", "prior", "stats", "revision"].contains(verb)
                t.expectEqual(RunBinding.writes(["item", verb]), !reads, verb)
                t.expectEqual(check(p, "item \(verb) --project shop --item none", seen(unit: "t1"))?.contains("carries its token") == true, !reads, verb)
            }
            t.expect(RunBinding.writes(["item", "product", "add"]) && !RunBinding.writes(["item", "product", "list", "--item", "x"]))
            t.expect(RunBinding.writes(["item", "--kind", "blocked"]) && RunBinding.writes(["voce", "say"]) && !RunBinding.writes(["team", "wake"]))
            end(p)
            t.expect(!RunTokens(paths: p).wasGiven(task: "t1"))
            t.expectNil(check(p, words, seen(unit: "t1")), "its token is no more, and is not asked")
        },
        TestCase("an item given to its role, or passed to it when its owner was gone, is its own; another role's is not") { t in
            let p = ExecutorSuite.home()
            defer { try? FileManager.default.removeItem(atPath: p.home) }
            guard let (token, _) = running(p) else { return t.fail("no token") }
            func ask(_ event: RegistroEvent.Change?) -> String? {
                let item = RegistroItem(id: "i1", kind: .blocked, title: "T", owner: ItemOwner(project: "blog", role: "x"), account: "default", author: "x", source: ItemSource(text: "x", via: "t"), createdAt: Date())
                let state = RegistroState(events: [RegistroEvent(at: Date(), .created(item))] + [event].compactMap { $0.map { RegistroEvent(at: Date(), $0) } })
                return RunScope.of(task: "t1", paths: p)?.refusal(["item", "resolve", "--item", "i1"], state: { state }, product: { _ in nil })
            }
            t.expectEqual(ask(nil), "this run is shop's: i1 is an item of another project")
            t.expectNil(ask(.given(item: "i1", to: "shop/qa")))
            t.expect(ask(.given(item: "i1", to: "shop/director")) != nil)
            t.expectNil(ask(.ownerGone(owner: "blog/x", to: "shop/qa")))
            t.expect(ask(.ownerGone(owner: "blog/x", to: "shop/director")) != nil)
            _ = token
        },
        TestCase("the run's process is told its own, over one the service had; a run with none is told none") { t in
            let fake = TaskRunnerSuite.FakeProcess(lines: [])
            let call = TaskInvocation(tool: "/x", arguments: [], directory: "/", environment: [RunToken.variable: "forged", "A": "1"], input: Data())
            _ = try? TokenedProcess(inner: fake, token: "mine").run(call, deadline: 1) { _ in false }
            _ = try? TokenedProcess(inner: fake, token: nil).run(call, deadline: 1) { _ in false }
            t.expectEqual(fake.invocations[0].environment[RunToken.variable], .some("mine"))
            t.expectEqual(fake.invocations[1].environment[RunToken.variable], .some(nil), "taken away")
            t.expectEqual(fake.invocations[1].environment["A"], .some("1"))
        },
        TestCase("the broken run of E-P5, with the real lampd: an agent writes a step for the person as another role, and as itself; after its run, as nobody") { t in
            guard let m = RunCircuitSuite.machine(t) else { return }
            defer { try? FileManager.default.removeItem(atPath: m.home) }
            let ask = "item new --kind blocked --title Help"
            let agent = TaskRunnerSuite.script(in: m.home, "agent", """
                cat > /dev/null
                '\(m.lampd)' \(ask) --id forged --project work --role director > '\(m.home)/forged' 2>&1
                '\(m.lampd)' \(ask) --id other --project work > '\(m.home)/own' 2>&1
                '\(m.lampd)' item new --kind blocked --project elsewhere --title Help --id else > '\(m.home)/else' 2>&1
                '\(m.lampd)' item answer --item other --text Yes --device iphone > '\(m.home)/answered' 2>&1
                '\(m.lampd)' item close --item other --reason answered > '\(m.home)/closed' 2>&1
                '\(m.lampd)' item say --item other --text "from the person?" --device iphone > '\(m.home)/said' 2>&1
                env -i HOME="$HOME" LAMPBOARD_HOME="$LAMPBOARD_HOME" PATH="$PATH" '\(m.lampd)' \(ask) --id bare --project work > '\(m.home)/bare' 2>&1
                env -i HOME="$HOME" LAMPBOARD_HOME="$LAMPBOARD_HOME" PATH="$PATH" '\(m.lampd)' item answer --item other --text Yes --device iphone > '\(m.home)/bareAnswer' 2>&1
                echo "$LAMPBOARD_RUN_TOKEN" > '\(m.home)/token'
                echo '{"id":"w1","outcome":"pass","text":"Done.","tokens":{"input":1,"cacheWrite":0,"cacheRead":0,"output":1,"calls":1},"products":[]}'
                """)
            _ = FileManager.default.createFile(atPath: m.home + "/w1.json", contents: try? TaskContract.encoder.encode(
                TaskSpec(id: "w1", adapter: .command, folder: m.home + "/work", instructions: "x", command: agent)))
            t.expectEqual(m.call(["task", "start", "--spec", m.home + "/w1.json"]).code, 0)
            t.expectEqual(m.finished("w1")?.outcome, .pass, m.finished("w1")?.failure?.detail ?? "")
            func read(_ name: String) -> String { (try? String(contentsOfFile: m.home + "/" + name, encoding: .utf8)) ?? "" }
            t.expect(read("forged").contains("this run is no role's: director is another"), read("forged"))
            t.expect(read("else").contains("this run is work's: elsewhere is another project"), read("else"))
            t.expect(read("answered").contains("is not a run's") && read("closed").contains("is not a run's"), read("answered") + read("closed"))
            t.expect(read("said").contains("a device is the person's"), read("said"))
            let written = (try? String(contentsOfFile: m.paths.stateDirectory + "/registro.jsonl", encoding: .utf8)) ?? ""
            t.expect(!written.contains("from the person?"), "nothing in their name")
            t.expect(read("bare").contains("carries its token"), read("bare"))
            t.expect(read("bareAnswer").contains("is not a run's"), read("bareAnswer"))
            t.expect(m.state["bare"] == nil && m.state["other"]?.isOpen == true)
            t.expectEqual(m.state["other"]?.item.owner.project, "work", read("own"))
            t.expect(m.state["forged"] == nil && m.state["else"] == nil)
            let token = read("token").trimmingCharacters(in: .whitespacesAndNewlines)
            t.expect(token.hasPrefix("lbrt_"), "it was told")
            let late = m.call(["item", "new", "--kind", "blocked", "--project", "work", "--title", "Late", "--id", "late"], environment: [RunToken.variable: token])
            t.expect(late.code == 1 && late.out.contains("not good: its run has ended"), late.out)
            t.expectNil(m.state["late"])
            let log = (try? FileManager.default.contentsOfDirectory(atPath: m.paths.stateDirectory + "/task-logs")) ?? []
            for file in log { t.expect(!((try? String(contentsOfFile: m.paths.stateDirectory + "/task-logs/" + file, encoding: .utf8)) ?? token).contains(token), "not in its log") }
        },
    ])
}
