import Foundation
import LampBoardCore
import TestKit

/// T-L07, T-L08, T-L11, T-L14: the tables, entry by entry, and the edges.
enum ProbeTablesSuite {

    static let callerKeys = ["ANTHROPIC_API_KEY", "ANTHROPIC_AUTH_TOKEN", "CLAUDE_CODE_OAUTH_TOKEN", "ANTHROPIC_BASE_URL", "ANTHROPIC_MODEL",
                             "ANTHROPIC_SMALL_FAST_MODEL", "CLAUDE_CONFIG_DIR", "CLAUDE_CODE_USE_BEDROCK", "ANTHROPIC_BEDROCK_BASE_URL",
                             "AWS_BEARER_TOKEN_BEDROCK", "AWS_ACCESS_KEY_ID", "AWS_SECRET_ACCESS_KEY", "AWS_SESSION_TOKEN", "AWS_PROFILE",
                             "AWS_REGION", "AWS_DEFAULT_REGION", "CODEX_HOME", "OPENAI_API_KEY", "GEMINI_API_KEY", "GOOGLE_API_KEY"]
    static let hostKeys = ["HOME", "USER", "LOGNAME", "SHELL", "LANG", "LC_ALL", "LC_CTYPE", "TMPDIR", "PATH", "XDG_CONFIG_HOME", "XDG_DATA_HOME",
                           "XDG_CACHE_HOME", "XDG_RUNTIME_DIR", "DBUS_SESSION_BUS_ADDRESS",
                           "HTTP_PROXY", "HTTPS_PROXY", "NO_PROXY", "http_proxy", "https_proxy", "no_proxy"]

    static func output(_ stdout: String = "", _ stderr: String = "", exit: Int32 = 0, late: Bool = false) -> ProbeOutput {
        ProbeOutput(exitCode: exit, stdout: stdout, stderr: stderr, timedOut: late)
    }

    static let suite = TestSuite("ProbeTables", environment + links + versions + claude + codex + openCode)

    static let environment: [TestCase] = [
        TestCase("the child's environment is the two lists and nothing else, each key from its own side") { t in
            var role: [String: String] = [:], trusted: [String: String] = [:]
            for key in callerKeys + hostKeys + ["EXTRA", "LD_PRELOAD"] { role[key] = "role-\(key)"; trusted[key] = "host-\(key)" }
            var want: [String: String] = [:]
            for key in callerKeys { want[key] = "role-\(key)" }
            for key in hostKeys { want[key] = "host-\(key)" }
            t.expectEqual(ProbeEnvironment.child(role: role, trusted: trusted), want)
            t.expectEqual(ProbeEnvironment.child(role: [:], trusted: trusted).keys.sorted(), hostKeys.sorted(), "a key of the machine's is not the role's")
        },
        TestCase("blank values are not values; a key written in its own case wins over another") { t in
            t.expectEqual(ProbeEnvironment.child(role: ["ANTHROPIC_API_KEY": "  ", "AWS_REGION": ""], trusted: ["PATH": " ", "HOME": "/h"]), ["HOME": "/h"])
            t.expectEqual(ProbeEnvironment.child(role: ["AWS_REGION": "a", "aws_region": "b"], trusted: [:]), ["AWS_REGION": "a"])
        },
        TestCase("the program: the first folder that has it, then the home's .local/bin; never a path, a relative folder, an empty name") { t in
            func find(_ name: String, _ trusted: [String: String], _ there: Set<String>) -> String? {
                ProbeEnvironment.executable(name, trusted: trusted) { there.contains($0) }
            }
            let trusted = ["PATH": "/a::/b", "HOME": "/h"]
            t.expectEqual(find("claude", trusted, ["/a/claude", "/b/claude", "/h/.local/bin/claude"]), "/a/claude")
            t.expectEqual(find("claude", trusted, ["/b/claude", "/h/.local/bin/claude"]), "/b/claude")
            t.expectEqual(find("claude", trusted, ["/h/.local/bin/claude"]), "/h/.local/bin/claude")
            t.expectNil(find("claude", ["PATH": "bin:."], ["bin/claude", "./claude", "claude"]))
            t.expectNil(find("x\\claude", trusted, ["/a/x\\claude"]))
            t.expectNil(find("b/claude", trusted, ["/a/b/claude"]))
            t.expectNil(find("", trusted, ["/a/", "/a"]))
        },
    ]

