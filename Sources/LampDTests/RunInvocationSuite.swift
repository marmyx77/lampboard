import Foundation
import LampBoardCore
import LampDKit
import TestKit

/// What a run is started with (E-E1, E-E6, E-E9, E-E13): Paperclip's cases,
/// packages/adapters/claude-local/src/server/execute.remote.test.ts, cli-capabilities.test.ts
/// and server/src/__tests__/claude-local-execute.test.ts at dadbc495.
enum RunInvocationSuite {

    static func spec(_ folder: String = "/w", session: String? = nil, model: String? = nil, effort: String? = nil, turns: Int? = nil) -> TaskSpec {
        TaskSpec(id: "t1", adapter: .claude, folder: folder, instructions: "Write it.", session: session, maxTurns: turns, model: model, effort: effort)
    }

    static func argv(_ spec: TaskSpec, _ environment: [String: String] = [:]) -> [String] {
        TaskRunner.invocation(spec, claude: "/usr/local/bin/claude", environment: environment).arguments
    }

    /// What every run is asked, a lean one (row 37, `ClaudeSetup`).
    static let fixed = ["-p", "--output-format", "stream-json", "--verbose", "--permission-mode", "acceptEdits", "--allowedTools", "Read,Write,Edit,Glob,Grep"] + ClaudeSetup.arguments
    static let bedrock = ["CLAUDE_CODE_USE_BEDROCK": "1"]

