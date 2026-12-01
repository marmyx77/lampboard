import Foundation
@testable import LampBoardCore
@testable import LampDKit
import TestKit

/// T-L10: Gemini CLI run for real as a process (a script), and its environment test. Cases named
/// by Paperclip's file and line at dadbc495 (server/src/__tests__/gemini-local-execute.test.ts,
/// gemini-local-adapter-environment.test.ts).
enum GeminiAgentSuite {

    static let session = "3f0c1c5e-0000-4000-8000-000000000001"
    static let fresh = "3f0c1c5e-0000-4000-8000-000000000002"

    static func passes(_ text: String = "Done.", _ id: String = session) -> String {
        [#"{"type":"init","session_id":"\#(id)","model":"auto-gemini-3"}"#, #"{"type":"message","role":"assistant","content":"\#(text)","delta":true}"#,
         #"{"type":"result","status":"success","stats":{"total_tokens":20,"input_tokens":12,"output_tokens":4,"cached":2}}"#].map(FakeClaude.say).joined(separator: "\n")
    }

    /// A folder with `bin/gemini` and a work folder in it.
    static func folder(_ body: String) -> String {
        let path = NSTemporaryDirectory() + "fake-gemini-\(UUID().uuidString)"
        for sub in ["/work", "/bin"] { try? FileManager.default.createDirectory(atPath: path + sub, withIntermediateDirectories: true) }
        let script = "for a in \"$@\"; do printf '%s\\n' \"$a\"; done > '\(path)/args'\necho \"$*\" >> '\(path)/calls'\nenv | sort > '\(path)/env'\npwd > '\(path)/pwd'\n"
        _ = TaskRunnerSuite.script(in: path + "/bin", "gemini", script + body)
        return path
    }

    static func run(_ folder: String, session: String? = nil, change: (inout TaskSpec) -> Void = { _ in }) -> TaskResult {
        var spec = TaskSpec(id: "t1", adapter: .gemini, folder: folder + "/work", instructions: "Write it.", session: session)
        change(&spec)
        return TaskRunner.run(spec, process: LiveTaskProcess(), claude: nil, home: "/home/dev", deadline: 20, limits: RunLimits(grace: 1, terminalGrace: 0.3),
                              environment: ["PATH": folder + "/bin:/usr/bin:/bin", "HOME": folder + "/home", "TERM": "dumb", "NO_COLOR": "1"])
    }

    static let suite = TestSuite("lampd: Gemini CLI, run", [
        // theirs: server/src/__tests__/gemini-local-execute.test.ts › gemini execute › passes prompt via --prompt and injects paperclip env vars
        // theirs: server/src/__tests__/gemini-local-execute.test.ts › gemini execute › always passes --approval-mode yolo
        TestCase("gemini-local-execute.test.ts:142, :225 the prompt as its last word, the role's text before it, edits accepted (changed: never yolo by default), no sandbox, a headless terminal") { t in
            let f = folder(passes())
            defer { try? FileManager.default.removeItem(atPath: f) }
            let r = run(f) { $0.appendSystemPrompt = "You are QA."; $0.model = "gemini-2.5-pro" }
            t.expectEqual([r.outcome.rawValue, r.text, r.session ?? "", r.adapter.rawValue], ["pass", "Done.", session, "gemini"], r.failure?.detail ?? "")
            t.expectEqual(FakeCodex.args(f), ["--output-format", "stream-json", "--model", "gemini-2.5-pro", "--approval-mode", "auto_edit", "--sandbox=none",
                                              "--prompt", "You are QA.", "Write it."], "a line each, the empty one left out")
            t.expectEqual(FakeCodex.read(f, "pwd"), f + "/work\n")
            let env = FakeCodex.read(f, "env").split(separator: "\n").map(String.init)
            t.expect(env.contains("NO_BROWSER=1") && env.contains("TERM=xterm-256color") && env.contains("COLORTERM=truecolor"), env.joined(separator: " "))
            t.expect(!env.contains { $0.hasPrefix("NO_COLOR=") }, "its colours are not taken away")
            t.expectEqual(r.tokens, TaskTokens(input: 10, cacheRead: 2, output: 8, calls: 1))
            t.expectEqual(r.run?.billing, RunBilling(provider: "google", biller: "google", kind: .subscription))
            t.expectEqual(r.run?.invocation?.arguments.last, "<prompt>", "the prompt's text is not kept")
            t.expectEqual(r.run?.invocation?.promptCharacters, "You are QA.\n\nWrite it.".count)
        },
        TestCase("a session it named is resumed by it; one it cannot go on from is started once more, fresh, the same task whole") { t in
            let f = folder("""
                case "$*" in *--resume*) echo "Error resuming session: unknown session '\(session)'" >&2; exit 1;; esac
                \(passes("Done again.", fresh))
                """)
            defer { try? FileManager.default.removeItem(atPath: f) }
            let r = run(f, session: session)
            t.expectEqual(FakeCodex.read(f, "calls").split(separator: "\n").filter { $0.hasPrefix("--output-format") }.count, 2)
            t.expectEqual([r.outcome.rawValue, r.session ?? "", r.run?.replacedSession ?? ""], ["pass", fresh, session])
            t.expect(!FakeCodex.args(f).contains("--resume"))
            let words = FakeCodex.args(f).joined(separator: "|")
            t.expect(words.hasSuffix("--prompt|Your previous conversation could not be gone on from: it does not exist any more. This is a fresh one, and you remember nothing of it.|Write it."), words)
        },
        // theirs: server/src/__tests__/gemini-local-execute.test.ts › gemini execute › normalizes Gemini exit code 53 as max-turn exhaustion
        TestCase("gemini-local-execute.test.ts:317 exit 53 is its turns spent; a sign-in it wants is said; no gemini, nothing started") { t in
            let f = folder("exit 53")
            defer { try? FileManager.default.removeItem(atPath: f) }
            t.expectEqual(run(f).failure?.code, .maxTurns)
            _ = TaskRunnerSuite.script(in: f + "/bin", "gemini", "echo 'Error authenticating: Manual authorization is required but the current session is non-interactive.' >&2; exit 41")
            t.expectEqual(run(f).failure?.code, .loginRequired)
            let spec = TaskSpec(id: "t1", adapter: .gemini, folder: f + "/work", instructions: "x")
            let none = TaskRunner.run(spec, process: LiveTaskProcess(), claude: nil, home: "/home/dev", environment: ["PATH": "/nowhere", "HOME": "/nowhere"])
            t.expectEqual(none.failure?.detail, "the run could not start: no gemini on this machine")
            t.expectEqual(GeminiInvocation.billing(["GEMINI_API_KEY": "fake"]).kind, .api)
        },
    ])

    final class Seen: TaskProcess, @unchecked Sendable {
        var tool = "", args: [String] = []
        func run(_ invocation: TaskInvocation, deadline: TimeInterval, line: @escaping (String) -> Bool) throws -> TaskProcessOutput {
            (tool, args) = (invocation.tool, invocation.arguments)
            return TaskProcessOutput(status: 0, stdout: "", stderr: "")
        }
    }

    static let granted = TestSuite("lampd: Gemini CLI's run, as its role was granted", [
        TestCase("the person's grant, said in Gemini's words: yolo only with skip; edits with edits; its own asking for the rest; confined by bubblewrap, failing closed; never Claude Code's words") { t in
            let home = NSTemporaryDirectory() + "gemini-grant-\(UUID().uuidString)"
            defer { try? FileManager.default.removeItem(atPath: home) }
            let call = AgentCall(spec: TaskSpec(id: "g", adapter: .gemini, folder: home + "/work", instructions: "x"), process: LiveTaskProcess(), environment: ["HOME": home])
            let invocation = GeminiAgent.invocation(call, gemini: home + "/bin/gemini")
            func run(_ grant: RunGrant) -> Seen {
                let seen = Seen()
                _ = try? GrantedProcess(inner: seen, grant: grant, home: home, privateFolder: home + "/private", bwrap: { "/usr/bin/bwrap" }).run(invocation, deadline: 5) { _ in false }
                return seen
            }
            func mode(_ s: Seen) -> String? { s.args.firstIndex(of: "--approval-mode").map { s.args[$0 + 1] } }
            t.expectEqual(mode(run(RunGrant(permissions: .skip))), "yolo")
            t.expectEqual(mode(run(RunGrant(permissions: .edits))), "auto_edit")
            t.expectEqual(mode(run(RunGrant(permissions: .plan))), "default")
            t.expectEqual(mode(run(RunGrant(permissions: .list, tools: ["Read"]))), "default")
            // Confined by bubblewrap, as every agent: its account writable, what decides what it may do read only.
            try? FileManager.default.createDirectory(atPath: home + "/.gemini", withIntermediateDirectories: true)
            _ = FileManager.default.createFile(atPath: home + "/.gemini/settings.json", contents: Data("{}".utf8))
            let confined = run(RunGrant(permissions: .edits, confine: .folder))
            let words = confined.args.joined(separator: " ")
            t.expectEqual(confined.tool, "/usr/bin/bwrap")
            t.expect(words.contains("--bind \(home)/.gemini \(home)/.gemini") && words.contains("--ro-bind \(home)/.gemini/settings.json \(home)/.gemini/settings.json"), words)
            t.expect(words.contains("-- \(home)/bin/gemini --output-format stream-json --approval-mode auto_edit"), words)
            t.expect(!confined.args.contains("--sandbox"), "never Gemini's own sandbox")
            for s in [run(RunGrant(permissions: .skip)), run(RunGrant(permissions: .edits))] {
                t.expect(!s.args.contains { $0.hasPrefix("--permission-mode") || $0 == "--dangerously-skip-permissions" || $0 == "--allowedTools" }, "Claude Code's words: \(s.args)")
            }
            // Fail closed: what cannot be confined is not started, never started unconfined.
            let none = Seen()
            var refused: Error?
            do { _ = try GrantedProcess(inner: none, grant: RunGrant(confine: .folder), home: home, privateFolder: home + "/private", bwrap: { nil }).run(invocation, deadline: 5) { _ in false } }
            catch { refused = error }
            t.expect(refused != nil && none.tool.isEmpty, "no bubblewrap: not started (\(String(describing: refused)))")
            var astray = invocation
            astray.directory = "work"
            refused = nil
            do { _ = try GrantedProcess(inner: none, grant: RunGrant(confine: .folder), home: home, privateFolder: home + "/private", bwrap: { "/usr/bin/bwrap" }).run(astray, deadline: 5) { _ in false } }
            catch { refused = error }
            t.expect(refused != nil && none.tool.isEmpty, "a profile that cannot be made: not started")
            let bare = Seen()
            _ = try? bare.run(invocation, deadline: 5) { _ in false }
            t.expectEqual(mode(bare), "auto_edit", "with no grant: edits, never yolo")
        },
    ])

    typealias Bench = RoleProbeSuite.Bench

    static func bench(_ name: String, _ body: @escaping (Assertions, Bench) -> Void) -> TestCase {
        TestCase(name) { t in
            let bench = Bench()
            defer { bench.remove() }
            body(t, bench)
        }
    }

    static let hello = [#"{"type":"init","session_id":"s"}"#, #"{"type":"message","role":"assistant","content":"hello","delta":true}"#, #"{"type":"result","status":"success"}"#]

    static let probe = TestSuite("lampd: Gemini CLI's environment tested", [
        // theirs: server/src/__tests__/gemini-local-adapter-environment.test.ts › gemini_local environment diagnostics › creates a missing working directory when cwd is absolute
        bench("gemini-local-adapter-environment.test.ts:45 creates a missing working directory when cwd is absolute") { t, b in
            b.fake("gemini", stdout: hello)
            let test = b.test(.gemini, model: "", folder: b.root + "/absent/workspace")
            t.expect(test.has("gemini_cwd_valid") && test.has("gemini_command_resolvable"), b.text(test))
            t.expect(FileManager.default.fileExists(atPath: b.root + "/absent/workspace"))
            t.expect(!test.checks.contains { $0.level == .error })
        },
        // theirs: server/src/__tests__/gemini-local-adapter-environment.test.ts › gemini_local environment diagnostics › passes model and default yolo flags to the hello probe
        bench("gemini-local-adapter-environment.test.ts:71 the model and the prompt reach the hello; here it asks with Gemini's own approvals (changed: not yolo)") { t, b in
            b.fake("gemini", stdout: hello)
            let test = b.test(.gemini, model: "gemini-2.5-pro", environment: ["GEMINI_API_KEY": "test-key"])
            t.expectEqual(test.status, .pass, b.text(test))
            t.expect(test.has("gemini_hello_probe_passed") && test.has("gemini_api_key_present") && test.ran)
            t.expectEqual(b.read("args"), "--output-format\nstream-json\n--model\ngemini-2.5-pro\n--approval-mode\ndefault\n--sandbox=none\n--prompt\nRespond with hello.\n")
            t.expect(b.read("env").contains("NO_BROWSER=1"))
            t.expect(!b.text(test).contains("test-key"), "a key is never said")
        },
        // theirs: server/src/__tests__/gemini-local-adapter-environment.test.ts › gemini_local environment diagnostics › classifies quota exhaustion as a quota warning instead of a generic failure
        bench("gemini-local-adapter-environment.test.ts:108 classifies quota exhaustion as a quota warning instead of a generic failure") { t, b in
            b.fake("gemini", stderr: "429 RESOURCE_EXHAUSTED: You exceeded your current quota and billing details.", exit: 1)
            let test = b.test(.gemini, model: "", environment: ["GEMINI_API_KEY": "test-key"])
            t.expectEqual(test.status, .warn)
            t.expect(test.has("gemini_hello_probe_quota_exhausted"))
        },
        bench("signed out is a warning that says what to do; with --no-hello nothing is started; not installed fails before") { t, b in
            b.fake("gemini", stderr: "Please set an Auth method in your settings.json or specify one of: GEMINI_API_KEY. Error: authentication required", exit: 41)
            let out = b.test(.gemini, model: "")
            t.expect(out.has("gemini_hello_probe_auth_required") && out.has("gemini_api_key_missing"), b.text(out))
            t.expectEqual(out.status, .warn)
            try? FileManager.default.removeItem(atPath: b.root + "/calls")
            t.expect(!b.test(.gemini, model: "", hello: false).ran)
            t.expectEqual(b.calls, [])
            try? FileManager.default.removeItem(atPath: b.bin + "/gemini")
            t.expect(b.test(.gemini, model: "").has("gemini_command_unresolvable"))
        },
    ])
}