    static let links: [TestCase] = [
        TestCase("links: the default port and the case of the host are one link; what a browser would read otherwise is refused") { t in
            t.expectEqual(SafeLoginURL.normalized("https://CLAUDE.ai:443/login"), "https://claude.ai/login")
            t.expectEqual(SafeLoginURL.normalized("HTTPS://claude.ai"), "https://claude.ai/")
            t.expectEqual(SafeLoginURL.normalized("https://anthropic.com/a/b"), "https://anthropic.com/a/b")
            for bad in ["https://claude.ai/login?", "https://claude.ai/login#", "https://@claude.ai/login", "https://user@claude.ai/", "https://claude.ai:80/",
                        "https://claude%2Eai/", "https://cl\u{0430}ude.ai/", "https://claude.ai\\@evil.example/", "//claude.ai/login", "claude.ai/login",
                        "ftp://claude.ai/", "https:///login", "https://xclaude.ai/", "https://claude.ai./login", "https://claude.ai\t/login",
                        " https://claude.ai/login", "https://claude.ai/login\u{0}", "https://claude.ai/login\nhttps://evil.example"] {
                t.expectNil(SafeLoginURL.normalized(bad), bad.debugDescription)
            }
        },
        TestCase("the link of an output: the provider's before another's, in any case, without what closes the sentence") { t in
            t.expectEqual(SafeLoginURL.found(in: "HTTPS://CLAUDE.AI/x https://claude.ai/login)."), "https://claude.ai/login")
            t.expectEqual(SafeLoginURL.found(in: "https://a.example/1 https://auth.example/2 https://claude.ai/3"), "https://auth.example/2")
            t.expectEqual(SafeLoginURL.found(in: "https://console.anthropic.com/x, now"), "https://console.anthropic.com/x")
            t.expectEqual(SafeLoginURL.found(in: "(https://a.example/1)"), "https://a.example/1")
        },
        TestCase("a log's labels, exit code and type, to the letter") { t in
            t.expectEqual(ProbeDiagnostic.Label.allCases.map(\.rawValue), ["timeout", "auth_required", "nonzero_exit", "spawn_error", "empty_output", "unexpected_output"])
            t.expectEqual(ProbeDiagnostic("c", .timeout, exitCode: -9, errorName: "A_b$1").line, "c: timeout, exit -9, A_b$1")
            t.expectEqual(ProbeDiagnostic("c", .timeout, errorName: String(repeating: "a", count: 65)).errorName?.count, 64)
            t.expectEqual(ProbeDiagnostic("c", .timeout, errorName: String(repeating: "a", count: 64)).errorName?.count, 64)
            t.expectNil(ProbeDiagnostic("c", .timeout, errorName: "\u{00e9}\u{0663}").errorName, "ASCII alone")
            t.expectNil(ProbeDiagnostic("c", .timeout, exitCode: 1e300).exitCode)
        },
    ]

    static let versions: [TestCase] = [
        TestCase("a version is three numbers, compared number by number") { t in
            for (have, want, ok) in [("2.1.251", "2.1.251", true), ("2.1.252", "2.1.251", true), ("2.1.250", "2.1.251", false), ("2.2.0", "2.1.999", true),
                                     ("3.0.0", "2.99.99", true), ("1.99.99", "2.0.0", false), ("2.10.0", "2.9.9", true), ("2.1", "2.1.0", false),
                                     ("2.1.0.1", "2.1.0", false), ("2.1.x", "2.1.0", false), ("2.1.-1", "2.1.0", false), ("2.1.0", "2.1", false), ("", "0.0.0", false),
                                     ("2..1", "0.0.0", false)] {
                t.expectEqual(Probe.version(have, atLeast: want), ok, "\(have) at least \(want)")
            }
            t.expectEqual(Probe.version(in: "v2.1.286 (Claude Code)"), nil, "a word before it is another word")
            t.expectEqual(Probe.version(in: "Claude 2.1.286 and 3.0.0"), "2.1.286")
            t.expectNil(Probe.version(in: "2.1"))
        },
        TestCase("hello is a word of the answer, in any case") { t in
            for yes in ["hello", "Hello!", "he said HELLO.", "hello-world"] { t.expect(Probe.saysHello(yes), yes) }
            for no in ["", "othello", "hellos", "hello_world", "hi"] { t.expect(!Probe.saysHello(no), no) }
        },
        TestCase("a program looks like its name by its last part") { t in
            t.expect(Probe.looksLike("/opt/Claude", "claude"))
            t.expect(!Probe.looksLike("/opt/claude/run", "claude"))
        },
    ]

