import Foundation
import LampBoardCore
@testable import LampDKit
import TestKit

/// E-H1…E-H8 run for real: a `hermes` that is a shell script, as Paperclip's tests have
/// one (packages/adapters/hermes/src/server/execute.instructions.test.ts and
/// command-resolution.test.ts at dadbc495); its API server answered by a `curl` that is
/// a script of answers. Never a real agent, never a credential.
enum NousAgentSuite {

    static let session = "20261006_200000_abcdef"
    static let instructions = "Synthetic governance marker: request approval before governed actions."

    /// A folder with `bin/hermes` and a work folder; the stand-in writes what it was given.
    static func folder(_ body: String = "printf 'Fixture completed\\nsession_id: \(session)\\n'") -> String {
        let path = NSTemporaryDirectory() + "fake-nous-\(UUID().uuidString)"
        for sub in ["/work", "/bin", "/home"] { try? FileManager.default.createDirectory(atPath: path + sub, withIntermediateDirectories: true) }
        let capture = "for a in \"$@\"; do printf '%s\\n' \"$a\"; done > '\(path)/args'\necho call >> '\(path)/calls'\n"
            + "printf '%s' \"$HERMES_EPHEMERAL_SYSTEM_PROMPT\" > '\(path)/overlay'\npwd > '\(path)/pwd'\nenv | sort > '\(path)/env'\n"
        _ = TaskRunnerSuite.script(in: path + "/bin", "hermes", capture + body)
        return path
    }

    static func read(_ folder: String, _ name: String) -> String { (try? String(contentsOfFile: "\(folder)/\(name)", encoding: .utf8)) ?? "" }
    static func args(_ folder: String) -> [String] { read(folder, "args").split(separator: "\n", omittingEmptySubsequences: false).map(String.init).dropLast().map { $0 } }
    static func query(_ folder: String) -> String {
        let all = args(folder)
        return all.firstIndex(of: "-q").map { all[$0 + 1] } ?? ""
    }

    static func run(_ folder: String, session: String? = nil, extra: [String: String] = [:], change: (inout TaskSpec) -> Void = { _ in }) -> TaskResult {
        var spec = TaskSpec(id: "t1", adapter: .nous, folder: folder + "/work", instructions: "You are qa of shop, run t1#1. Fresh human direction.",
                            session: session, model: "fixture-model", appendSystemPrompt: instructions, settings: ["provider": .string("openrouter")])
        change(&spec)
        let environment = ["PATH": folder + "/bin:/usr/bin:/bin", "HOME": folder + "/home"].merging(extra) { $1 }
        return TaskRunner.run(spec, process: LiveTaskProcess(), claude: nil, home: "/home/dev", deadline: 20, limits: RunLimits(grace: 1, terminalGrace: 0.3),
                              environment: environment)
    }

