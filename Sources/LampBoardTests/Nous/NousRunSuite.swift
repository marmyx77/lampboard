import Foundation
@testable import LampBoardCore
import TestKit

/// E-H1…E-H8: Hermes Agent as an agent, its pure part. Paperclip's cases at dadbc495,
/// packages/adapters/hermes/src/server/*.test.ts and src/gateway/server/execute.test.ts,
/// named in each; the ones of its program and its API server are in LampDTests.
enum NousRunSuite {

    static let dated = "20261006_200000_abcdef"
    static let at = Date(timeIntervalSince1970: 1_800_000_000)

    static func spec(session: String? = nil, model: String? = nil, maxTurns: Int? = nil, settings: [String: Engine.JSON]? = nil) -> TaskSpec {
        TaskSpec(id: "t", adapter: .nous, folder: "/w", instructions: "do it", session: session, maxTurns: maxTurns, model: model, settings: settings)
    }

    static func result(_ stdout: String, stderr: String = "", exit: Int32 = 0, signal: Int32? = nil, spec: TaskSpec = spec(),
                       interruption: ClaudeTaskRun.Interruption? = nil) -> TaskResult {
        NousTaskRun.result(spec: spec, stdout: stdout, stderr: stderr, exitCode: exit, signal: signal, startedAt: at, endedAt: at.addingTimeInterval(5),
                           interruption: interruption)
    }

