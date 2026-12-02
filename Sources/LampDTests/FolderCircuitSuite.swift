import Foundation
import LampBoardCore
@testable import LampDKit
import TestKit
#if canImport(Glibc)
import Glibc
#elseif canImport(Musl)
import Musl
#elseif canImport(Darwin)
import Darwin
#endif

/// Folders with the real `lampd`, a systemd of scripts and an agent that is a process.
enum FolderCircuitSuite {

    typealias F = FolderF

    static func with(_ t: Assertions, _ body: (CostCircuit) throws -> Void) { CostCircuitSuite.with(t, body) }

    /// An agent that says when it begins and ends and that it is alone, and waits for `go` when told.
    static func agent(_ c: CostCircuit, _ body: String = "", waits: Bool = false) {
        _ = TaskRunnerSuite.script(in: c.home + "/bin", "claude", """
        cat > "\(c.home)/told.$$"
        echo "start $(date +%s%N) $(pwd)" >> "\(c.home)/log"
        env | grep ^LAMPBOARD_WORKSPACE_ | sort > "\(c.home)/variables"
        mkdir "\(c.home)/inside" 2>/dev/null || echo "overlap" >> "\(c.home)/log"
        \(body)
        \(waits ? "while [ ! -f \"\(c.home)/go\" ]; do sleep 0.02; done" : "")
        rmdir "\(c.home)/inside" 2>/dev/null
        echo "end $(date +%s%N)" >> "\(c.home)/log"
        \(CostCircuit.ended(1))
        """)
    }
    static func log(_ c: CostCircuit) -> [String] { (F.text(c.home + "/log") ?? "").split(separator: "\n").map(String.init) }
    static func moment(_ line: String?) -> Double { line.flatMap { $0.split(separator: " ").dropFirst().first }.flatMap { Double($0) }.map { $0 / 1e9 } ?? 0 }
    static func go(_ c: CostCircuit) { F.write(c.home + "/go", "") }
    static func told(_ c: CostCircuit) -> String {
        ((try? FileManager.default.contentsOfDirectory(atPath: c.home)) ?? []).filter { $0.hasPrefix("told.") }.compactMap { F.text(c.home + "/" + $0) }.joined(separator: "\n---\n")
    }
    static func items(_ c: CostCircuit) -> [String] { RegistroStore(paths: c.paths).state().all.filter(\.isOpen).map { "\($0.item.kind.rawValue): \($0.item.title)" } }
    static func start(_ c: CostCircuit, _ id: String, _ extra: [String: Any] = [:]) -> (code: Int32, out: String, err: String) { c.lampd(["task", "start", "--spec", c.spec(id, extra)]) }
    static func waiting(_ c: CostCircuit) -> Int { Int((try? Store.open(c.paths).read { try $0.query("SELECT count(*) AS n FROM folderWaits w JOIN runs r ON r.id = w.run WHERE r.state = 'queued'").first?["n"]?.int }).flatMap { $0 } ?? 0) }

