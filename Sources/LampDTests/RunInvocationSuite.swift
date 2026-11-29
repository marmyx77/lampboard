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

    static let fixed = ["-p", "--output-format", "stream-json", "--verbose", "--permission-mode", "acceptEdits", "--allowedTools", "Read,Write,Edit,Glob,Grep"]
    static let bedrock = ["CLAUDE_CODE_USE_BEDROCK": "1"]

    static let suite = TestSuite("lampd: what a run is started with", [

        TestCase("E-E1, E-E9: the whole command, fresh and resumed, with a model, under Bedrock, and with none") { t in
            t.expectEqual(argv(spec()), fixed, "no model said: the account's own")
            t.expectEqual(argv(spec(session: FakeClaude.session)), fixed + ["--resume", FakeClaude.session])
            t.expectEqual(argv(spec(session: FakeClaude.session, model: "claude-opus-5-5", effort: "high", turns: 9)),
                          fixed + ["--resume", FakeClaude.session, "--model", "claude-opus-5-5", "--effort", "high", "--max-turns", "9"])
            t.expectEqual(argv(spec(model: "claude-opus-5-5"), bedrock), fixed)
            for arguments in [argv(spec()), argv(spec(session: FakeClaude.session))] {
                t.expect(!arguments.contains { $0.contains("system-prompt") || $0.contains("dangerously") }, "nothing is sent again on a resume: \(arguments)")
            }
        },

        TestCase("E-E6: the model passed (claude-local-execute.test.ts:421; execute.remote.test.ts:728-749)") { t in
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

        TestCase("E-E13: what was started is on the run: the command, the folder, HOME and the account's folder, the variables by name (claude-local-execute.test.ts:831)") { t in
            let p = RunHealSuite.home()
            let ex = RunHealSuite.executor(p)
            setenv("SHOP_API_TOKEN", "opaque-inherited-value", 1)
            defer { unsetenv("SHOP_API_TOKEN") }
            let r = RunHealSuite.exec(p, ex, id: "i1", FakeClaude.say(FakeClaude.result("Done.")), configDir: p.home + "/account")
            let kept = ex.ledger.snapshot().lastRun("i1")?.evidence?.invocation
            t.expectEqual(kept, r?.run?.invocation)
            t.expectEqual(kept?.tool, p.home + "/claude")
            t.expectEqual(kept?.arguments, fixed)
            t.expectEqual(kept?.directory, ExecutorSuite.folder(p))
            t.expectEqual(kept?.configDir, p.home + "/account", ":831")
            t.expectEqual(kept?.home, ProcessInfo.processInfo.environment["HOME"], ":831")
            t.expectEqual(kept?.promptCharacters, "Tidy the notes.".count)
            t.expect(kept?.variables.contains("SHOP_API_TOKEN") == true && kept?.variables.contains("CLAUDE_CONFIG_DIR") == true, "by name")
            t.expect(!TaskContract.json(r!).contains("opaque-inherited-value"), "and never by value")
        },
    ])
}
