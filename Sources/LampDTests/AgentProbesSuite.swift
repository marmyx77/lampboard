import Foundation
import LampBoardCore
import LampDKit
import TestKit

/// T-L08, T-L10, T-L11: the other agents' environment tests, each with a fake
/// program run for real. Paperclip's codex-local, gemini-local and opencode-local
/// suites, the cases of a local machine.
enum AgentProbesSuite {

    typealias Bench = RoleProbeSuite.Bench

    static func bench(_ name: String, _ body: @escaping (Assertions, Bench) -> Void) -> TestCase {
        TestCase(name) { t in
            let bench = Bench()
            defer { bench.remove() }
            body(t, bench)
        }
    }

    static let suite = TestSuite("lampd: the other agents' environments tested", codex + openCode + others)

    static let codexHello = [#"{"type":"item.completed","item":{"type":"agent_message","text":"hello"}}"#,
                             #"{"type":"turn.completed","usage":{"input_tokens":1,"output_tokens":1}}"#]
    static let pluginNoise = "WARN codex_core_plugins::manager: remote installed plugin bundle sync failed error=chatgpt authentication required for remote plugin catalog"
    static func rejection(_ model: String) -> String {
        #"ERROR: {"type":"error","status":400,"error":{"type":"invalid_request_error","message":"The '\#(model)' model is not supported when using Codex with a ChatGPT account."}}"#
    }

    static let codex: [TestCase] = [
        // theirs: packages/adapters/codex-local/src/server/test.remote.test.ts › codex remote environment diagnostics › fails before the hello probe when the sandbox Codex CLI is older than the model's floor
        bench("codex test.remote.test.ts :270 fails before the hello probe when the Codex CLI is older than the model's floor") { t, b in
            b.fake("codex", stdout: codexHello, version: "codex-cli 0.156.0")
            let test = b.test(.codex, model: "gpt-6.1-sol")
            t.expectEqual(test.status, .fail)
            let check = test.checks.first { $0.code == "codex_cli_version_incompatible" }
            t.expectEqual(check?.message, "gpt-6.1-sol requires Codex CLI 0.159.0 or newer with ChatGPT sign-in.")
            t.expectEqual(check?.detail, "Detected Codex CLI 0.156.0.")
            t.expect(test.has("codex_hello_probe_skipped_cli_version"))
            t.expectEqual(b.calls, ["version"])
        },
        // theirs: packages/adapters/codex-local/src/server/test.remote.test.ts › codex remote environment diagnostics › runs the hello probe when the sandbox Codex CLI satisfies the model's floor
        bench("codex test.remote.test.ts :302 runs the hello probe when the Codex CLI satisfies the model's floor") { t, b in
            b.fake("codex", stdout: codexHello, stderr: pluginNoise, version: "codex-cli 0.160.0")
            let test = b.test(.codex, model: "gpt-6.1-sol", environment: ["OPENAI_API_KEY": "fake"])
            t.expectEqual(test.status, .pass)
            t.expectEqual(test.checks.first { $0.code == "codex_cli_version_compatible" }?.message, "Codex CLI 0.160.0 satisfies the 0.159.0 minimum for gpt-6.1-sol.")
            t.expect(test.has("codex_hello_probe_passed"))
            t.expectEqual(b.calls, ["version", "hello"])
        },
        // theirs: packages/adapters/codex-local/src/server/test.remote.test.ts › codex remote environment diagnostics › skips the version probe for models without a verified floor
        bench("codex test.remote.test.ts :322 skips the version probe for models without a verified floor") { t, b in
            b.fake("codex", stdout: codexHello, version: "codex-cli 0.160.0")
            let test = b.test(.codex, model: "gpt-5.6-sol", environment: ["OPENAI_API_KEY": "fake"])
            t.expectEqual(test.status, .pass)
            t.expect(!test.checks.contains { $0.code.hasPrefix("codex_cli_version_") })
            t.expectEqual(b.calls, ["hello"])
        },
        // theirs: packages/adapters/codex-local/src/server/test.remote.test.ts › codex remote environment diagnostics › names the backend's ChatGPT model rejection instead of a generic probe failure
        bench("codex test.remote.test.ts :338 names the backend's ChatGPT model rejection instead of a generic probe failure") { t, b in
            b.fake("codex", stderr: rejection("gpt-6.1-sol"), exit: 1, version: "codex-cli 0.160.0")
            let test = b.test(.codex, model: "gpt-6.1-sol")
            let check = test.checks.first { $0.code == "codex_hello_probe_model_rejected" }
            t.expectEqual(check?.level, .error)
            t.expectEqual(check?.message, "The Codex backend rejected gpt-6.1-sol for this ChatGPT account.")
            t.expectEqual(check?.detail, "The 'gpt-6.1-sol' model is not supported when using Codex with a ChatGPT account. Detected Codex CLI 0.160.0.")
            t.expect(check?.hint?.contains("0.159.0") == true && check?.hint?.contains("plan") == true)
            t.expect(!test.has("codex_hello_probe_failed") && !test.has("codex_hello_probe_auth_required"))
        },
        // theirs: packages/adapters/codex-local/src/server/test.remote.test.ts › codex remote environment diagnostics › names the ChatGPT retirement when the backend rejects a retired model
        bench("codex test.remote.test.ts :375 names the ChatGPT retirement when the backend rejects a retired model") { t, b in
            b.fake("codex", stderr: rejection("gpt-5.5"), exit: 1)
            let check = b.test(.codex, model: "gpt-5.5").checks.first { $0.code == "codex_hello_probe_model_rejected" }
            t.expectEqual(check?.hint, "OpenAI retired gpt-5.5 from Codex with ChatGPT sign-in on 2026-10-14. Choose gpt-6.1-sol (gpt-6-luna on Free and Go plans), or use an OpenAI API key; API-key sessions are not affected.")
            t.expect(check?.hint?.contains("Upgrade Codex") == false)
        },
        bench("a rejection whose model is not an id copies nothing of the output") { t, b in
            b.fake("codex", stderr: rejection("x sk-fake-LEAK y"), exit: 1)
            let test = b.test(.codex, model: "")
            t.expect(test.has("codex_hello_probe_failed"))
            t.expect(!b.text(test).contains("LEAK"))
        },
        // theirs: server/src/__tests__/codex-local-adapter-environment.test.ts › codex_local environment diagnostics › creates a missing working directory when cwd is absolute
        bench("codex-local-adapter-environment.test.ts :91 creates a missing working directory when cwd is absolute") { t, b in
            b.fake("codex", stdout: codexHello)
            let test = b.test(.codex, model: "", folder: b.root + "/absent/workspace")
            t.expect(test.has("codex_cwd_valid"))
            t.expect(FileManager.default.fileExists(atPath: b.root + "/absent/workspace"))
        },
        // theirs: server/src/__tests__/codex-local-adapter-environment.test.ts › codex_local environment diagnostics › emits codex_native_auth_present when ~/.codex/auth.json exists and OPENAI_API_KEY is unset
        bench("codex-local-adapter-environment.test.ts :117 emits codex_native_auth_present when auth.json exists and OPENAI_API_KEY is unset (looked for, never opened)") { t, b in
            b.fake("codex", stdout: codexHello)
            let home = b.root + "/codex-home"
            try? FileManager.default.createDirectory(atPath: home, withIntermediateDirectories: true)
            // Unreadable on purpose: a test that opened it would fail.
            _ = FileManager.default.createFile(atPath: home + "/auth.json", contents: Data(#"{"accessToken":"fake-token"}"#.utf8), attributes: [.posixPermissions: 0o000])
            let test = b.test(.codex, model: "", environment: ["CODEX_HOME": home])
            t.expect(test.has("codex_native_auth_present"))
            t.expect(!test.has("codex_openai_api_key_missing"))
            t.expect(!b.text(test).contains("fake-token"))
            t.expectEqual(test.status, .pass)
        },
        // theirs: server/src/__tests__/codex-local-adapter-environment.test.ts › codex_local environment diagnostics › emits codex_openai_api_key_missing when neither env var nor native auth exists
        bench("codex-local-adapter-environment.test.ts :150 emits codex_openai_api_key_missing when neither env var nor native auth exists") { t, b in
            b.fake("codex", stdout: codexHello)
            for content in [nil, ""] as [String?] {
                let home = b.root + "/codex-home"
                try? FileManager.default.createDirectory(atPath: home, withIntermediateDirectories: true)
                if let content { try? content.write(toFile: home + "/auth.json", atomically: true, encoding: .utf8) }
                let test = b.test(.codex, model: "", environment: ["CODEX_HOME": home])
                t.expect(test.has("codex_openai_api_key_missing"))
                t.expect(!test.has("codex_native_auth_present"))
            }
        },
        // theirs: server/src/__tests__/codex-local-adapter-environment.test.ts › codex_local environment diagnostics › tests the managed provider without falling back to the host OpenAI key
        bench("codex-local-adapter-environment.test.ts :60 an unrelated plugin login warning is not a model authentication failure; a real refusal is") { t, b in
            b.fake("codex", stderr: pluginNoise + "\nUnable to start turn: disk is full", exit: 1)
            let full = b.test(.codex, model: "")
            t.expect(full.has("codex_hello_probe_failed") && !full.has("codex_hello_probe_auth_required"))
            t.expect(!b.text(full).contains("disk is full"), "the output stays out of the check")
            b.fake("codex", stderr: pluginNoise + "\nInvalid API key", exit: 1)
            t.expect(b.test(.codex, model: "").has("codex_hello_probe_auth_required"))
        },
        // theirs: server/src/__tests__/codex-local-adapter-environment.test.ts › codex_local environment diagnostics › keeps hello probes free of plugin synchronization and repository instructions
        bench("codex-local-adapter-environment.test.ts :85 the hello runs without plugins or project documents, keeps no session and writes nothing") { t, b in
            b.fake("codex", stdout: codexHello)
            _ = b.test(.codex, model: "gpt-5.6-sol", effort: "high")
            let words = b.read("args").split(separator: "\n").map(String.init)
            // The words of a run of the executor's, made by its code; small, over them.
            t.expect(words[7].hasPrefix("shell_environment_policy.include_only=[\"CODEX_HOME\""), "\(words)")
            t.expectEqual(Array(words.dropFirst(8)), ["exec", "--json", "--skip-git-repo-check", "--model", "gpt-5.6-sol", "-c", #"model_reasoning_effort="high""#,
                                  "-c", #"sandbox_mode="read-only""#, "-c", "features.plugins=false", "-c", "features.remote_plugin=false", "-c", "project_doc_max_bytes=0", "--ephemeral", "-"])
            t.expectEqual(b.read("stdin"), "Respond with hello.")
            try? FileManager.default.removeItem(atPath: b.root + "/args")
            let odd = b.test(.codex, model: "", effort: #"high" -c x="y"#)
            t.expect(odd.has("codex_configuration_invalid") && !odd.ran, b.text(odd))
            t.expectEqual(b.read("args"), "", "what a run would refuse is not tried")
            _ = b.test(.codex, model: "gpt-5.6", environment: ["CODEX_HOME": b.root + "/codex-home"])
            t.expect(b.read("args").contains("gpt-5.6-sol") && b.read("env").contains("CODEX_HOME=\(b.root)/codex-home"), "the run's own alias and account")
        },
        TestCase("codex --version: one stable line of its own, and nothing else") { t in
            t.expectEqual(CodexEnvironmentTest.version(in: "codex-cli 0.160.0\n"), "0.160.0")
            t.expectNil(CodexEnvironmentTest.version(in: "codex-cli 0.160.0-alpha.1\n"))
            t.expectNil(CodexEnvironmentTest.version(in: "codex-cli 0.160.0\ncodex-cli 0.159.0\n"))
            t.expectNil(CodexEnvironmentTest.version(in: "warning: 1.2.3\n"))
        },
    ]

    static let codeHello = [#"{"type":"text","sessionID":"s","part":{"text":"hello"}}"#]

    /// A fake opencode: `models` lists, anything else is the hello.
    static func openCodeFake(_ b: Bench, models: String = "echo openai/test-model", stdout: [String] = codeHello, stderr: String = "", exit: Int = 0) {
        b.write("out", stdout.joined(separator: "\n") + "\n")
        b.write("err", stderr)
        b.install("opencode", """
        PATH=/usr/bin:/bin
        if [ "$1" = "models" ]; then echo models >> "\(b.root)/calls"; \(models); exit $?; fi
        echo hello >> "\(b.root)/calls"
        printf '%s\\n' "$@" > "\(b.root)/args"
        env > "\(b.root)/env"
        cat > "\(b.root)/stdin"
        cat "\(b.root)/out"; cat "\(b.root)/err" >&2
        exit \(exit)
        """)
    }

    static func failure(_ status: Int, _ message: String) -> [String] {
        [#"{"type":"error","sessionID":"s","error":{"name":"APIError","data":{"message":"\#(message)","statusCode":\#(status)}}}"#]
    }

    static let openCode: [TestCase] = [
        bench("opencode-local-adapter-environment.test.ts :8 reports a missing working directory as an error when cwd is absolute") { t, b in
            openCodeFake(b)
            let test = b.test(.opencode, model: "", folder: b.root + "/absent/workspace")
            t.expect(test.has("opencode_cwd_invalid") && test.has("opencode_command_skipped"))
            t.expectEqual(test.status, .fail)
            t.expect(!FileManager.default.fileExists(atPath: b.root + "/absent"))
            t.expectEqual(b.calls, [])
        },
        // theirs: server/src/__tests__/opencode-local-adapter-environment.test.ts › opencode_local environment diagnostics › treats an empty OPENAI_API_KEY override as missing
        bench("opencode-local-adapter-environment.test.ts :32 treats an empty OPENAI_API_KEY override as missing") { t, b in
            openCodeFake(b)
            b.trusted["OPENAI_API_KEY"] = "fake-host-value"
            let test = b.test(.opencode, model: "", environment: ["OPENAI_API_KEY": ""])
            t.expect(test.checks.first { $0.code == "opencode_openai_api_key_missing" }?.hint?.contains("empty") == true)
            t.expect(!b.read("env").contains("fake-host-value"), "nor is the machine's key put in its place")
        },
        // theirs: server/src/__tests__/opencode-local-adapter-environment.test.ts › opencode_local environment diagnostics › classifies ProviderModelNotFoundError probe output as model-unavailable warning
        bench("opencode-local-adapter-environment.test.ts :67 classifies ProviderModelNotFoundError probe output as model-unavailable warning") { t, b in
            openCodeFake(b, models: "echo 'ProviderModelNotFoundError: ProviderModelNotFoundError' 1>&2; false")
            let test = b.test(.opencode, model: "")
            t.expectEqual(test.checks.first { $0.code == "opencode_hello_probe_model_unavailable" }?.level, .warn)
            t.expectEqual(test.status, .warn)
            t.expectEqual(b.calls, ["models"], "the hello is not spent")
        },
        // theirs: packages/adapters/opencode-local/src/server/test.remote.test.ts › opencode remote environment diagnostics › reports a provider 401 as missing authentication, not a generic failure (%s)
        bench("opencode test.remote.test.ts :122 reports a provider 401 as missing authentication, not a generic failure") { t, b in
            for message in ["Missing Authentication header", "User not found."] {
                openCodeFake(b, stdout: failure(401, message), exit: 1)
                let test = b.test(.opencode, model: "openai/test-model")
                t.expectEqual(test.status, .warn)
                t.expect(test.has("opencode_hello_probe_auth_required"))
                t.expect(!b.text(test).contains(message))
            }
        },
        // theirs: packages/adapters/opencode-local/src/server/test.remote.test.ts › opencode remote environment diagnostics › keeps other provider statuses a generic probe failure (%s)
        bench("opencode test.remote.test.ts :136 keeps other provider statuses a generic probe failure") { t, b in
            for status in [500, 429] {
                openCodeFake(b, stdout: failure(status, "Upstream error"), exit: 1)
                t.expectEqual(b.test(.opencode, model: "openai/test-model").checks.first { $0.code == "opencode_hello_probe_failed" }?.level, .error)
            }
        },
        // theirs: packages/adapters/opencode-local/src/server/test.remote.test.ts › opencode remote environment diagnostics › validates a native model with the real probe path and no catalog scan (%s)
        // theirs: packages/adapters/opencode-local/src/server/test.remote.test.ts › opencode remote environment diagnostics › gives each concurrent native probe its own OpenCode data directory
        bench("opencode test.remote.test.ts :99 the hello is the model's proof: passed, sign-in wanted, model gone (A :145's own data folder is not ported: here its sign-in lives in it)") { t, b in
            openCodeFake(b)
            let passed = b.test(.opencode, model: "openai/test-model")
            t.expectEqual(passed.status, .pass)
            t.expect(passed.has("opencode_hello_probe_passed") && passed.has("opencode_model_configured"))
            t.expectEqual(b.read("args"), "run\n--format\njson\n--model\nopenai/test-model\n")
            t.expectEqual(b.read("stdin"), "Respond with hello.")
            t.expect(b.read("env").contains("OPENCODE_DISABLE_PROJECT_CONFIG=true"))
            openCodeFake(b, stdout: [], stderr: "invalid API key", exit: 1)
            t.expect(b.test(.opencode, model: "openai/test-model").has("opencode_hello_probe_auth_required"))
            openCodeFake(b, stdout: [], stderr: "ProviderModelNotFoundError", exit: 1)
            t.expect(b.test(.opencode, model: "openai/test-model").has("opencode_hello_probe_model_unavailable"))
        },
        bench("a model it does not list fails before the hello; no model asks for its own default") { t, b in
            openCodeFake(b)
            let absent = b.test(.opencode, model: "openai/other")
            t.expect(absent.has("opencode_model_invalid"))
            t.expectEqual(b.calls, ["models"])
            t.expectEqual(b.test(.opencode, model: "").status, .pass)
            t.expectEqual(b.read("args"), "run\n--format\njson\n")
        },
    ]

    static let others: [TestCase] = [
        // theirs: server/src/__tests__/gemini-local-adapter-environment.test.ts › gemini_local environment diagnostics › creates a missing working directory when cwd is absolute
        bench("gemini-local-adapter-environment.test.ts :45 creates a missing working directory when cwd is absolute (here Antigravity, whose pinned server is not installed: said, nothing started)") { t, b in
            b.fake("agy")
            let test = b.test(.antigravity, model: "", folder: b.root + "/absent/workspace")
            t.expect(test.has("antigravity_cwd_valid") && test.has("antigravity_command_resolvable"))
            t.expect(FileManager.default.fileExists(atPath: b.root + "/absent/workspace"))
            t.expectEqual(test.status, .fail, "a hello that cannot be asked is not passed")
            t.expect(test.has("antigravity_acp_server_unavailable") && !test.ran)
            t.expectEqual(b.calls, [])
        },
        bench("the person's own command is looked for and never started") { t, b in
            b.fake("mine")
            let there = b.test(.command, model: "", command: b.bin + "/mine")
            t.expect(there.has("command_command_resolvable") && there.has("command_not_started"))
            t.expectEqual(b.calls, [])
            t.expectEqual(b.test(.command, model: "", command: "/absent/mine").status, .fail)
            t.expectEqual(b.test(.command, model: "", command: nil).status, .fail)
        },
        bench("T-L09: a command that says it has a hello is asked it, with its word and the prompt; its answer must say hello; one that times out is said") { t, b in
            b.install("mine", "# lampboard-hello: --hello\nPATH=/usr/bin:/bin\nprintf '%s\\n' \"$@\" > \"\(b.root)/args\"; cat > \"\(b.root)/stdin\"; echo 'hello from mine'")
            let passed = b.test(.command, model: "", command: b.bin + "/mine")
            t.expect(passed.has("command_hello_probe_passed") && passed.ran, b.text(passed))
            t.expectEqual(passed.status, .pass)
            t.expectEqual(b.read("args"), "--hello\n")
            t.expectEqual(b.read("stdin"), Probe.prompt)
            b.install("mine", "# lampboard-hello: --hello\necho 'ready'")
            let wrong = b.test(.command, model: "", command: b.bin + "/mine")
            t.expect(wrong.has("command_hello_probe_failed"), b.text(wrong))
            t.expectEqual(wrong.status, .fail)
            b.install("mine", "# lampboard-hello: --hello\necho 'oops' >&2; exit 3")
            t.expect(b.text(b.test(.command, model: "", command: b.bin + "/mine")).contains("exit 3"))
            // A word that is no option is no declaration: never started.
            b.install("mine", "# lampboard-hello: rm -rf\ntouch \"\(b.root)/ran\"")
            t.expect(b.test(.command, model: "", command: b.bin + "/mine").has("command_not_started"))
            t.expect(!FileManager.default.fileExists(atPath: b.root + "/ran"), "not started")
            t.expectEqual(CommandHello.outcome(ProbeOutput(exitCode: -1, timedOut: true)).check.code, "command_hello_probe_timed_out")
            t.expect(!b.test(.command, model: "", hello: false, command: b.bin + "/mine").ran)
        },
    ]
}