    static let suite = TestSuite("lampd: Hermes Agent run", [
        // theirs: packages/adapters/hermes/src/server/execute.instructions.test.ts › Hermes managed instruction delivery (real capture process) › keeps instructions out of fresh and resumed user turns (conversation=%s)
        TestCase("execute.instructions.test.ts:93 the role's words are its overlay, fresh and resumed, never its prompt") { t in
            let f = folder()
            defer { try? FileManager.default.removeItem(atPath: f) }
            let first = run(f)
            t.expectEqual(first.outcome, .pass)
            t.expectEqual(first.session, session)
            t.expect(!args(f).contains("--resume"), "\(args(f))")
            for (n, given) in [(1, nil), (2, session)] {
                if n == 2 { _ = run(f, session: given) }
                let overlay = read(f, "overlay")
                t.expect(overlay.contains(instructions) && overlay.contains("$LAMPBOARD_SKILL") && overlay.contains(AgentManual.contract.trimmingCharacters(in: .whitespacesAndNewlines).prefix(40)), overlay)
                t.expect(!query(f).contains(instructions) && query(f).contains("Fresh human direction.") && query(f).contains("t1#1"), query(f))
                t.expect(!overlay.contains("t1#1"), "the run's own words are its prompt's")
            }
            t.expectEqual(Array(args(f).suffix(2)), ["--resume", session])
            t.expectEqual(read(f, "pwd").trimmingCharacters(in: .whitespacesAndNewlines), ((f + "/work") as NSString).resolvingSymlinksInPath)
        },
        // theirs: packages/adapters/hermes/src/server/execute.instructions.test.ts › Hermes managed instruction delivery (real capture process) › reapplies current instructions after edits and a session reset
        TestCase("execute.instructions.test.ts:121 the words given now are those applied, resumed or reset") { t in
            let f = folder()
            defer { try? FileManager.default.removeItem(atPath: f) }
            _ = run(f)
            _ = run(f, session: session) { $0.appendSystemPrompt = "Updated governance marker." }
            t.expect(read(f, "overlay").contains("Updated governance marker.") && !read(f, "overlay").contains(instructions))
            _ = run(f) { $0.appendSystemPrompt = "Updated governance marker." }
            t.expect(!args(f).contains("--resume"))
        },
        // theirs: packages/adapters/hermes/src/server/execute.instructions.test.ts › Hermes managed instruction delivery (real capture process) › keeps custom templates and quiet mode dynamic while preserving a configured system overlay
        TestCase("execute.instructions.test.ts:147 quiet as asked, and an operator's overlay kept first") { t in
            let f = folder()
            defer { try? FileManager.default.removeItem(atPath: f) }
            _ = run(f, extra: ["HERMES_EPHEMERAL_SYSTEM_PROMPT": "User configured system guidance."]) { $0.settings?["quiet"] = .bool(true) }
            t.expect(args(f).contains("-Q"))
            let overlay = read(f, "overlay")
            t.expect(overlay.hasPrefix("User configured system guidance.") && overlay.contains(instructions), overlay)
        },
        // theirs: packages/adapters/hermes/src/server/execute.instructions.test.ts › Hermes managed instruction delivery (real capture process) › surfaces a missing session without automatically restarting work
        TestCase("execute.instructions.test.ts:169 a missing session is one call, a failure, and the session dropped") { t in
            let f = folder("printf '\\033[1;31mSession 20261001_000000_gone00 not found.\\033[0m\\n' >&2; exit 1")
            defer { try? FileManager.default.removeItem(atPath: f) }
            let r = run(f, session: "20261001_000000_gone00")
            t.expectEqual(read(f, "calls").split(separator: "\n").count, 1)
            t.expect(args(f).contains("--resume"))
            t.expect(read(f, "overlay").contains(instructions))
            t.expectEqual(r.failure?.code, .unknownSession)
            t.expectNil(r.session)
        },
        // theirs: packages/adapters/hermes/src/server/execute.instructions.test.ts › Hermes managed instruction delivery (real capture process) › does not retry provider failures as a missing session
        TestCase("execute.instructions.test.ts:180 a provider's failure is one call, said as it said it") { t in
            let f = folder("echo 'Error: provider unavailable' >&2; exit 1")
            defer { try? FileManager.default.removeItem(atPath: f) }
            let r = run(f, session: session)
            t.expectEqual(read(f, "calls").split(separator: "\n").count, 1)
            t.expectEqual(r.failure?.detail, "Error: provider unavailable")
        },
        // theirs: packages/adapters/hermes/src/server/command-resolution.test.ts › resolveHermesCommand prefers hermesCommand over command
        // theirs: packages/adapters/hermes/src/server/command-resolution.test.ts › resolveHermesCommand falls back to command before default hermes binary
        TestCase("command-resolution.test.ts:10, :15 the role's own program over the one on the PATH; none at all is said") { t in
            let f = folder()
            defer { try? FileManager.default.removeItem(atPath: f) }
            let own = TaskRunnerSuite.script(in: f, "hermes_maximus", "echo maximus > '\(f)/which'; printf 'ok\\nsession_id: \(session)\\n'")
            t.expectEqual(run(f) { $0.settings?["program"] = .string(own) }.outcome, .pass)
            t.expectEqual(read(f, "which").trimmingCharacters(in: .whitespacesAndNewlines), "maximus")
            try? FileManager.default.removeItem(atPath: f + "/bin/hermes")
            let none = run(f)
            t.expect(none.failure?.detail.contains("no hermes on this machine") == true, none.failure?.detail ?? "")
        },
        TestCase("E-H1 its account folder is HERMES_HOME; its provider read from its config there when the role names none") { t in
            let f = folder()
            defer { try? FileManager.default.removeItem(atPath: f) }
            try? FileManager.default.createDirectory(atPath: f + "/acct", withIntermediateDirectories: true)
            try? "model:\n  default: glm-5\n  provider: zai\n".write(toFile: f + "/acct/config.yaml", atomically: true, encoding: .utf8)
            let r = run(f) {
                $0.configDir = f + "/acct"
                $0.model = "glm-5"
                $0.settings = [:]
            }
            t.expectEqual(r.outcome, .pass)
            t.expect(read(f, "env").contains("HERMES_HOME=\(f)/acct"))
            t.expectEqual(Array(args(f).drop { $0 != "--provider" }.prefix(2)), ["--provider", "zai"])
            t.expect(r.run?.notes?.contains { $0.contains("hermesConfig") } == true, "\(r.run?.notes ?? [])")
        },
    ])

