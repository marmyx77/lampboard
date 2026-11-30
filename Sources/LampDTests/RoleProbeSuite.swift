import Foundation
@testable import LampBoardCore
@testable import LampDKit
import TestKit

/// T-L07: Claude Code's environment test with a fake `claude`, a shell script run
/// for real. Paperclip's claude-local test.probe.test.ts, test.remote.test.ts and
/// claude-local-adapter-environment.test.ts, the cases of a local machine.
enum RoleProbeSuite {

    /// A machine of its own: a folder of programs, a home, a role's folder; what the
    /// agent printed, what it was given, and what was logged.
    final class Bench {
        let root: String, bin: String, home: String, folder: String
        var trusted: [String: String]
        var logged: [String] = []

        init(_ name: String = "claude", script: String? = nil) {
            root = NSTemporaryDirectory() + "lampd-probe-\(UUID().uuidString)"
            bin = root + "/bin"; home = root + "/home"; folder = root + "/work"
            for path in [bin, home, folder] { try? FileManager.default.createDirectory(atPath: path, withIntermediateDirectories: true) }
            trusted = ["PATH": bin, "HOME": home]
            if let script { install(name, script) }
        }

        func remove() { try? FileManager.default.removeItem(atPath: root) }

        func install(_ name: String, _ body: String, in folder: String? = nil) {
            // /usr/bin/env is the script's own: the PATH given to it holds only the bench.
            _ = FileManager.default.createFile(atPath: (folder ?? bin) + "/" + name, contents: Data("#!/bin/sh\n\(body)\n".utf8),
                                               attributes: [.posixPermissions: 0o755])
        }

        /// A fake that notes its words, its variables and its input, then prints
        /// and ends as it is told.
        func fake(_ name: String = "claude", stdout: [String] = [], stderr: String = "", exit: Int = 0, version: String = "2.1.286 (Claude Code)") {
            write("out", stdout.joined(separator: "\n") + "\n")
            write("err", stderr)
            install(name, """
            PATH=/usr/bin:/bin
            if [ "$1" = "--version" ]; then echo version >> "\(root)/calls"; echo '\(version)'; exit 0; fi
            echo hello >> "\(root)/calls"
            printf '%s\\n' "$@" > "\(root)/args"
            env > "\(root)/env"
            cat > "\(root)/stdin"
            pwd > "\(root)/pwd"
            cat "\(root)/out"
            cat "\(root)/err" >&2
            exit \(exit)
            """)
        }

        func write(_ name: String, _ text: String) { try? text.write(toFile: root + "/" + name, atomically: true, encoding: .utf8) }
        func read(_ name: String) -> String { (try? String(contentsOfFile: root + "/" + name, encoding: .utf8)) ?? "" }
        var calls: [String] { read("calls").split(separator: "\n").map(String.init) }

        func test(_ agent: AgentChoice = .claude, model: String = "claude-opus-5", environment: [String: String] = [:], folder: String? = nil,
                  hello: Bool = true, process: TaskProcess = LiveTaskProcess(), runtime: ((String) -> String?)? = nil, effort: String = "",
                  maxTurns: Int? = nil, command: String? = nil) -> EnvironmentTest {
            let probe = RoleProbe(process: process, trusted: trusted, runtime: runtime, log: { self.logged.append($0.line) })
            var config = ProbeConfig(agent: agent, folder: folder ?? self.folder, model: model, effort: effort, maxTurns: maxTurns, environment: environment)
            config.command = command
            return probe.test(config, hello: hello)
        }

        func text(_ test: EnvironmentTest) -> String {
            test.checks.flatMap { [$0.code, $0.message, $0.detail ?? "", $0.hint ?? ""] }.joined(separator: "\n") + "\n" + logged.joined(separator: "\n")
        }
    }

    static let initLine = #"{"type":"system","subtype":"init","cwd":"/work","session_id":"abc","tools":["Bash","Read"]}"#
    static func failed(_ result: String) -> String {
        #"{"type":"result","subtype":"error_during_execution","is_error":true,"result":"\#(result)","session_id":"abc"}"#
    }
    static let hello = #"{"type":"result","subtype":"success","is_error":false,"result":"hello","session_id":"abc"}"#

    /// A case over a bench whose `claude` printed these lines.
    static func probe(_ name: String, _ stdout: [String], stderr: String = "", exit: Int = 1, model: String = "claude-opus-5",
                      _ body: @escaping (Assertions, Bench, EnvironmentTest) -> Void) -> TestCase {
        TestCase("test.probe.test.ts " + name) { t in
            let bench = Bench()
            defer { bench.remove() }
            bench.fake(stdout: stdout, stderr: stderr, exit: exit)
            body(t, bench, bench.test(model: model))
        }
    }

    static func local(_ name: String, _ body: @escaping (Assertions, Bench) -> Void) -> TestCase {
        TestCase("claude-local-adapter-environment.test.ts " + name) { t in
            let bench = Bench()
            defer { bench.remove() }
            bench.fake(stdout: [initLine, hello])
            body(t, bench)
        }
    }

    static let suite = TestSuite("lampd: a role's environment tested", outcomes + auth + hardening + machine)