    static let suite = TestSuite("lampd folders: with real processes", [

        // theirs: server/src/services/heartbeat/retries.test.ts › heartbeat retry module callbacks › settles the agent after a %s deferral cannot keep its issue lock
        TestCase("E-T13: two tasks in one folder: the second waits, queued and uncharged, and starts within five seconds of the first's end; nobody told it to") { t in
            with(t) { c in
                agent(c, waits: true)
                t.expectEqual(c.lampd(["folder", "set", "--project", "shop", "--together", "serialize"]).code, 0)
                t.expectEqual(start(c, "one").code, 0)
                guard c.until(20, { log(c).count == 1 }) else { return t.fail("the first did not start: \(log(c))") }
                let second = start(c, "two")
                t.expectEqual(second.code, 3, second.out + second.err)
                t.expect((second.out + second.err).contains("one#1 works in"), second.out + second.err)
                t.expectEqual(c.run("two")?.state, .queued)
                t.expect(c.lampd(["folder", "list"]).out.contains("two#1 waits for its folder"))
                t.expectEqual(waiting(c), 1)
                c.lampd(["round"])
                t.expectEqual(c.run("two")?.state, .queued, "nor by a round")
                t.expectEqual(log(c).count, 1)
                go(c)
                t.expect(c.ended("two"), "it ended: \(c.run("two").map { "\($0.state)" } ?? "-")")
                let lines = log(c)
                t.expectEqual(lines.map { String($0.prefix(4)) }, ["star", "end ", "star", "end "], "one, then the other")
                t.expect(!lines.contains("overlap"), "\(lines)")
                let gap = moment(lines.count > 2 ? lines[2] : nil) - moment(lines.count > 1 ? lines[1] : nil)
                // About 0.4 s on its own; a whole run's load has made it 2.2 s and 4.3 s: the bound is five.
                t.expect(gap > 0 && gap <= 5, "\(gap) s after")
                t.expectEqual(c.runs("two"), 1, "one run, its own")
                t.expectEqual(c.costs()?.total.events, 2, "each charged once, the wait nothing")
                t.expectEqual(waiting(c), 0)
            }
        },

        TestCase("E-T13: eight queued in one folder, a folder inside it and a link to it go one at a time in the order they came; the first killed whole lets the next go at the next look") { t in
            with(t) { c in
                F.repository(c.folder); F.write(c.folder + "/apps/x", "x")
                try Data(#"{"executor":true,"registro":true}"#.utf8).write(to: URL(fileURLWithPath: c.paths.configFile))
                try FileManager.default.createSymbolicLink(atPath: c.home + "/link", withDestinationPath: c.folder)
                agent(c, "sleep 0.1", waits: true)
                t.expectEqual(c.lampd(["folder", "set", "--project", "shop", "--together", "serialize"]).code, 0)
                t.expectEqual(start(c, "t0").code, 0)
                guard c.until(20, { log(c).count == 1 }) else { return t.fail("not started") }
                for n in 1...7 {
                    t.expectEqual(start(c, "t\(n)", ["folder": [c.folder, c.folder + "/apps", c.home + "/link"][n % 3]]).code, 3, "t\(n)")
                    usleep(20_000)
                }
                guard let pid = (try? String(contentsOfFile: c.home + "/pids/\(c.run("t0")!.unit)", encoding: .utf8)).flatMap({ Int32($0.trimmed) }) else { return t.fail("no pid") }
                go(c)
                kill(pid, SIGKILL); kill(-pid, SIGKILL)
                for file in (try? FileManager.default.contentsOfDirectory(atPath: c.home)) ?? [] where file == "inside" { rmdir(c.home + "/" + file) }
                t.expect(c.until(60) { c.lampd(["round"]); return c.run("t7")?.state.isEnded == true }, "\((0...7).map { c.run("t\($0)")?.state.rawValue ?? "-" })")
                t.expect(!log(c).contains("overlap"), "\(log(c))")
                let order = ((try? Store.open(c.paths).read { try $0.all(Engine.Run.self, order: "startedAt") }) ?? []).map(\.execution)
                t.expectEqual(order, (0...7).map { "t\($0)" })
            }
        },

        TestCase("E-K3: as theirs on a person's own machine, two in one folder go in at once and the second is told; «serialize» of one task alone makes it wait, and of the one inside makes every other wait") { t in
            with(t) { c in
                agent(c, waits: true)
                let other = c.home + "/work/other"
                try FileManager.default.createDirectory(atPath: other, withIntermediateDirectories: true)
                t.expectEqual(start(c, "one").code, 0)
                guard c.until(20, { log(c).count == 1 }) else { return t.fail("not started") }
                t.expectEqual(start(c, "two").code, 0, "nothing set: beside it")
                // The agent writes «overlap» a moment after its «start» line: both are waited for.
                t.expect(c.until(20) { log(c).filter { $0.hasPrefix("start") }.count == 2 && log(c).contains("overlap") }, "\(log(c))")
                t.expect(told(c).contains("Your folder is worked in right now by run `one#1`: expect changes you did not make"), told(c))
                t.expectEqual(c.lampd(["folder", "set", "--task", "three", "--together", "serialize"]).code, 0)
                t.expectEqual(start(c, "three").code, 3, "it asked to be alone")
                t.expectEqual(start(c, "four", ["folder": other]).code, 0, "another folder waits for nobody")
                go(c)
                t.expect(c.ended("one") && c.ended("two") && c.ended("three") && c.ended("four"), "\(["one", "two", "three", "four"].map { c.run($0)?.state.rawValue ?? "-" })")
                unlink(c.home + "/go"); unlink(c.home + "/log")
                t.expectEqual(c.lampd(["folder", "set", "--task", "alone", "--together", "serialize"]).code, 0)
                t.expectEqual(start(c, "alone").code, 0)
                guard c.until(20, { log(c).count == 1 }) else { return t.fail("not started") }
                let after = start(c, "after")
                t.expect(after.code == 3 && (after.out + after.err).contains("alone#1 works in"), "the one inside asked to be alone: \(after.out)\(after.err)")
                go(c)
                t.expect(c.ended("alone") && c.ended("after"))
                t.expect(!log(c).contains("overlap"), "\(log(c))")
            }
        },

        TestCase("E-T13: fifty starts at once in one folder: one at a time, each once, none lost") { t in
            with(t) { c in
                agent(c, "sleep 0.02")
                t.expectEqual(c.lampd(["folder", "set", "--project", "shop", "--together", "serialize"]).code, 0)
                let specs = (0..<50).map { c.spec("f\($0)") }
                DispatchQueue.concurrentPerform(iterations: 50) { n in
                    let said = c.lampd(["task", "start", "--spec", specs[n]])
                    if said.code != 0 && said.code != 3 { t.fail("f\(n): \(said.code) \(said.out)\(said.err)") }
                }
                // One after another, each a launch through a systemd of scripts: slow on a loaded machine, and no faster by being many.
                let done = c.until(900) {
                    let runs = (try? Store.open(c.paths).read { try $0.all(Engine.Run.self) }) ?? []
                    return runs.count == 50 && runs.allSatisfy(\.state.isEnded)
                }
                let runs = (try? Store.open(c.paths).read { try $0.all(Engine.Run.self) }) ?? []
                t.expect(done, "ended \(runs.filter(\.state.isEnded).count) of \(runs.count), waiting \(waiting(c))")
                t.expectEqual(Set(runs.map(\.state)), [.succeeded])
                t.expectEqual(log(c).filter { $0.hasPrefix("start") }.count, 50)
                t.expect(!log(c).contains("overlap"), "two inside at once")
            }
        },

        TestCase("nothing starts by itself: not under STOP, not a project nobody switched on, not a run that failed, with the folder free") { t in
            EngineCircuitSuite.with(t) { c in
                let folder = c.home + "/work/" + EngineCircuitSuite.project
                agent(c, waits: true)
                t.expectEqual(c.lampd(["folder", "set", "--project", EngineCircuitSuite.project, "--together", "serialize"]).code, 0)
                t.expectEqual(start(c, "one", ["folder": folder]).code, 0)
                guard c.until(20, { log(c).count == 1 }) else { return t.fail("not started") }
                TeamSuite.write(c.paths, ["new", "--kind", "question", "--project", EngineCircuitSuite.project, "--role", "qa", "--title", "Which staging?", "--id", "b1"], at: Date().addingTimeInterval(-300))
                EngineCircuitSuite.round(c)
                // What is gathered for a minute, gathered.
                _ = try Store.open(c.paths).write { try $0.query("UPDATE wakes SET holdUntil = '2026-01-01T00:00:00.000Z', requestedAt = '2026-01-01T00:00:00.000Z' WHERE state = 'held'") }
                t.expect(c.until(20) { EngineCircuitSuite.round(c); return waiting(c) == 1 }, "the director waits for its folder: \(EngineCircuitSuite.wakes(c))")
                try Data(#"{"executor":false,"registro":true,"teams":[]}"#.utf8).write(to: URL(fileURLWithPath: c.paths.configFile))
                t.expectEqual(start(c, "two", ["folder": folder]).code, 3)
                t.expectEqual(c.lampd(["stop"]).code, 0)
                go(c)
                t.expect(c.ended("one"))
                usleep(1_500_000)
                t.expectEqual(log(c).filter { $0.hasPrefix("start") }.count, 1, "under STOP nothing goes")
                t.expectEqual(c.lampd(["resume"]).code, 0)
                c.lampd(["task", "start", "--spec", c.spec("three", ["folder": folder])])
                t.expect(c.until(30) { c.run("two")?.state.isEnded == true && c.run("three")?.state.isEnded == true }, "the person's own go on, the first first: \(c.run("two").map { "\($0.state)" } ?? "-") \(c.run("three").map { "\($0.state)" } ?? "-")")
                let order = log(c).filter { $0.hasPrefix("start") }.count
                t.expectEqual(order, 3)
                t.expect((c.run("two")?.startedAt ?? .distantFuture) < (c.run("three")?.startedAt ?? .distantPast), "in order")
                usleep(1_500_000)
                let director = EngineCircuitSuite.runs(c).filter { $0.role == "ceo" }
                t.expectEqual(director.map(\.state), [.queued], "its project is not on")
                t.expectEqual(director.first?.predecessor, nil)
                t.expect(EngineCircuitSuite.runs(c).allSatisfy { $0.state != .scheduled && $0.n == 1 }, "and nothing was tried again")
            }
        },

        TestCase("E-K4, E-K5, E-K8: the person says worktrees; the agent works in its own, is told where it is, and what it left is there to see; the project's folder has none of it; an agent may say none of this") { t in
            with(t) { c in
                F.repository(c.folder)
                F.git(c.folder, ["remote", "add", "origin", "https://user:secret@example.com/shop.git"])
                let before = F.print(c.folder)
                agent(c, "echo done > done.txt; git -c user.name=T -c user.email=t@example.com add done.txt; git -c user.name=T -c user.email=t@example.com commit -q -m 'Did it'; echo half > half.txt")
                for words in [["folder", "set", "--project", "shop", "--work", "worktree"], ["folder", "remove", "--id", "x"]] {
                    let refused = c.lampd(words, environment: ["CLAUDECODE": "1"])
                    // PersonVerbs asks first (A-D07, code 1); FolderCommand's own refusal (code 2) stays behind it.
                    t.expect(refused.code != 0 && (refused.err.contains("only the person") || refused.err.contains("is the person's")), refused.err)
                }
                t.expectEqual(c.lampd(["folder", "list"]).out.trimmed, "every task works in its project's folder, one at a time")
                t.expectEqual(c.lampd(["folder", "set", "--project", "shop", "--work", "worktree"]).code, 0)
                t.expectEqual(start(c, "job").code, 0); t.expect(c.ended("job"), "\(c.run("job").map { "\($0.state) \($0.detail ?? "")" } ?? "-")")
                let path = WorktreeGit.real(c.folder) + "/.claude/worktrees/job-job"
                t.expect(log(c).first?.hasSuffix(" " + path) == true, "\(log(c))")
                let variables = F.text(c.home + "/variables") ?? ""
                for line in ["LAMPBOARD_WORKSPACE_CWD=\(path)", "LAMPBOARD_WORKSPACE_BRANCH=job-job", "LAMPBOARD_WORKSPACE_STRATEGY=git_worktree", "LAMPBOARD_WORKSPACE_REPO_URL=https://example.com/shop.git", "LAMPBOARD_WORKSPACE_WORKTREE_PATH=\(path)"] {
                    t.expect(variables.contains(line + "\n"), "\(line): \(variables)")
                }
                t.expect(told(c).contains("on branch `job-job`. Do not switch") && told(c).contains("Tidy."), told(c))
                t.expectEqual(F.print(c.folder).filter { !$0.key.hasPrefix(".claude") }, before, "none of it")
                let id = F.worktrees(c.paths).first?.id ?? "-"
                let shown = c.lampd(["folder", "show", "--id", "job#1"]).out
                t.expect(shown.contains("Did it") && shown.contains("not committed: half.txt"), shown)
                t.expect(c.lampd(["folder", "show", "--id", id, "--json"]).out.contains("Did it"))
                t.expectEqual(c.lampd(["folder", "remove", "--id", String(id.prefix(8))]).code, 3)
                t.expectEqual(F.text(path + "/half.txt"), "half\n")
                // Its next run goes on there; the session is told nothing twice.
                agent(c, "cat half.txt >> \"\(c.home)/seen\"")
                t.expectEqual(c.lampd(["task", "resume", "--id", "job"]).code, 0); t.expect(c.ended("job", 2))
                t.expectEqual(F.text(c.home + "/seen"), "half\n")
                t.expectEqual(told(c).components(separatedBy: "on branch `job-job`").count, 2, "said once")
                // And a task of its own at the same time is in its own.
                t.expectEqual(start(c, "other").code, 0); t.expect(c.ended("other"))
                t.expect(log(c).last { $0.hasPrefix("start") }?.hasSuffix("/other-other") == true, "\(log(c))")
            }
        },

        TestCase("E-K2: its branch switched under it: no process, one item however often it is asked, nothing touched; switched between its unit and its first word, the same; put right, it goes") { t in
            with(t) { c in
                F.repository(c.folder)
                agent(c)
                c.lampd(["folder", "set", "--project", "shop", "--work", "worktree"])
                t.expectEqual(start(c, "job").code, 0); t.expect(c.ended("job"))
                let path = WorktreeGit.real(c.folder) + "/.claude/worktrees/job-job"
                F.git(path, ["checkout", "-q", "-b", "hers"]); F.write(path + "/hers.txt", "hers")
                let kept = F.print(path), units = BudgetCircuitSuite.units(c)
                for _ in 0..<3 {
                    let said = c.lampd(["task", "resume", "--id", "job"])
                    t.expect(said.code == 1 && (said.out + said.err).contains("«hers»"), said.out + said.err)
                }
                t.expectEqual(BudgetCircuitSuite.units(c), units, "no unit")
                t.expectEqual(log(c).filter { $0.hasPrefix("start") }.count, 1, "no process")
                t.expectEqual(items(c), ["blocked: job has no folder to work in"])
                t.expectEqual(c.run("job", 2).map { "\($0.state.rawValue) \($0.errorCode ?? "-") \($0.workStarted.map { "\($0)" } ?? "-")" }, "failed workspace_validation_failed false")
                t.expectEqual(c.task("job")?.status, .suspended)
                t.expectEqual(F.print(path), kept)
                t.expect(EngineCircuitSuite.runs(c).allSatisfy { $0.state != .scheduled }, "nothing is tried again")
                unlink(path + "/hers.txt"); F.git(path, ["checkout", "-q", "job-job"])
                // Between its unit and its first word.
                F.write(c.home + "/wait", "")
                t.expectEqual(c.lampd(["task", "resume", "--id", "job"]).code, 0)
                F.git(path, ["checkout", "-q", "hers"])
                unlink(c.home + "/wait")
                t.expect(c.ended("job", 5), "\(EngineCircuitSuite.runs(c).map { "\($0.id) \($0.state)" })")
                t.expectEqual(c.run("job", 5).map { "\($0.state.rawValue) \($0.errorCode ?? "-")" }, "cancelled workspace_validation_failed")
                t.expectEqual(log(c).filter { $0.hasPrefix("start") }.count, 1, "no process")
                t.expectEqual(items(c).count, 1)
                F.git(path, ["checkout", "-q", "job-job"])
                t.expectEqual(c.lampd(["task", "resume", "--id", "job"]).code, 0); t.expect(c.ended("job", 6))
                t.expectEqual(c.run("job", 6)?.state, .succeeded)
            }
        },

        // theirs: server/src/__tests__/heartbeat-workspace-session.test.ts › assertPushCapabilityCheckoutValid › rejects a GitHub PR workflow checkout without a configured push remote
        // theirs: server/src/__tests__/heartbeat-workspace-session.test.ts › assertPushCapabilityCheckoutValid › allows a GitHub PR workflow checkout when a push remote is configured
        TestCase("E-K8: work that ends in a pull request is refused where nothing can be pushed, before any process; with a remote it runs") { t in
            with(t) { c in
                F.repository(c.folder)
                agent(c)
                c.lampd(["folder", "set", "--project", "shop", "--pull-request", "yes"])
                let said = start(c, "job")
                t.expect(said.code == 1 && (said.out + said.err).contains("no remote to push to"), said.out + said.err)
                t.expectEqual(log(c), []); t.expectEqual(items(c), ["blocked: job has no folder to work in"])
                F.git(c.folder, ["remote", "add", "origin", c.home + "/remote.git"])
                t.expectEqual(c.lampd(["task", "resume", "--id", "job"]).code, 0); t.expect(c.ended("job", 2))
                t.expectEqual(log(c).filter { $0.hasPrefix("start") }.count, 1)
            }
        },

        TestCase("E-K1: the person's task in a folder of the project, that folder swapped for a link to ~/.ssh, an agent's resume: no process, nothing there touched") { t in
            with(t) { c in
                agent(c)
                let sub = c.folder + "/sub"
                try FileManager.default.createDirectory(atPath: sub, withIntermediateDirectories: true)
                try FileManager.default.createDirectory(atPath: c.home + "/.ssh", withIntermediateDirectories: true)
                F.write(c.home + "/.ssh/id", "key")
                t.expectEqual(start(c, "job", ["folder": sub]).code, 0); t.expect(c.ended("job"))
                try FileManager.default.removeItem(atPath: sub)
                try FileManager.default.createSymbolicLink(atPath: sub, withDestinationPath: c.home + "/.ssh")
                let said = c.lampd(["task", "resume", "--id", "job"], environment: ["CLAUDECODE": "1"])
                t.expect(said.code != 0 && (said.out + said.err).contains(".ssh"), said.out + said.err)
                t.expectEqual(log(c).filter { $0.hasPrefix("start") }.count, 1, "no process")
                t.expectEqual(try FileManager.default.contentsOfDirectory(atPath: c.home + "/.ssh"), ["id"])
                t.expectEqual(c.run("job", 2)?.errorCode, "workspace_validation_failed")
            }
        },

        TestCase("E-K1: a director's wake after the project's folder itself was swapped for a link elsewhere: refused, by the role's own last run, though each wake is a task of its own") { t in
            EngineCircuitSuite.with(t) { c in
                let folder = c.home + "/work/" + EngineCircuitSuite.project
                agent(c)
                EngineCircuitSuite.runNow(c, "First.")
                t.expect(c.until(60) { EngineCircuitSuite.round(c); return EngineCircuitSuite.over(c) }, "the first wake ran")
                try FileManager.default.moveItem(atPath: folder, toPath: folder + "-real")
                try FileManager.default.copyItem(atPath: folder + "-real", toPath: c.home + "/elsewhere")
                try FileManager.default.createSymbolicLink(atPath: folder, withDestinationPath: c.home + "/elsewhere")
                EngineCircuitSuite.runNow(c, "Second.")
                t.expect(c.until(60) { EngineCircuitSuite.round(c); return EngineCircuitSuite.runs(c).count >= 2 && EngineCircuitSuite.over(c, 2) }, "\(EngineCircuitSuite.runs(c).map { "\($0.id) \($0.state)" })")
                let second = EngineCircuitSuite.runs(c)[1]
                t.expect(second.execution != EngineCircuitSuite.runs(c)[0].execution, "another execution")
                t.expectEqual(second.errorCode, "workspace_validation_failed", second.detail ?? "")
                t.expect(second.detail?.contains("is now") == true, second.detail ?? "")
                t.expectEqual(log(c).filter { $0.hasPrefix("start") }.count, 1, "no process in it")
            }
        },

        TestCase("E-K1: the folder is there when it is asked and gone when it starts, and gone before: each said by name, and no agent anywhere else") { t in
            with(t) { c in
                agent(c)
                F.write(c.home + "/wait", "")
                t.expectEqual(start(c, "job").code, 0)
                try FileManager.default.moveItem(atPath: c.folder, toPath: c.folder + "-moved")
                unlink(c.home + "/wait")
                t.expect(c.ended("job"), "\(c.run("job").map { "\($0.state)" } ?? "-")")
                t.expectEqual(c.run("job")?.errorCode, "workspace_validation_failed")
                t.expect(c.run("job")?.detail?.contains("not there any more") == true, c.run("job")?.detail ?? "-")
                t.expectEqual(log(c), [])
                t.expect(!FileManager.default.fileExists(atPath: c.folder), "not made again")
            }
        },

        TestCase("what the person says of folders is checked when it is said, and said back") { t in
            with(t) { c in
                F.repository(c.folder)
                for (words, why) in [(["--work", "worktree"], "needs one of"), (["--project", "nope", "--work", "worktree"], "not a project"), (["--project", "shop", "--work", "tree"], "shared or worktree"),
                                     (["--project", "shop", "--together", "parallel"], "auto, serialize, allow"), (["--project", "shop", "--base", "x"], "of a worktree"),
                                     (["--task", "j", "--work", "worktree", "--branch", "a..b"], "no branch's name"), (["--project", "shop", "--work", "worktree", "--branch", "x"], "one task's"),
                                     (["--project", "shop", "--work", "worktree", "--base", "-x"], "no branch's name"), (["--folder", "x", "--work", "worktree"], "absolute path"), (["--machine", "--together", "allow"], "only --work")] {
                    let said = c.lampd(["folder", "set"] + words)
                    t.expect(said.code == 2 && (said.out + said.err).contains(why), "\(words): \(said.code) \(said.out)\(said.err)")
                }
                t.expectEqual(c.lampd(["folder", "list"]).out.trimmed, "every task works in its project's folder, one at a time", "nothing was kept of them")
                let set = c.lampd(["folder", "set", "--task", "j", "--work", "worktree", "--branch", "fix", "--in", c.home + "/trees"])
                t.expect(set.out.contains("each task in a worktree of its own") && set.out.contains("on «fix»") && set.out.contains("in \(c.home)/trees"), set.out + set.err)
                t.expectEqual(c.lampd(["folder", "set", "--task", "j", "--clear"]).code, 0)
                t.expectEqual(c.lampd(["folder", "set", "--machine", "--work", "worktree"]).code, 0)
                t.expect(c.lampd(["folder", "list"]).out.contains("machine: each task in a worktree"))
                t.expectEqual(c.lampd(["folder", "set", "--machine", "--off"]).code, 0)
                agent(c)
                c.lampd(["folder", "set", "--project", "shop", "--work", "worktree"])
                t.expectEqual(start(c, "job").code, 0); t.expect(c.ended("job"))
                t.expect(log(c).first?.hasSuffix(" " + WorktreeGit.real(c.folder)) == true, "worktrees are off everywhere: \(log(c))")
            }
        },
        TestCase("E-K8 with E-I: what a run of an item left in its worktree is its item's products, a commit and a file, each once") { t in
            with(t) { c in
                F.repository(c.folder)
                let git = "git -c user.name=T -c user.email=t@example.com"
                t.expectEqual(c.lampd(["folder", "set", "--project", "shop", "--work", "worktree"]).code, 0)
                t.expectEqual(c.lampd(["item", "new", "--project", "shop", "--kind", "question", "--title", "Tidy it", "--id", "it"]).code, 0)
                agent(c, "echo half > half.txt")
                t.expectEqual(start(c, "job").code, 0); t.expect(c.ended("job"))
                // The work is for an item from here on: its next runs leave products.
                try Store.open(c.paths).write { _ = try $0.query("UPDATE executions SET item = 'it' WHERE id = 'job'") }
                // An item's work goes in a worktree of the item's: what it leaves there is the item's.
                agent(c, "echo more > more.txt; \(git) add more.txt; \(git) commit -q -m 'Did more'; echo part > part.txt")
                t.expectEqual(c.lampd(["task", "resume", "--id", "job"]).code, 0); t.expect(c.ended("job", 2))
                func products() -> [Engine.Product] { (try? Store.open(c.paths).read { try $0.all(Engine.Product.self, where: "item = ?", [.text("it")]) }) ?? [] }
                t.expectEqual(products().filter { $0.type == .commit }.map(\.title), ["Did more"])
                t.expectEqual(products().filter { $0.type == .artifact }.map(\.title), ["part.txt"], c.lampd(["folder", "show", "--id", "job#2"]).out)
                agent(c, "true")
                t.expectEqual(c.lampd(["task", "resume", "--id", "job"]).code, 0); t.expect(c.ended("job", 3))
                t.expectEqual(products().count, 2, "the same file left again is the same product")
            }
        },
        // theirs: server/src/routes/issues.ts#resolveWorkProductCreatedByRunId (a product is the run's that says so, its own run) at dadbc495
        TestCase("A-W15, A-W11: two runs open in one folder, one writes a file: only that run is credited with it, never the other that was open meanwhile") { t in
            with(t) { c in
                F.repository(c.folder)
                t.expectEqual(c.lampd(["folder", "set", "--project", "shop", "--together", "allow"]).code, 0)
                agent(c, "true")
                for id in ["qa", "dev"] {
                    t.expectEqual(c.lampd(["item", "new", "--project", "shop", "--kind", "question", "--title", id, "--id", "\(id)-work"]).code, 0)
                    t.expectEqual(start(c, id).code, 0); t.expect(c.ended(id))
                    try Store.open(c.paths).write { _ = try $0.query("UPDATE executions SET item = '\(id)-work' WHERE id = '\(id)'") }
                }
                // The first in says nothing and waits; the second writes a file, says so, and ends meanwhile.
                agent(c, """
                if [ -f "\(c.home)/first-in" ]; then echo page > page.md
                  echo "{\\"type\\":\\"assistant\\",\\"message\\":{\\"id\\":\\"m1\\",\\"content\\":[{\\"type\\":\\"tool_use\\",\\"id\\":\\"t1\\",\\"name\\":\\"Write\\",\\"input\\":{\\"file_path\\":\\"$PWD/page.md\\"}}],\\"usage\\":{\\"input_tokens\\":1,\\"output_tokens\\":1}}}"
                else touch "\(c.home)/first-in"; while [ ! -f "\(c.home)/go" ]; do sleep 0.02; done; fi
                """)
                t.expectEqual(c.lampd(["task", "resume", "--id", "qa"]).code, 0)
                guard c.until(20, { FileManager.default.fileExists(atPath: c.home + "/first-in") }) else { return t.fail("qa did not start: \(log(c))") }
                let dev = c.lampd(["task", "resume", "--id", "dev"])
                t.expectEqual(dev.code, 0, dev.out + dev.err)
                t.expect(c.ended("dev", 2), "dev did not end: \(log(c))")
                go(c)
                t.expect(c.ended("qa", 2), "qa did not end: \(log(c))")
                func made(_ item: String) -> [String] {
                    ((try? Store.open(c.paths).read { try $0.all(Engine.Product.self, where: "item = ?", [.text(item)], order: "createdAt, id") }) ?? []).map { "\($0.title) \($0.run ?? "-")" }
                }
                t.expectEqual(made("qa-work"), [], "qa's silent run is credited with dev's file")
                t.expectEqual(made("dev-work"), ["page.md dev#2"])
            }
        },
        // Red 12, the live box on 193e76cd: dev's run on w-pr was credited with five files other runs had left
        // untracked in the folder before it began. A run is credited with what changed while it ran alone.
        TestCase("A-W11, red 12: files another run left untracked before this one began are never its; what it wrote, or changed, is") { t in
            with(t) { c in
                F.repository(c.folder)
                agent(c, "echo old > a27v.md; echo old > a18x.md")
                t.expectEqual(start(c, "before").code, 0); t.expect(c.ended("before"))
                t.expectEqual(c.lampd(["item", "new", "--project", "shop", "--kind", "question", "--title", "PR", "--id", "w-pr"]).code, 0)
                agent(c, "true")
                t.expectEqual(start(c, "dev").code, 0); t.expect(c.ended("dev"))
                try Store.open(c.paths).write { _ = try $0.query("UPDATE executions SET item = 'w-pr' WHERE id = 'dev'") }
                func made() -> [String] {
                    ((try? Store.open(c.paths).read { try $0.all(Engine.Product.self, where: "item = ?", [.text("w-pr")], order: "createdAt, id") }) ?? []).map(\.title).sorted()
                }
                t.expectEqual(c.lampd(["task", "resume", "--id", "dev"]).code, 0); t.expect(c.ended("dev", 2))
                t.expectEqual(made(), [], "a run that touched nothing made nothing")
                agent(c, "echo new > pr.md; echo changed >> a18x.md")
                t.expectEqual(c.lampd(["task", "resume", "--id", "dev"]).code, 0); t.expect(c.ended("dev", 3))
                t.expectEqual(made(), ["a18x.md", "pr.md"], "what it wrote, and what it changed")
            }
        },
    ])
}
