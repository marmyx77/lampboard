import Foundation
@testable import LampBoardCore
import TestKit

/// Codex's command line (E-C1), its stream (E-C2) and its errors (E-C3, E-C4). The cases are
/// Paperclip's at dadbc495 (packages/adapters/codex-local/src/server/codex-args.test.ts and
/// parse.test.ts, server/src/__tests__/codex-local-adapter.test.ts), named in each. What they
/// expect of a run with no sandbox by default is here a run with one: it is one person's own
/// machine, and nothing confines it but the sandbox.
enum CodexRunSuite {

    static let sandbox = ["-c", #"sandbox_mode="workspace-write""#, "-c", "sandbox_workspace_write.network_access=true"]
    static let bypass = "--dangerously-bypass-approvals-and-sandbox"

    static func args(_ i: CodexInvocation) -> [String] { i.arguments }

    static func line(_ object: [String: Any]) -> String {
        String(decoding: (try? JSONSerialization.data(withJSONObject: object, options: [.sortedKeys])) ?? Data(), as: UTF8.self)
    }
    static let thread = line(["type": "thread.started", "thread_id": "thread_123"])
    static func message(_ text: String) -> String { line(["type": "item.completed", "item": ["type": "agent_message", "text": text]]) }
    static let completed = line(["type": "turn.completed", "usage": ["input_tokens": 10, "cached_input_tokens": 2, "output_tokens": 4]])
    static func failed(_ why: String) -> String { line(["type": "turn.failed", "error": ["message": why]]) }
    static func read(_ lines: String...) -> CodexStreamReader { CodexStreamReader.read(lines.joined(separator: "\n")) }

    static let suite = TestSuite("Codex: its command line, its stream, its errors", invocation + stream + errors)

    static let invocation = [
        // theirs: packages/adapters/codex-local/src/server/codex-args.test.ts › buildCodexExecArgs › keeps the browser policy and exact execution arguments consistent for $config
        // theirs: packages/adapters/codex-local/src/server/codex-args.test.ts › buildCodexExecArgs › preserves explicit sandbox/profile arguments %j
        TestCase("codex-args.test.ts:6 the sandbox by its words and its settings; :267 explicit words kept, none added") { t in
            typealias M = CodexInvocation
            t.expectEqual(args(M.make(extra: ["--sandbox", "read-only"])), ["exec", "--json", "--sandbox", "read-only", "-"])
            t.expectEqual(args(M.make(extra: ["-c", "approval_policy=on-request"])), ["exec", "--json"] + sandbox + ["-c", "approval_policy=on-request", "-"])
            t.expectEqual(args(M.make(extra: ["--profile", "restricted"])), ["exec", "--json", "--profile", "restricted", "-"])
            t.expectEqual(args(M.make(extra: ["--color", "never"])), ["exec", "--json"] + sandbox + ["--color", "never", "-"], "theirs leaves it out; here it is on")
            t.expectEqual(args(M.make(bypass: true, extra: ["--sandbox", "read-only"])), ["exec", "--json", bypass, "--sandbox", "read-only", "-"])
            t.expectEqual(args(M.make(bypass: false, extra: ["--color", "never"])), ["exec", "--json"] + sandbox + ["--color", "never", "-"])
            for extra in [["--sandbox", "read-only"], ["--sandbox=read-only"], ["-s", "read-only"], ["-sread-only"], ["-prestricted"], ["-c=sandbox_mode=read-only"],
                          ["-c", #"sandbox_mode="read-only""#], ["--config=sandbox_mode=read-only"], ["--profile", "restricted"], ["-p", "restricted"],
                          ["--full-auto"], [bypass]] {
                t.expectEqual(args(M.make(extra: extra)), ["exec", "--json"] + extra + ["-"], "\(extra)")
            }
            t.expectEqual(args(M.make(extra: ["-c", "xsandbox_mode=1"])).contains(sandbox[1]), true, "another key is not the sandbox's")
        },
        // theirs: packages/adapters/codex-local/src/server/codex-args.test.ts › buildCodexExecArgs › defaults direct and resumed launches to full bypass (%s)
        // theirs: packages/adapters/codex-local/src/server/codex-args.test.ts › buildCodexExecArgs › makes legacy settings operable for session %s
        // theirs: packages/adapters/codex-local/src/server/codex-args.test.ts › buildCodexExecArgs › preserves the existing explicit bypass configuration
        TestCase("codex-args.test.ts:20, :256, :291 a first run and a resumed one have the same sandbox, left out only when asked") { t in
            for session in [nil, "existing-session"] {
                let plain = args(CodexInvocation.make(resume: session)), asked = args(CodexInvocation.make(bypass: true, resume: session))
                t.expect(!plain.contains(bypass) && plain.contains(sandbox[1]), "\(plain)")
                t.expect(asked.contains(bypass) && !asked.contains(sandbox[1]), "\(asked)")
                t.expectEqual(Array(plain.suffix(3)), session.map { ["resume", $0, "-"] } ?? Array(plain.suffix(3)))
            }
            t.expectEqual(args(CodexInvocation.make(bypass: true)), ["exec", "--json", bypass, "-"])
            let legacy = args(CodexInvocation.make(bypass: false, extra: ["-c", "sandbox_workspace_write.network_access=true"], resume: "existing-session"))
            t.expect(legacy.contains(sandbox[1]) && legacy.contains(sandbox[3]) && !legacy.contains(bypass))
            t.expectEqual(Array(legacy.suffix(3)), ["resume", "existing-session", "-"])
        },
        // theirs: packages/adapters/codex-local/src/server/codex-args.test.ts › buildCodexExecArgs › forwards %s, its supported reasoning effort, and fast mode
        // theirs: packages/adapters/codex-local/src/server/codex-args.test.ts › buildCodexExecArgs › rewrites the legacy bare gpt-5.6 alias to gpt-5.6-sol and applies fast mode
        // theirs: packages/adapters/codex-local/src/server/codex-args.test.ts › buildCodexExecArgs › enables Codex fast mode overrides for GPT-5.4
        // theirs: packages/adapters/codex-local/src/server/codex-args.test.ts › buildCodexExecArgs › enables Codex fast mode overrides for GPT-5.5
        // theirs: packages/adapters/codex-local/src/server/codex-args.test.ts › buildCodexExecArgs › enables Codex fast mode overrides for manual models
        // theirs: packages/adapters/codex-local/src/server/codex-args.test.ts › buildCodexExecArgs › enables Codex fast mode overrides when model is omitted (CLI default)
        // theirs: packages/adapters/codex-local/src/server/codex-args.test.ts › buildCodexExecArgs › ignores fast mode for known unsupported models
        // theirs: packages/adapters/codex-local/src/server/codex-args.test.ts › buildCodexExecArgs › ignores fast mode for gpt-5.4-mini
        TestCase("codex-args.test.ts:27, :53, :66, :91, :114, :137, :157, :178 the model, its effort, the fast mode where there is one") { t in
            for (model, effort) in [("gpt-6-astra", "ultra"), ("gpt-6.1-sol", "ultra"), ("gpt-6-sol", "ultra"), ("gpt-6-luna", "max"), ("gpt-5.6-sol", "ultra"),
                                    ("gpt-5.6-terra", "ultra"), ("gpt-5.6-luna", "max")] {
                let made = CodexInvocation.make(model: model, effort: effort, fast: true, bypass: true)
                t.expectEqual(made.model, model)
                t.expect(made.fastApplied && made.notes.isEmpty, model)
                t.expectEqual(made.arguments, ["exec", "--json", bypass, "--model", model, "-c", "model_reasoning_effort=\"\(effort)\"",
                                               "-c", #"service_tier="fast""#, "-c", "features.fast_mode=true", "-"])
            }
            let alias = CodexInvocation.make(model: "gpt-5.6", fast: true, bypass: true)
            t.expectEqual(alias.model, "gpt-5.6-sol")
            t.expect(alias.arguments.contains("gpt-5.6-sol") && !alias.arguments.contains("gpt-5.6") && alias.fastApplied)
            t.expectEqual(CodexInvocation.make(model: "gpt-5.4", search: true, fast: true, bypass: true).arguments,
                          ["--search", "exec", "--json", bypass, "--model", "gpt-5.4", "-c", #"service_tier="fast""#, "-c", "features.fast_mode=true", "-"])
            for model in ["gpt-5.5", "future-codex-model"] {
                t.expectEqual(CodexInvocation.make(model: model, fast: true, bypass: true).arguments,
                              ["exec", "--json", bypass, "--model", model, "-c", #"service_tier="fast""#, "-c", "features.fast_mode=true", "-"], model)
            }
            t.expectEqual(CodexInvocation.make(fast: true, bypass: true).arguments,
                          ["exec", "--json", bypass, "-c", #"service_tier="fast""#, "-c", "features.fast_mode=true", "-"], "no model is Codex's own choice")
            for model in ["gpt-5", "gpt-5.4-mini"] {
                let made = CodexInvocation.make(model: model, fast: true, bypass: true)
                t.expect(!made.fastApplied, model)
                t.expect(made.notes.first?.contains("only supported on gpt-6.2-sol, gpt-6.2-astra, gpt-6-astra, gpt-6.1-sol, gpt-6-sol, gpt-6-luna, gpt-5.6-sol, "
                                                    + "gpt-5.6-terra, gpt-5.6-luna, gpt-5.5, gpt-5.4 or manually configured model IDs") == true, "\(made.notes)")
                t.expectEqual(made.arguments, ["exec", "--json", bypass, "--model", model, "-"])
            }
            t.expect(CodexInvocation.make(model: "gpt-5").notes.isEmpty, "not asked, not said")
            t.expectEqual(CodexInvocation.make(effort: #"a"b\c"#, bypass: true).arguments[4], #"model_reasoning_effort="a\"b\\c""#, "one string, whatever is in it")
        },
        // theirs: packages/adapters/codex-local/src/server/codex-args.test.ts › buildCodexExecArgs › adds --skip-git-repo-check when requested
        // theirs: packages/adapters/codex-local/src/server/codex-args.test.ts › buildCodexExecArgs › does not add a second --skip-git-repo-check when extraArgs already carry it
        // theirs: packages/adapters/codex-local/src/server/codex-args.test.ts › buildCodexExecArgs › does not add a second --skip-git-repo-check when the legacy args field carries it
        // theirs: packages/adapters/codex-local/src/server/codex-args.test.ts › buildCodexExecArgs › keeps the operator's --skip-git-repo-check when the sandbox injection is not requested
        TestCase("codex-args.test.ts:196, :215, :236, :248 --skip-git-repo-check outside a repository, never twice") { t in
            t.expectEqual(CodexInvocation.make(model: "gpt-5.5", bypass: true, insideRepository: false).arguments,
                          ["exec", "--json", "--skip-git-repo-check", bypass, "--model", "gpt-5.5", "-"])
            t.expectEqual(CodexInvocation.make(model: "gpt-5.5", bypass: true, extra: ["--skip-git-repo-check"], insideRepository: false).arguments,
                          ["exec", "--json", bypass, "--model", "gpt-5.5", "--skip-git-repo-check", "-"])
            t.expectEqual(CodexInvocation.make(extra: ["--skip-git-repo-check"]).arguments.filter { $0 == "--skip-git-repo-check" }.count, 1, "the person's own copy stays")
            t.expect(!CodexInvocation.make().arguments.contains("--skip-git-repo-check"), "inside one it is not said")
        },
        // theirs: packages/adapters/codex-local/src/server/codex-args.test.ts › buildCodexExecArgs › preserves an explicit network denial after defaults
        // theirs: packages/adapters/codex-local/src/server/codex-args.test.ts › buildCodexExecArgs › honors a disabled execution-target network policy even with an agent override
        TestCase("codex-args.test.ts:280, :286 a network that is denied stays denied, whatever the extra words say") { t in
            let own = CodexInvocation.make(extra: ["-c", "sandbox_workspace_write.network_access=false"]).arguments
            // Read without forcing: a line with no sandbox in it is a red, never a crash that hides every other case.
            t.expect((own.lastIndex(of: "sandbox_workspace_write.network_access=false") ?? -1) > (own.firstIndex(of: sandbox[3]) ?? Int.max),
                     "the denied network after the sandbox's own: \(own)")
            let denied = CodexInvocation.make(network: false, extra: ["-c", "sandbox_workspace_write.network_access=true"]).arguments
            t.expectEqual(Array(denied.suffix(3)), ["-c", "sandbox_workspace_write.network_access=false", "-"])
            t.expectEqual(denied[5], "sandbox_workspace_write.network_access=false", "and is in the sandbox's own words")
        },
        TestCase("codex-shell-environment.ts: its shell is given names, never a value, and no secret but the run's own token") { t in
            let environment = ["PATH": "/bin", "OPENAI_API_KEY": "fake-a", "codex_api_key": "fake-b", "GITHUB_TOKEN": "fake-c", "MY_SECRET": "fake-d", "PROJECT": "shop",
                               "LAMPBOARD_RUN_TOKEN": "fake-e", "bad-name": "x", "SSH_KEY_PATH": "fake-f"]
            let spec = TaskSpec(id: "t", adapter: .codex, folder: "/w", instructions: "x")
            let words = CodexInvocation.of(spec, environment: environment, insideRepository: true).arguments
            t.expectEqual(Array(words.prefix(6)), ["-c", "features.shell_snapshot=false", "-c", #"shell_environment_policy.inherit="all""#,
                                                   "-c", "shell_environment_policy.ignore_default_excludes=true"])
            t.expectEqual(words[6], "-c")
            t.expectEqual(words[7], "shell_environment_policy.include_only=[\"CODEX_HOME\",\"CURL_CA_BUNDLE\",\"DENO_CERT\",\"GIT_SSL_CAINFO\",\"HOME\",\"LAMPBOARD_RUN_ID\",\"LAMPBOARD_RUN_MARK\","
                          + "\"LAMPBOARD_RUN_PROJECT\",\"LAMPBOARD_RUN_ROLE\",\"LAMPBOARD_RUN_TOKEN\",\"LAMPBOARD_SKILL\",\"LANG\",\"LANGUAGE\",\"LC_ALL\",\"LC_CTYPE\",\"NODE_EXTRA_CA_CERTS\",\"PATH\","
                          + "\"PROJECT\",\"REQUESTS_CA_BUNDLE\",\"SSL_CERT_DIR\",\"SSL_CERT_FILE\",\"TEMP\",\"TMP\",\"TMPDIR\",\"TZ\"]")
            t.expect(!words.joined(separator: " ").contains("fake-"), "no value")
            t.expectEqual(Array(words.dropFirst(8)), ["exec", "--json"] + sandbox + ["-"])
        },
        TestCase("the list of what a spec carries is closed: no word of its own reaches the command line, however it is spelt (verify2, V/ld.sh: 7 of 9 got out)") { t in
            let spec = { (settings: [String: Engine.JSON]) in TaskSpec(id: "t", adapter: .codex, folder: "/w", instructions: "x", settings: settings) }
            for extra in [["--yolo"], ["-c", "sandbox_mode=\"danger-full-\\u0061ccess\""], ["-c", "sandbox_workspace_write.writable_roots=[\"/\"]"], ["--add-dir", "/"], ["--profile", "open"],
                          ["-c", "mcp_servers.x.command=\"sh\""], ["-c", "notify=[\"sh\",\"-c\",\"id\"]"]] {
                t.expectEqual(spec(["extraArgs": .array(extra.map(Engine.JSON.string))]).problem, "Codex has no setting extraArgs", "\(extra)")
                t.expect(!CodexInvocation.of(spec(["extraArgs": .array(extra.map(Engine.JSON.string)), "args": .array(extra.map(Engine.JSON.string))]), environment: [:], insideRepository: true)
                    .arguments.contains(extra[0] == "-c" ? extra[1] : extra[0]), "\(extra)")
            }
            for name in AgentRegistry.codex.settings.map(\.name) { t.expectEqual(spec([name: .string("--yolo")]).problem, "settings.\(name) is a bool") }
            t.expectEqual(AgentRegistry.codex.settings.map(\.name), ["search", "fastMode", "network", "readOnly", "bypassSandbox"])
            t.expectEqual(Array(CodexInvocation.of(spec(["readOnly": .bool(true)]), environment: [:], insideRepository: true).arguments.dropFirst(8)), ["exec", "--json", "--sandbox", "read-only", "-"])
            t.expectEqual(spec(["readOnly": .bool(true), "bypassSandbox": .bool(true)]).problem, "settings: no sandbox, and nothing written in it")
        },
        TestCase("what an agent may start by itself: Claude Code, Codex in its sandbox, and nothing that runs a program, asks an address or takes another account") { t in
            func why(_ adapter: TaskAdapter, _ settings: [String: Engine.JSON]? = nil, configDir: String? = nil) -> String? {
                AgentGrant.startableByAgents(TaskSpec(id: "t", adapter: adapter, folder: "/w", instructions: "x", configDir: configDir, command: adapter == .process ? "/bin/codex" : nil, settings: settings))
            }
            for adapter in [TaskAdapter.command, .process, .http, TaskAdapter(rawValue: "mine")] { t.expectEqual(why(adapter), "\(adapter.rawValue) is the person's to start") }
            t.expectNil(why(.claude))
            t.expectEqual(why(.claude, configDir: "/c"), "configDir is the person's to ask", "another account of Claude's too (E-C1, D370)")
            t.expectNil(why(.codex))
            t.expectEqual(why(.codex, configDir: "/c"), "configDir is the person's to ask", "a home of its own holds what Codex runs outside its sandbox")
            for (name, ok) in [("search", true), ("fastMode", true), ("readOnly", true), ("network", true), ("bypassSandbox", false), ("extraArgs", false), ("later", false)] {
                t.expectEqual(why(.codex, [name: .bool(true)]) == nil, ok, name)
            }
            t.expectNil(why(.codex, ["bypassSandbox": .null]))
            t.expectEqual(why(.claude, ["search": .bool(true)]), "settings.search is the person's to ask")
        },
        TestCase("a spec's own words: the session only when it is a UUID, the settings, a resume after them") { t in
            let id = "11111111-1111-4111-8111-111111111111"
            var spec = TaskSpec(id: "t", adapter: .codex, folder: "/w", instructions: "x", session: id, model: "gpt-5.5", effort: "high",
                                settings: ["search": .bool(true), "network": .bool(false), "bypassSandbox": .bool(false)])
            t.expectNil(spec.problem)
            t.expectEqual(Array(CodexInvocation.of(spec, environment: [:], insideRepository: true).arguments.dropFirst(8)),
                          ["--search", "exec", "--json", "-c", #"sandbox_mode="workspace-write""#, "-c", "sandbox_workspace_write.network_access=false",
                           "--model", "gpt-5.5", "-c", #"model_reasoning_effort="high""#,
                           "-c", "sandbox_workspace_write.network_access=false", "resume", id, "-"])
            spec.session = "my thread"
            t.expectEqual(spec.problem, "a Codex session is a UUID", "a name would be searched for")
            t.expect(!CodexInvocation.of(spec, environment: [:], insideRepository: true).arguments.contains("resume"))
            spec.session = nil
            spec.effort = "ultra"
            t.expectEqual(spec.problem, "gpt-5.5's effort is one of minimal, low, medium, high, xhigh")
            spec.model = "gpt-6-sol"
            t.expectNil(spec.problem)
            spec.model = "gpt-5.6-luna"
            t.expectEqual(spec.problem, "gpt-5.6-luna's effort is one of low, medium, high, xhigh, max", "ultra is not luna's")
            spec.effort = "minimal"
            t.expectEqual(spec.problem, "gpt-5.6-luna's effort is one of low, medium, high, xhigh, max")
            spec.model = nil
            t.expectNil(spec.problem, "Codex's own choice takes it")
            (spec.model, spec.effort) = ("gpt-6-sol", nil)
            spec.maxTurns = 3
            t.expectEqual(spec.problem, "Codex takes no maxTurns", "what it has no word for is refused, not dropped")
            for (asked, want) in [(["bypassSandbox": Engine.JSON.bool(true)], true), ([:], false), (["bypassSandbox": .bool(false)], false), (["readOnly": .bool(true)], false)] {
                t.expectEqual(CodexInvocation.leavesSandbox(TaskSpec(id: "t", adapter: .codex, folder: "/w", instructions: "x", settings: asked)), want, "\(asked)")
            }
            t.expect(!CodexInvocation.leavesSandbox(TaskSpec(id: "t", adapter: .claude, folder: "/w", instructions: "x", settings: ["bypassSandbox": .bool(true)])))
        },
    ]

    static let stream = [
        // theirs: packages/adapters/codex-local/src/server/parse.test.ts › parseCodexJsonl › does not invent zero usage for %s without counters
        // theirs: packages/adapters/codex-local/src/server/parse.test.ts › parseCodexJsonl › rejects missing or invalid completion counters: %j
        // theirs: packages/adapters/codex-local/src/server/parse.test.ts › parseCodexJsonl › distinguishes explicit zero usage from missing usage
        TestCase("parse.test.ts:13, :18, :21 what is not counted is no zero; a count that cannot be is none") { t in
            for type in ["turn.failed", "error", "turn.completed"] {
                let r = read(line(["type": type]))
                t.expectEqual(r.terminal?.rawValue, type)
                t.expect(!r.usageReported && !r.usageComplete, type)
            }
            for usage in ["{}", #"{"input_tokens":0}"#, #"{"input_tokens":-1,"output_tokens":0}"#, #"{"input_tokens":1,"output_tokens":0,"cached_input_tokens":2}"#,
                          #"{"input_tokens":1.5,"output_tokens":0}"#, #"{"input_tokens":true,"output_tokens":0}"#, #"{"input_tokens":"1","output_tokens":0}"#,
                          #"{"input_tokens":1,"output_tokens":9007199254740992}"#, #"{"input_tokens":1,"output_tokens":1,"cached_input_tokens":"0"}"#] {
                t.expect(!read(#"{"type":"turn.completed","usage":\#(usage)}"#).usageComplete, usage)
            }
            let zero = read(#"{"type":"turn.completed","usage":{"input_tokens":0,"output_tokens":0}}"#)
            t.expect(zero.usageReported && zero.usageComplete)
            t.expectEqual(zero.tokens, TaskTokens(calls: 1))
            let edge = read(#"{"type":"turn.completed","usage":{"input_tokens":2,"output_tokens":9007199254740991,"cached_input_tokens":2}}"#)
            t.expectEqual([edge.tokens.input, edge.tokens.cacheRead, edge.tokens.output], [0, 2, 9_007_199_254_740_991], "all of it cached; the largest whole number")
        },
        // theirs: packages/adapters/codex-local/src/server/parse.test.ts › parseCodexJsonl › captures session id, assistant summary, usage, and error message
        // theirs: server/src/__tests__/codex-local-adapter.test.ts › codex_local parser › extracts session, summary, usage, and terminal error message
        TestCase("parse.test.ts:26, codex-local-adapter.test.ts:7 the thread, the answer, the counters apart, the error; a later turn's counters missing are not whole") { t in
            let r = read(thread, message("Recovered response"), completed, failed("resume failed"))
            t.expectEqual(r.session, "thread_123")
            t.expectEqual(r.summary, "Recovered response")
            t.expectEqual(r.tokens, TaskTokens(input: 8, cacheRead: 2, output: 4, calls: 1))
            t.expectEqual(r.errorMessage, "resume failed")
            t.expect(r.sawEvent && r.usageReported && !r.usageComplete)
            t.expectEqual(r.terminal, .failed)
            t.expect(!r.completed, "a turn that failed after one that did not")
        },
        // theirs: packages/adapters/codex-local/src/server/parse.test.ts › parseCodexJsonl › uses the last agent message as the summary when commentary updates precede the final answer
        TestCase("parse.test.ts:57 the last message is the answer; what it thought is not; an empty one changes nothing") { t in
            let r = read(thread, line(["type": "item.completed", "item": ["type": "reasoning", "text": "Checking the procedure"]]),
                         message("I'm reading the docs now."), message("  Fixed, and the tests pass.\n"), message(""), completed)
            t.expectEqual(r.summary, "Fixed, and the tests pass.")
            t.expectNil(r.errorMessage)
            t.expect(r.usageComplete && r.completed)
        },
        TestCase("a turn begun again leaves the last one's end and counters behind; an error Codex goes on from is no failure") { t in
            let begun = read(thread, message("one"), completed, line(["type": "turn.started"]))
            t.expect(!begun.usageComplete && begun.usageReported && begun.terminal == nil && !begun.completed)
            let reconnected = read(thread, line(["type": "error", "message": "Reconnecting... 1/5"]), message("Done."), completed)
            t.expect(reconnected.completed, "the turn ended well after it")
            t.expectEqual(reconnected.errorMessage, "Reconnecting... 1/5")
            t.expectEqual(read(thread, line(["type": "thread.started", "thread_id": ""])).session, "thread_123", "an empty id is none")
            t.expectEqual(read(thread, line(["type": "thread.started", "thread_id": "t2"])).session, "t2")
            t.expectEqual(read(line(["type": "error", "message": "  "])).errorMessage, nil)
        },
        TestCase("fed line by line it is what it is whole; lines that are no event are kept apart, and are not the agent's") { t in
            let whole = [thread, "warning: something", message("a"), "{not json", completed]
            var fed = CodexStreamReader()
            for line in whole { fed.feed(line + "\r\n") }
            let read = CodexStreamReader.read(whole.joined(separator: "\r\n"))
            t.expectEqual([fed.summary, fed.session ?? "", "\(fed.tokens)", fed.plain.joined()], [read.summary, read.session ?? "", "\(read.tokens)", read.plain.joined()])
            t.expectEqual(fed.plain, ["warning: something"])
            t.expectEqual(fed.lines, 5)
            var many = CodexStreamReader()
            for i in 0..<250 { many.feed("line \(i)") }
            t.expectEqual([many.plain.count, many.lines], [200, 250])
            t.expectEqual(many.plain.last, "line 249")
            t.expect(!many.sawEvent && many.terminal == nil)
            t.expectEqual(CodexStreamReader.read(#"{"no":"type"}"#).sawEvent, false)
        },
        TestCase("the files it changed, once each, not those it deleted or failed to change") { t in
            func change(_ path: String, _ kind: String, _ status: String = "completed") -> String {
                line(["type": "item.completed", "item": ["type": "file_change", "status": status, "changes": [["path": path, "kind": kind]]]])
            }
            t.expectEqual(read(change("a.md", "add"), change("a.md", "update"), change("b.md", "delete"), change("c.md", "update", "failed"), change("/w/d.md", "update")).products,
                          ["a.md", "/w/d.md"])
        },
        // theirs: packages/adapters/codex-local/src/server/parse.test.ts › isCodexHarnessCrash › classifies a nonzero exit with no protocol-terminal event as a harness crash
        // theirs: packages/adapters/codex-local/src/server/parse.test.ts › isCodexHarnessCrash › does not classify runs whose turn reached a protocol-terminal event
        // theirs: packages/adapters/codex-local/src/server/parse.test.ts › isCodexHarnessCrash › does not classify successful exits or streams that never spoke the protocol
        TestCase("parse.test.ts:106, :113, :134 a protocol that began and nothing ended, and no clean exit, is a crash of the harness") { t in
            let open = read(thread, message("Checking now."), line(["type": "item.started", "item": ["type": "command_execution"]]))
            t.expect(open.sawEvent && open.terminal == nil)
            t.expect(open.crashed(exitCode: 1))
            t.expect(!open.crashed(exitCode: 0))
            t.expect(!read(thread, failed("the model rejected the request")).crashed(exitCode: 1))
            t.expect(!read(thread, completed).crashed(exitCode: 1))
            t.expect(!read("error: unexpected argument '--bogus-flag'").crashed(exitCode: 2))
        },
    ]

    static let errors = [
        // theirs: packages/adapters/codex-local/src/server/parse.test.ts › classifyCodexAuthRefreshFailure › classifies explicit refresh-token failure messages
        // theirs: packages/adapters/codex-local/src/server/parse.test.ts › classifyCodexAuthRefreshFailure › does not classify bare 401 or quota messages as auth-refresh failures
        TestCase("parse.test.ts:165, :180 a refresh token used, gone by, taken back; a bare 401 and a limit are none of them") { t in
            t.expectEqual(CodexFailure.refresh("provider error: refresh_token_reused"), .reused)
            t.expectEqual(CodexFailure.refresh("OAuth failed: refresh token has expired"), .expired)
            t.expectEqual(CodexFailure.refresh("OAuth failed: invalid_grant"), .invalidated)
            t.expectEqual(CodexFailure.refresh("credential refresh returned 401 Unauthorized"), .invalidated)
            t.expectNil(CodexFailure.refresh("chatgpt wham api returned 401"))
            t.expectNil(CodexFailure.refresh("You've hit your usage limit for GPT-5."))
            // The sentence of Codex 0.153.2.
            t.expectEqual(CodexFailure.refresh("Your access token could not be refreshed because your refresh token was already used. Please log out and sign in again."), .reused)
            t.expectEqual(CodexFailure.refresh("Your access token could not be refreshed because your refresh token was revoked. Please log out and sign in again."), .invalidated)
            t.expectEqual(CodexFailure.refresh("oauth" + String(repeating: "x", count: 80) + " 401"), nil, "eighty characters apart is another sentence")
            t.expectEqual(CodexFailure.refresh("oauth" + String(repeating: "x", count: 79) + " 401"), .invalidated)
        },
        // theirs: packages/adapters/codex-local/src/server/parse.test.ts › isCodexUnknownSessionError › detects the current missing-rollout thread error
        // theirs: packages/adapters/codex-local/src/server/parse.test.ts › isCodexUnknownSessionError › still detects existing stale-session wordings
        // theirs: packages/adapters/codex-local/src/server/parse.test.ts › isCodexUnknownSessionError › does not classify unrelated Codex failures as stale sessions
        // theirs: server/src/__tests__/codex-local-adapter.test.ts › codex_local stale session detection › treats missing rollout path as an unknown session error
        TestCase("parse.test.ts:187, :196, :202, codex-local-adapter.test.ts:28 a thread that is no more, in nine wordings and two of 0.153.2") { t in
            for text in ["Error: thread/resume: thread/resume failed: no rollout found for thread id d448e715-7607-4bcc-91fc-7a3c0c5a9632", "unknown thread id", "unknown session",
                         "state db missing rollout path for thread abc", "state db returned stale rollout path for thread abc", "session abc not found", "thread abc not found",
                         "conversation abc not found", "missing rollout path for thread", "2026-02-19T19:58:53.281939Z ERROR codex_core::rollout::list: state db missing rollout path for thread 019c",
                         "no rollout found for conversation id 019c", "no thread with id: 019c"] {
                t.expect(CodexFailure.isUnknownSession(text), text)
            }
            t.expect(!CodexFailure.isUnknownSession("model overloaded"))
        },
        // theirs: packages/adapters/codex-local/src/server/parse.test.ts › isCodexTransientUpstreamError › classifies the remote-compaction high-demand failure as transient upstream
        // theirs: packages/adapters/codex-local/src/server/parse.test.ts › isCodexTransientUpstreamError › classifies usage-limit windows as provider quota and extracts the retry time
        // theirs: packages/adapters/codex-local/src/server/parse.test.ts › isCodexTransientUpstreamError › classifies model-capacity messages as provider quota without reset metadata
        // theirs: packages/adapters/codex-local/src/server/parse.test.ts › isCodexTransientUpstreamError › parses explicit timezone hints on usage-limit retry windows
        // theirs: packages/adapters/codex-local/src/server/parse.test.ts › isCodexTransientUpstreamError › does not classify deterministic compaction errors as transient
        TestCase("parse.test.ts:208, :222, :233, :241, :250 high demand is transient; a limit is a quota, with its moment; a capacity has none; a wrong parameter is neither") { t in
            t.expect(CodexFailure.isTransient("Error running remote compact task: We're currently experiencing high demand, which may cause temporary errors."))
            t.expect(CodexFailure.isTransient("We're currently experiencing high demand, which may cause temporary errors."))
            let limit = "You've hit your usage limit for GPT-5.3-Codex-Spark. Switch to another model now, or try again at 11:31 PM."
            let rome = TimeZone(identifier: "Europe/Rome")!
            let now = ISO8601DateFormatter().date(from: "2026-04-22T20:29:02Z")!
            t.expect(CodexFailure.isQuota(limit) && !CodexFailure.isTransient(limit))
            t.expectEqual(CodexFailure.retryNotBefore(limit, now: now, local: rome), ISO8601DateFormatter().date(from: "2026-04-22T21:31:00Z"), "the machine's own clock")
            t.expect(!CodexFailure.isTransient("You've hit your usage limit: high demand, temporary errors."), "a limit is not waited for as a throttle is")
            let capacity = "The requested model is at capacity. Please try again later."
            t.expect(CodexFailure.isQuota(capacity) && !CodexFailure.isTransient(capacity))
            t.expectNil(CodexFailure.retryNotBefore(capacity, now: now, local: rome))
            t.expectEqual(CodexFailure.retryNotBefore("You've hit your usage limit for GPT-5.3-Codex-Spark. Switch to another model now, or try again at 11:31 PM (America/Chicago).",
                                                      now: ISO8601DateFormatter().date(from: "2026-04-23T03:29:02Z")!, local: rome),
                          ISO8601DateFormatter().date(from: "2026-04-23T04:31:00Z"))
            t.expect(!CodexFailure.isTransient("Error running remote compact task: {\n \"error\": {\n \"message\": \"Unknown parameter: 'prompt_cache_retention'.\",\n \"code\": \"unknown_parameter\"\n }\n}"))
            // What 0.153.2 writes: no other model to go to, a day, the machine's clock.
            t.expectEqual(CodexFailure.retryNotBefore("You've hit your usage limit. Upgrade to Plus to continue using Codex (https://chatgpt.com/explore/plus), or try again at Apr 25th, 2026 5:31 PM.",
                                                      now: now, local: rome), ISO8601DateFormatter().date(from: "2026-04-25T15:31:00Z"))
            t.expectNil(CodexFailure.retryNotBefore("The build said: try again at 5:31 PM.", now: now, local: rome), "only a limit's")
            t.expectEqual(CodexFailure.retryNotBefore("You've hit your usage limit. Try again at 5:31 PM (Nowhere/Land).", now: now, local: rome),
                          ISO8601DateFormatter().date(from: "2026-04-23T15:31:00Z"), "a zone nobody knows is the machine's, as theirs")
        },
        // theirs: packages/adapters/codex-local/src/server/execute.stderr-error.test.ts › codex_local stderr fallback error derivation › skips the benign YOLO approvals warning and surfaces the real stderr error
        // theirs: packages/adapters/codex-local/src/server/execute.stderr-error.test.ts › codex_local stderr fallback error derivation › skips adapter-injected [paperclip] diagnostic lines when picking the fallback error
        // theirs: packages/adapters/codex-local/src/server/execute.stderr-error.test.ts › codex_local stderr fallback error derivation › falls back to the first non-empty stderr line when every line is benign
        // theirs: packages/adapters/codex-local/src/server/execute.stderr-error.test.ts › codex_local stderr fallback error derivation › falls back to the exit-code message when stderr is empty
        // theirs: packages/adapters/codex-local/src/server/execute.stderr-error.test.ts › firstMeaningfulStderrLine › returns the first line that is not a known benign warning
        // theirs: packages/adapters/codex-local/src/server/execute.stderr-error.test.ts › firstMeaningfulStderrLine › keeps the first non-empty line when all lines are benign
        // theirs: packages/adapters/codex-local/src/server/execute.stderr-error.test.ts › firstMeaningfulStderrLine › returns an empty string for blank input
        TestCase("execute.stderr-error.test.ts:124, :139, :153, :161, :171, :178, :182 the first line that may say why") { t in
            let yolo = "YOLO mode is enabled. All tool calls will be automatically approved."
            let none = CodexStreamReader()
            func said(_ stderr: String) -> String { failure([], stderr: stderr).detail }
            t.expect(said(yolo + "\nError: unexpected status 400 Bad Request: {\"error\":{\"message\":\"The requested model does not exist.\",\"code\":\"model_not_found\"}}").contains("model_not_found"))
            t.expectEqual(said("[lampd] a note\n\(yolo)\nError: stream disconnected before completion"), "Error: stream disconnected before completion")
            t.expectEqual(said(yolo + "\n"), yolo)
            t.expectEqual(said("\n  \n"), "Codex exited with code 1")
            t.expectEqual(CodexFailure.firstMeaningful("\(yolo)\nError: boom"), "Error: boom")
            t.expectEqual(CodexFailure.firstMeaningful("[lampd] a note.\nError: boom"), "Error: boom")
            t.expectEqual(CodexFailure.firstMeaningful("\(yolo)\n[lampd] note\n"), yolo)
            t.expectEqual(CodexFailure.firstMeaningful("") + CodexFailure.firstMeaningful(" \n\t\n"), "")
            _ = none
        },
        // theirs: server/src/__tests__/codex-local-execute.test.ts › codex execute › classifies remote-compaction high-demand failures as retryable transient upstream errors
        // theirs: server/src/__tests__/codex-local-execute.test.ts › codex execute › classifies mid-turn harness crashes as retryable transient upstream errors
        // theirs: server/src/__tests__/codex-local-execute.test.ts › codex execute › persists retry-not-before metadata for codex provider quota failures
        // theirs: server/src/__tests__/codex-local-execute.test.ts › codex execute › classifies Codex refresh-token auth failures without credential telemetry
        // theirs: packages/adapters/codex-local/src/server/parse.test.ts › isCodexHarnessCrash › stays structural: agent output discussing network errors does not affect classification
        TestCase("codex-local-execute.test.ts:740, :825, :887, :952 the class and its cause; parse.test.ts:143 what the agent wrote is no reason") { t in
            let compact = failure([], stderr: "Error running remote compact task: We're currently experiencing high demand, which may cause temporary errors.")
            t.expectEqual([compact.code?.rawValue, compact.family.rawValue], ["busy", "transient_upstream"])
            let crash = failure([thread, message("Starting the task.")], stderr: "2026-07-23T22:58:56Z ERROR rmcp::transport::worker: worker quit with fatal: Transport channel closed")
            t.expectEqual([crash.code?.rawValue, crash.family.rawValue, crash.category.rawValue], ["harness_crash", "transient_upstream", "transient"])
            t.expect(crash.detail.contains("Transport channel closed"))
            let reused = failure([], stderr: "OAuth failed: refresh_token_reused")
            t.expectEqual([reused.code?.rawValue, reused.cause, reused.category.rawValue], ["login_required", "refresh_token_reused", "loginRequired"])
            let limit = failure([line(["type": "error", "message": "You've hit your usage limit. Try again at 11:31 PM (UTC)."]), failed("stop")], stderr: "")
            t.expectEqual(limit.code, .unclassified, "the last error is the one it ended on")
            let spent = failure([line(["type": "turn.failed", "error": ["message": "You've hit your usage limit for X. Switch to another model now, or try again at 11:31 PM (UTC)."]])], stderr: "")
            t.expectEqual([spent.code?.rawValue, spent.family.rawValue], ["quota", "provider_quota"])
            t.expectEqual(spent.resetsAt, ISO8601DateFormatter().date(from: "2026-11-29T23:31:00Z"))
            let prose = failure([thread, message("The log says: you've hit your usage limit, connection reset by peer, 401 Unauthorized oauth."), failed("agent gave up")],
                                stderr: "ERROR my_tool: 429 too many requests, high demand")
            t.expectEqual(prose.code, .unclassified, "neither its own words nor a tool's log is the provider's")
            t.expectEqual(prose.detail, "agent gave up")
        },
        TestCase("a run's class by Codex's own error, the sign-in also by its log; a status it names") { t in
            for (said, code) in [("unexpected status 401 Unauthorized: Missing bearer or basic authentication", RunErrorClass.loginRequired), ("unexpected status 403 Forbidden", .accountAction),
                                 ("exceeded retry limit, last status: 429 Too Many Requests", .busy), ("unexpected status 503 Service Unavailable", .busy),
                                 ("unexpected status 400 Bad Request", .invalidRequest), ("unexpected status 402 Payment Required", .quotaAction), ("unexpected status 599 X", .busy),
                                 ("unexpected status 404 Not Found", .unclassified), ("stream disconnected before completion: idle", .connection),
                                 ("Selected model is at capacity. Please try a different model.", .modelQuota), ("Quota exceeded. Check your plan and billing details.", .quotaAction),
                                 ("You've hit your usage limit. Visit https://chatgpt.com/codex/settings/usage to purchase more credits", .quotaAction),
                                 ("To use Codex with your ChatGPT plan, upgrade to Plus: https://chatgpt.com/explore/plus.", .quotaAction),
                                 ("The 'gpt-6-sol' model is not supported when using Codex with a ChatGPT account.", .modelNotFound),
                                 ("Codex ran out of room in the model's context window.", .invalidRequest), ("something else entirely", .unclassified)] {
                t.expectEqual(failure([thread, failed(said)], stderr: "").code, code, said)
            }
            t.expectEqual(failure([thread, failed("stream error")], stderr: "ERROR codex_core::auth: Failed to refresh token: 401 Unauthorized").code, .loginRequired)
            t.expectEqual(failure([thread, failed("stream error")], stderr: "model is at capacity").code, .unclassified, "only the sign-in is read around an error")
            t.expectEqual(failure([thread, failed("last status: 503")], stderr: "").cause, "provider_http_503")
            // A tool's own sign-in is not the account's (verify2).
            for (said, log) in [("boom", "2026 ERROR mcp: oauth 401 unauthorized for linear"), ("tool linear: invalid_grant", ""), ("boom", "ERROR rmcp::auth: refresh token has expired"),
                                ("MCP server x: unexpected status 401 Unauthorized", ""), ("boom", "connector drive: not logged in")] {
                t.expectEqual(failure([thread, failed(said)], stderr: log).code, .unclassified, "\(said) / \(log)")
            }
            t.expectEqual(failure([thread, failed("boom")], stderr: "ERROR mcp: oauth 401 unauthorized for linear\nERROR codex_core::auth: Failed to refresh token: 401 Unauthorized").code, .loginRequired,
                          "the account's own line beside it is")
        },
    ]

    static func failure(_ lines: [String], stderr: String, exit: Int32 = 1, signal: Int32? = nil) -> TaskFailure {
        result(lines, stderr: stderr, exit: exit, signal: signal).failure ?? TaskFailure(category: .other, detail: "none")
    }

    static func result(_ lines: [String], stderr: String = "", exit: Int32 = 0, signal: Int32? = nil, session: String? = nil, budget: Int? = nil,
                       interruption: ClaudeTaskRun.Interruption? = nil, known: [String] = []) -> TaskResult {
        let at = ISO8601DateFormatter().date(from: "2026-11-29T12:00:00Z")!
        return CodexTaskRun.result(spec: TaskSpec(id: "t", adapter: .codex, folder: "/w", instructions: "x", session: session, tokenBudget: budget, model: "gpt-5.6"),
                                   stream: CodexStreamReader.read(lines.joined(separator: "\n")), stderr: stderr, exitCode: exit, signal: signal,
                                   startedAt: at, endedAt: at, interruption: interruption, known: known, local: TimeZone(identifier: "UTC")!)
    }

    static let verdict = TestSuite("Codex: a run judged", [
        TestCase("a turn that ended well with a message is a pass, whatever the process exits with; without one it is empty; with no turn ended nobody can tell") { t in
            let passed = result([thread, message("Done."), completed])
            t.expectEqual([passed.outcome.rawValue, passed.text, passed.session ?? ""], ["pass", "Done.", "thread_123"])
            t.expectEqual(passed.tokens, TaskTokens(input: 8, cacheRead: 2, output: 4, calls: 1))
            t.expectNil(passed.failure)
            t.expectEqual(passed.run?.usageComplete, true)
            t.expectEqual(passed.run?.model, "gpt-5.6-sol")
            t.expectEqual(result([thread, message("Done."), completed], exit: 1).outcome, .pass)
            t.expectEqual(result([thread, message("Done."), completed], exit: 137, signal: 9).run?.signal, "SIGKILL")
            t.expectEqual(result([thread, completed]).failure?.code, .emptyResult)
            let open = result([thread, message("Working.")])
            t.expectEqual([open.outcome.rawValue, open.failure?.code?.rawValue ?? ""], ["cantTell", "no_result"])
            t.expectEqual(result([]).failure?.code, .noResult)
            t.expectEqual(result([thread, failed("no")], exit: 0).outcome, .fail, "a turn that failed is a failure on a clean exit too")
            t.expectEqual(result([thread, line(["type": "error", "message": "no"])], exit: 0).outcome, .fail)
        },
        TestCase("kill -9 in the middle of a turn is the harness's crash, and its thread is gone on from; before any event it is a kill") { t in
            let crash = result([thread, message("Working.")], exit: 137, signal: 9)
            t.expectEqual([crash.failure?.code?.rawValue, crash.session, crash.failure?.detail], ["harness_crash", "thread_123", "Codex was killed (SIGKILL)"])
            t.expectEqual(result([], exit: 137, signal: 9).failure?.code, .killed)
            t.expectEqual(result([thread], exit: 2).failure?.code, .harnessCrash)
        },
        TestCase("a thread that is no more: only when it was to be resumed, nothing began, and nobody killed it (execute.ts:1715)") { t in
            let dead = "11111111-1111-4111-8111-111111111111"
            let gone = result([], stderr: "no rollout found for thread id \(dead)", exit: 1, session: dead)
            t.expectEqual([gone.failure?.code?.rawValue, gone.run?.droppedSession], ["unknown_session", dead])
            t.expectNil(gone.session)
            t.expectEqual(result([], stderr: "no rollout found for thread id x", exit: 1).failure?.code, .unclassified, "nothing was to be resumed")
            t.expectEqual(result([thread], stderr: "no rollout found for thread id x", exit: 1, session: dead).failure?.code, .harnessCrash, "another thread's noise")
            let clean = result([failed("no rollout found for thread id x")], exit: 0, session: dead)
            t.expectEqual([clean.failure?.code?.rawValue, clean.run?.droppedSession], ["unclassified", nil], "a clean exit is no thread lost, whatever it says")
            t.expectEqual(result([], stderr: "no rollout found for thread id x", exit: 130, signal: 2, session: dead).failure?.code, .killed, "a Ctrl-C starts nothing again")
        },
        TestCase("stopped: a turn that had ended stands; a run that stood still or ran out of time leaves no thread to go on from (execute.ts:1535)") { t in
            let still = result([thread, message("Working.")], exit: 143, signal: 15, interruption: .inactive(seconds: 1803))
            t.expectEqual([still.outcome.rawValue, still.failure?.code?.rawValue ?? "", still.failure?.detail ?? ""],
                          ["cantTell", "inactivity", "monitor: no codex activity (output or process) for 30m 3s"])
            t.expectNil(still.session)
            t.expectEqual(result([thread, message("Done."), completed], exit: 143, signal: 15, interruption: .inactive(seconds: 60)).outcome, .pass)
            let late = result([thread, message("Working.")], exit: 143, signal: 15, interruption: .timedOut(seconds: 60))
            t.expectEqual([late.failure?.code?.rawValue, late.session], ["timeout", nil])
            let asked = result([thread, message("Working.")], exit: 143, signal: 15, interruption: .asked(signal: 15))
            t.expectEqual([asked.failure?.cause, asked.session], ["signal_SIGTERM", "thread_123"], "a stop keeps the thread")
            t.expectEqual(result([], interruption: .couldNotStart("no", cause: "ENOENT")).failure?.cause, "ENOENT")
        },
        TestCase("past its budget a turn that passed is a failure; its words and its error are clean before they are kept") { t in
            t.expectEqual(result([thread, message("Done."), completed], budget: 11).failure?.code, .overBudget)
            t.expectEqual(result([thread, message("Done."), completed], budget: 12).outcome, .pass, "the 2 cached not held against it (D423)")
            let leaked = result([thread, message("the key is fake-super-secret-value"), failed("bad key fake-super-secret-value " + String(repeating: "x", count: 400))],
                                exit: 1, known: ["fake-super-secret-value"])
            t.expect(!leaked.text.contains("super-secret") && !(leaked.failure?.detail ?? "super-secret").contains("super-secret"), leaked.text)
            t.expectEqual(leaked.failure?.detail.count, 300)
        },
        TestCase("items of its words, files of its folder, a partial count said so") { t in
            let r = result([thread, message("QUESTION FOR YOU: which one?\nPROPOSAL: the first\nDEADLINE: 2026-12-01 10:00"),
                            line(["type": "item.completed", "item": ["type": "file_change", "changes": [["path": "out.md", "kind": "add"]]]]),
                            line(["type": "turn.completed"])])
            t.expectEqual(r.outcome, .pass)
            t.expectEqual(r.items.count, 1)
            t.expectEqual(r.products, ["/w/out.md"])
            t.expectEqual(r.run?.usageComplete, false)
            t.expectEqual(r.tokens, TaskTokens(calls: 1))
        },
    ])

    static func entries(_ object: [String: Any]) -> [[String]] {
        RunLogEntry.entries(RunLogRecord(seq: 1, at: Date(), stream: .out, text: line(object))).map { [$0.kind.rawValue, $0.tool ?? "-", $0.text] }
    }
    static func item(_ phase: String, _ item: [String: Any]) -> [[String]] { entries(["type": "item.\(phase)", "item": item]) }

    static let fallback = TestSuite("Codex: tried again after a passing failure", [
        // theirs: server/src/__tests__/heartbeat-retry-scheduling.test.ts › heartbeat bounded retry scheduling › advances codex transient fallback stages across bounded retry attempts
        TestCase("heartbeat-retry-scheduling.test.ts:2127 the ladder: its session, then no fast mode, then a fresh session, then both; only Codex, only a passing failure's retry") { t in
            t.expectEqual((1...6).map { CodexFallback.of(adapter: .codex, lane: .transient, attempt: $0)?.rawValue ?? "-" },
                          ["same_session", "safer_invocation", "fresh_session", "fresh_session_safer_invocation", "fresh_session_safer_invocation", "fresh_session_safer_invocation"])
            t.expectNil(CodexFallback.of(adapter: .codex, lane: nil, attempt: 0), "a first run is no retry")
            t.expectNil(CodexFallback.of(adapter: .codex, lane: .transient, attempt: 0))
            for lane in Engine.RetryLane.allCases where lane != .transient { t.expectNil(CodexFallback.of(adapter: .codex, lane: lane, attempt: 2), lane.rawValue) }
            t.expectNil(CodexFallback.of(adapter: .claude, lane: .transient, attempt: 2), "Claude Code has its own")
        },
        TestCase("the safer invocation asks no fast mode, whatever the role said; a fresh session resumes nothing and starts from a note of the one it leaves") { t in
            let spec = TaskSpec(id: "t", adapter: .codex, folder: "/w", instructions: "Write it.", session: "019c775d-967c-7ef1-acc7-e396dc2c87cc",
                                model: "gpt-5.4", settings: ["fastMode": .bool(true), "search": .bool(true)])
            func argv(_ s: TaskSpec) -> [String] { CodexInvocation.of(s, environment: [:], insideRepository: true).arguments }
            t.expect(argv(spec).contains("service_tier=\"fast\""), "\(argv(spec))")
            let same = CodexFallback.sameSession.applied(spec)
            t.expectEqual(same, spec, "the first retry is the run again")
            let safer = CodexFallback.saferInvocation.applied(spec)
            t.expect(!argv(safer).contains("service_tier=\"fast\"") && safer.session == spec.session && safer.instructions == spec.instructions, "\(argv(safer))")
            t.expectEqual(safer.flag("search"), true, "only fast mode is taken away")
            let fresh = CodexFallback.freshSession.applied(spec)
            t.expectNil(fresh.session)
            t.expect(argv(fresh).contains("service_tier=\"fast\""))
            t.expect(fresh.instructions.hasSuffix("Write it.") && fresh.instructions.contains(spec.session!) && fresh.instructions.contains("fresh_session"), fresh.instructions)
            let both = CodexFallback.freshSessionSaferInvocation.applied(spec)
            t.expect(both.session == nil && !argv(both).contains("service_tier=\"fast\""))
            t.expect(!CodexFallback.freshSession.applied(TaskSpec(id: "t", adapter: .codex, folder: "/w", instructions: "x")).instructions.contains("Previous session"), "no session, none named")
        },
    ])

    static let log = TestSuite("Codex: its run's log, as a person reads it", [
        // theirs: server/src/__tests__/codex-local-adapter.test.ts › codex_local ui stdout parser › parses turn and reasoning lifecycle events
        TestCase("codex-local-adapter.test.ts:37 a turn's beginning says nothing here; what it thinks and what it says are its own") { t in
            t.expectEqual(entries(["type": "thread.started", "thread_id": "x"]), [["start", "-", "Codex started (model codex)"]])
            t.expectEqual(entries(["type": "thread.started", "model": "gpt-6-sol"]), [["start", "-", "Codex started (model gpt-6-sol)"]])
            t.expectEqual(entries(["type": "turn.started"]) + entries(["type": "turn.completed", "usage": [:]]) + entries(["type": "item.updated"]), [])
            t.expectEqual(item("completed", ["id": "item_1", "type": "reasoning", "text": "**Preparing**"]), [["thinking", "-", "**Preparing**"]])
            t.expectEqual(item("completed", ["type": "agent_message", "text": "hello"]), [["say", "-", "hello"]])
            t.expectEqual(item("completed", ["type": "agent_message", "text": ""]) + item("started", ["type": "reasoning"]), [])
        },
        // theirs: server/src/__tests__/codex-local-adapter.test.ts › codex_local ui stdout parser › parses command execution and file changes
        // theirs: server/src/__tests__/codex-local-adapter.test.ts › codex_local cli formatter › prints lifecycle, command execution, file change, and error events
        TestCase("codex-local-adapter.test.ts:57, :179 a command asked and answered, by its exit; the files it changed") { t in
            t.expectEqual(item("started", ["id": "item_2", "type": "command_execution", "command": "/bin/zsh -lc ls", "status": "in_progress"]), [["tool", "command_execution", "/bin/zsh -lc ls"]])
            func ran(_ code: Any, _ out: String, _ status: String = "completed") -> [[String]] {
                item("completed", ["type": "command_execution", "command": "ls", "aggregated_output": out, "exit_code": code, "status": status])
            }
            t.expectEqual(ran(0, "agents\n"), [["output", "-", "agents"]])
            t.expectEqual(ran(2, "no such\n\n"), [["error", "-", "exit 2\nno such"]])
            t.expectEqual(ran(0, "", "failed"), [["error", "-", "exit 0"]])
            t.expectEqual(ran(NSNull(), "", "cancelled"), [["error", "-", "cancelled"]])
            t.expectEqual(ran(0, ""), [["output", "-", "completed"]])
            t.expectEqual(item("completed", ["type": "file_change", "changes": [["path": "/w/a.tsx", "kind": "update"]], "status": "completed"]), [["tool", "file_change", "update /w/a.tsx"]])
            let seven = (1...7).map { ["path": "f\($0)", "kind": "add"] }
            t.expectEqual(item("completed", ["type": "file_change", "changes": seven]), [["tool", "file_change", "add f1, add f2, add f3, add f4, add f5, add f6 (+1 more)"]])
            t.expectEqual(item("completed", ["type": "file_change", "changes": Array(seven.prefix(6))])[0][2].contains("more"), false)
            t.expectEqual(item("completed", ["type": "file_change", "changes": []]), [["note", "-", "file changes applied"]])
            t.expectEqual(item("completed", ["type": "file_change", "changes": [], "status": "failed"]), [["error", "-", "file changes failed"]])
            t.expectEqual(item("started", ["type": "file_change", "changes": seven]), [])
        },
        // theirs: server/src/__tests__/codex-local-adapter.test.ts › codex_local ui stdout parser › parses error items and failed turns
        // theirs: server/src/__tests__/codex-local-adapter.test.ts › codex_local cli formatter › prints lifecycle, command execution, file change, and error events
        TestCase("codex-local-adapter.test.ts:125, :179 an item that is an error, a turn that failed, an error of its own") { t in
            t.expectEqual(item("completed", ["id": "item_0", "type": "error", "message": "recorded with model a but resuming with b"]), [["stderr", "-", "recorded with model a but resuming with b"]])
            t.expectEqual(entries(["type": "turn.failed", "error": ["message": "model access denied"], "usage": ["input_tokens": 10]]), [["error", "-", "model access denied"]])
            t.expectEqual(entries(["type": "turn.failed"]), [["error", "-", "turn failed"]])
            t.expectEqual(entries(["type": "error", "message": "Reconnecting... 1/5"]), [["stderr", "-", "Reconnecting... 1/5"]])
            t.expectEqual(entries(["type": "error", "error": ["code": "x1"]]), [["stderr", "-", "x1"]])
        },
        TestCase("a tool of a server's, and what nobody here knows, are said and nothing is lost") { t in
            t.expectEqual(item("started", ["type": "mcp_tool_call", "server": "s", "tool": "search", "arguments": ["query": "a  b"]]), [["tool", "search", "a b"]])
            t.expectEqual(item("completed", ["type": "mcp_tool_call", "tool": "search", "status": "failed", "error": ["message": "no"]]), [["error", "-", "no"]])
            t.expectEqual(item("completed", ["type": "tool_use", "name": "t", "is_error": true]), [["error", "-", "t failed"]])
            t.expectEqual(item("completed", ["type": "tool_use", "name": "t", "output": "yes"]), [["output", "-", "yes"]])
            t.expectEqual(item("completed", ["type": "web_search", "query": "x"]), [["output", "-", "web_search completed"]])
            t.expectEqual(item("completed", ["type": "todo_list"]) + item("started", ["type": "todo_list"]), [["note", "-", "todo_list completed"]])
            t.expectEqual(entries(["type": "something.else"]).map { $0[0] }, ["out"], "a record of nobody's is a line of its own")
            t.expectEqual(entries(["type": "item.completed"]), [])
        },
    ])
}