    static let suite = TestSuite("Hermes Agent: its command line and its words", [
        TestCase("E-H1 chat -q <prompt>, its flags as the settings say, --source tool, the session last") { t in
            let all = spec(session: dated, model: "anthropic/claude-sonnet-4", maxTurns: 7,
                           settings: ["quiet": .bool(true), "toolsets": .array([.string("terminal"), .string("file")]), "worktree": .bool(true),
                                      "checkpoints": .bool(true), "verbose": .bool(true)])
            t.expectEqual(NousInvocation.arguments(all, prompt: "P", provider: "anthropic", resume: dated),
                          ["chat", "-q", "P", "-Q", "-m", "anthropic/claude-sonnet-4", "--provider", "anthropic", "-t", "terminal,file", "--max-turns", "7",
                           "-w", "--checkpoints", "-v", "--source", "tool", "--resume", dated])
            // Nothing asked, nothing said: its own model, its own provider, its approvals kept.
            t.expectEqual(NousInvocation.arguments(spec(), prompt: "P", provider: "auto", resume: nil), ["chat", "-q", "P", "--source", "tool"])
            t.expectEqual(NousInvocation.arguments(spec(model: "auto"), prompt: "P", provider: "auto", resume: nil), ["chat", "-q", "P", "--source", "tool"])
            // theirs: persistSession false starts fresh despite a stored session.
            t.expect(!NousInvocation.arguments(spec(settings: ["persistSession": .bool(false)]), prompt: "P", provider: "auto", resume: dated).contains("--resume"))
        },
        TestCase("E-H1 what a spec may ask of it: a dated session, an absolute program, toolsets by name, its API server with its key") { t in
            t.expectNil(spec(session: dated).problem)
            t.expectEqual(spec(session: "Session saved").problem, "a Hermes Agent session is its dated id")
            t.expectEqual(spec(settings: ["program": .string("hermes")]).problem, "settings.program is an absolute path")
            t.expectEqual(spec(settings: ["toolsets": .array([.string("rm -rf")])]).problem, "settings.toolsets: «rm -rf» is no toolset's name")
            t.expectEqual(spec(settings: ["provider": .string("mine")]).problem, "settings.provider is one of " + NousProvider.valid.joined(separator: ", "))
            t.expectEqual(spec(settings: ["gateway": .string("https://h.example.com")]).problem, "settings.gateway needs gatewayKeyFile, an absolute path")
            t.expectNil(spec(settings: ["gateway": .string("https://h.example.com"), "gatewayKeyFile": .string("/k")]).problem)
            t.expectEqual(spec(settings: ["sessionKey": .string("role")]).problem, "settings.gatewayKeyFile and sessionKey are its API server's: give settings.gateway")
            t.expectEqual(spec(settings: ["extraArgs": .array([.string("--yolo")])]).problem, "Hermes Agent has no setting extraArgs")
            // Its approvals are the role's grant's, never a spec's.
            t.expectEqual(spec(settings: ["yolo": .bool(true)]).problem, "Hermes Agent has no setting yolo")
            t.expectEqual(spec(settings: nil).adapter.rawValue, "hermes")
        },
        TestCase("E-H1 --yolo with the person's skip grant and with nothing else; the prompt and the session where they were") { t in
            let words = ["chat", "-q", "--yolo", "-m", "m", "--source", "tool", "--yolo", "--resume", dated]
            t.expectEqual(NousInvocation.granted(words, RunGrant(permissions: .skip)),
                          ["chat", "-q", "--yolo", "-m", "m", "--source", "tool", "--yolo", "--resume", dated])
            for permissions in RunGrant.Permissions.allCases where permissions != .skip {
                t.expectEqual(NousInvocation.granted(words, RunGrant(permissions: permissions)), ["chat", "-q", "--yolo", "-m", "m", "--source", "tool", "--resume", dated],
                              permissions.rawValue)
            }
            t.expectEqual(NousInvocation.granted(["chat", "-q", "P", "--source", "tool"], RunGrant(permissions: .skip)), ["chat", "-q", "P", "--source", "tool", "--yolo"])
        },
        TestCase("E-H2 the overlay: the operator's first, then the role's words, then how LampBoard is reached and the manual's contract") { t in
            let overlay = NousInvocation.overlay(operator: "User configured system guidance.", system: "Synthetic governance marker.", contract: "CONTRACT")
            let at = ["User configured system guidance.", "Synthetic governance marker.", "LampBoard's commands:", "CONTRACT"].map { overlay.range(of: $0)?.lowerBound }
            t.expect(at.allSatisfy { $0 != nil } && zip(at, at.dropFirst()).allSatisfy { $0! < $1! }, overlay)
            t.expect(overlay.contains("$LAMPBOARD_SKILL") && overlay.contains("$LAMPBOARD_RUN_TOKEN"), overlay)
            // theirs: removes an obsolete instruction overlay when the bundle is removed
            t.expect(!NousInvocation.overlay(operator: nil, system: nil, contract: "C").contains("Synthetic"))
            t.expectNil(NousInvocation.tooLong(String(repeating: "a", count: NousInvocation.promptLimit)))
            t.expectNotNil(NousInvocation.tooLong(String(repeating: "a", count: NousInvocation.promptLimit + 1)))
        },
        // theirs: packages/adapters/hermes/src/server/execute.onspawn.test.ts › hermes-local adapter onSpawn forwarding › preserves a specific stderr diagnostic for a nonzero exit
        TestCase("execute.onspawn.test.ts:143 preserves a specific stderr diagnostic for a nonzero exit") { t in
            t.expectEqual(result("", stderr: "Error: provider unavailable\n", exit: 1).failure?.detail, "Error: provider unavailable")
        },
        // theirs: packages/adapters/hermes/src/server/execute.onspawn.test.ts › hermes-local adapter onSpawn forwarding › reports the exit code when a nonzero exit has no diagnostic
        TestCase("execute.onspawn.test.ts:160 reports the exit code when a nonzero exit has no diagnostic") { t in
            t.expectEqual(result("", exit: 130).failure?.detail, "Hermes Agent exited with code 130")
        },
        // theirs: packages/adapters/hermes/src/server/execute.onspawn.test.ts › hermes-local adapter onSpawn forwarding › leaves timeout diagnostics to the heartbeat timeout path
        TestCase("execute.onspawn.test.ts:177 leaves timeout diagnostics to the runner's timeout") { t in
            let stopped = result("", exit: 143, signal: 15, interruption: .timedOut(seconds: 60))
            t.expectEqual(stopped.failure?.code, .timeout)
            t.expect(!(stopped.failure?.detail ?? "").contains("exited with code"))
        },
        // theirs: packages/adapters/hermes/src/server/execute.onspawn.test.ts › hermes-local adapter onSpawn forwarding › does not label signal cancellation as a silent nonzero exit
        TestCase("execute.onspawn.test.ts:194 does not label signal cancellation as a silent nonzero exit") { t in
            let killed = result("", exit: 143, signal: 15)
            t.expectEqual(killed.failure?.code, .killed)
            t.expectEqual(killed.failure?.detail, "Hermes Agent was ended by SIGTERM")
        },
    ])

