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
        _ = try? ex.ledger.update { snapshot -> (tasks: [TaskRecord], runs: [TaskRunRecord], value: Void) in
            guard var run = snapshot.lastRun(id) else { return ([], [], ()) }
            run.phase = .started
            return ([], [run], ())
        }
        let run = RunName(execution: id, n: 1)
        return (try? RunTokens(paths: p).issue(run, project: "shop", role: role, now: Date())).map { ($0, run) }
    }

    static func check(_ p: LampDPaths, _ words: String, token: String? = nil, unit: String? = nil, entry: RegistroState.Entry? = nil) -> String {
        let environment = token.map { [RunToken.variable: $0] } ?? [:]
        switch RunWriter.check(words.split(separator: " ").map(String.init), environment: environment, unit: unit, tokens: RunTokens(paths: p), now: Date(), entry: { _ in entry }) {
        case .success(let out): return out.joined(separator: " ")
        case .failure(let error): return "refused: \(error)"
        }
    }

    static func entry(_ project: String, given: String? = nil) -> RegistroState.Entry? {
        let item = RegistroItem(id: "i1", kind: .blocked, title: "T", owner: ItemOwner(project: project, role: "x"), account: "default", author: "x",
                                source: ItemSource(text: "x", via: "t"), createdAt: Date())
        var events = [RegistroEvent(at: Date(), .created(item))]
        if let given { events.append(RegistroEvent(at: Date(), .given(item: "i1", to: given))) }
        return RegistroState(events: events)["i1"]
    }

    static let suite = TestSuite("lampd: a run's token", [
        TestCase("what a command writes is held against the token: another project, role or name is refused; its own is carried, its role put in") { t in
            let p = ExecutorSuite.home()
            defer { try? FileManager.default.removeItem(atPath: p.home) }
            guard let (token, _) = running(p) else { return t.fail("no token") }
            t.expectEqual(check(p, "item new --kind blocked --project shop --title x", token: token), "item new --kind blocked --project shop --title x --role qa")
            t.expectEqual(check(p, "item --kind blocked --project shop --title x", token: token), "item --kind blocked --project shop --title x --role qa", "the short form too")
            t.expectEqual(check(p, "voce new --project shop --role qa --author qa", token: token), "voce new --project shop --role qa --author qa")
            t.expectEqual(check(p, "item new --project blog --title x", token: token), "refused: this run is shop's: it does not write for blog")
            t.expectEqual(check(p, "item new --project shop --role director", token: token), "refused: this run is qa's: it does not write as director")
            t.expectEqual(check(p, "item new --project shop --author director", token: token), "refused: this run is qa's: it does not sign as director")
            t.expectEqual(check(p, "item resolve --item i1 --by director", token: token, entry: entry("shop")), "refused: this run is qa's: it does not sign as director")
            t.expectEqual(check(p, "item resolve --item i1", token: token, entry: entry("shop")), "item resolve --item i1")
            t.expectEqual(check(p, "item resolve --item i1", token: token, entry: entry("blog")), "refused: this run is shop's: i1 is an item of another project")
            t.expectEqual(check(p, "item resolve --item i1", token: token, entry: entry("blog", given: "shop/qa")), "item resolve --item i1", "given to its role")
            t.expectEqual(check(p, "item resolve --item i1", token: token, entry: entry("blog", given: "shop/director")), "refused: this run is shop's: i1 is an item of another project")
            t.expectEqual(check(p, "item list --project blog", token: token), "item list --project blog", "reading is not writing")
            t.expectEqual(check(p, "team wake --project blog", token: token), "team wake --project blog", "and this is the Registro's")
        },
        TestCase("a token that is none, another lampd's, or a run's that ended is refused; the person has none and is asked for none") { t in
            let p = ExecutorSuite.home(), other = ExecutorSuite.home()
            defer { for q in [p, other] { try? FileManager.default.removeItem(atPath: q.home) } }
            guard let (token, run) = running(p), let (foreign, _) = running(other) else { return t.fail("no token") }
            let words = "item new --project shop --title x"
            t.expectEqual(check(p, words), words)
            t.expectEqual(check(p, words, token: ""), words)
            t.expectEqual(check(p, words, token: "lbrt_x"), "refused: the token of this run is not good: it is no token of a run")
            t.expectEqual(check(p, words, token: foreign), "refused: the token of this run is not good: no run here has it")
            t.expectEqual(RunToken.digest(token)?.count, 64)
            let kept = (try? Store.open(p).read { try $0.query("SELECT * FROM runTokens") }) ?? []
            t.expect(kept.count == 1 && !"\(kept)".contains(token), "only its digest is kept")
            let again = try? RunTokens(paths: p).issue(run, project: "shop", role: "qa", now: Date())
            t.expect(check(p, words, token: token).hasPrefix("refused"), "a run has one")
            t.expectEqual(check(p, words, token: again), words + " --role qa")
            _ = try? ExecutorSuite.executor(p, ExecutorSuite.FakeLauncher(paths: p)).ledger.update { snapshot -> (tasks: [TaskRecord], runs: [TaskRunRecord], value: Void) in
                guard var run = snapshot.lastRun("t1") else { return ([], [], ()) }
                run.phase = .finished
                run.outcome = .pass
                return ([], [run], ())
            }
            t.expectEqual(check(p, words, token: again), "refused: the token of this run is not good: its run has ended")
        },
        TestCase("inside a run's unit a write without its token, or with another run's, is refused; a run that was given none is as before") { t in
            let p = ExecutorSuite.home()
            defer { try? FileManager.default.removeItem(atPath: p.home) }
            guard let (token, _) = running(p) else { return t.fail("no token") }
            let words = "item new --project shop --title x"
            t.expectEqual(check(p, words, unit: "t1"), "refused: what a run writes carries its token (LAMPBOARD_RUN_TOKEN), and this does not")
            t.expectEqual(check(p, words, token: token, unit: "t1"), words + " --role qa")
            t.expectEqual(check(p, words, token: token, unit: "t2"), "refused: the token is of another run")
            t.expectEqual(check(p, words, unit: "t9"), words)
            t.expectEqual(RunWriter.unit(cgroup: "0::/user.slice/app.slice/lampboard-task-t1.service/x\n"), "t1")
            t.expectNil(RunWriter.unit(cgroup: "0::/user.slice/app.slice/lampd.service\n"))
            t.expectNil(RunWriter.unit(cgroup: ""))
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
                echo "$LAMPBOARD_RUN_TOKEN" > '\(m.home)/token'
                echo '{"id":"w1","outcome":"pass","text":"Done.","tokens":{"input":1,"cacheWrite":0,"cacheRead":0,"output":1,"calls":1},"products":[]}'
                """)
            _ = FileManager.default.createFile(atPath: m.home + "/w1.json", contents: try? TaskContract.encoder.encode(
                TaskSpec(id: "w1", adapter: .command, folder: m.home + "/work", instructions: "x", command: agent)))
            t.expectEqual(m.call(["task", "start", "--spec", m.home + "/w1.json"]).code, 0)
            t.expectEqual(m.finished("w1")?.outcome, .pass, m.finished("w1")?.failure?.detail ?? "")
            func read(_ name: String) -> String { (try? String(contentsOfFile: m.home + "/" + name, encoding: .utf8)) ?? "" }
            t.expect(read("forged").contains("this run has no role: it does not write as director"), read("forged"))
            t.expect(read("else").contains("this run is work's: it does not write for elsewhere"), read("else"))
            t.expectEqual(m.state["other"]?.item.owner.project, "work", read("own"))
            t.expect(m.state["forged"] == nil && m.state["else"] == nil)
            let token = read("token").trimmingCharacters(in: .whitespacesAndNewlines)
            t.expect(token.hasPrefix("lbrt_"), "it was told")
            let late = m.call(["item", "new", "--kind", "blocked", "--project", "work", "--title", "Late", "--id", "late"], environment: [RunToken.variable: token])
            t.expect(late.code == 1 && late.out.contains("its run has ended"), late.out)
            t.expectNil(m.state["late"])
            let log = (try? FileManager.default.contentsOfDirectory(atPath: m.paths.stateDirectory + "/task-logs")) ?? []
            for file in log { t.expect(!((try? String(contentsOfFile: m.paths.stateDirectory + "/task-logs/" + file, encoding: .utf8)) ?? token).contains(token), "not in its log") }
        },
    ])
}
