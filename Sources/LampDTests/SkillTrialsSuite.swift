import Foundation
@testable import LampBoardCore
@testable import LampDKit
import TestKit

/// T-S14, «Try it»: a skill tried by a role's agent, with real processes (`CostCircuit`: lampd,
/// a `systemd-run` that is a script, a `claude` that is a script). Paperclip's cases at dadbc495
/// (server/src/__tests__/company-skill-test-runs-service.test.ts) named in each.
enum SkillTrialsSuite {

    /// A circuit with a real team folder (the fixture's), a skill on two versions, and a claude
    /// that keeps its words and says what it was given.
    static func with(_ t: Assertions, engine: String = "cli", _ body: (CostCircuit, SkillTrials) throws -> Void) {
        with(t, retries: false, engine: engine) { c, trials, _ in try body(c, trials) }
    }

    /// The same, with the executor itself, and lampd's retries on by the person's word when asked.
    static func with(_ t: Assertions, retries: Bool, engine: String = "cli", _ body: (CostCircuit, SkillTrials, TaskExecutor) throws -> Void) {
        CostCircuitSuite.with(t) { c in
            let folder = c.home + "/work/core-exec-team"
            try? FileManager.default.copyItem(atPath: TeamSuite.fixtures + "/core-exec-team", toPath: folder)
            try? TeamsConfig(projects: ["shop": .init(mode: .org, director: "ceo", folder: folder)]).encoded().write(to: URL(fileURLWithPath: c.paths.teamsFile))
            try? Data(#"{"executor":true,"registro":true}"#.utf8).write(to: URL(fileURLWithPath: c.paths.configFile))
            let v1 = SkillCommand.run(["skill", "new", "--name", "Review notes"], paths: c.paths,
                                      input: { Data("---\nname: review-notes\ndescription: x\n---\nVersion one.\n".utf8) })
            t.expectEqual(v1.code, 0, v1.text)
            let v2 = SkillCommand.run(["skill", "edit", "--skill", "review-notes", "--version", "1"], paths: c.paths,
                                      input: { Data("---\nname: review-notes\ndescription: x\n---\nVersion two.\n".utf8) })
            t.expectEqual(v2.code, 0, v2.text)
            answers(c)
            let environment = ["HOME": c.home, "LAMPBOARD_HOME": c.home, "PATH": "\(c.home)/bin:/usr/bin:/bin", "LAMPD_CLAUDE_ENGINE": engine]
            var executor = TaskExecutor(paths: c.paths, launcher: SystemdRunLauncher(tool: c.home + "/bin/systemd-run"), selfPath: c.binary,
                                        windows: { _ in .none }, environment: environment)
            executor.circuit()
            if retries {
                executor.brakes = Set(RetrySwitch.Brake.allCases)
                try? Store.open(c.paths).write { try $0.set(RetrySwitch.name, to: RetrySwitch.on, by: "you") }
            }
            let made = executor
            try body(c, SkillTrials(paths: c.paths, executor: { made }), made)
        }
    }

    /// Its words kept, then an answer that names the skill version it found in its bundle.
    static func answers(_ c: CostCircuit, slow: Bool = false) {
        c.claude("""
        printf '%s\\n' "$@" > "\(c.home)/argv"
        dir=$(awk 'p{print;exit} /^--add-dir$/{p=1}' "\(c.home)/argv")
        said=$(grep -o 'Version [a-z]*' "$dir/.claude/skills/review-notes/SKILL.md" 2>/dev/null || echo none)
        \(slow ? "echo $$ > \(c.home)/claude.pid; sleep 30" : ":")
        printf '{"type":"result","subtype":"success","is_error":false,"result":"Tried with %s.\\\\nQUESTION FOR YOU: Keep it this way?\\\\nPROPOSAL: Keep it","session_id":"11111111-1111-4111-8111-111111111111","total_cost_usd":0.02,"usage":{"input_tokens":1200,"output_tokens":300}}\\n' "$said"
        """)
    }

    static func ended(_ c: CostCircuit, _ trials: SkillTrials, _ trial: SkillTrial) -> SkillTrial? {
        var last: SkillTrial?
        _ = c.until(30) { last = (try? trials.list(skill: "review-notes"))?.first { $0.id == trial.id }; return last?.state.isOver == true }
        return last
    }

    static let suite = TestSuite("lampd: a skill tried (T-S14)", [
        // theirs: server/src/__tests__/company-skill-test-runs-service.test.ts › companySkillService skill test runs › appends the built-in default template while keeping the input snapshot clean
        // theirs: server/src/__tests__/company-skill-test-runs-service.test.ts › companySkillService skill test runs › re-run pins an explicit skill version instead of the live head
        // theirs: server/src/__tests__/company-skill-test-runs-service.test.ts › companySkillService skill test runs › snapshots output and keeps run history after harness issue retention
        TestCase(":162, :374, :470 a hidden task on the version asked, in a folder of its own; its words and cost kept; nothing in the Registro, nothing of the role's") { t in
            with(t) { c, trials in
                let trial = try trials.start(skill: "review-notes", version: 1, role: "shop/qa", input: "Review the notes of today.")
                t.expectEqual(trial.instructions, "Review the notes of today.\n\n---\n\n" + (trial.template ?? "-"))
                t.expect(trial.template?.contains("`review-notes` (`kept/review-notes`), version 1.") == true, trial.template ?? "")
                guard let done = ended(c, trials, trial) else { return t.fail("never ended") }
                t.expectEqual(done.state, .succeeded, done.error ?? "")
                t.expect(done.output?.hasPrefix("Tried with Version one.\nQUESTION FOR YOU") == true, "the version asked, not the newest: \(done.output ?? "")")
                t.expectEqual(done.costUsd, 0.02)
                t.expectEqual(done.tokens?.total, 1500)
                t.expectEqual(c.task(trial.task)?.team, nil, "no role's run: its conversation is not touched")
                t.expectEqual(c.task(trial.task)?.spec.folder, c.home + "/work/core-exec-team/.lampboard/skill-trials/" + trial.id)
                t.expect(!RegistroStore(paths: c.paths).state().all.contains { $0.item.id.contains(trial.task) }, "its question to the person is the try's, nothing of it in the Registro")
                let newest = try trials.again(trial.id)
                t.expectEqual(newest.version, 1, "again: on its version, not the newest")
                t.expect(ended(c, trials, newest)?.output?.hasPrefix("Tried with Version one.") == true)
                let listed = try trials.list(skill: "review-notes")
                t.expectEqual(listed.map(\.id), [newest.id, trial.id], "newest first")
                t.expectEqual(listed.last?.superseded, true)
                let head = try trials.start(skill: "review-notes", version: nil, role: "shop/qa", input: "Again, on the newest.")
                t.expect(ended(c, trials, head)?.output?.hasPrefix("Tried with Version two.") == true)
            }
        },
        // Red 10, the live box on 2087e03e: growth on the command line (lampd role engine --engine cli), the
        // machine on ACP with no bridge: its runs started, its try failed at once asking for the bridge.
        TestCase("T-S14, red 10: a try starts on its role's own engine: a role on the command line, the machine on ACP with no bridge") { t in
            with(t, engine: "acp") { c, trials in
                try Store.open(c.paths).write { tx in try tx.save(RoleSwitches(id: "shop/qa", name: "engine", value: "cli", by: "person", at: tx.at)) }
                let trial = try trials.start(skill: "review-notes", version: 1, role: "shop/qa", input: "Review the notes of today.")
                guard let done = ended(c, trials, trial) else { return t.fail("never ended") }
                t.expectEqual(done.state, .succeeded, done.error ?? "")
                t.expect(done.output?.hasPrefix("Tried with Version one.") == true, done.output ?? "")
                t.expectEqual(c.task(trial.task)?.spec.text(ClaudeEngine.setting), "cli", "its role's engine is on its spec")
            }
        },
        // theirs: server/src/__tests__/company-skill-test-runs-service.test.ts › companySkillService skill test runs › only deletes terminal runs and soft-deletes them out of history
        TestCase(":336 stopped only while it goes, deleted only once over; deleted, its folder goes too") { t in
            with(t) { c, trials in
                answers(c, slow: true)
                let trial = try trials.start(skill: "review-notes", version: nil, role: "shop/qa", input: "Take your time.")
                t.expect(c.until { FileManager.default.fileExists(atPath: c.home + "/claude.pid") }, "its claude started")
                do { try trials.delete(trial.id); t.fail("deleted while it goes") } catch { t.expectEqual("\(error)", "Cancel the run before deleting it.") }
                let stopped = try trials.cancel(trial.id)
                t.expectEqual(stopped.state, .cancelled)
                t.expectEqual(SkillTrialWords.title(stopped), "Stopped by you")
                let pid = Int32((try? String(contentsOfFile: c.home + "/claude.pid", encoding: .utf8))?.trimmingCharacters(in: .whitespacesAndNewlines) ?? "") ?? 0
                t.expect(c.until { kill(pid, 0) != 0 }, "its claude is gone")
                t.expectEqual(try trials.cancel(trial.id).state, .cancelled, "one that is over is said as it is")
                try trials.delete(trial.id)
                t.expect(try trials.list(skill: "review-notes").isEmpty)
                t.expect(!FileManager.default.fileExists(atPath: trial.folder))
            }
        },
        // The collaudo's red (02/12): with retries on, a try that could not start was started again, seven times, each a new «cannot run» card.
        TestCase("T-S14: a try that cannot start ends with its run: retries on, nothing starts it again, and no card or wake comes of it") { t in
            with(t, retries: true) { c, trials, executor in
                // No agent's program on this machine: the run cannot start.
                try? FileManager.default.removeItem(atPath: c.home + "/bin/claude")
                let trial = try trials.start(skill: "review-notes", version: nil, role: "shop/qa", input: "Review the notes of today.")
                guard let done = ended(c, trials, trial) else { return t.fail("never ended") }
                t.expectEqual(done.state, .failed, done.error ?? "")
                for i in 1...8 {
                    _ = executor.dispatchDue(now: Date().addingTimeInterval(Double(i) * 900), enabled: ["shop"])
                    _ = c.until(1) { false }
                }
                t.expectEqual(c.runs(trial.task), 1, "an ended try is started again")
                let state = RegistroStore(paths: c.paths).state()
                let cards = state.all.filter { $0.item.id.contains(trial.task) || ($0.item.identityKey ?? "").contains(trial.task) }
                t.expectEqual(cards.map(\.item.title), [], "a try writes nothing in the Registro")
                let wakes = (try? Store.open(c.paths).read { try $0.all(Engine.Wake.self) }) ?? []
                t.expectEqual(wakes.map(\.reason), [], "nor wakes anybody")
            }
        },
        TestCase("refused before anything starts: nothing to ask, a role that is not there, a paused one, an agent its skill does not reach, a version that is not") { t in
            with(t) { c, trials in
                func refusal(_ body: () throws -> SkillTrial) -> String {
                    if case .failure(let error) = Result(catching: body) { return "\(error)" }
                    return "started"
                }
                t.expectEqual(refusal { try trials.start(skill: "review-notes", version: nil, role: "shop/qa", input: "  ") }, "Test input content cannot be empty.")
                t.expectEqual(refusal { try trials.start(skill: "review-notes", version: nil, role: "shop/nobody", input: "x") }, "nobody is not a role of shop")
                t.expectEqual(refusal { try trials.start(skill: "review-notes", version: 9, role: "shop/qa", input: "x") }, "review-notes has no version 9")
                try? RegistroSwitches(paths: c.paths).setStopped(project: "shop", true)
                let held = refusal { try trials.start(skill: "review-notes", version: nil, role: "shop/cto", input: "x") }
                t.expect(held.hasPrefix("cto may not run now"), held)
                try? RegistroSwitches(paths: c.paths).setStopped(project: "shop", false)
                let sidecar = c.home + "/work/core-exec-team/.lampboard.yaml"
                let text = (try? String(contentsOfFile: sidecar, encoding: .utf8)) ?? ""
                try? text.replacingOccurrences(of: "  qa:\n", with: "  qa:\n    agent: gemini\n").write(toFile: sidecar, atomically: true, encoding: .utf8)
                t.expect(refusal { try trials.start(skill: "review-notes", version: nil, role: "shop/qa", input: "x") }.contains("reaches Claude Code only"))
                t.expect((try? trials.list(skill: "review-notes"))?.isEmpty == true, "nothing kept")
                t.expectEqual(Int(c.lampd(["task", "list"]).out.components(separatedBy: SkillTrial.taskId("")).count) - 1, 0, "nothing started")
            }
        },
        TestCase("from the Mac: the person starts and lists; an agent's link lists and starts nothing; a task named like a try is not one") { t in
            with(t) { c, trials in
                var link = SkillLink(paths: c.paths, asker: .person)
                link.trials = trials
                let started = link.act(SkillAsk(verb: .try, skill: "review-notes", text: "From the Mac.", role: "shop/qa", mode: "start"))
                t.expectNil(started.why)
                t.expectEqual(started.trials?.count, 1)
                guard let trial = started.trials?.first else { return }
                t.expectEqual(ended(c, trials, trial)?.state, .succeeded)
                var agent = SkillLink(paths: c.paths, asker: .agent)
                agent.trials = trials
                t.expectEqual(agent.act(SkillAsk(verb: .try, skill: "review-notes", text: "x", role: "shop/qa", mode: "start")).why, "only the person does this from the Mac")
                t.expectEqual(agent.act(SkillAsk(verb: .try, skill: "review-notes", mode: "list")).trials?.map(\.id), [trial.id])
                t.expectEqual(SkillAsk(verb: .try, skill: "review-notes", role: "shop/qa", mode: "start").problem, "a try needs a role and what to ask")
                t.expectNil(SkillTrials.trial(c.paths, task: SkillTrial.taskId("forged")), "a name is not a try")
                let said = c.lampd(["skill", "try", "--skill", "review-notes", "--role", "shop/qa"], environment: ["CLAUDECODE": "1"])
                t.expect(said.code != 0 && said.err.contains("only the person does this: skill try"), said.out + said.err)
                t.expectEqual(c.lampd(["skill", "try", "--cancel", trial.id]).code, 1, "nobody came in by a door here: not the person")
                t.expect(c.lampd(["skill", "try", "--delete", trial.id, "--skill", "review-notes", "--list"]).code == 0 && (try? trials.list(skill: "review-notes"))?.count == 1,
                         "a list said with a delete deletes nothing")
                let listed = c.lampd(["skill", "try", "--skill", "review-notes", "--list"])
                t.expect(listed.out.contains("\(trial.id)  review-notes v2  shop/qa  succeeded"), listed.out + listed.err)
            }
        },
    ])
}
