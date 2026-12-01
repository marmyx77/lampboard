import Foundation
import LampBoardCore
@testable import LampDKit
import TestKit

/// Where the lanes meet, with the real `lampd`, a systemd of scripts and an agent that
/// is a process: a role's wakes, its life, its caps and Stop, over one and the same run.
enum EngineCircuitSuite {

    static let project = "core-exec-team"

    static func with(_ t: Assertions, _ body: (CostCircuit) throws -> Void) {
        CostCircuitSuite.with(t) { c in
            let folder = c.home + "/work/" + project
            try FileManager.default.copyItem(atPath: TeamSuite.fixtures + "/core-exec-team", toPath: folder)
            try Data(#"{"executor":true,"registro":true,"teams":["core-exec-team"]}"#.utf8).write(to: URL(fileURLWithPath: c.paths.configFile))
            try TeamsConfig(projects: [project: .init(mode: .org, director: "ceo", folder: folder, roles: ["ceo", "cto", "qa"])]).encoded()
                .write(to: URL(fileURLWithPath: c.paths.teamsFile))
            try body(c)
        }
    }

    /// An agent that keeps what it is told and how it is started.
    static func agent(_ c: CostCircuit, _ body: [String]) {
        _ = TaskRunnerSuite.script(in: c.home + "/bin", "claude", (["cat >> \"\(c.home)/told\"", "printf '%s\\n' \"$@\" >> \"\(c.home)/words\"", "echo $$ > \"\(c.home)/claude.pid\""] + body).joined(separator: "\n"))
    }
    static func told(_ c: CostCircuit) -> String { (try? String(contentsOfFile: c.home + "/told", encoding: .utf8)) ?? "" }
    static func words(_ c: CostCircuit) -> String { (try? String(contentsOfFile: c.home + "/words", encoding: .utf8)) ?? "" }

    static func runNow(_ c: CostCircuit, _ text: String) { _ = TeamCommand.queueWake(paths: c.paths, project: project, role: nil, text: text, now: Date()) }
    static func round(_ c: CostCircuit, _ times: Int = 1) { for _ in 0..<times { c.lampd(["round"]) } }
    static func runs(_ c: CostCircuit) -> [Engine.Run] { (try? Store.open(c.paths).read { try $0.all(Engine.Run.self, order: "createdAt, n") }) ?? [] }
    static func wakes(_ c: CostCircuit) -> [String] {
        ((try? Store.open(c.paths).read { try $0.all(Engine.Wake.self, order: "requestedAt, rowid") }) ?? []).map { "\($0.reason) \($0.state.rawValue)" + ($0.holdReason.map { "(\($0))" } ?? "") }
    }
    static func going(_ c: CostCircuit) -> Bool { c.until { BudgetCircuitSuite.alive(c) && runs(c).last?.state == .running } }
    static func over(_ c: CostCircuit, _ n: Int = 1) -> Bool { c.until { runs(c).count >= n && runs(c)[n - 1].state.isEnded } }

    static let suite = TestSuite("lampd: the engine, one run through all of it", [

        TestCase("a role paused while it works: the Stop is written as its role's, its process goes, its wake waits; told to go on, one run reads it and it is delivered") { t in
            with(t) { c in
                agent(c, [CostCircuit.say(["type": "system", "subtype": "init", "session_id": "11111111-1111-4111-8111-111111111111"]), "sleep 60", "touch \(c.home)/survived"])
                t.expectEqual(c.lampd(["goal", "set", "--project", project, "--text", "Ten customers"]).code, 0)
                runNow(c, "Look at the checkout.")
                round(c)
                guard going(c) else { return t.fail("not running: \(runs(c).map(\.state)) \(wakes(c))") }
                t.expect(told(c).contains("Look at the checkout.") && told(c).contains("Ten customers"), told(c))
                t.expect(words(c).contains("--append-system-prompt") && words(c).contains("agents/ceo/AGENTS.md"), "who it is, in its system prompt: \(words(c).prefix(300))")
                c.lampd(["role", "pause", "--project", project, "--role", "ceo"])
                t.expect(c.until { !BudgetCircuitSuite.alive(c) } && over(c), "its process is gone")
                round(c, 3)
                let run = runs(c)[0]
                t.expectEqual([run.state.rawValue, run.stopBy ?? "-", run.cause ?? "-"], ["cancelled", "role", "asked"])
                t.expectEqual(wakes(c), ["person_message held(paused)"])
                t.expectEqual(BudgetCircuitSuite.units(c), 1, "nothing starts while it is paused")
                agent(c, [CostCircuit.ended(1)])
                func standing() -> RoleState? { (try? Store.open(c.paths).read { try $0.get(Engine.Role.self, "\(project)/ceo")?.state }) ?? nil }
                // Its keeper waits between two looks: the pause is done when nothing of it is alive.
                t.expect(c.until(60) { round(c); return standing() == .paused }, "paused: \(standing()?.rawValue ?? "-")")
                c.lampd(["role", "resume", "--project", project, "--role", "ceo"])
                t.expect(c.until(60) { round(c); return standing() == .ready }, "ready: \(standing()?.rawValue ?? "-")")
                round(c, 4)
                t.expect(over(c, 2), "it goes on: \(wakes(c))")
                t.expect(c.until { wakes(c) == ["person_message delivered"] }, "\(wakes(c))")
                t.expectEqual(told(c).components(separatedBy: "Look at the checkout.").count, 3, "told in each")
                round(c, 2)
                t.expectEqual(BudgetCircuitSuite.units(c), 2, "once")
                t.expect(!FileManager.default.fileExists(atPath: c.home + "/survived"), "the first did not go on")
            }
        },

        TestCase("a cap reached while a director works: stopped as its cap's, charged once, its wake held by the cap; before the raise nothing starts; raised, one run, and delivered") { t in
            with(t) { c in
                t.expectEqual(c.lampd(["budget", "set", "--scope", "role:\(project)/ceo", "--amount", "100", "--window", "lifetime"]).code, 0)
                agent(c, [CostCircuit.spent("m1", 60), "sleep 0.2", CostCircuit.spent("m2", 60), "sleep 60", "touch \(c.home)/survived", CostCircuit.ended(500)])
                TeamSuite.write(c.paths, ["new", "--kind", "question", "--project", project, "--role", "qa", "--title", "Which staging?", "--id", "b1"], at: Date().addingTimeInterval(-300))
                runNow(c, "Ship it.")
                round(c)
                t.expect(over(c), "stopped: \(runs(c).map(\.state)) \(wakes(c))")
                t.expect(c.until { !BudgetCircuitSuite.alive(c) }, "its process is gone")
                round(c, 2)
                let run = runs(c)[0]
                t.expectEqual([run.state.rawValue, run.stopBy ?? "-"], ["cancelled", "budget"], run.detail ?? "")
                t.expectEqual(wakes(c), ["person_message held(budget_blocked)", "item_blocked held(budget_blocked)"])
                t.expectEqual(BudgetCircuitSuite.units(c), 1)
                t.expectEqual(c.costs()?.total.input, 120, "once")
                let cards = BudgetCircuitSuite.cards(c).filter(\.isOpen)
                t.expectEqual(cards.count, 1, "one card, and no other item of it")
                t.expectEqual(RegistroStore(paths: c.paths).state().all.filter { $0.isOpen && $0.item.source.via == ItemSource.executor }.map(\.item.id), [])
                guard let hard = BudgetCircuitSuite.incident(c) else { return t.fail("no incident") }
                agent(c, [CostCircuit.ended(1)])
                t.expectEqual(c.lampd(["budget", "raise", "--incident", hard.id, "--amount", "1000"]).code, 0)
                round(c, 4)
                t.expect(over(c, 2) && c.until { wakes(c).allSatisfy { $0.hasSuffix("delivered") } }, "\(wakes(c)) \(runs(c).map(\.state))")
                round(c, 3)
                t.expectEqual(runs(c).count, 2, "one run carries both, and the raise starts no other: \(runs(c).map { "\($0.id) \($0.state)" })")
                t.expectEqual(c.costs()?.total.input, 121)
            }
        },

        TestCase("past the tokens its team gives a wake: it says who stopped it, the person is asked once, and it does not wake itself again") { t in
            with(t) { c in
                try TeamsConfig(projects: [project: .init(mode: .org, director: "ceo", folder: c.home + "/work/" + project, roles: ["ceo"], tokens: 100)]).encoded()
                    .write(to: URL(fileURLWithPath: c.paths.teamsFile))
                agent(c, [CostCircuit.spent("m1", 60), CostCircuit.spent("m2", 60), "sleep 60", CostCircuit.ended(500)])
                runNow(c, "Ship it.")
                round(c)
                t.expect(over(c), "stopped")
                round(c, 4)
                t.expectEqual(runs(c).map { "\($0.state.rawValue) \($0.stopBy ?? "-")" }, ["failed budget"])
                t.expectEqual(wakes(c), ["person_message held(retry_off)"])
                t.expectEqual(BudgetCircuitSuite.units(c), 1)
            }
        },

        TestCase("killed -9 whole in the middle of a run under a cap: proven dead, charged with what was seen, once; its wake is not lost and goes with the person's next word") { t in
            with(t) { c in
                t.expectEqual(c.lampd(["budget", "set", "--scope", "project:\(project)", "--amount", "10000"]).code, 0)
                agent(c, [CostCircuit.spent("m1", 60), "sleep 60", CostCircuit.ended(500)])
                runNow(c, "First word.")
                round(c)
                guard going(c), c.until(20, { (try? Store.open(c.paths).read { try $0.query("SELECT tokens FROM budgetLive").first?["tokens"]?.int }) == 60 }),
                      let unit = runs(c).first?.unit, let pid = (try? String(contentsOfFile: c.home + "/pids/\(unit)", encoding: .utf8)).flatMap({ Int32($0.trimmed) }),
                      let claude = (try? String(contentsOfFile: c.home + "/claude.pid", encoding: .utf8)).flatMap({ Int32($0.trimmed) }) else { return t.fail("not running") }
                kill(pid, SIGKILL); kill(-claude, SIGKILL)
                t.expect(c.until { !BudgetCircuitSuite.alive(c) }, "gone")
                round(c, 3)
                t.expectEqual(runs(c).map(\.state), [.failed], "proven, and not started again by itself")
                t.expectEqual(wakes(c), ["person_message held(retry_off)"])
                t.expectEqual(c.costs()?.total.input, 60, "what was seen of it")
                agent(c, [CostCircuit.ended(1)])
                runNow(c, "Second word.")
                // Each of the person's words has a run of its own, in order.
                t.expect(c.until(60) { round(c); return wakes(c).allSatisfy { $0.hasSuffix("delivered") } }, "\(wakes(c))")
                t.expect(told(c).contains("Second word."), "read")
                t.expectEqual(runs(c).count, 3)
                t.expectEqual(c.costs()?.total.input, 62)
            }
        },

        TestCase("a role that is over: what was queued of it is cancelled, and says why; its process is stopped, and nothing of it is tried again") { t in
            with(t) { c in
                agent(c, ["sleep 60"])
                t.expectEqual(c.lampd(["stop"]).code, 0)
                let executor = TaskExecutor(paths: c.paths, launcher: SystemdRunLauncher(tool: c.home + "/bin/systemd-run"), selfPath: c.binary, windows: { _ in .none })
                guard case .queued = executor.start(TaskSpec(id: "q", adapter: .claude, folder: c.home + "/work/" + project, instructions: "x"), origin: .person, team: .init(project: project, role: "qa"), now: Date()) else {
                    return t.fail("started under STOP")
                }
                t.expectEqual(runs(c).map(\.state), [.queued])
                t.expectEqual(c.lampd(["role", "terminate", "--project", project, "--role", "qa", "--yes"]).code, 0)
                t.expectEqual(c.lampd(["resume"]).code, 0)
                round(c, 3)
                t.expectEqual(runs(c).map { "\($0.state.rawValue) \($0.errorCode ?? "-")" }, ["cancelled role_ended"])
                t.expectEqual(BudgetCircuitSuite.units(c), 0)
                t.expectEqual(TeamCommand.queueWake(paths: c.paths, project: project, role: "qa", now: Date()).code, 3)
            }
        },

        TestCase("admitted, and its cap reached while it was queued: not launched, kept, and it goes on after the raise; what a cap holds for one run is held once") { t in
            with(t) { c in
                t.expectEqual(c.lampd(["budget", "set", "--scope", "role:\(project)/qa", "--amount", "100", "--reserve", "60", "--window", "lifetime"]).code, 0)
                agent(c, [CostCircuit.ended(1)])
                let executor = TaskExecutor(paths: c.paths, launcher: SystemdRunLauncher(tool: c.home + "/bin/systemd-run"), selfPath: c.binary, windows: { _ in .none },
                                            environment: ["HOME": c.home, ClaudeEngine.machineVariable: "cli", "LAMPBOARD_HOME": c.home, "PATH": "\(c.home)/bin:/usr/bin:/bin"])
                func start(_ id: String) -> TaskExecutor.Outcome {
                    executor.start(TaskSpec(id: id, adapter: .claude, folder: c.home + "/work/" + project, instructions: "x"), origin: .person, team: .init(project: project, role: "qa"), now: Date())
                }
                guard case .launched = start("one") else { return t.fail("held by its own hold") }
                t.expect(c.ended("one"), "ended")
                t.expectEqual(c.lampd(["stop"]).code, 0)
                guard case .queued = start("two") else { return t.fail("not queued") }
                t.expectEqual(c.lampd(["budget", "set", "--scope", "project:\(project)", "--amount", "1", "--window", "lifetime"]).code, 0)
                t.expectEqual(c.lampd(["resume"]).code, 0)
                round(c, 2)
                t.expectEqual(c.run("two").map { "\($0.state.rawValue) \($0.errorCode ?? "-") \($0.stopBy ?? "-")" }, "cancelled budget budget")
                t.expectEqual(BudgetCircuitSuite.units(c), 1, "its unit was never asked for")
                guard let hard = BudgetCircuitSuite.incident(c) else { return t.fail("no incident") }
                t.expectEqual(c.lampd(["budget", "raise", "--incident", hard.id, "--amount", "1000"]).code, 0)
                t.expect(c.until(60) { round(c); return c.run("two", 2)?.state.isEnded == true }, "it goes on: \(runs(c).map { "\($0.id) \($0.state)" })")
                t.expectEqual(c.runs("two"), 2, "once")
            }
        },

        TestCase("its manager is taken away while it works: the run is stopped as its role's, nothing of it starts again, and it goes on when it answers to somebody (T-C03, T-L15)") { t in
            with(t) { c in
                agent(c, ["sleep 60"])
                var executor = TaskExecutor(paths: c.paths, launcher: SystemdRunLauncher(tool: c.home + "/bin/systemd-run"), selfPath: c.binary, windows: { _ in .none },
                                            environment: ["HOME": c.home, ClaudeEngine.machineVariable: "cli", "LAMPBOARD_HOME": c.home, "PATH": "\(c.home)/bin:/usr/bin:/bin"])
                executor.circuit()
                let spec = TaskSpec(id: "q", adapter: .claude, folder: c.home + "/work/" + project, instructions: "x")
                guard case .launched = executor.start(spec, origin: .person, team: .init(project: project, role: "qa"), now: Date()), going(c) else { return t.fail("not running") }
                // Whom it answers to, up to the top, is over.
                let chain = TeamFolder.check(folder: c.home + "/work/" + project).team?.roles.first { $0.slug == "qa" }?.reportsTo ?? "ceo"
                _ = try EngineRoleStore(Store.open(c.paths)).update("\(project)/\(chain)") { _ in RoleStanding(id: "\(project)/\(chain)", state: .terminated, updatedAt: Date()) }
                t.expect(RoleEligibility.of("qa", among: RoleMembers.live(project, paths: c.paths)).endsRuns, "\(chain) is over: \(RoleEligibility.of("qa", among: RoleMembers.live(project, paths: c.paths)))")
                round(c)
                t.expect(c.until { !BudgetCircuitSuite.alive(c) } && c.ended("q"), "its process is gone")
                t.expectEqual(c.run("q").map { "\($0.state.rawValue) \($0.stopBy ?? "-")" }, "cancelled role")
                t.expectEqual(executor.resume(id: "q", now: Date()).exitCode, 1, "not from here")
                round(c, 2)
                t.expectEqual(c.runs("q"), 1)
                // Its manager stands again: it may be started.
                _ = try Store.open(c.paths).write { try $0.query("DELETE FROM roles WHERE id = ?", [.text("\(project)/\(chain)")]) }
                agent(c, [CostCircuit.ended(1)])
                guard case .launched = executor.resume(id: "q", now: Date()) else { return t.fail("not started again") }
                t.expect(c.ended("q", 2), "it goes on")
            }
        },

        TestCase("the person's Stop and the cap on the same run: it is the person's, and a raise does not start it again") { t in
            with(t) { c in
                t.expectEqual(c.lampd(["budget", "set", "--scope", "role:\(project)/ceo", "--amount", "100", "--window", "lifetime"]).code, 0)
                agent(c, [CostCircuit.spent("m1", 60), "sleep 60"])
                runNow(c, "Ship it.")
                round(c)
                guard going(c) else { return t.fail("not running") }
                t.expectEqual(c.lampd(["task", "stop", "--project", project, "--role", "ceo"]).code, 0)
                // And its cap reached by another, after.
                t.expectEqual(c.lampd(["budget", "set", "--scope", "role:\(project)/ceo", "--amount", "50", "--window", "lifetime"]).code, 0)
                round(c, 2)
                guard let hard = BudgetCircuitSuite.incident(c) else { return t.fail("no incident") }
                agent(c, [CostCircuit.ended(1)])
                t.expectEqual(c.lampd(["budget", "raise", "--incident", hard.id, "--amount", "5000"]).code, 0)
                round(c, 4)
                t.expect(runs(c).count == 1 && runs(c)[0].stopBy != "budget" && runs(c)[0].stopBy != "role", "\(runs(c).map { "\($0.state) \($0.stopBy ?? "-")" })")
                t.expectEqual(wakes(c), ["person_message held(stopped_by_person)"])
                runNow(c, "Now.")
                t.expect(c.until(60) { round(c); return wakes(c).allSatisfy { $0.hasSuffix("delivered") } }, "the person's word starts it: \(wakes(c))")
            }
        },
    ])
}