    // MARK: its API server

    /// A `curl` whose answers are said in order by what is asked.
    final class Gateway: TaskProcess {
        var answers: [(match: String, status: Int, body: String)]
        private(set) var asked: [TaskInvocation] = []
        private(set) var headers: [String] = []
        init(_ answers: [(String, Int, String)]) { self.answers = answers.map { (match: $0.0, status: $0.1, body: $0.2) } }

        func run(_ invocation: TaskInvocation, deadline: TimeInterval, line: @escaping (String) -> Bool) throws -> TaskProcessOutput {
            asked.append(invocation)
            if let at = invocation.arguments.firstIndex(of: "--header") {
                headers = ((try? String(contentsOfFile: String(invocation.arguments[at + 1].dropFirst()), encoding: .utf8)) ?? "").split(separator: "\n").map(String.init)
            }
            let url = invocation.arguments.last ?? ""
            let method = invocation.arguments.firstIndex(of: "--request").map { invocation.arguments[$0 + 1] } ?? "GET"
            guard let at = answers.firstIndex(where: { "\(method) \(url)".hasSuffix($0.match) }) else {
                return TaskProcessOutput(status: 7, stdout: "", stderr: "curl: (7) Failed to connect\n")
            }
            let answer = answers.remove(at: at)
            var out = ""
            var stopped = false
            if invocation.arguments.contains("--no-buffer") {
                for text in answer.body.components(separatedBy: "\n") {
                    out += text + "\n"
                    if line(text) { stopped = true; break }
                }
            } else { out = answer.body }
            var result = TaskProcessOutput(status: 0, stdout: out, stderr: "\n\(NousGatewayRun.mark)\(answer.status) 127.0.0.1 \n")
            result.stopped = stopped
            return result
        }
    }

    static func gateway(_ curl: Gateway, deadline: TimeInterval = 30, started: Date = Date(), origins: Set<String> = ["http://127.0.0.1:8642"], url: String = "http://127.0.0.1:8642",
                        key: String = "fake-gateway-key-1") -> TaskResult {
        let f = NSTemporaryDirectory() + "fake-nous-gw-\(UUID().uuidString)"
        try? FileManager.default.createDirectory(atPath: f, withIntermediateDirectories: true)
        defer { try? FileManager.default.removeItem(atPath: f) }
        _ = FileManager.default.createFile(atPath: f + "/key", contents: Data((key + "\n").utf8))
        let spec = TaskSpec(id: "t1", adapter: .nous, folder: f, instructions: "Do it.", appendSystemPrompt: instructions,
                            settings: ["gateway": .string(url), "gatewayKeyFile": .string(f + "/key")])
        var agent = NousAgent()
        agent.gateway = NousGatewayRun(curl: "/usr/bin/curl", resolve: { _ in ["127.0.0.1"] }, pause: { _ in })
        return agent.run(AgentCall(spec: spec, process: curl, deadline: deadline, started: started, environment: ["HOME": f], run: "t1#1", role: "shop/qa", origins: origins))
    }

    static let events = """
    event: message.delta
    data: {"delta":"Hello"}

    event: message.delta
    data: {"delta":" there"}

    event: run.completed
    data: {"status":"completed","output":"Hello there","usage":{"input_tokens":12,"output_tokens":4}}

    """