    static let output = TestSuite("Hermes Agent: what it prints, read", [
        TestCase("E-H3 quiet: the answer before its session's line, the session after it") { t in
            let read = NousOutput.read(stdout: "Fixture completed\n\nsession_id: \(dated)\n", stderr: "")
            t.expectEqual(read.session, dated)
            t.expectEqual(read.response, "Fixture completed")
            let r = result("Fixture completed\nsession_id: \(dated)")
            t.expectEqual(r.outcome, .pass)
            t.expectEqual(r.text, "Fixture completed")
            t.expectEqual(r.session, dated)
        },
        TestCase("E-H3 not quiet: its tool lines, its log, its spinner out; its said lines kept") { t in
            let stdout = """
            [hermes] Starting Hermes Agent
            [2026-10-05T10:00:00Z] INFO: loaded
            ┊ 🔧 terminal: ls
            ┊ 💬 I listed the folder.
            [done] ┊ 2.1s
            ✅ Completed
            [tool] read_file
            The answer is 4.



            Session saved: 20261006_200000_abcdef
            """
            let read = NousOutput.read(stdout: stdout, stderr: "")
            t.expectEqual(read.response, "I listed the folder.\nThe answer is 4.\n\nSession saved: 20261006_200000_abcdef")
            t.expectEqual(read.session, dated)
        },
        TestCase("E-H3 tokens and cost as it says them; its error lines, five, without its log") { t in
            let read = NousOutput.read(stdout: "ok\nTokens: 1200 input, 340 output\nCost: $0.0123\n",
                                       stderr: (1...7).map { "Error number \($0)" }.joined(separator: "\n") + "\nINFO: error handler ready\nwarn: failed once\n")
            t.expectEqual([read.input, read.output], [1200, 340])
            t.expectEqual(read.costUsd, 0.0123)
            t.expectEqual(read.errorMessage, (1...5).map { "Error number \($0)" }.joined(separator: "\n"))
            let r = result("ok\nTokens: 1200 input, 340 output\nCost: $0.0123\nsession_id: \(dated)")
            t.expectEqual([r.tokens.input, r.tokens.output], [1200, 340])
            t.expectEqual(r.costUsd, 0.0123)
        },
        TestCase("E-H3 its own log on standard error is no failure's word") { t in
            t.expect(NousOutput.benign("[2026-10-05T10:00:00Z] loading"))
            t.expect(NousOutput.benign("HERMES: INFO started"))
            t.expect(NousOutput.benign("MCP Server github connected"))
            t.expect(NousOutput.benign("Successfully registered all tools"))
            t.expect(!NousOutput.benign("Error: provider unavailable"))
            t.expectEqual(NousOutput.errors("MCP server x\nSomething broke\n"), ["Something broke"])
        },
        TestCase("E-H3 the summary is its answer's first 2,000 characters; an empty answer is no pass") { t in
            t.expectEqual(result(String(repeating: "x", count: 2_500) + "\nsession_id: \(dated)").text.count, 2_000)
            t.expectEqual(result("\nsession_id: \(dated)").failure?.code, .emptyResult)
        },
        TestCase("E-H4 a session is its dated id: a prose word that looks like one is not taken") { t in
            t.expectEqual(result("ok\nsession_id: hello-there").session, nil)
            t.expectEqual(result("ok\nsession_id: 1c0ffee0-aaaa-bbbb-cccc-000000000001").session, "1c0ffee0-aaaa-bbbb-cccc-000000000001")
            let nous = AgentRegistry.builtIn.first { $0.type == .nous }!
            t.expectEqual(nous.resumable(dated), dated)
            t.expectNil(nous.resumable("Session saved"))
        },
        TestCase("E-H4 a failed run never replaces a good session: kept as it was, and a success replaces it") { t in
            let good = NextSession.State(params: NextSession.params(dated), displayId: dated, session: dated)
            let other = "20261007_090000_ffffff"
            let failed = NextSession.resolve(.init(session: .said(other)), form: .dated, succeeded: false, previous: good)
            t.expectEqual(failed.session, dated)
            t.expectEqual(NextSession.resolve(.init(session: .said(other)), form: .dated, succeeded: true, previous: good).session, other)
            t.expectEqual(NextSession.resolve(.init(session: .said("Error")), form: .dated, succeeded: true, previous: good).session, dated)
        },
    ])