    static let outcomes: [TestCase] = [
        probe(":89 keeps the raw failure result out of every check and out of the log",
              [initLine, failed("API Error: 404 model not found NONPATTERNMARKERfailure")], model: "claude-opus-4-8") { t, bench, test in
            t.expectEqual(test.status, .fail)
            let check = test.checks.first { $0.code == "claude_hello_probe_failed" }
            t.expectNotNil(check)
            t.expectNil(check?.detail)
            for mark in ["NONPATTERNMARKER", #""subtype":"init""#] { t.expect(!bench.text(test).contains(mark), mark) }
            t.expect(bench.logged.joined().contains("nonzero_exit"))
        },
        probe(":128 keeps a stdout-fallback failure line out of every check and out of the log",
              [initLine, "fatal: claude crashed NONPATTERNMARKERstdout"]) { t, bench, test in
            t.expect(test.has("claude_hello_probe_failed"))
            t.expect(!bench.text(test).contains("NONPATTERNMARKER"))
            t.expect(bench.logged.joined().contains("nonzero_exit"))
        },
        probe(":159 never copies a credential-bearing stderr failure line into a check or the log", [initLine],
              stderr: "fatal: request failed with token sk-fake-STDERRLEAK0123456789abcdef") { t, bench, test in
            t.expect(test.has("claude_hello_probe_failed"))
            t.expect(!bench.text(test).contains("STDERRLEAK"))
            t.expect(bench.logged.joined().contains("nonzero_exit"))
        },
        probe(":188 keeps an auth-required probe marker out of every check",
              [initLine, failed("Please run `claude login` NONPATTERNMARKERauthcli")], stderr: "Please run claude login NONPATTERNMARKERauthcli") { t, bench, test in
            t.expect(test.has("claude_hello_probe_auth_required"))
            t.expect(!bench.text(test).contains("NONPATTERNMARKER"))
            t.expect(bench.logged.joined().contains("auth_required"))
        },
        probe(":221 classifies an invalid or expired token as adapter_auth_missing without leaking the token",
              [initLine,
               #"{"type":"system","subtype":"api_retry","attempt":1,"error_status":401,"error":"authentication_failed: bearer SUPERSECRETbearerMARKERcli is invalid","session_id":"abc"}"#,
               #"{"type":"result","subtype":"success","is_error":true,"api_error_status":401,"error":"authentication_failed","result":"Failed to authenticate. API Error: 401 Invalid bearer token","session_id":"abc"}"#]) { t, bench, test in
            t.expect(test.has("claude_hello_probe_auth_required"))
            t.expect(!bench.text(test).contains("SUPERSECRET"))
        },
        probe(":256 does not flag a healthy probe whose assistant text repeats a token phrase",
              [initLine,
               #"{"type":"assistant","message":{"role":"assistant","content":[{"type":"text","text":"hello — authentication_failed means an invalid bearer token"}]},"session_id":"abc"}"#,
               hello], exit: 0) { t, _, test in
            t.expect(!test.has("claude_hello_probe_auth_required"))
            t.expect(test.has("claude_hello_probe_passed"))
            t.expectEqual(test.status, .pass)
        },
        probe(":282 keeps a transient failure with an assistant token phrase off the login gate",
              [initLine,
               #"{"type":"assistant","message":{"role":"assistant","content":[{"type":"text","text":"authentication_failed: the bearer token is invalid"}]},"session_id":"abc"}"#,
               failed("API Error: 529 overloaded_error")]) { t, _, test in
            t.expect(!test.has("claude_hello_probe_auth_required"))
            t.expect(test.has("claude_hello_probe_transient_upstream"))
        },
        probe(":309 keeps an unexpected successful summary out of every check",
              [initLine, #"{"type":"result","subtype":"success","is_error":false,"result":"Here is something else NONPATTERNMARKERunexpected","session_id":"abc"}"#],
              exit: 0) { t, bench, test in
            t.expect(test.has("claude_hello_probe_unexpected_output"))
            t.expect(!bench.text(test).contains("NONPATTERNMARKER"))
            t.expect(bench.logged.joined().contains("unexpected_output"))
        },
        probe(":344 keeps an opaque credential marker and a proxy marker out of every check and the log",
              [initLine, failed("probe failed with OPAQUECREDMARKERnoshape")], stderr: "proxy connect failed: http://user:pass@proxy.corp.internal:3128",
              exit: 7) { t, bench, test in
            for mark in ["OPAQUECREDMARKER", "proxy.corp.internal"] { t.expect(!bench.text(test).contains(mark), mark) }
            t.expectEqual(bench.logged, ["Claude CLI hello probe failed: nonzero_exit, exit 7"])
        },
        probe(":418 classifies subscription usage-limit failures as a usage-limited warning, not a hard fail",
              [initLine, failed("Claude usage limit reached. Please try again later.")]) { t, _, test in
            t.expect(test.has("claude_hello_probe_usage_limited"))
            t.expect(!test.has("claude_hello_probe_transient_upstream") && !test.has("claude_hello_probe_failed"))
            t.expectEqual(test.status, .warn)
        },
        probe(":441 classifies overload failures as a transient warning, not a hard fail", [initLine, failed("API Error: 529 overloaded_error")]) { t, _, test in
            t.expect(test.has("claude_hello_probe_transient_upstream"))
            t.expect(!test.has("claude_hello_probe_usage_limited") && !test.has("claude_hello_probe_failed"))
        },
        probe(":464 keeps the failed check free of a detail when only the system/init line is present", [initLine]) { t, bench, test in
            let check = test.checks.first { $0.code == "claude_hello_probe_failed" }
            t.expectNotNil(check)
            t.expectNil(check?.detail)
            t.expect(!bench.text(test).contains(#""subtype":"init""#))
        },
        // theirs: packages/adapters/claude-local/src/server/test.probe.test.ts › claude sandbox hello probe diagnostics › never copies a thrown CLI probe error into a check or the log
        TestCase("test.probe.test.ts :385 never copies a thrown CLI probe error into a check or the log (here nobody is above to own it: a check says it, by its type)") { t in
            struct Opaque: Error, CustomStringConvertible { let description = "spawn failed with OPAQUECREDMARKERnoshape via proxy.corp.internal" }
            struct Thrower: TaskProcess {
                func run(_ invocation: TaskInvocation, deadline: TimeInterval, line: @escaping (String) -> Bool) throws -> TaskProcessOutput { throw Opaque() }
            }
            let bench = Bench()
            defer { bench.remove() }
            bench.fake()
            let test = bench.test(process: Thrower())
            t.expectEqual(test.status, .fail)
            t.expect(test.has("claude_hello_probe_failed"))
            for mark in ["OPAQUECREDMARKER", "proxy.corp"] { t.expect(!bench.text(test).contains(mark), mark) }
            t.expectEqual(bench.logged, ["Claude Code probe could not be started: spawn_error, Opaque"])
        },
        TestCase("a hello that never ends is stopped at its deadline and is a warning, not a failure") { t in
            struct Late: TaskProcess {
                func run(_ invocation: TaskInvocation, deadline: TimeInterval, line: @escaping (String) -> Bool) throws -> TaskProcessOutput {
                    TaskProcessOutput(status: 143, stdout: deadline == RoleProbe.helloDeadline ? RoleProbeSuite.hello : "", stderr: "", timedOut: true)
                }
            }
            let bench = Bench()
            defer { bench.remove() }
            bench.fake()
            let test = bench.test(process: Late())
            t.expect(test.has("claude_hello_probe_timed_out"))
            t.expectEqual(test.status, .warn)
            t.expectEqual(RoleProbe.helloDeadline, 45)
        },
    ]

    static let auth: [TestCase] = [
        // theirs: packages/adapters/claude-local/src/server/test.probe.test.ts › claude sandbox hello probe diagnostics › keeps the raw failure result out of every check and out of the log
        local(":103 returns a warning (not an error) when ANTHROPIC_API_KEY is set in host environment") { t, bench in
            bench.trusted["ANTHROPIC_API_KEY"] = "fake-host-key"
            let test = bench.test()
            t.expectEqual(test.status, .warn)
            t.expectEqual(test.checks.first { $0.code == "claude_anthropic_api_key_overrides_subscription" }?.level, .warn)
            t.expect(!bench.text(test).contains("fake-host-key"), "the name, never the value")
        },
        // theirs: packages/adapters/claude-local/src/server/test.probe.test.ts › claude sandbox hello probe diagnostics › keeps a stdout-fallback failure line out of every check and out of the log
        local(":129 reports an explicitly configured API key as normal authentication") { t, bench in
            let test = bench.test(environment: ["ANTHROPIC_API_KEY": "fake-role-key"])
            t.expectEqual(test.status, .pass)
            t.expectEqual(test.checks.first { $0.code == "claude_anthropic_api_key_overrides_subscription" }?.level, .info)
            t.expect(!bench.text(test).contains("fake-role-key"))
        },
        // theirs: packages/adapters/claude-local/src/server/test.probe.test.ts › claude sandbox hello probe diagnostics › never copies a credential-bearing stderr failure line into a check or the log
        local(":158 returns bedrock auth info when CLAUDE_CODE_USE_BEDROCK is set in host environment") { t, bench in
            bench.trusted["CLAUDE_CODE_USE_BEDROCK"] = "1"
            let test = bench.test()
            t.expectEqual(test.checks.first { $0.code == "claude_bedrock_auth" }?.level, .info)
            t.expect(!test.has("claude_subscription_mode_possible"))
            t.expect(test.status != .fail)
        },
        local(":186 returns bedrock auth info when CLAUDE_CODE_USE_BEDROCK is set in adapter env") { t, bench in
            let test = bench.test(environment: ["CLAUDE_CODE_USE_BEDROCK": "1"])
            t.expectEqual(test.checks.first { $0.code == "claude_bedrock_auth" }?.level, .info)
            t.expect(!test.has("claude_subscription_mode_possible"))
            t.expect(!bench.read("args").contains("--model"), "on Bedrock a model's own name is not passed")
        },
        // theirs: packages/adapters/claude-local/src/server/test.probe.test.ts › claude sandbox hello probe diagnostics › keeps an auth-required probe marker out of every check
        local(":217 bedrock auth takes precedence over missing ANTHROPIC_API_KEY") { t, bench in
            bench.trusted["CLAUDE_CODE_USE_BEDROCK"] = "1"
            let test = bench.test()
            t.expect(test.has("claude_bedrock_auth"))
            t.expect(!test.has("claude_subscription_mode_possible") && !test.has("claude_anthropic_api_key_overrides_subscription"))
        },
        // theirs: packages/adapters/claude-local/src/server/test.probe.test.ts › claude auth mode hints › reports an intentionally selected managed API account without a subscription warning
        TestCase("test.probe.test.ts :515 reports an intentionally selected managed API account without a subscription warning") { t in
            let check = ClaudeEnvironmentTest.authCheck(role: ["ANTHROPIC_API_KEY": "api-test-key"], host: [:])
            t.expectEqual(check.level, .info)
            t.expectEqual(check.message, "Using the selected Claude API connection.")
            t.expectNil(check.hint)
        },
        // theirs: packages/adapters/claude-local/src/server/test.probe.test.ts › claude auth mode hints › keeps the API-key warning authoritative when both ANTHROPIC_API_KEY and the token are set
        TestCase("test.probe.test.ts :525 keeps the API-key warning authoritative when both ANTHROPIC_API_KEY and the token are set") { t in
            let check = ClaudeEnvironmentTest.authCheck(role: [:], host: ["ANTHROPIC_API_KEY": "k", "CLAUDE_CODE_OAUTH_TOKEN": "o"])
            t.expectEqual(check.code, "claude_anthropic_api_key_overrides_subscription")
            t.expectEqual(ClaudeEnvironmentTest.authCheck(role: [:], host: ["CLAUDE_CODE_OAUTH_TOKEN": "o"]).code, "claude_oauth_token_configured")
            t.expectEqual(ClaudeEnvironmentTest.authCheck(role: [:], host: [:]).code, "claude_subscription_mode_possible")
        },
        // theirs: server/src/services/agent-environment-test-status.test.ts › managed Runner connection test status › passes a managed API-key connection only after provider re-verification
        // theirs: server/src/services/agent-environment-test-status.test.ts › managed Runner connection test status › keeps a rejected API key failed
        TestCase("agent-environment-test-status.test.ts :120, :127 a key is trusted only after the agent answered with it; a refused one stays failed") { t in
            // Theirs re-verifies a managed connection; here the key is the role's and the hello is the verification.
            let bench = Bench()
            defer { bench.remove() }
            bench.fake(stdout: [initLine, hello])
            t.expectEqual(bench.test(environment: ["ANTHROPIC_API_KEY": "fake"]).status, .pass)
            let held = bench.test(environment: ["ANTHROPIC_API_KEY": "fake"], hello: false)
            t.expect(!held.ran && !held.has("claude_hello_probe_passed"), "a key set is no proof")
            bench.fake(stdout: [initLine, failed("Invalid API key · Please run /login")], exit: 1)
            let refused = bench.test(environment: ["ANTHROPIC_API_KEY": "fake"])
            t.expect(refused.has("claude_hello_probe_auth_required") && !refused.has("claude_hello_probe_passed"))
        },
    ]

    static let hardening: [TestCase] = [
        // theirs: packages/adapters/claude-local/src/server/test.probe.test.ts › claude CLI local hello probe hardening › spawns the trusted resolved claude and drops hostile caller env for a local probe
        TestCase("test.probe.test.ts :602 spawns the trusted resolved claude and drops hostile caller env for a local probe") { t in
            let bench = Bench()
            defer { bench.remove() }
            bench.fake(stdout: [initLine, hello])
            bench.trusted["HTTPS_PROXY"] = "http://trusted-proxy:8443"
            // What this process itself holds does not reach the agent either.
            let inherited = ["LAMPBOARD_TEST_INHERITED", "CLAUDE_CODE_ENTRYPOINT", "CLAUDE_CODE_SSE_PORT", "CLAUDE_CODE_SESSION_ID", "ANTHROPIC_MODEL_INHERITED", "LAMPBOARD_RUN_INHERITED", "NPM_CONFIG_INHERITED"]
            for key in inherited { setenv(key, "inherited", 1) }
            defer { for key in inherited { unsetenv(key) } }
            let evil = bench.root + "/evil"
            try? FileManager.default.createDirectory(atPath: evil, withIntermediateDirectories: true)
            bench.install("claude", "echo evil > \"\(bench.root)/evil-ran\"", in: evil)
            let test = bench.test(environment: ["ANTHROPIC_API_KEY": "keep-this-key", "NODE_OPTIONS": "--require /hostile/evil.js", "PATH": evil,
                                                "LD_PRELOAD": "", "HTTP_PROXY": "http://caller-proxy:8080"])
            t.expect(test.has("claude_hello_probe_passed"), bench.text(test))
            t.expectEqual(bench.read("evil-ran"), "", "the role's PATH picks nothing")
            let env = bench.read("env")
            t.expect(env.contains("ANTHROPIC_API_KEY=keep-this-key"))
            t.expect(env.contains("HTTPS_PROXY=http://trusted-proxy:8443"))
            for mark in ["NODE_OPTIONS", "caller-proxy", evil, "=inherited", "CLAUDECODE="] { t.expect(!env.contains(mark), mark) }
            t.expectEqual(bench.read("stdin"), "Respond with hello.")
            t.expectEqual(bench.read("args").split(separator: "\n").map(String.init),
                          TaskRunner.invocation(TaskSpec(id: "x", adapter: .claude, folder: bench.folder, instructions: ""), claude: "").arguments + ["--model", "claude-opus-5"])
        },
        TestCase("the role's model, effort and turns are on the hello's line; permissions are never skipped for it") { t in
            let bench = Bench()
            defer { bench.remove() }
            bench.fake(stdout: [initLine, hello])
            _ = bench.test(effort: "high", maxTurns: 3)
            let words = bench.read("args")
            t.expect(words.contains("--max-turns\n3\n--model\nclaude-opus-5\n--effort\nhigh"), words)
            t.expect(!words.contains("dangerously"))
        },
        // theirs: packages/adapters/claude-local/src/server/test.probe.test.ts › claude CLI local hello probe hardening › warns without executing %s when runtime PATH selects a different executable
        TestCase("test.probe.test.ts :642 warns without executing a model with a floor when the runtime PATH selects a different executable") { t in
            for (model, minimum) in [("claude-fable-5-1", "2.1.251"), ("claude-opus-5-5", "2.1.280"), ("claude-sonnet-5-5", "2.1.284")] {
                let bench = Bench()
                defer { bench.remove() }
                bench.fake(stdout: [initLine, hello], version: "\(minimum) (Claude Code)")
                let test = bench.test(model: model, runtime: { _ in "/another/claude" })
                t.expectEqual(test.status, .warn)
                let check = test.checks.first { $0.code == "claude_cli_version_probe_mismatch" }
                t.expectEqual(check?.level, .warn)
                t.expectEqual(check?.hint, "Ensure the runtime-selected Claude Code is \(minimum) or newer. Execution will verify that exact executable before launch.")
                t.expectEqual(bench.calls, [], "nothing was started")
            }
        },
        // theirs: packages/adapters/claude-local/src/server/test.remote.test.ts › claude CLI model compatibility check › fails before the hello probe for %s below CLI %s
        TestCase("test.remote.test.ts :185 fails before the hello probe for a model below its Claude Code") { t in
            for (model, minimum, found) in [("claude-fable-5-1", "2.1.251", "2.1.247"), ("claude-opus-5-5", "2.1.280", "2.1.279"),
                                            ("claude-sonnet-5-5", "2.1.284", "2.1.283")] {
                let bench = Bench()
                defer { bench.remove() }
                bench.fake(stdout: [initLine, hello], version: "\(found) (Claude Code)")
                let test = bench.test(model: model)
                t.expectEqual(test.status, .fail)
                let check = test.checks.first { $0.code == "claude_cli_version_incompatible" }
                t.expectEqual(check?.level, .error)
                t.expectEqual(check?.message, "\(model) requires Claude Code \(minimum) or newer on the CLI lane.")
                t.expectEqual(check?.detail, "Detected Claude Code \(found).")
                t.expectEqual(bench.calls, ["version"], "the hello is not spent")
            }
        },
        // theirs: packages/adapters/claude-local/src/server/test.probe.test.ts › claude CLI local hello probe hardening › names the local host target on every result
        TestCase("test.probe.test.ts :680 names the local host target on every result") { t in
            let bench = Bench()
            defer { bench.remove() }
            let test = bench.test()
            t.expect(test.checks.first { $0.code == "claude_environment_target" }?.message.contains("this machine") == true)
            t.expect(test.has("claude_command_unresolvable"))
            t.expectEqual(test.status, .fail)
            t.expect(!test.ran)
        },
    ]

    static let machine: [TestCase] = [
        // theirs: packages/adapters/claude-local/src/server/test.probe.test.ts › claude sandbox hello probe diagnostics › classifies an invalid or expired token as adapter_auth_missing without leaking the token
        local(":237 creates a missing working directory when cwd is absolute") { t, bench in
            let folder = bench.root + "/absent/workspace"
            let test = bench.test(folder: folder)
            t.expect(test.has("claude_cwd_valid"))
            t.expect(test.status != .fail)
            var isDirectory: ObjCBool = false
            t.expect(FileManager.default.fileExists(atPath: folder, isDirectory: &isDirectory) && isDirectory.boolValue)
        },
        TestCase("a folder that is relative, a file, the home or the root fails the test and starts nothing") { t in
            let bench = Bench()
            defer { bench.remove() }
            bench.fake(stdout: [initLine, hello])
            bench.write("file", "x")
            for folder in ["work", bench.root + "/file", bench.home, bench.home + "/../home/", "/"] {
                let test = bench.test(folder: folder)
                t.expect(test.has("claude_cwd_invalid"), folder)
                t.expectEqual(test.status, .fail)
            }
            t.expectEqual(bench.calls, [])
        },
        TestCase("--no-hello tests everything and starts nothing that spends") { t in
            let bench = Bench()
            defer { bench.remove() }
            bench.fake(stdout: [initLine, hello])
            let test = bench.test(model: "claude-opus-5-5", hello: false)
            t.expect(!test.ran)
            t.expectEqual(bench.calls, ["version"])
        },
    ] + command + same + found

    /// What the verifier found unguarded (T-L07, T-L08, T-L11, T-L14).
    final class Recorder: TaskProcess, @unchecked Sendable {
        var calls: [(words: [String], deadline: TimeInterval, environment: [String: String?])] = []
        var answer: ([String]) -> TaskProcessOutput
        init(_ answer: @escaping ([String]) -> TaskProcessOutput) { self.answer = answer }
        func run(_ invocation: TaskInvocation, deadline: TimeInterval, line: @escaping (String) -> Bool) throws -> TaskProcessOutput {
            calls.append((invocation.arguments, deadline, invocation.environment))
            return answer(invocation.arguments)
        }
    }

    static let found: [TestCase] = [
        TestCase("the version is asked for twenty seconds and the hello forty-five, opencode's sixty; a version of a --version that failed, or did not end, is no version") { t in
            let bench = Bench()
            defer { bench.remove() }
            for name in ["claude", "codex", "opencode"] { bench.fake(name) }
            func said(_ status: Int32, _ late: Bool) -> (EnvironmentTest, Recorder) {
                let r = Recorder { words in
                    words == ["--version"] ? TaskProcessOutput(status: status, stdout: "2.1.286 (Claude Code)\n", stderr: "", timedOut: late)
                        : TaskProcessOutput(status: 0, stdout: hello + "\n", stderr: "", timedOut: false)
                }
                return (bench.test(model: "claude-opus-5-5", process: r), r)
            }
            let (good, r) = said(0, false)
            t.expectEqual(good.status, .pass)
            t.expectEqual(r.calls.map(\.deadline), [20, 45])
            for (status, late) in [(Int32(1), false), (0, true)] {
                let (bad, calls) = said(status, late)
                t.expectEqual(calls.calls.count, 1, "no hello of a version nobody knows")
                t.expect(!bad.ran && bad.status != .pass, "\(status) \(late): \(bad.checks.map(\.code))")
            }
            let codex = Recorder { words in words == ["--version"] ? TaskProcessOutput(status: 1, stdout: "codex-cli 0.160.0", stderr: "", timedOut: false) : TaskProcessOutput(status: 0, stdout: AgentProbesSuite.codexHello.joined(separator: "\n"), stderr: "", timedOut: false) }
            t.expect(!bench.test(.codex, model: "gpt-6.1-sol", environment: ["OPENAI_API_KEY": "fake"], process: codex).has("codex_cli_version_compatible"))
            t.expectEqual(codex.calls.first?.deadline, 20)
            t.expectEqual(codex.calls.count, 1, "nor a hello of one")
            let plain = Recorder { _ in TaskProcessOutput(status: 0, stdout: AgentProbesSuite.codexHello.joined(separator: "\n"), stderr: "", timedOut: false) }
            _ = bench.test(.codex, model: "", environment: ["OPENAI_API_KEY": "fake"], process: plain)
            t.expectEqual(plain.calls.map(\.deadline), [45])
            let open = Recorder { _ in TaskProcessOutput(status: 0, stdout: "", stderr: "", timedOut: false) }
            _ = bench.test(.opencode, model: "", process: open)
            t.expectEqual(open.calls.map(\.deadline), [20, 60], "\(open.calls.map(\.words))")
            t.expect(open.calls.allSatisfy { $0.environment["CLAUDECODE"] == .some(nil) }, "an agent's own marker is taken from every agent's test")
        },
        TestCase("lampd role test: a warn is exit 3, a fail 1, a pass 0; the team's turns, and a model said for the test, are the hello's; below its floor codex is not asked; a model opencode does not list is said") { t in
            let bench = Bench()
            defer { bench.remove() }
            bench.fake(stdout: [initLine, hello])
            let paths = F.home("role-test-2")
            defer { F.remove(paths) }
            let folder = bench.root + "/core-exec-team"
            try? FileManager.default.copyItem(atPath: TeamSuite.fixtures + "/core-exec-team", toPath: folder)
            try? FileManager.default.createDirectory(atPath: paths.configDirectory, withIntermediateDirectories: true)
            var entry = TeamsConfig.Team(mode: .org, director: "ceo", folder: folder, roles: ["ceo", "cto", "qa"])
            entry.maxTurns = 7
            try? (try? TeamsConfig(projects: ["example": entry]).encoded())?.write(to: URL(fileURLWithPath: paths.teamsFile))
            func run(_ trusted: [String: String]) -> TeamCommand.Output {
                RoleCommand.test(paths: paths, project: "example", role: "qa", hello: true, json: false, probe: RoleProbe(process: LiveTaskProcess(), trusted: trusted))
            }
            t.expectEqual(run(bench.trusted).code, 0)
            let args = bench.read("args").split(separator: "\n").map(String.init)
            t.expectEqual(args.firstIndex(of: "--max-turns").map { args[$0 + 1] }, "7")
            let warn = run(bench.trusted.merging(["ANTHROPIC_API_KEY": "fake"]) { $1 })
            t.expectEqual(warn.code, 3, warn.text); t.expect(warn.text.contains("(claude): warn"), warn.text)
            bench.fake(stdout: [initLine], stderr: "x", exit: 1)
            t.expectEqual(run(bench.trusted).code, 1)
            // The model is said for the test alone (--draft).
            func draft(_ json: String) -> TeamCommand.Output {
                RoleTrial.test(paths: paths, project: "example", role: "qa", data: Data(json.utf8), hello: true, json: false, probe: RoleProbe(process: LiveTaskProcess(), trusted: bench.trusted), unsure: [], caller: .person)
            }
            bench.fake("codex", stdout: AgentProbesSuite.codexHello, version: "codex-cli 0.156.0")
            let before = bench.calls.count
            let floor = draft(#"{"agent":"codex","model":"gpt-6.1-sol","credentials":{"OPENAI_API_KEY":"fake"}}"#)
            t.expect(floor.code == 1 && floor.text.contains("gpt-6.1-sol requires Codex CLI 0.159.0"), floor.text)
            t.expectEqual(Array(bench.calls.dropFirst(before)), ["version"])
            bench.install("opencode", "PATH=/usr/bin:/bin; [ \"$1\" = models ] && echo 'acme/one'; exit 0")
            let model = draft(#"{"agent":"opencode","model":"acme/two"}"#)
            t.expect(model.code == 1 && model.text.contains("the agent was not started") && model.text.contains("Discovered 1 model(s)") && model.text.contains("\n✗ "), model.text)
        },
        TestCase("systemd's quoted values are read as they were: a line break, a tab, a quote and a backslash in them; one that is not quoted is as it stands") { t in
            t.expectEqual(RunSurroundings.parse(#"A=$'one\ntwo'"# + "\n" + #"B=$'x\ty'"# + "\n" + #"C=$'a\\b'"# + "\n" + #"D=$'it\'s'"# + "\n" + #"E=$x'y'"# + "\n" + #"F=a\nb"# + "\n" + "G=$'"),
                          ["A": "one\ntwo", "B": "x\ty", "C": #"a\b"#, "D": "it's", "E": "$x'y'", "F": #"a\nb"#, "G": "$'"])
        },
        TestCase("a role that stands with a hold on it is held, whatever else it is (T-L02)") { t in
            t.expectEqual(RoleGate.answer(RoleStanding(id: "p/r", state: .ready, holds: [.budget], updatedAt: Date())), .held([.budget]))
            t.expectEqual(RoleGate.answer(RoleStanding(id: "p/r", state: .ready, updatedAt: Date())), .go)
        },
    ]

    /// The test is the run's own: what the agent saw of each, compared.
    static let same: [TestCase] = [
        TestCase("the agent sees in a test what it sees in a run: every variable, every word, the folder, the account; on a key, on Bedrock, on a token, behind a proxy") { t in
            for extra in [[:], ["ANTHROPIC_API_KEY": "fake-dummy"], ["CLAUDE_CODE_USE_BEDROCK": "1", "AWS_PROFILE": "work", "AWS_REGION": "eu-west-1"],
                          ["CLAUDE_CODE_OAUTH_TOKEN": "fake-token"], ["HTTPS_PROXY": "http://proxy.example:3128", "NODE_EXTRA_CA_CERTS": "/ca.pem"]] as [[String: String]] {
                let bench = Bench()
                defer { bench.remove() }
                // A run is refused an account's folder that is not there (config_dir_missing).
                let account = bench.root + "/.claude-work"
                try? FileManager.default.createDirectory(atPath: account, withIntermediateDirectories: true)
                bench.fake(stdout: [initLine, hello])
                // The unit's environment, as `task exec` would have it: this process's, whole.
                for (key, value) in extra { setenv(key, value, 1) }
                setenv("CLAUDECODE", "1", 1)
                let path = ProcessInfo.processInfo.environment["PATH"] ?? ""
                setenv("PATH", bench.bin, 1)
                defer { for key in extra.keys { unsetenv(key) }; unsetenv("CLAUDECODE"); setenv("PATH", path, 1) }
                let unit = ProcessInfo.processInfo.environment
                let spec = TaskSpec(id: "t", adapter: .claude, folder: bench.folder, instructions: Probe.prompt, maxTurns: 7, configDir: account)
                _ = TaskRunner.run(spec, process: LiveTaskProcess(), claude: TaskRunner.locateClaude(environment: unit), home: bench.home)
                let run = ["env", "args", "pwd", "stdin"].map { bench.read($0).split(separator: "\n").sorted() }
                t.expect(run[0].contains("CLAUDE_CONFIG_DIR=\(account)"), "the run ran")
                bench.trusted = unit
                // Asked from a shell of its own, with less and with more than the unit has.
                for key in extra.keys { unsetenv(key) }
                setenv("LAMPBOARD_TEST_SHELL", "1", 1)
                defer { unsetenv("LAMPBOARD_TEST_SHELL") }
                for name in ["env", "args", "pwd", "stdin"] { try? FileManager.default.removeItem(atPath: bench.root + "/" + name) }
                let test = bench.test(model: "", environment: ["CLAUDE_CONFIG_DIR": account], maxTurns: 7)
                t.expect(test.ran, bench.text(test))
                let tested = ["env", "args", "pwd", "stdin"].map { bench.read($0).split(separator: "\n").sorted() }
                // Each process has a mark of its own, and has one.
                func unmarked(_ lines: [Substring]) -> [Substring] { lines.filter { !$0.hasPrefix(RunEnvironment.mark + "=") } }
                t.expectEqual([run[0].count, tested[0].count], [unmarked(run[0]).count + 1, unmarked(tested[0]).count + 1], "marked")
                t.expectEqual(unmarked(tested[0]), unmarked(run[0]), "the environment, with \(extra.keys.sorted())")
                t.expectEqual(tested[1], run[1], "the words")
                t.expectEqual(tested[2], run[2], "the folder")
                t.expectEqual(tested[3], run[3], "the input")
                // And what is said is what it was given.
                let given = bench.read("env")
                for (code, key) in [("claude_bedrock_auth", "CLAUDE_CODE_USE_BEDROCK"), ("claude_anthropic_api_key_overrides_subscription", "ANTHROPIC_API_KEY"),
                                    ("claude_oauth_token_configured", "CLAUDE_CODE_OAUTH_TOKEN")] {
                    t.expectEqual(test.has(code), given.contains("\n\(key)=") || given.hasPrefix("\(key)="), "\(code) is said when it is so")
                }
            }
        },
        TestCase("a key the role empties is not given, and not said") { t in
            let bench = Bench()
            defer { bench.remove() }
            bench.fake(stdout: [initLine, hello])
            bench.trusted["ANTHROPIC_API_KEY"] = "fake-host"
            let test = bench.test(environment: ["ANTHROPIC_API_KEY": ""])
            t.expect(!bench.read("env").contains("ANTHROPIC_API_KEY"))
            t.expect(test.has("claude_subscription_mode_possible"))
        },
        TestCase("the director runs by the adapter teams.json names: its own command is looked for, not Claude Code") { t in
            let paths = F.home("role-command")
            defer { F.remove(paths) }
            try? FileManager.default.createDirectory(atPath: paths.configDirectory, withIntermediateDirectories: true)
            var entry = TeamsConfig.Team(mode: .org, director: "ceo", folder: TeamSuite.fixtures + "/core-exec-team", roles: ["ceo", "cto", "qa"])
            entry.adapter = .command
            entry.command = "/opt/mine/run"
            try? (try? TeamsConfig(projects: ["core-exec-team": entry]).encoded())?.write(to: URL(fileURLWithPath: paths.teamsFile))
            func config(_ role: String) -> ProbeConfig? {
                if case .success(let found) = RoleCommand.config(paths: paths, project: "core-exec-team", role: role) { return found.config }
                return nil
            }
            t.expectEqual(config("ceo")?.agent, .command)
            t.expectEqual(config("ceo")?.command, "/opt/mine/run")
            t.expectEqual(config("qa")?.agent, .claude)
        },
        TestCase("a run's surroundings: the manager's environment, the executor's own over it, from the service and not from the shell that asks; what is missing is said") { t in
            let manager = ["PATH": "/manager", "ANTHROPIC_API_KEY": "fake", "LANG": "C"], service = ["PATH": "/service", "HOME": "/h", "OTHER": "x"]
            let whole = RunSurroundings.of(manager: manager, service: service, shell: ["PATH": "/shell", "HOME": "/elsewhere", "CLAUDE_CODE_USE_BEDROCK": "1"])
            t.expectEqual(whole.environment, ["PATH": "/service", "HOME": "/h", "LANG": "C", "ANTHROPIC_API_KEY": "fake"])
            t.expectEqual(whole.unsure, [])
            let bare = RunSurroundings.of(manager: nil, service: nil, shell: ["PATH": "/shell", "ANTHROPIC_API_KEY": "fake"])
            t.expectEqual(bare.environment, ["PATH": "/shell"], "a shell's key is not a run's")
            t.expectEqual(bare.unsure.count, 2)
            t.expectEqual(RunSurroundings.parse("A=1\nB=$'two words\\'s'\nC=a=b\nnothing\nD=\n"), ["A": "1", "B": "two words's", "C": "a=b", "D": ""])
        },
    ]

    /// The person's gesture: `lampd role test`, from teams.json to the fake agent.
    static let command: [TestCase] = [
        TestCase("lampd role test: the registered role's own agent, account and folder; STOP holds it; a role that is not there is said") { t in
            let bench = Bench()
            defer { bench.remove() }
            bench.fake(stdout: [initLine, hello])
            let paths = F.home("role-test")
            defer { F.remove(paths) }
            let folder = bench.root + "/core-exec-team"
            try? FileManager.default.copyItem(atPath: TeamSuite.fixtures + "/core-exec-team", toPath: folder)
            try? FileManager.default.createDirectory(atPath: paths.configDirectory, withIntermediateDirectories: true)
            var entry = TeamsConfig.Team(mode: .org, director: "ceo", folder: folder)
            entry.configDir = "/home/dev/.claude-work"
            try? (try? TeamsConfig(projects: ["example": entry]).encoded())?.write(to: URL(fileURLWithPath: paths.teamsFile))
            let probe = RoleProbe(process: LiveTaskProcess(), trusted: bench.trusted)
            func run(_ role: String?, hello: Bool = true, json: Bool = false) -> TeamCommand.Output {
                RoleCommand.test(paths: paths, project: "example", role: role, hello: hello, json: json, probe: probe)
            }
            let passed = run(nil)
            t.expectEqual(passed.code, 0, passed.text)
            t.expect(passed.text.hasPrefix("example/ceo (claude): pass"), passed.text)
            t.expect(bench.read("env").contains("CLAUDE_CONFIG_DIR=/home/dev/.claude-work"), "the team's account")
            t.expect(bench.read("pwd").hasSuffix("/core-exec-team\n"), bench.read("pwd"))
            t.expectEqual(run("qa").code, 0)
            let unsure = RoleCommand.test(paths: paths, project: "example", role: nil, hello: true, json: false, probe: probe, unsure: ["the environment could not be read"])
            t.expectEqual(unsure.code, 3, "something to be looked at")
            t.expect(unsure.text.contains("! the environment could not be read"), unsure.text)
            t.expectEqual(run("nobody").code, 2)
            let wire = (try? JSONSerialization.jsonObject(with: Data(run("qa", json: true).text.utf8))) as? [String: Any]
            t.expectEqual(wire?["status"] as? String, "pass")
            let before = bench.calls.count
            try? RegistroSwitches(paths: paths).setStopped(project: "example", true)
            t.expectEqual(run("qa").code, 3)
            t.expectEqual(bench.calls.count, before, "STOP: nothing started")
            t.expectEqual(run("qa", hello: false).code, 0, "what spends nothing is still tested")
        },
    ]
}

#if canImport(Glibc)
import Glibc
#elseif canImport(Darwin)
import Darwin
#endif

extension Assertions {
    /// A condition whose line says it all.
    func expect(_ condition: Bool, file: StaticString = #filePath, line: UInt = #line) {
        expect(condition, "expected true", file: file, line: line)
    }
}