    static let claude: [TestCase] = [
        TestCase("the oldest Claude Code of each model, with its region and its long context; none for the others") { t in
            for (model, want) in [("claude-fable-5-2", "2.1.321"), ("claude-opus-5-5", "2.1.280"), ("claude-sonnet-5-5", "2.1.284"), ("claude-fable-5-1", "2.1.251"),
                                  ("claude-opus-5-5[1m]", "2.1.280"), ("us.anthropic.claude-opus-5-5", "2.1.280"), ("eu.anthropic.claude-opus-5-5", "2.1.280"),
                                  ("apac.anthropic.claude-opus-5-5", "2.1.280"), ("global.anthropic.claude-opus-5-5", "2.1.280"),
                                  ("jp.anthropic.claude-opus-5-5", "2.1.280"), ("au.anthropic.claude-opus-5-5", "2.1.280"),
                                  ("anthropic.claude-opus-5-5", "2.1.280"), ("  claude-opus-5-5 ", "2.1.280")] {
                t.expectEqual(ClaudeEnvironmentTest.minimumVersion(model: model), want, model)
            }
            for model in ["", "claude-opus-5", "claude-opus-5-5-x", "xx.anthropic.claude-opus-5-5", "claude-opus-5-5[2m]"] {
                t.expectNil(ClaudeEnvironmentTest.minimumVersion(model: model), model)
            }
        },
        TestCase("the model: the role's, else the environment's, else the account's own") { t in
            t.expectEqual(ClaudeEnvironmentTest.model(" a ", environment: ["ANTHROPIC_MODEL": "b"]), "a")
            t.expectEqual(ClaudeEnvironmentTest.model(" ", environment: ["ANTHROPIC_MODEL": " b "]), "b")
            t.expectEqual(ClaudeEnvironmentTest.model("", environment: [:]), "")
        },
        TestCase("Bedrock: either flag, either side; a base URL is enough; another word is not a flag") { t in
            for value in ["1", "true"] {
                t.expect(ClaudeEnvironmentTest.bedrock(role: ["CLAUDE_CODE_USE_BEDROCK": value], host: [:]))
                t.expect(ClaudeEnvironmentTest.bedrock(role: [:], host: ["CLAUDE_CODE_USE_BEDROCK": value]))
            }
            for value in ["0", "yes", "TRUE", ""] { t.expect(!ClaudeEnvironmentTest.bedrock(role: ["CLAUDE_CODE_USE_BEDROCK": value], host: [:]), value) }
            t.expect(ClaudeEnvironmentTest.bedrock(role: ["ANTHROPIC_BEDROCK_BASE_URL": "u"], host: [:]))
            t.expect(ClaudeEnvironmentTest.bedrock(role: [:], host: ["ANTHROPIC_BEDROCK_BASE_URL": "u"]))
            t.expect(!ClaudeEnvironmentTest.bedrock(role: ["ANTHROPIC_BEDROCK_BASE_URL": " "], host: [:]))
        },
        TestCase("where a sign-in was found is said: the role's settings or the machine, for each kind") { t in
            let role = "Detected in the role's settings.", host = "Detected in this machine's environment."
            for key in ["CLAUDE_CODE_USE_BEDROCK", "ANTHROPIC_API_KEY", "CLAUDE_CODE_OAUTH_TOKEN"] {
                t.expectEqual(ClaudeEnvironmentTest.authCheck(role: [key: "1"], host: [:]).detail, role, key)
                t.expectEqual(ClaudeEnvironmentTest.authCheck(role: [:], host: [key: "1"]).detail, host, key)
            }
            let warned = ClaudeEnvironmentTest.authCheck(role: [:], host: ["ANTHROPIC_API_KEY": "k"])
            t.expectEqual(warned.level, .warn)
            t.expectEqual(warned.message, "ANTHROPIC_API_KEY is set. Claude will use API-key auth instead of subscription credentials.")
            t.expectEqual(warned.hint, "Unset ANTHROPIC_API_KEY if you want subscription-based Claude login behavior.")
            t.expectEqual(ClaudeEnvironmentTest.authCheck(role: ["ANTHROPIC_API_KEY": " "], host: [:]).code, "claude_subscription_mode_possible")
        },
        TestCase("the words: a model on Bedrock only when it is Bedrock's; no turns below one; a spaced effort trimmed") { t in
            let base = ["--print", "-", "--output-format", "stream-json", "--verbose"]
            func words(_ model: String = "", _ effort: String = "", _ turns: Int? = nil, _ bedrock: Bool = false) -> [String] {
                Array(ClaudeEnvironmentTest.arguments(model: model, effort: effort, maxTurns: turns, bedrock: bedrock).dropFirst(base.count))
            }
            t.expectEqual(ClaudeEnvironmentTest.arguments(model: "", effort: " ", maxTurns: 0, bedrock: false), base)
            t.expectEqual(words("m", " low ", 1), ["--model", "m", "--effort", "low", "--max-turns", "1"])
            t.expectEqual(words("m", "", nil, true), [])
            t.expectEqual(words("us.anthropic.m", "", nil, true), ["--model", "us.anthropic.m"])
            t.expectEqual(words("arn:aws:bedrock:x", "", nil, true), ["--model", "arn:aws:bedrock:x"])
            t.expectEqual(words("anthropic.m", "", nil, true), [])
        },
        TestCase("the version: enough says nothing; unknown is not enough") { t in
            t.expectNil(ClaudeEnvironmentTest.versionCheck(model: "m", minimum: "2.1.0", found: "2.1.0"))
            t.expectEqual(ClaudeEnvironmentTest.versionCheck(model: "m", minimum: "2.1.0", found: nil)?.detail, "Could not determine the installed Claude Code version.")
            t.expectEqual(ClaudeEnvironmentTest.versionCheck(model: "m", minimum: "2.1.0", found: "2.0.9")?.detail, "Detected Claude Code 2.0.9.")
        },
        TestCase("the hello's outcomes: code, level, words and log, to the letter; a late one is late whatever it had printed") { t in
            func outcome(_ o: ProbeOutput) -> (EnvironmentCheck, String?) {
                let (check, log) = ClaudeEnvironmentTest.outcome(o, now: Date(timeIntervalSince1970: 1_800_000_000))
                return (check, log?.line)
            }
            let hello = #"{"type":"result","subtype":"success","is_error":false,"result":"hello"}"#
            let late = outcome(output(hello, late: true))
            t.expectEqual(late.0.code, "claude_hello_probe_timed_out")
            t.expectEqual(late.0.hint, "Retry the probe. If this persists, verify Claude can run `Respond with hello` from this directory manually.")
            t.expectEqual(late.1, "Claude CLI hello probe did not finish: timeout")
            let passed = outcome(output(hello))
            t.expectEqual(passed.0, EnvironmentCheck("claude_hello_probe_passed", .info, "Claude hello probe succeeded."))
            t.expectNil(passed.1)
            let spoken = outcome(output(#"{"type":"assistant","message":{"content":[{"type":"text","text":"Hello"}]}}"#))
            t.expectEqual(spoken.0.code, "claude_hello_probe_passed", "with no result record the answer is what was said")
            t.expectEqual(outcome(output()).1, "Claude CLI hello probe returned unexpected output: empty_output")
            t.expectEqual(outcome(output("{}", "boom", exit: 3)).0.hint, "Exit code 3. Run `claude --print - --output-format stream-json --verbose` manually in this directory and prompt `Respond with hello` to debug.")
            let signIn = outcome(output("", "Please run claude login at https://claude.ai/login", exit: 1))
            t.expectEqual(signIn.0.hint, "Run `claude login` and complete sign-in at https://claude.ai/login, then retry.")
            t.expectEqual(outcome(output("", "Please run claude login at https://evil.example/claude?x=1", exit: 1)).0.hint, "Run `claude login` in this environment, then retry the probe.")
            t.expectEqual(signIn.0.level, .warn)
            t.expectEqual(outcome(output("", "Claude usage limit reached", exit: 1)).0.level, .warn)
            t.expectEqual(outcome(output("", "529 overloaded", exit: 1)).0.level, .warn)
            t.expectEqual(outcome(output(#"{"type":"result","subtype":"success","is_error":true,"result":"hello but broken"}"#)).0.code, "claude_hello_probe_failed", "an error is no hello")
        },
    ]

    static let codex: [TestCase] = [
        TestCase("Codex: each model's floor, each retired one's words") { t in
            for (model, want) in [("gpt-6.2-sol", "0.169.1"), ("gpt-6.2-astra", "0.169.1"), ("gpt-6.1-sol", "0.159.0"), ("gpt-6-sol", "0.157.0"), ("gpt-6-luna", "0.157.0"), (" gpt-6-luna ", "0.157.0")] {
                t.expectEqual(CodexEnvironmentTest.minimumVersion(model: model), want, model)
            }
            t.expectNil(CodexEnvironmentTest.minimumVersion(model: "gpt-5.5"))
            func hint(_ model: String) -> String? {
                CodexEnvironmentTest.outcome(output("", "The '\(model)' model is not supported when using Codex with a ChatGPT account.", exit: 1), version: nil).check.hint
            }
            t.expectEqual(hint("gpt-5.4"), "OpenAI retired gpt-5.4 from Codex with ChatGPT sign-in on 2026-08-31. Choose gpt-6-sol, or use an OpenAI API key; API-key sessions are not affected.")
            t.expectEqual(hint("gpt-5.4-mini"), "OpenAI retired gpt-5.4-mini from Codex with ChatGPT sign-in on 2026-08-31. Choose gpt-6-luna, or use an OpenAI API key; API-key sessions are not affected.")
            t.expect(hint("gpt-9")?.hasPrefix("The ChatGPT plan does not include gpt-9, the rollout has not reached the account") == true)
        },
        TestCase("Codex: whose key, and a role's empty key that takes the machine's away") { t in
            func code(_ role: [String: String], _ host: [String: String], _ file: Bool = false) -> (String, String?) {
                let check = CodexEnvironmentTest.authCheck(role: role, host: host, signInFile: file)
                return (check.code, check.detail)
            }
            t.expectEqual(code(["OPENAI_API_KEY": "k"], [:]).1, "Detected in the role's settings.")
            t.expectEqual(code([:], ["OPENAI_API_KEY": "k"]).1, "Detected in this machine's environment.")
            t.expectEqual(code(["OPENAI_API_KEY": ""], ["OPENAI_API_KEY": "k"]).0, "codex_openai_api_key_missing")
            t.expectEqual(code(["OPENAI_API_KEY": ""], ["OPENAI_API_KEY": "k"], true).0, "codex_native_auth_present")
            t.expectEqual(CodexEnvironmentTest.authCheck(role: [:], host: [:], signInFile: false).level, .warn)
        },
        TestCase("Codex: the outcomes a fake did not play: late, silent, an error of its stream before its stderr") { t in
            t.expectEqual(CodexEnvironmentTest.outcome(output(late: true), version: nil).check.code, "codex_hello_probe_timed_out")
            t.expectEqual(CodexEnvironmentTest.outcome(output(), version: nil).check.code, "codex_hello_probe_unexpected_output")
            t.expectEqual(CodexEnvironmentTest.outcome(output(), version: nil).log?.line, "Codex CLI hello probe returned unexpected output: empty_output")
            let turn = #"{"type":"turn.failed","error":{"message":"stream disconnected"}}"#
            t.expectEqual(CodexEnvironmentTest.outcome(output(turn, "login required", exit: 1), version: nil).check.code, "codex_hello_probe_failed")
            let event = #"{"type":"error","message":"not logged in"}"#
            t.expectEqual(CodexEnvironmentTest.outcome(output(event, "", exit: 1), version: nil).check.code, "codex_hello_probe_auth_required")
            t.expectEqual(CodexEnvironmentTest.outcome(output(event, "", exit: 1), version: nil).log?.line, "Codex CLI hello probe failed: auth_required, exit 1")
            let other = #"{"type":"item.completed","item":{"type":"reasoning","text":"hello"}}"#
            t.expectEqual(CodexEnvironmentTest.outcome(output(other), version: nil).check.code, "codex_hello_probe_unexpected_output", "only its message is an answer")
        },
        TestCase("Codex: the words it refuses a sign-in with, one by one") { t in
            for words in ["not logged in", "Login required", "authentication required", "Unauthorized", "invalid api key", "invalid or missing api_key", "OPENAI_API_KEY",
                          "api key is required", "Please run `codex login`"] {
                t.expectEqual(CodexEnvironmentTest.outcome(output("", words, exit: 1), version: nil).check.code, "codex_hello_probe_auth_required", words)
            }
        },
        TestCase("Codex: with no version known it says so") { t in
            t.expectEqual(CodexEnvironmentTest.versionCheck(model: "m", minimum: "0.1.0", found: nil).detail, "Could not determine the installed Codex CLI version from `codex --version`.")
        },
    ]

    static let openCode: [TestCase] = [
        TestCase("opencode: the models it lists, once each; what is not provider/model is not one") { t in
            t.expectEqual(OpenCodeEnvironmentTest.models("openai/a\nopenai/a\n  x/y z\nnone\n/b\na/\nopenrouter/a/b\n"), ["openai/a", "x/y", "openrouter/a/b"])
        },
        TestCase("opencode: what its list allows, with a model and without") { t in
            func codes(_ o: ProbeOutput, _ model: String) -> [String] { OpenCodeEnvironmentTest.modelChecks(o, model: model).map { "\($0.code) \($0.level.rawValue)" } }
            t.expectEqual(codes(output(), ""), [])
            t.expectEqual(codes(output(), "a/b"), ["opencode_models_empty error", "opencode_model_invalid error"])
            t.expectEqual(codes(output("a/b"), "a/b"), ["opencode_models_discovered info", "opencode_model_configured info"])
            t.expectEqual(codes(output("a/b"), "ab"), ["opencode_models_discovered info", "opencode_model_invalid error"])
            t.expectEqual(codes(output("", "x", exit: 1), ""), ["opencode_models_discovery_failed warn"])
            t.expectEqual(codes(output("", "x", exit: 1), "a/b"), ["opencode_models_discovery_failed error"])
            t.expectEqual(codes(output("a/b", late: true), "a/b"), ["opencode_models_discovery_failed error"])
        },
        TestCase("opencode: the outcomes a fake did not play, and the words of a refused sign-in") { t in
            t.expectEqual(OpenCodeEnvironmentTest.outcome(output(late: true)).check.code, "opencode_hello_probe_timed_out")
            t.expectEqual(OpenCodeEnvironmentTest.outcome(output()).log?.line, "OpenCode hello probe returned unexpected output: empty_output")
            let failed = #"{"type":"error","error":{"name":"Broken"}}"#
            t.expectEqual(OpenCodeEnvironmentTest.outcome(output(failed)).check.code, "opencode_hello_probe_failed", "an error in its stream is no answer, whatever it exited with")
            for words in ["auth required", "authentication required", "api key", "invalid api key", "not logged in", "opencode auth login", "Free usage exceeded"] {
                t.expectEqual(OpenCodeEnvironmentTest.outcome(output("", words, exit: 1)).check.code, "opencode_hello_probe_auth_required", words)
            }
        },
        TestCase("opencode: only an empty key of the role's is said") { t in
            t.expectNil(OpenCodeEnvironmentTest.keyCheck(role: [:]))
            t.expectNil(OpenCodeEnvironmentTest.keyCheck(role: ["OPENAI_API_KEY": "k"]))
        },
    ]
}