    static let failures = TestSuite("Hermes Agent: its failures", [
        // theirs: packages/adapters/hermes/src/server/execute.instructions.test.ts › Hermes managed instruction delivery (real capture process) › surfaces a missing session without automatically restarting work
        TestCase("execute.instructions.test.ts:169 a missing session is said as one, and dropped: not begun again") { t in
            let r = result("", stderr: "\u{1B}[1;31mSession \(dated) not found.\u{1B}[0m\n", exit: 1, spec: spec(session: dated))
            t.expectEqual(r.outcome, .fail)
            t.expectEqual(r.failure?.code, .unknownSession)
            t.expectNil(r.session)
        },
        // theirs: packages/adapters/hermes/src/server/execute.instructions.test.ts › Hermes managed instruction delivery (real capture process) › does not retry provider failures as a missing session
        TestCase("execute.instructions.test.ts:180 a provider's failure is not a missing session") { t in
            let r = result("", stderr: "Error: provider unavailable\n", exit: 1, spec: spec(session: dated))
            t.expectEqual(r.failure?.detail, "Error: provider unavailable")
            t.expect(r.failure?.code != .unknownSession)
        },
        // theirs: packages/adapters/hermes/src/server/execute.instructions.test.ts › Hermes managed instruction delivery (real capture process) › preserves failed work even when its output contains a missing-session diagnostic
        TestCase("execute.instructions.test.ts:188 failed work is kept even when its words say a session is missing") { t in
            let r = result("Already updated the task.\nSession \(dated) not found.", stderr: "Error: provider unavailable after tool execution\n", exit: 1,
                           spec: spec(session: dated))
            t.expectEqual(r.failure?.detail, "Error: provider unavailable after tool execution")
            t.expect(r.failure?.code != .unknownSession)
            t.expect(r.text.contains("Already updated the task."))
        },
        TestCase("E-H6 in its program too: quota, a busy provider, a refused key, an endpoint that is not there") { t in
            func code(_ stderr: String) -> RunErrorClass? { result("", stderr: stderr, exit: 1).failure?.code }
            t.expectEqual(code("Error: insufficient_quota: You exceeded your current quota"), .quota)
            t.expectEqual(code("Error: HTTP 429: Rate limit exceeded"), .busy)
            t.expectEqual(code("Error: API Error: 529 overloaded_error"), .busy)
            t.expectEqual(code("Error: 401 invalid_api_key"), .loginRequired)
            t.expectEqual(code("Error: APIConnectionError: Connection refused"), .connection)
            t.expectEqual(code("Error: model_not_found: qwen9"), .modelNotFound)
            t.expectEqual(code("Error: HTTP 400: invalid request body"), .unclassified)
        },
    ])

