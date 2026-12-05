import Foundation
@testable import LampBoardCore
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
        // theirs: server/src/__tests__/codex-local-execute.test.ts › codex execute › emits a command note that Codex auto-applies repo-scoped AGENTS.md files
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
        // theirs: server/src/__tests__/codex-local-execute.test.ts › codex execute › retries missing resume only before a session starts (started=%s)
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
        // theirs: server/src/__tests__/codex-local-execute.test.ts › codex execute › classifies mid-turn harness crashes as retryable transient upstream errors
        TestCase("codex-local-execute.test.ts:825, and kill -9 in the middle of a turn: a crash of the harness, transient, its thread kept") { t in
            let f = FakeCodex.folder([FakeCodex.thread(), FakeCodex.message("Starting the task.")].map(FakeClaude.say).joined(separator: "\n") + "\nkill -9 $$")
            defer { try? FileManager.default.removeItem(atPath: f) }
            let r = FakeCodex.run(f)
            t.expectEqual([r.outcome.rawValue, r.failure?.code?.rawValue ?? "", r.failure?.category.rawValue ?? "", r.session ?? "", r.run?.signal ?? ""],
                          ["fail", "harness_crash", "transient", FakeCodex.session, "SIGKILL"])
            t.expectEqual(r.failure?.cause, "transient_upstream")
        },
        // theirs: packages/adapters/codex-local/src/server/output-inactivity-monitor.integration.test.ts › codex inactivity monitor (integration: real subprocess) › kills a codex child that goes silent after one event and surfaces a monitor failure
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
        // theirs: packages/adapters/codex-local/src/server/output-inactivity-monitor.integration.test.ts › codex inactivity monitor (integration: real subprocess) › allows a long silent build while the child process group is consuming CPU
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
        // theirs: server/src/__tests__/heartbeat-retry-scheduling.test.ts › heartbeat bounded retry scheduling › advances codex transient fallback stages across bounded retry attempts
        TestCase("heartbeat-retry-scheduling.test.ts:2127 through the executor: a first run as it is, the second retry without fast mode, the third in a fresh session from a note (E-T10)") { t in
            let p = ExecutorSuite.home()
            let f = FakeCodex.folder(FakeCodex.passes("Done."))
            defer { try? FileManager.default.removeItem(atPath: p.home); try? FileManager.default.removeItem(atPath: f) }
            let path = ProcessInfo.processInfo.environment["PATH"] ?? ""
            setenv("PATH", f + "/bin:" + path, 1)
            defer { setenv("PATH", path, 1) }
            let ex = ExecutorSuite.executor(p, ExecutorSuite.FakeLauncher(paths: p))
            func run(_ id: String, lane: Engine.RetryLane?, attempt: Int) -> (args: [String], stdin: String, notes: [String]) {
                let spec = TaskSpec(id: id, adapter: .codex, folder: ExecutorSuite.folder(p), instructions: "Tidy.", session: FakeCodex.session,
                                    model: "gpt-5.4", settings: ["fastMode": .bool(true)])
                guard case .launched = ex.start(spec, origin: .person, now: ExecutorSuite.t0) else { t.fail("not started"); return ([], "", []) }
                try? Store.open(p).write { tx in
                    guard var row = try tx.get(Engine.Run.self, id + "#1") else { return }
                    row.lane = lane
                    row.attempt = attempt
                    try tx.update(row)
                }
                let r = ex.exec(id: id, run: 1, process: LiveTaskProcess(), claude: nil, home: p.home)
                t.expectEqual(r?.outcome, .pass, r?.failure?.detail ?? "")
                return (FakeCodex.args(f), FakeCodex.read(f, "stdin"), r?.run?.notes ?? [])
            }
            let first = run("c0", lane: nil, attempt: 0)
            t.expect(first.args.contains("service_tier=\"fast\"") && first.args.contains(FakeCodex.session) && first.notes.allSatisfy { !$0.hasPrefix("Codex retry") }, "\(first)")
            let again = run("c1", lane: .transient, attempt: 1)
            t.expect(again.args.contains("service_tier=\"fast\"") && again.notes.contains("Codex retry: same_session"), "\(again)")
            let safer = run("c2", lane: .transient, attempt: 2)
            t.expect(!safer.args.contains("service_tier=\"fast\"") && safer.args.contains(FakeCodex.session) && safer.notes.contains("Codex retry: safer_invocation"), "\(safer)")
            let fresh = run("c3", lane: .transient, attempt: 3)
            t.expect(fresh.args.contains("service_tier=\"fast\"") && !fresh.args.contains(FakeCodex.session), "\(fresh.args)")
            t.expect(fresh.stdin.contains("Previous session: \(FakeCodex.session)") && fresh.stdin.contains("Tidy."), fresh.stdin)
            let quota = run("c4", lane: .quota, attempt: 2)
            t.expect(quota.args.contains("service_tier=\"fast\""), "a spent window's retry is the run again")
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
            t.expectEqual(run?.tokens?.total, 12, "the 2 cached apart (row 37)")
            // Whether the agent began is read from its records; a program's from anything it prints.
            func began(_ id: String) -> Bool? { ((try? Store.open(p).read { try $0.get(Engine.Run.self, id + "#1") }) ?? nil)?.workStarted }
            t.expectEqual(began("c1"), true)
            let program = TaskRunnerSuite.script(in: p.home, "program", "echo words")
            _ = ex.start(TaskSpec(id: "p1", adapter: .process, folder: ExecutorSuite.folder(p), instructions: "x", command: program), origin: .person, now: ExecutorSuite.t0)
            t.expectEqual(ex.exec(id: "p1", run: 1, process: LiveTaskProcess(), claude: nil, home: p.home)?.outcome, .pass)
            t.expectEqual(began("p1"), true)
            FakeCodex.write(f, "echo 'error: unexpected argument'; exit 2")
            _ = ex.start(TaskSpec(id: "c2", adapter: .codex, folder: ExecutorSuite.folder(p), instructions: "x"), origin: .person, now: ExecutorSuite.t0)
            t.expectEqual(ex.exec(id: "c2", run: 1, process: LiveTaskProcess(), claude: nil, home: p.home)?.outcome, .fail)
            t.expect(began("c2") != true, "words that are no record are not the agent's")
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

    /// E-C6: packages/adapters/codex-local/src/server/process-activity-monitor.test.ts, on the samples
    /// every agent's run is judged by.
    static let activity = TestSuite("lampd: whether a silent run works", [
        // theirs: packages/adapters/codex-local/src/server/process-activity-monitor.test.ts › createCodexProcessActivityMonitor › requires a baseline and ignores sub-threshold CPU changes
        // theirs: packages/adapters/codex-local/src/server/process-activity-monitor.test.ts › createCodexProcessActivityMonitor › reports %s as process activity
        // theirs: packages/adapters/codex-local/src/server/process-activity-monitor.test.ts › createCodexProcessActivityMonitor › resets its comparison baseline after an unavailable sample
        TestCase("process-activity-monitor.test.ts:32, :51, :74 a baseline first; processor, disk and processes; a sample that could not be taken begins again") { t in
            func sample(_ ticks: Int, _ bytes: Int, _ pids: [pid_t] = [100]) -> RunActivity.Sample { .init(ticks: ticks, bytes: bytes, pids: pids) }
            func worked(_ samples: [RunActivity.Sample?]) -> [Bool] {
                var activity = RunActivity(every: 15)
                return samples.map { activity.worked($0) }
            }
            t.expectEqual(worked([sample(100, 1000), sample(114, 1000)]), [false, false])
            t.expectEqual(worked([sample(100, 1000), sample(115, 1000)]), [false, true])
            t.expectEqual(worked([sample(100, 1000), sample(100, 1001)]), [false, true])
            t.expectEqual(worked([sample(100, 1000), sample(100, 1000, [100, 101])]), [false, true])
            t.expectEqual(worked([sample(100, 1000), nil, sample(200, 2000), sample(215, 2000)]), [false, false, false, true])
            t.expectEqual(worked([sample(100, 1000), sample(110, 1000), sample(120, 1000)]), [false, false, false], "each is held against the one before")
            t.expectEqual(worked([sample(100, 1000), sample(90, 900)]), [false, false], "less is no work")
            var quick = RunActivity(every: 0.3)
            _ = quick.worked(sample(1, 0))
            t.expect(quick.worked(sample(2, 0)), "one tick at least, however often it is looked at")
        },
        TestCase("process-activity-monitor.ts: a process's line in /proc, whatever its name; what it read and wrote") { t in
            let stat = "42 (my (odd) name) R 1 77 77 0 -1 4194304 100 0 0 0 12 30 0 0 20 0 1 0 100 0 0"
            let read = RunProcessTable.parse(stat: stat)
            t.expectEqual([read?.state, read?.name, read.map { "\($0.group)" }, read.map { "\($0.ticks)" }], ["R", "my (odd) name", "77", "42"])
            t.expect(RunProcessTable.parse(stat: "42 name") == nil && RunProcessTable.parse(stat: "42 (x) R 1") == nil)
            t.expectEqual(RunProcessTable.parse(io: "rchar: 5\nread_bytes: 10\nwrite_bytes: 20\ncancelled_write_bytes: 7\n"), 30)
            t.expectEqual(RunProcessTable.parse(io: ""), 0)
        },
    ])
}