    static let api = TestSuite("lampd: Hermes Agent on its API server", [
        // theirs: packages/adapters/hermes/src/gateway/server/execute.test.ts › execute › constructs POST /v1/runs with auth, idempotency, and Hermes session headers
        TestCase("execute.test.ts:163 POST /v1/runs with its key, the run's idempotency key and the session key; its events to the last") { t in
            let curl = Gateway([("POST http://127.0.0.1:8642/v1/runs", 200, #"{"run_id":"run-7","status":"started"}"#), ("/v1/runs/run-7/events", 200, events)])
            let r = gateway(curl)
            t.expectEqual(r.outcome, .pass)
            t.expectEqual(r.text, "Hello there")
            t.expectEqual([r.tokens.input, r.tokens.output], [12, 4])
            t.expectEqual(curl.headers.sorted(), ["authorization: Bearer fake-gateway-key-1", "expect:", "idempotency-key: t1#1",
                                                  "x-hermes-session-key: lampboard:project:shop:role:qa:run:t1#1"].sorted())
            let body = String(decoding: curl.asked.first?.input ?? Data(), as: UTF8.self)
            t.expect(body.contains("\"input\":\"Do it.\"") && body.contains(instructions.prefix(20)), body)
            t.expect(!curl.asked.contains { $0.arguments.joined(separator: " ").contains("fake-gateway-key-1") }, "the key is in a file, never a word")
        },
        // theirs: packages/adapters/hermes/src/gateway/server/execute.test.ts › execute › falls back to polling when SSE is unavailable
        TestCase("execute.test.ts:587 no stream: its status is asked, and a cut stream is read again from its start") { t in
            let curl = Gateway([("POST http://127.0.0.1:8642/v1/runs", 200, #"{"run_id":"run-8"}"#), ("/v1/runs/run-8/events", 503, ""),
                                ("GET http://127.0.0.1:8642/v1/runs/run-8", 200, #"{"status":"running"}"#),
                                ("/v1/runs/run-8/events", 200, "event: message.delta\ndata: {\"delta\":\"half\"}\n"),
                                ("GET http://127.0.0.1:8642/v1/runs/run-8", 200, #"{"status":"completed","output":"whole"}"#)])
            let r = gateway(curl)
            t.expectEqual(r.outcome, .pass)
            t.expectEqual(r.text, "whole")
            t.expectEqual(curl.asked.count, 5)
        },
        // theirs: packages/adapters/hermes/src/gateway/server/execute.test.ts › execute › rejects remote plain HTTP unless the unsafe dev escape hatch is enabled
        TestCase("execute.test.ts:119 plain http to an origin nobody allowed is refused before anything is asked") { t in
            let curl = Gateway([])
            let r = gateway(curl, origins: [], url: "http://192.168.1.25:8642")
            t.expectEqual(r.failure?.cause, "hermes_gateway_plain_http_remote_denied")
            t.expect(curl.asked.isEmpty)
        },
        // theirs: packages/adapters/hermes/src/gateway/server/execute.test.ts › execute › maps HTTP auth failures
        // theirs: packages/adapters/hermes/src/gateway/server/execute.test.ts › execute › redacts echoed auth material from HTTP error payloads
        TestCase("execute.test.ts:616, :713 a refused key is a sign-in, and what it echoes of the key is not kept") { t in
            let curl = Gateway([("POST http://127.0.0.1:8642/v1/runs", 401, #"{"error":"bad key fake-gateway-key-1"}"#)])
            let r = gateway(curl)
            t.expectEqual(r.failure?.code, .loginRequired)
            t.expect(!(r.failure?.detail ?? "").contains("fake-gateway-key-1"))
            t.expectEqual(curl.asked.count, 1)
        },
        TestCase("E-H6 its server down: a connection failure, nothing made there") { t in
            let r = gateway(Gateway([]))
            t.expectEqual(r.failure?.code, .connection)
            t.expectEqual(r.outcome, .fail)
        },
        // theirs: packages/adapters/hermes/src/gateway/server/execute.test.ts › execute › calls stop on timeout
        TestCase("execute.test.ts:747 past its time its run is asked to stop, and its last status read") { t in
            let curl = Gateway([("POST http://127.0.0.1:8642/v1/runs", 200, #"{"run_id":"run-9"}"#),
                                ("POST http://127.0.0.1:8642/v1/runs/run-9/stop", 200, #"{"status":"stopping"}"#),
                                ("GET http://127.0.0.1:8642/v1/runs/run-9", 200, #"{"status":"cancelled"}"#)])
            let r = gateway(curl, deadline: 10, started: Date().addingTimeInterval(-60))
            t.expectEqual(r.failure?.code, .timeout)
            t.expect(curl.asked.contains { $0.arguments.last?.hasSuffix("/v1/runs/run-9/stop") == true })
            t.expect(r.run?.notes?.contains("its last status: cancelled") == true, "\(r.run?.notes ?? [])")
        },
    ])

    static let probe = TestSuite("lampd: Hermes Agent's environment test", [
        // theirs: packages/adapters/hermes/src/server/command-resolution.test.ts › testEnvironment accepts config.command when hermesCommand is absent
        TestCase("command-resolution.test.ts:20 the role's own program is tested, its version said") { t in
            let f = folder()
            defer { try? FileManager.default.removeItem(atPath: f) }
            let own = TaskRunnerSuite.script(in: f, "fake-hermes", "[ \"$1\" = --version ] && { echo fake-hermes 1.2.3; exit 0; }; echo hello")
            var config = ProbeConfig(agent: .nous, folder: f + "/work")
            config.settings = ["program": .string(own)]
            let test = RoleProbe(process: LiveTaskProcess(), trusted: ["PATH": "/usr/bin:/bin", "HOME": f + "/home"]).test(config, hello: false)
            t.expect(!test.checks.contains { $0.code == "hermes_cli_not_found" }, "\(test.checks.map(\.code))")
            t.expect(test.checks.contains { $0.code == "hermes_version" && $0.message.contains("fake-hermes 1.2.3") }, "\(test.checks.map(\.message))")
            config.settings = ["program": .string(f + "/nothing")]
            let missing = RoleProbe(process: LiveTaskProcess(), trusted: ["PATH": "/usr/bin:/bin", "HOME": f + "/home"]).test(config, hello: false)
            t.expect(missing.checks.contains { $0.code == "hermes_cli_not_found" && $0.level == .error })
        },
        // theirs: packages/adapters/hermes/src/server/command-resolution.test.ts › managed connections probe the selected environment without falling back to host keys
        TestCase("command-resolution.test.ts:100 the hello goes through the role's own environment, and its key is never said") { t in
            let f = folder()
            defer { try? FileManager.default.removeItem(atPath: f) }
            let own = TaskRunnerSuite.script(in: f, "fake-hermes", "[ \"$1\" = --version ] && exit 0; [ \"$HERMES_HOME\" = '\(f)/acct' ] || exit 1; "
                                             + "[ \"$OPENAI_API_KEY\" = selected-key ] || exit 1; [ \"$1\" = chat ] || exit 1; echo hello")
            var config = ProbeConfig(agent: .nous, folder: f + "/work", environment: ["HERMES_HOME": f + "/acct", "OPENAI_API_KEY": "selected-key"])
            config.settings = ["program": .string(own)]
            let probe = RoleProbe(process: LiveTaskProcess(), trusted: ["PATH": "/usr/bin:/bin", "HOME": f + "/home", "ANTHROPIC_API_KEY": "host-key"])
            let passed = probe.test(config)
            t.expect(passed.checks.contains { $0.code == "hermes_hello_probe_passed" }, "\(passed.checks.map(\.code))")
            config.environment["OPENAI_API_KEY"] = "wrong-key"
            let failed = probe.test(config)
            t.expect(failed.checks.contains { $0.code == "hermes_hello_probe_failed" && $0.level == .error }, "\(failed.checks.map(\.code))")
            t.expect(!"\(failed)".contains("wrong-key"))
        },
    ])
    static let grants = TestSuite("lampd: Hermes Agent under its role's grant", [
        TestCase("its run is said to be its own: none of Claude Code's words, its skill only by its variable; --yolo with skip alone") { t in
            final class Seen: TaskProcess, @unchecked Sendable {
                var args: [String] = []
                var input = Data()
                func run(_ invocation: TaskInvocation, deadline: TimeInterval, line: @escaping (String) -> Bool) throws -> TaskProcessOutput {
                    (args, input) = (invocation.arguments, invocation.input)
                    return TaskProcessOutput(status: 0, stdout: "", stderr: "")
                }
            }
            let spec = TaskSpec(id: "n", adapter: .nous, folder: "/w", instructions: "x", session: session)
            let (invocation, _) = NousAgent.invocation(AgentCall(spec: spec, process: LiveTaskProcess(), environment: ["HOME": "/h"]), program: "/h/bin/hermes")
            t.expectEqual(invocation.adapter, .nous)
            t.expect(!SkilledProcess.isClaude(invocation))
            let bundled = Seen()
            _ = try? BundledProcess(inner: bundled, folder: "/bundle").run(invocation, deadline: 1) { _ in false }
            t.expect(!bundled.args.contains("--add-dir"), "\(bundled.args)")
            for (permissions, yolo) in [(RunGrant.Permissions.skip, true), (.edits, false), (.plan, false), (.auto, false)] {
                let granted = Seen()
                _ = try? GrantedProcess(inner: granted, grant: RunGrant(permissions: permissions), home: "/h", privateFolder: "/h/p").run(invocation, deadline: 1) { _ in false }
                t.expectEqual(granted.args.contains("--yolo"), yolo, permissions.rawValue)
                for claude in ["--add-dir", "--permission-mode", "--dangerously-skip-permissions", "--allowedTools", "--append-system-prompt", "--strict-mcp-config"] {
                    t.expect(!granted.args.contains(claude), "\(claude) reached it under \(permissions.rawValue): \(granted.args)")
                }
                t.expectEqual(Array(granted.args.suffix(2)), ["--resume", session], permissions.rawValue)
            }
            t.expect(GrantedProcess.nousPaths(tool: "/h/bin/hermes", home: "/h", environment: [:]).contains(.init("/h/.hermes", writable: true)))
            t.expect(GrantedProcess.nousPaths(tool: "/h/bin/hermes", home: "/h", environment: ["HERMES_HOME": "/acct"]).contains(.init("/acct/config.yaml", writable: false)))
        },
        TestCase("with no bubblewrap to use, a role granted anything is not started by it; with no grant it runs") { t in
            guard GrantedProcess.locate() == nil else { return t.fail("bubblewrap is usable here: this case needs a machine where it is not") }
            CostCircuitSuite.with(t) { c in
                BudgetCircuitSuite.config(c)
                GrantClosedSuite.stand(c, NousNames.program, "printf 'Done.\\nsession_id: \(session)\\n'")
                for grant in [RunGrant(permissions: .skip), RunGrant(permissions: .edits, confine: .folder)] {
                    try RunGrants(paths: c.paths).set(project: "shop", role: "ceo", grant, by: "the person", now: Date())
                    let id = "n-\(grant.permissions.rawValue)-\(grant.confine.rawValue)"
                    guard case .launched = GrantClosedSuite.start(c, id, .nous) else { t.fail("\(id) not launched"); continue }
                    t.expect(c.ended(id), "\(id) ended")
                    t.expect(!GrantClosedSuite.ran(c, NousNames.program), "\(id): it ran with its grant dropped")
                    t.expect(c.run(id)?.failure?.detail.contains("bubblewrap cannot be used on this machine") == true, "\(id): \(c.run(id)?.failure?.detail ?? "no words")")
                }
                try Store.open(c.paths).write { try $0.query("DELETE FROM runGrants") }
                guard case .launched = GrantClosedSuite.start(c, "n-free", .nous) else { return t.fail("not launched") }
                t.expect(c.ended("n-free") && GrantClosedSuite.ran(c, NousNames.program), "with no grant it runs")
                t.expectEqual(c.run("n-free")?.outcome, .pass, c.run("n-free")?.failure?.detail ?? "")
                t.expect(!GrantClosedSuite.argv(c, NousNames.program).contains("--yolo"), "no grant, no --yolo")
            }
        },
    ])
}