    static let provider = TestSuite("Hermes Agent: its provider", [
        // theirs: packages/adapters/hermes/src/server/detect-model.test.ts › parseModelFromConfig tracks api_key presence without exposing the raw secret
        TestCase("detect-model.test.ts:36 its config: whether a key is there, never the key") { t in
            let parsed = NousProvider.parse("model:\n  default: oca/gpt-5.4\n  provider: custom\n  base_url: https://example.invalid/litellm\n  api_key: super-secret-value\n")
            t.expectEqual(parsed, NousProvider.Detected(model: "oca/gpt-5.4", provider: "custom", baseUrl: "https://example.invalid/litellm", hasApiKey: true))
            t.expect(!"\(parsed!)".contains("super-secret-value"))
            t.expectNil(NousProvider.parse("other:\n  default: x\n"))
            t.expectEqual(NousProvider.parse("model:\n  default: 'a/b' # mine\nnext:\n  provider: zai\n")?.provider, "")
        },
        // theirs: packages/adapters/hermes/src/server/detect-model.test.ts › resolveProvider does not fall through to model inference when Hermes config provider is unsupported but matches the requested model
        TestCase("detect-model.test.ts:51 its config's unsupported provider for the same model: its own choice, not a guess") { t in
            let detected = NousProvider.Detected(model: "oca/gpt-5.4", provider: "custom", baseUrl: "https://example.invalid/litellm", hasApiKey: true)
            let r = NousProvider.resolve(explicit: nil, detected: detected, model: "oca/gpt-5.4")
            t.expectEqual([r.provider, r.from], ["auto", "hermesConfigUnsupported:custom"])
        },
        // theirs: packages/adapters/hermes/src/server/detect-model.test.ts › resolveProvider also defers to Hermes runtime when the matching config omits provider but includes runtime signals
        TestCase("detect-model.test.ts:65 its config with no provider but its runtime: its own choice") { t in
            let detected = NousProvider.Detected(model: "oca/gpt-5.4", baseUrl: "https://example.invalid/litellm", hasApiKey: true)
            let r = NousProvider.resolve(explicit: nil, detected: detected, model: "oca/gpt-5.4")
            t.expectEqual([r.provider, r.from], ["auto", "hermesConfigRuntime"])
        },
        // theirs: packages/adapters/hermes/src/server/detect-model.test.ts › resolveProvider still infers from the requested model when Hermes config is for a different model
        TestCase("detect-model.test.ts:79 its config for another model: the model's name says") { t in
            let detected = NousProvider.Detected(model: "oca/gpt-5.4", provider: "custom", baseUrl: "https://example.invalid/litellm", hasApiKey: true)
            let r = NousProvider.resolve(explicit: nil, detected: detected, model: "claude-sonnet-4")
            t.expectEqual([r.provider, r.from], ["anthropic", "modelInference"])
        },
        TestCase("E-H5 the person's word first, its config for the same model next, then the name, then its own choice") { t in
            let detected = NousProvider.Detected(model: "glm-5", provider: "zai")
            t.expectEqual(NousProvider.resolve(explicit: "openrouter", detected: detected, model: "glm-5").provider, "openrouter")
            t.expectEqual(NousProvider.resolve(explicit: nil, detected: detected, model: "GLM-5").from, "hermesConfig")
            t.expectEqual(NousProvider.resolve(explicit: nil, detected: nil, model: "anthropic/claude-sonnet-4").provider, "anthropic")
            t.expectEqual(NousProvider.resolve(explicit: nil, detected: nil, model: "mystery").from, "auto")
            t.expectEqual(NousProvider.home(["HOME": "/h"]), "/h/.hermes")
            t.expectEqual(NousProvider.home(["HOME": "/h", "HERMES_HOME": "/r"]), "/r")
        },
        // theirs: packages/adapters/hermes/src/server/detect-model.test.ts › testEnvironment does not warn about missing API keys when Hermes config provides a supported provider api_key
        TestCase("detect-model.test.ts:118 no warning when its config has a key for a provider it takes") { t in
            let check = NousEnvironmentTest.keyCheck(model: "openrouter/gpt-4.1-mini", given: [], file: [],
                                                     detected: NousProvider.Detected(model: "openrouter/gpt-4.1-mini", provider: "openrouter", hasApiKey: true))
            t.expectEqual([check.code, check.level.rawValue], ["hermes_api_key_in_config", "info"])
        },
        // theirs: packages/adapters/hermes/src/server/detect-model.test.ts › testEnvironment describes provider-omitted runtime config without inventing provider auto
        TestCase("detect-model.test.ts:141 a key in its config without a provider is said so, and no provider is made up") { t in
            let check = NousEnvironmentTest.keyCheck(model: "oca/gpt-5.4", given: [], file: [],
                                                     detected: NousProvider.Detected(model: "oca/gpt-5.4", baseUrl: "https://example.invalid/litellm", hasApiKey: true))
            t.expectEqual(check.code, "hermes_api_key_in_config")
            t.expect(check.message.lowercased().contains("without an explicit provider") && !check.message.contains("provider \"auto\""), check.message)
        },
        // theirs: packages/adapters/hermes/src/server/detect-model.test.ts › testEnvironment does not warn about missing API keys when Hermes config provides a custom provider base_url and api_key
        TestCase("detect-model.test.ts:164 no warning when its config has a custom provider with its address and key") { t in
            let check = NousEnvironmentTest.keyCheck(model: "oca/gpt-5.4", given: [], file: [],
                                                     detected: NousProvider.Detected(model: "oca/gpt-5.4", provider: "custom", baseUrl: "https://example.invalid/litellm", hasApiKey: true))
            t.expectEqual([check.code, check.level.rawValue], ["hermes_custom_provider_config", "info"])
            let none = NousEnvironmentTest.keyCheck(model: "x", given: ["HOME"], file: [], detected: nil)
            t.expectEqual([none.code, none.level.rawValue], ["hermes_no_api_keys", "warn"])
            t.expectEqual(NousEnvironmentTest.keyCheck(model: "x", given: [], file: ["OPENROUTER_API_KEY"], detected: nil).message, "API keys found: OpenRouter")
            t.expectEqual(NousEnvironmentTest.envNames("# c\nA=1\nB=\n C = 2\n"), ["A", "C"])
        },
    ])
}