    static let suite = TestSuite("lampd: what a run is started with", [

        TestCase("E-E1, E-E9: the whole command, fresh and resumed, with a model, under Bedrock, and with none") { t in
            t.expectEqual(argv(spec()), fixed, "no model said: the account's own")
            t.expectEqual(argv(spec(session: FakeClaude.session)), fixed + ["--resume", FakeClaude.session])
            t.expectEqual(argv(spec(session: FakeClaude.session, model: "claude-opus-5-5", effort: "high", turns: 9)),
                          fixed + ["--resume", FakeClaude.session, "--model", "claude-opus-5-5", "--effort", "high", "--max-turns", "9"])
            t.expectEqual(argv(spec(model: "claude-opus-5-5"), bedrock), fixed)
            for arguments in [argv(spec()), argv(spec(session: FakeClaude.session))] {
                t.expect(!arguments.contains { $0.contains("system-prompt") || $0.contains("dangerously") }, "nothing is added that the spec does not say: \(arguments)")
            }
        },

        TestCase("E-E6: the model passed (claude-local-execute.test.ts:421; execute.remote.test.ts:728-749)") { t in
            // theirs: server/src/__tests__/claude-local-execute.test.ts › claude execute › passes the resolved model to the CLI for %j
            // theirs: packages/adapters/claude-local/src/server/execute.remote.test.ts › claude remote execution › CLI-lane model pass-through › passes %s as --model on the CLI lane
            // theirs: packages/adapters/claude-local/src/server/execute.remote.test.ts › claude remote execution › CLI-lane model pass-through › passes the Bedrock-native Fable 5.1 ID as --model under Bedrock auth
            // theirs: packages/adapters/claude-local/src/server/execute.remote.test.ts › claude remote execution › CLI-lane model pass-through › skips --model for a direct Anthropic ID under Bedrock auth
            // :421 — theirs passes a model of its own when none is said; here none is, and the account's default holds.
            for said in [nil, "", "  "] as [String?] { t.expectNil(ClaudeModelGate.model(said, environment: [:]), ":421") }
            t.expectEqual(ClaudeModelGate.model("claude-sonnet-4-5", environment: [:]), "claude-sonnet-4-5", ":421")
            t.expectEqual(ClaudeModelGate.model(" ", environment: ["ANTHROPIC_MODEL": " claude-opus-5 "]), "claude-opus-5", "then the environment's")
            t.expectEqual(ClaudeModelGate.model("claude-sonnet-4-5", environment: ["ANTHROPIC_MODEL": "x"]), "claude-sonnet-4-5")
            for model in ["claude-fable-5-1", "claude-opus-5-5", "claude-sonnet-5-5"] { t.expectEqual(argv(spec(model: model)).suffix(2), ["--model", model], ":728") }
            t.expectEqual(argv(spec(model: "us.anthropic.claude-fable-5-1"), bedrock).suffix(2), ["--model", "us.anthropic.claude-fable-5-1"], ":738")
            t.expectEqual(argv(spec(model: "arn:aws:bedrock:us-east-1:1:inference-profile/x"), bedrock).suffix(1), ["arn:aws:bedrock:us-east-1:1:inference-profile/x"], ":738")
            t.expect(!argv(spec(model: "claude-fable-5-1"), bedrock).contains("--model"), ":749")
            t.expect(!argv(spec(model: "claude-fable-5-1"), ["ANTHROPIC_BEDROCK_BASE_URL": "https://b.example.com"]).contains("--model"), ":749")
        },

        TestCase("E-E6: an installed Claude Code too old is refused before a process and before a token (execute.remote.test.ts:758, :786)") { t in
            // theirs: packages/adapters/claude-local/src/server/execute.remote.test.ts › claude remote execution › CLI-lane model pass-through › rejects %s before launch below CLI %s
            // theirs: packages/adapters/claude-local/src/server/execute.remote.test.ts › claude remote execution › CLI-lane model pass-through › leaves Fable compatibility to explicitly configured custom CLI wrappers
            for (model, minimum, detected) in [("claude-fable-5-1", "2.1.251", "2.1.247"), ("claude-opus-5-5", "2.1.280", "2.1.279"), ("claude-sonnet-5-5", "2.1.284", "2.1.283"),
                                               ("claude-fable-5-2", "2.1.321", "2.1.320")] {
                let why = ClaudeModelGate.refusal(model: model, command: "/opt/claude") { detected }
                t.expectEqual(why?.hasPrefix("\(model) requires Claude Code \(minimum) or newer; \(detected) is installed"), true, ":758 — \(why ?? "")")
                t.expectNil(ClaudeModelGate.refusal(model: model, command: "/opt/claude") { minimum }, "its own minimum is enough")
                t.expectNil(ClaudeModelGate.refusal(model: model + "[1m]", command: "/opt/claude") { "3.0.0" })
                t.expect(ClaudeModelGate.refusal(model: "us.anthropic.\(model)", command: "/opt/claude") { detected } != nil, "Bedrock's name of it")
                t.expect(ClaudeModelGate.refusal(model: model, command: "/opt/claude") { nil }?.contains("could not be read") == true, "a version not read is not a version")
            }
            t.expectNil(ClaudeModelGate.refusal(model: "claude-fable-5-1", command: "/opt/example/claude-wrapper") { t.fail(":786 — a wrapper is not asked"); return nil })
            t.expectNil(ClaudeModelGate.refusal(model: "claude-sonnet-4-5", command: "/opt/claude") { t.fail("a model every version knows asks nothing"); return nil })
            t.expectNil(ClaudeModelGate.refusal(model: nil, command: "/opt/claude") { t.fail("no model, nothing asked"); return nil })
            for (a, b, must) in [("2.1.251", "2.1.251", true), ("2.1.250", "2.1.251", false), ("2.2.0", "2.1.251", true), ("1.9.999", "2.1.0", false), ("3.0.0", "2.9.9", true),
                                 ("2.1", "2.1.0", false), ("2.1.x", "2.1.0", false), ("2.1.-1", "2.1.0", false), ("2.10.0", "2.9.0", true)] {
                t.expectEqual(ClaudeModelGate.atLeast(a, b), must, "\(a) \(b)")
            }
            t.expectEqual(ClaudeModelGate.version(in: "2.1.284 (Claude Code)\n"), "2.1.284")
            t.expectNil(ClaudeModelGate.version(in: "claude: command not found"))
        },

        TestCase("E-E6, for real: an old claude is asked its version and nothing else; a slow one is waited for, one that never answers is not (cli-capabilities.test.ts:31, :37)") { t in
            // theirs: packages/adapters/claude-local/src/server/cli-capabilities.test.ts › Claude CLI capability probe budgets › allows a slow version and effort probe with an unlimited run timeout
            // theirs: packages/adapters/claude-local/src/server/cli-capabilities.test.ts › Claude CLI capability probe budgets › retains an explicit shorter positive timeout
            let folder = FakeClaude.folder()
            defer { try? FileManager.default.removeItem(atPath: folder) }
            let old = TaskRunnerSuite.script(in: folder, "claude", "echo \"$@\" >> '\(folder)/calls'\ncase \"$1\" in --version) echo '2.1.247 (Claude Code)'; exit 0;; esac\n" + RunProcessSuite.finished)
            let run = TaskRunner.run(spec(folder + "/work", model: "claude-opus-5-5"), process: LiveTaskProcess(), claude: old, home: "/home/dev", limits: RunLimits(grace: 1, terminalGrace: 0.3))
            t.expectEqual(run.outcome, .fail)
            t.expectEqual(run.failure?.code, .configuration)
            t.expectEqual(run.failure?.cause, "claude_cli_version_incompatible")
            t.expect(run.failure?.detail.contains("2.1.280") == true && run.failure?.detail.contains("2.1.247") == true, "both versions: \(run.failure?.detail ?? "")")
            t.expectEqual(FakeClaude.calls(folder), ["--version"], "no run, no token")
            t.expectEqual(TaskRunner.run(spec(folder + "/work", model: "claude-haiku-4-5"), process: LiveTaskProcess(), claude: old, home: "/home/dev",
                                         limits: RunLimits(grace: 1, terminalGrace: 0.3)).outcome, .pass, "another model goes")
            let slow = TaskRunnerSuite.script(in: folder, "slow", "sleep 1.5; echo '2.1.284 (test CLI)'")
            t.expectEqual(TaskRunner.installedVersion(slow), "2.1.284", ":31")
            t.expectNil(TaskRunner.installedVersion(TaskRunnerSuite.script(in: folder, "broken", "echo 2.1.284; exit 1")), ":37 — one that fails says nothing")
            t.expectNil(TaskRunner.installedVersion(folder + "/none"))
        },

        TestCase("E-E6: the long context's mark is no other model") { t in
            t.expectEqual(ClaudeModelGate.minimum("claude-opus-5-5[1m]"), "2.1.280")
            t.expectEqual(ClaudeModelGate.minimum("us.anthropic.claude-sonnet-5-5[1m]"), "2.1.284")
            t.expect(ClaudeModelGate.refusal(model: "claude-opus-5-5[1m]", command: "claude", installed: { "2.1.200" }) != nil, "too old for it too")
        },

        TestCase("E-E13: what was started is on the run: the command, the folder, HOME and the account's folder, the variables by name (claude-local-execute.test.ts:831)") { t in
            // theirs: server/src/__tests__/claude-local-execute.test.ts › claude execute › logs HOME, CLAUDE_CONFIG_DIR, and the resolved executable path in invocation metadata
            let p = RunHealSuite.home()
            var ex = RunHealSuite.executor(p)
            // The agent as it is: what bubblewrap is started with around it is E-E5's case.
            ex.mask = RunMask(bwrap: { nil })
            setenv("SHOP_API_TOKEN", "opaque-inherited-value", 1)
            defer { unsetenv("SHOP_API_TOKEN") }
            let r = RunHealSuite.exec(p, ex, id: "i1", FakeClaude.say(FakeClaude.result("Done.")), configDir: p.home + "/account")
            let kept = ex.ledger.snapshot().lastRun("i1")?.evidence?.invocation
            t.expectEqual(kept, r?.run?.invocation)
            // Masked wherever bwrap is (lane run): what was started is the command inside the mask.
            let masked = kept.flatMap { k -> [String]? in
                guard k.tool.hasSuffix("/bwrap"), let cut = k.arguments.firstIndex(of: "--") else { return nil }
                return Array(k.arguments[(cut + 1)...])
            }
            t.expectEqual(masked?.first ?? kept?.tool, p.home + "/claude")
            t.expectEqual(masked.map { Array($0.dropFirst()) } ?? kept?.arguments, fixed)
            t.expectEqual(kept?.directory, ExecutorSuite.folder(p))
            t.expectEqual(kept?.configDir, p.home + "/account", ":831")
            t.expectEqual(kept?.home, ProcessInfo.processInfo.environment["HOME"], ":831")
            t.expectEqual(kept?.promptCharacters, "Tidy the notes.".count)
            t.expect(kept?.variables.contains("SHOP_API_TOKEN") == true && kept?.variables.contains("CLAUDE_CONFIG_DIR") == true, "by name")
            t.expect(!TaskContract.json(r!).contains("opaque-inherited-value"), "and never by value")
        },

        TestCase("E-E1, A-M03: appendSystemPrompt passed on a fresh session only, never on a resumed one (claude-local-execute.test.ts:509, :543), kept by its length, and a session given another text is left for a fresh one") { t in
            // theirs: server/src/__tests__/claude-local-execute.test.ts › claude execute › passes --append-system-prompt-file on a fresh session when instructionsFile is set
            // theirs: server/src/__tests__/claude-local-execute.test.ts › claude execute › omits --append-system-prompt-file on a resumed session even when instructionsFile is set
            let words = "You are the director of shop.\n--never push, and token=abcdef0123456789 stays here."
            var asked = spec(session: FakeClaude.session)
            asked.appendSystemPrompt = words
            t.expectEqual(argv(asked), fixed + ["--resume", FakeClaude.session], "resumed: the session has them already")
            asked.session = "not-a-claude-session"
            t.expectEqual(argv(asked).suffix(2), ["--append-system-prompt", words], "a session that is not resumed is a fresh one, and is given them")
            asked.session = nil
            t.expectEqual(argv(asked).suffix(2), ["--append-system-prompt", words])
            t.expectEqual(RunInvocation.kept(argv(asked)).suffix(2), ["--append-system-prompt", "<\(words.count) characters>"])
            let p = RunHealSuite.home()
            let ex = RunHealSuite.executor(p)
            // Each start says a session of its own; a resume keeps the one asked for.
            let script = "printf '%s\\0' \"$@\" > '\(p.home)/argv'\ncase \"$*\" in *--resume*) s=$(printf '%s\\n' \"$@\" | grep -A1 -x -e --resume | tail -1);; *) s=$(cat /proc/sys/kernel/random/uuid);; esac\n"
                + #"printf '{"type":"result","subtype":"success","is_error":false,"result":"Done.","session_id":"%s"}\n' "$s""#
            func run(_ id: String, _ session: String?, _ prompt: String?) -> TaskResult? {
                var s = TaskSpec(id: id, adapter: .claude, folder: ExecutorSuite.folder(p), instructions: "Tidy the notes.", session: session)
                s.appendSystemPrompt = prompt
                _ = ex.start(s, origin: .person, now: Date())
                return ex.exec(id: id, run: 1, process: LiveTaskProcess(), claude: FakeClaude.write(in: p.home, script), home: p.home)
            }
            func passed() -> [String] { ((try? String(contentsOfFile: p.home + "/argv", encoding: .utf8)) ?? "").split(separator: "\0").map(String.init) }
            let first = run("a1", nil, words)
            t.expectEqual(first?.outcome, .pass, first?.failure?.detail ?? "")
            t.expectEqual(passed().last, words, "one argument, as it is, newline and dash and all")
            t.expectEqual(ex.ledger.snapshot().lastRun("a1")?.evidence?.systemPrompt, SystemPrompt.fingerprint(words), "its fingerprint is on the row")
            let same = run("a2", first?.session, words)
            t.expectEqual(same?.session, first?.session, "the same text: the session goes on")
            t.expect(passed().contains("--resume") && !passed().contains("--append-system-prompt"), "and is not given it again: it is in the session (E-E1, A-M03)")
            t.expectEqual(ex.ledger.snapshot().lastRun("a2")?.evidence?.systemPrompt, SystemPrompt.fingerprint(words), "the resumed run still says which text its session holds")
            t.expectNil(same?.run?.replacedSession)
            let changed = run("a3", first?.session, words + " And never deploy.")
            t.expect(changed?.session != first?.session && changed?.session != nil, "another text: a fresh one")
            t.expect(!passed().contains("--resume"), "which is not resumed")
            t.expectEqual(changed?.run?.replacedSession, first?.session)
            t.expect(changed?.run?.notes?.contains { $0.contains("another system prompt") } == true, "the row says why")
            let none = run("a4", changed?.session, nil)
            t.expectEqual(none?.run?.replacedSession, changed?.session, "taken away, it is another too")
            let known = run("a5", FakeClaude.session, words)
            t.expectEqual(known?.session, FakeClaude.session, "a session nobody here ran is taken as it is")
            t.expect(!TaskContract.json(first!).contains("never push"), "the words are not kept with the run")
            // The roads that choose a session: a resume by hand, and a role's next wake.
            let runs = ex.ledger.snapshot().runs["a1"] ?? []
            t.expectEqual(TaskExecutor.continuity(runs, prompt: words)?.resume, first?.session)
            t.expectEqual(TaskExecutor.continuity(runs, prompt: "other"), SessionContinuity.Next(dropped: first?.session))
            let team = TaskRecord.TeamRef(project: "shop", role: "qa")
            try? ex.ledger.write(tasks: [TaskRecord(id: "w1", spec: spec(), origin: .auto, team: team, status: .done, at: Date())],
                                 runs: [TaskRunRecord(task: "w1", run: 1, unit: "u", phase: .finished, at: Date(), account: "x", outcome: .pass, session: FakeClaude.fresh,
                                                      evidence: { var e = RunEvidence(); e.systemPrompt = SystemPrompt.fingerprint(words); return e }())])
            guard let role = ex.ledger.snapshot().tasks["w1"] else { return t.fail("no w1") }
            t.expectEqual(ex.nextSession(of: role, prompt: words).session, FakeClaude.fresh)
            t.expectNil(ex.nextSession(of: role, prompt: "other").session)
            t.expectEqual(ex.nextSession(of: role, prompt: "other").left, FakeClaude.fresh, "for its handoff")
            // A resumed session found dead is begun again inside the run: that fresh start is given them.
            let dead = FakeClaude.write(in: p.home, "printf '%s\\0' \"$@\" >> '\(p.home)/starts'; printf '\\036' >> '\(p.home)/starts'\n"
                + "case \"$*\" in *--resume*) echo 'No conversation found with session ID: \(FakeClaude.session)' >&2; exit 1;; esac\n"
                + FakeClaude.say(FakeClaude.result("Done.", session: FakeClaude.fresh)))
            var again = TaskSpec(id: "a6", adapter: .claude, folder: ExecutorSuite.folder(p), instructions: "Tidy the notes.", session: FakeClaude.session)
            again.appendSystemPrompt = words
            _ = ex.start(again, origin: .person, now: Date())
            let healed = ex.exec(id: "a6", run: 1, process: LiveTaskProcess(), claude: dead, home: p.home)
            let starts = ((try? String(contentsOfFile: p.home + "/starts", encoding: .utf8)) ?? "").split(separator: "\u{1E}").map { $0.split(separator: "\0").map(String.init) }
            t.expectEqual(healed?.session, FakeClaude.fresh, healed?.failure?.detail ?? "")
            t.expectEqual(starts.map { $0.contains("--resume") }, [true, false], "resumed, then begun again")
            t.expectEqual(starts.map { $0.contains("--append-system-prompt") }, [false, true], "only the fresh start is given them")
        },
    ])
}
