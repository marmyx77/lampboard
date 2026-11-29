import Foundation
import LampBoardCore
@testable import LampDKit
import TestKit

/// Codex run for real as a process (a script): E-C1, E-C3, E-C4, E-C5, E-C7. Cases named by
/// Paperclip's file and line at dadbc495 (server/src/__tests__/codex-local-execute.test.ts,
/// output-inactivity-monitor.integration.test.ts).
enum CodexAgentSuite {

    static let suite = TestSuite("lampd: Codex, run", [
        TestCase("a run: the instructions on standard input, the role's text before them, its folder, its account's home, its answer") { t in
            let f = FakeCodex.folder(FakeCodex.passes("Done.") + "\n" + FakeClaude.say(#"{"type":"item.completed","item":{"type":"file_change","changes":[{"path":"out.md","kind":"add"}]}}"#))
            defer { try? FileManager.default.removeItem(atPath: f) }
            let r = FakeCodex.run(f) { $0.appendSystemPrompt = "You are QA."; $0.configDir = f + "/codex-work"; $0.model = "gpt-5.6"; $0.effort = "high" }
            t.expectEqual([r.outcome.rawValue, r.text, r.session ?? "", r.adapter.rawValue], ["pass", "Done.", FakeCodex.session, "codex"], r.failure?.detail ?? "")
            t.expectEqual(FakeCodex.read(f, "stdin"), "You are QA.\n\nWrite it.")
            t.expectEqual(FakeCodex.read(f, "pwd"), f + "/work\n")
            t.expect(FakeCodex.read(f, "env").split(separator: "\n").contains("CODEX_HOME=\(f)/codex-work"), FakeCodex.read(f, "env"))
            let args = FakeCodex.args(f)
            t.expectEqual(Array(args.dropFirst(8)), ["exec", "--json", "-c", #"sandbox_mode="workspace-write""#, "-c", "sandbox_workspace_write.network_access=true",
                                                     "--skip-git-repo-check", "--model", "gpt-5.6-sol", "-c", #"model_reasoning_effort="high""#, "-"])
            t.expect(args[7].contains("\"CODEX_HOME\"") && args[7].contains("\"PATH\""), args[7])
            t.expectEqual(r.tokens, TaskTokens(input: 8, cacheRead: 2, output: 4, calls: 1))
            t.expectEqual(r.products, [f + "/work/out.md"])
            t.expectEqual(r.run?.billing, RunBilling(provider: "openai", biller: "chatgpt", kind: .subscription), "an empty key is none")
            t.expectEqual(r.run?.systemPrompt, SystemPrompt.fingerprint("You are QA."))
            t.expectEqual(r.run?.invocation?.configDir, f + "/codex-work")
            t.expectEqual(r.run?.invocation?.promptCharacters, "You are QA.\n\nWrite it.".count)
            t.expectEqual(TaskRunner.account(TaskSpec(id: "t", adapter: .codex, folder: "/w", instructions: "x", configDir: f + "/codex-work")), "codex-work")
        },
        TestCase("inside a repository, above it too, the check is not skipped; codex-local-execute.test.ts:341 the folder's AGENTS.md is said") { t in
            let f = FakeCodex.folder(FakeCodex.passes())
            defer { try? FileManager.default.removeItem(atPath: f) }
            t.expectNil(FakeCodex.run(f).run?.notes, "nothing to say")
            t.expect(FakeCodex.args(f).contains("--skip-git-repo-check"))
            try? FileManager.default.createDirectory(atPath: f + "/.git", withIntermediateDirectories: true)
            _ = FileManager.default.createFile(atPath: f + "/work/AGENTS.md", contents: Data("x".utf8))
            t.expectEqual(FakeCodex.run(f).run?.notes, ["Codex reads the folder's AGENTS.md by itself"])
            t.expect(!FakeCodex.args(f).contains("--skip-git-repo-check"))
        },
        TestCase("no codex on the PATH: nothing is started, and it says so; a key of the person's own is who is owed") { t in
            let f = FakeCodex.folder(FakeCodex.passes())
            defer { try? FileManager.default.removeItem(atPath: f) }
            let spec = TaskSpec(id: "t1", adapter: .codex, folder: f + "/work", instructions: "x")
            let none = TaskRunner.run(spec, process: LiveTaskProcess(), claude: nil, home: "/home/dev", environment: ["PATH": "/nowhere", "HOME": "/nowhere"])
            t.expectEqual([none.outcome.rawValue, none.failure?.detail ?? "", none.failure?.code?.rawValue ?? ""],
                          ["cantTell", "the run could not start: no codex on this machine", "could_not_start"])
            t.expectEqual(FakeCodex.read(f, "calls"), "")
            t.expectEqual(RunBilling.codex(["CODEX_API_KEY": "fake"]).kind, .api)
            t.expectEqual(RunBilling.codex(["OPENAI_API_KEY": " "]).kind, .subscription)
        },
        TestCase("codex-local-execute.test.ts:792 a thread that is no more: one fresh start in the same run, only when none had begun") { t in
            for started in [true, false] {
                let f = FakeCodex.folder("""
                    case "$*" in *resume*) echo 'state db missing rollout path for thread unrelated-old-thread' >&2
                    \(started ? FakeClaude.say(FakeCodex.thread()) : ":")
                    exit 1;; esac
                    \(FakeCodex.passes("Done.", FakeCodex.fresh))
                    """)
                defer { try? FileManager.default.removeItem(atPath: f) }
                let r = FakeCodex.run(f, session: FakeCodex.session)
                t.expectEqual(FakeCodex.read(f, "calls").split(separator: "\n").count, started ? 1 : 2, "started \(started)")
                t.expectEqual(r.session, started ? FakeCodex.session : FakeCodex.fresh)
                t.expectEqual(r.outcome, started ? .fail : .pass)
                if !started {
                    t.expectEqual(r.run?.replacedSession, FakeCodex.session)
                    t.expect(FakeCodex.read(f, "stdin").hasSuffix("Write it.") && FakeCodex.read(f, "stdin").contains("you remember nothing of it"), FakeCodex.read(f, "stdin"))
                    t.expect(!FakeCodex.read(f, "args").contains("resume"))
                }
            }
        },
        TestCase("a fresh start that fails too is the failure, and is not tried a third time; a run stopped is not started again") { t in
            let f = FakeCodex.folder("echo 'no rollout found for thread id x' >&2\nexit 1")
            defer { try? FileManager.default.removeItem(atPath: f) }
            let r = FakeCodex.run(f, session: FakeCodex.session)
            t.expectEqual(FakeCodex.read(f, "calls").split(separator: "\n").count, 2)
            t.expectEqual([r.failure?.code?.rawValue, r.run?.replacedSession], ["unclassified", FakeCodex.session])
            FakeCodex.write(f, "echo 'no rollout found for thread id x' >&2\nkill -INT $$\nsleep 5")
            try? FileManager.default.removeItem(atPath: f + "/calls")
            _ = FakeCodex.run(f, session: FakeCodex.session)
            t.expectEqual(FakeCodex.read(f, "calls").split(separator: "\n").count, 1, "a signal")
        },
        TestCase("codex-local-execute.test.ts:825, and kill -9 in the middle of a turn: a crash of the harness, transient, its thread kept") { t in
            let f = FakeCodex.folder([FakeCodex.thread(), FakeCodex.message("Starting the task.")].map(FakeClaude.say).joined(separator: "\n") + "\nkill -9 $$")
            defer { try? FileManager.default.removeItem(atPath: f) }
            let r = FakeCodex.run(f)
            t.expectEqual([r.outcome.rawValue, r.failure?.code?.rawValue ?? "", r.failure?.category.rawValue ?? "", r.session ?? "", r.run?.signal ?? ""],
                          ["fail", "harness_crash", "transient", FakeCodex.session, "SIGKILL"])
            t.expectEqual(r.failure?.cause, "transient_upstream")
        },
        TestCase("output-inactivity-monitor.integration.test.ts:69 silent after one event it is stopped, five seconds between the signals; its thread is not kept; its log is whole") { t in
            let f = FakeCodex.folder("trap '' TERM\n" + FakeClaude.say(FakeCodex.thread()) + "\nexec sleep 60")
            defer { try? FileManager.default.removeItem(atPath: f) }
            let began = Date()
            var limits = RunLimits(grace: 30, terminalGrace: 0.3, inactivity: 1, sampleEvery: 5)
            limits.sampleEvery = 60
            let r = FakeCodex.run(f, limits: limits)
            let took = Date().timeIntervalSince(began)
            t.expectEqual([r.failure?.code?.rawValue, r.session], ["inactivity", nil])
            t.expect(r.failure?.detail.hasPrefix("monitor: no codex activity (output or process) for 0m ") == true, r.failure?.detail ?? "")
            t.expect(took > 5.5 && took < 15, "stopped after the five seconds, and not after the thirty: \(took)")
            t.expectEqual(r.run?.cleanup?.killed, true)
        },
        TestCase("output-inactivity-monitor.integration.test.ts:19 a silent build that uses the processor is left to work") { t in
            let f = FakeCodex.folder(FakeClaude.say(FakeCodex.thread()) + "\nend=$(($(date +%s)+3)); while [ $(date +%s) -lt $end ]; do i=0; while [ $i -lt 20000 ]; do i=$((i+1)); done; done\n" + FakeCodex.passes("Built."))
            defer { try? FileManager.default.removeItem(atPath: f) }
            let r = FakeCodex.run(f, limits: RunLimits(grace: 1, terminalGrace: 0.3, inactivity: 1.2, sampleEvery: 0.3))
            t.expectEqual([r.outcome.rawValue, r.text], ["pass", "Built."], r.failure?.detail ?? "")
        },
        TestCase("one that ended its turn and stands still is a pass; past its deadline it is a timeout, and its thread is not kept") { t in
            let f = FakeCodex.folder(FakeCodex.passes() + "\nsleep 30")
            defer { try? FileManager.default.removeItem(atPath: f) }
            t.expectEqual(FakeCodex.run(f, deadline: 1).outcome, .pass)
            FakeCodex.write(f, FakeClaude.say(FakeCodex.thread()) + "\nsleep 30")
            let late = FakeCodex.run(f, deadline: 1)
            t.expectEqual([late.failure?.code?.rawValue, late.session], ["timeout", nil])
        },
        TestCase("a run through the executor: its row, its log as a person reads it, the thread the next run goes on from") { t in
            let p = ExecutorSuite.home()
            let f = FakeCodex.folder(FakeCodex.passes("First."))
            defer { try? FileManager.default.removeItem(atPath: p.home); try? FileManager.default.removeItem(atPath: f) }
            let path = ProcessInfo.processInfo.environment["PATH"] ?? ""
            setenv("PATH", f + "/bin:" + path, 1)
            defer { setenv("PATH", path, 1) }
            let launcher = ExecutorSuite.FakeLauncher(paths: p)
            let ex = ExecutorSuite.executor(p, launcher)
            let spec = TaskSpec(id: "c1", adapter: .codex, folder: ExecutorSuite.folder(p), instructions: "Tidy.")
            guard case .launched = ex.start(spec, origin: .person, now: ExecutorSuite.t0) else { return t.fail("not started") }
            let r = ex.exec(id: "c1", run: 1, process: LiveTaskProcess(), claude: nil, home: p.home)
            t.expectEqual(r?.outcome, .pass, r?.failure?.detail ?? "")
            let run = ExecutorSuite.runs(p, "c1").last
            t.expectEqual([run?.session, run?.account, run?.phase.rawValue], [FakeCodex.session, "codex:default", "finished"])
            t.expectEqual(run?.tokens?.total, 14)
            t.expectEqual(TaskExecutor.continuity(ExecutorSuite.runs(p, "c1"))?.resume, FakeCodex.session)
            var log = ""
            _ = RunCommand(paths: p, environment: [:]).log(["--id", "c1"]) { log += $0; return true }
            t.expect(log.contains("First.") && log.contains("Codex started"), log)
        },
        TestCase("a sign-in lost: one item for the account with the command that signs it in, however many runs; an agent of another account has its own") { t in
            let p = ExecutorSuite.home()
            let f = FakeCodex.folder(FakeClaude.say(FakeCodex.thread()) + "\n" + FakeClaude.say(FakeCodex.failed("Your access token could not be refreshed because your refresh token was already used. Please log out and sign in again.")) + "\nexit 1")
            defer { try? FileManager.default.removeItem(atPath: p.home); try? FileManager.default.removeItem(atPath: f) }
            let path = ProcessInfo.processInfo.environment["PATH"] ?? ""
            setenv("PATH", f + "/bin:" + path, 1)
            defer { setenv("PATH", path, 1) }
            let ex = ExecutorSuite.executor(p, ExecutorSuite.FakeLauncher(paths: p))
            for (id, home) in [("a1", nil), ("a2", nil), ("b1", f + "/it's")] as [(String, String?)] {
                _ = ex.start(TaskSpec(id: id, adapter: .codex, folder: ExecutorSuite.folder(p), instructions: "x", configDir: home), origin: .person, now: Date())
                let r = ex.exec(id: id, run: 1, process: LiveTaskProcess(), claude: nil, home: p.home)
                t.expectEqual([r?.failure?.code?.rawValue, r?.failure?.cause], ["login_required", "refresh_token_reused"])
            }
            let open = RegistroStore(paths: p).state().all.filter { $0.isOpen }
            t.expectEqual(open.count, 2, "\(open.map(\.item.title))")
            t.expectEqual(Set(open.compactMap(\.item.step)), ["codex login", "CODEX_HOME='\(f)/it'\\''s' codex login"])
            t.expectEqual(Set(open.map(\.item.kind)), [.onlyYou])
            t.expectEqual(ExecutorSuite.task(p, "a1")?.status, .suspended)
        },
    ])
}
