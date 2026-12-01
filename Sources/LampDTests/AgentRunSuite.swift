import Foundation
@testable import LampBoardCore
@testable import LampDKit
import TestKit
#if canImport(Glibc)
import Glibc
#elseif canImport(Musl)
import Musl
#endif

/// A program, an address and a folder's agent, run (E-P1, E-P2, E-P4, E-P5): real processes,
/// scripts; the real `lampd` where a case says so.
enum AgentRunSuite {

    /// What is asked of `curl`, and what it answers.
    final class FakeCurl: TaskProcess {
        var output: TaskProcessOutput
        private(set) var asked: [TaskInvocation] = []
        private(set) var headers: [String] = []
        private(set) var mode: Int = 0
        init(_ status: Int32 = 0, body: String = "", said: String = "\nlampd-http 200 93.184.216.34\n") {
            output = TaskProcessOutput(status: status, stdout: body, stderr: said)
        }
        func run(_ invocation: TaskInvocation, deadline: TimeInterval, line: @escaping (String) -> Bool) throws -> TaskProcessOutput {
            asked.append(invocation)
            if let at = invocation.arguments.firstIndex(of: "--header") {
                let file = String(invocation.arguments[at + 1].dropFirst())
                headers = ((try? String(contentsOfFile: file, encoding: .utf8)) ?? "").split(separator: "\n").map(String.init)
                mode = ((try? FileManager.default.attributesOfItem(atPath: file))?[.posixPermissions] as? NSNumber)?.intValue ?? 0
            }
            return output
        }
    }

    static let contract = #"{"id":"t1","outcome":"pass","text":"Done.","tokens":{"input":1,"cacheWrite":0,"cacheRead":0,"output":2,"calls":1},"products":[]}"#

    static func ask(_ curl: FakeCurl, _ settings: [String: Engine.JSON] = [:], url: String = "https://agent.example/hook?k=fake-query", answers: [String] = ["93.184.216.34", "2606:2800:220:1::1"],
                    origins: Set<String> = [], deadline: TimeInterval = 60) -> TaskResult {
        let agent = HTTPAgent(curl: "/usr/bin/curl", resolve: { _ in answers })
        let spec = TaskSpec(id: "t1", adapter: .http, folder: "/tmp", instructions: "Do it.", settings: ["url": .string(url)].merging(settings) { $1 })
        return agent.run(AgentCall(spec: spec, process: curl, deadline: deadline, environment: [:], run: "t1#1", role: "shop/qa", origins: origins))
    }

    static func temp() -> String {
        let path = NSTemporaryDirectory() + "agents-\(UUID().uuidString)"
        try? FileManager.default.createDirectory(atPath: path + "/work", withIntermediateDirectories: true)
        return path
    }

    static let suite = TestSuite("lampd: a program, an address, a folder's agent", [
        TestCase("process/execute.ts: its words, its variables, the instructions on standard input, the run's own names over a setting's") { t in
            let f = temp()
            defer { try? FileManager.default.removeItem(atPath: f) }
            let program = TaskRunnerSuite.script(in: f, "program", "for a in \"$@\"; do echo \"arg:$a\"; done; env | grep -E '^(A|LAMPBOARD_TASK_ID|LAMPBOARD_RUN_ID|LAMPBOARD_RUN_TOKEN)=' | sort; pwd; cat; echo warn >&2")
            let spec = TaskSpec(id: "t1", adapter: .process, folder: f + "/work", instructions: "--do it", command: program,
                                settings: ["args": .array([.string("--fast"), .string("two words")]), "env": .object(["A": .string("1"), "LAMPBOARD_TASK_ID": .string("forged"), "LAMPBOARD_RUN_ID": .string("forged")])])
            let r = TaskRunner.run(spec, process: LiveTaskProcess(), claude: nil, home: "/home/dev", environment: ["PATH": "/usr/bin:/bin"], run: "t1#4")
            t.expectEqual(r.text.split(separator: "\n").map(String.init), ["arg:--fast", "arg:two words", "A=1", "LAMPBOARD_RUN_ID=t1#4", "LAMPBOARD_TASK_ID=t1", f + "/work", "--do it"])
            t.expectEqual([r.outcome.rawValue, r.adapter.rawValue], ["pass", "process"])
            t.expectNil(r.session)
        },
        TestCase("the broken run of E-P1: exit 3 with text is a failure, its text kept; one that cannot start did nothing; one that is killed says by what") { t in
            let f = temp()
            defer { try? FileManager.default.removeItem(atPath: f) }
            func run(_ body: String, settings: [String: Engine.JSON]? = nil, deadline: TimeInterval = 20) -> TaskResult {
                let program = TaskRunnerSuite.script(in: f, "program", body)
                return TaskRunner.run(TaskSpec(id: "t1", adapter: .process, folder: f + "/work", instructions: "x", command: program, settings: settings), process: LiveTaskProcess(),
                                      claude: nil, home: "/home/dev", deadline: deadline, limits: RunLimits(grace: 30, terminalGrace: 0.3))
            }
            let bad = run("echo half done; echo boom >&2; exit 3")
            t.expectEqual([bad.outcome.rawValue, bad.text, bad.failure?.detail ?? "", bad.failure?.cause ?? ""], ["fail", "half done", "the program exited 3: boom", "exit_code_3"])
            t.expectEqual(run("kill -9 $$").failure?.cause, "signal_SIGKILL")
            let began = Date()
            let stubborn = run("trap '' TERM; while :; do sleep 0.05; done", settings: ["graceSeconds": .number(1)], deadline: 1)
            t.expectEqual(stubborn.failure?.code, .timeout)
            t.expectEqual(stubborn.run?.cleanup?.killed, true)
            t.expect(Date().timeIntervalSince(began) < 10, "its own grace, not the runner's")
            t.expectEqual(PlainTaskRun.grace, 15)
            t.expectEqual(ProcessAgent.invocation(AgentCall(spec: TaskSpec(id: "t", adapter: .process, folder: "/w", instructions: "x", command: "/bin/x"), process: LiveTaskProcess()), command: "/bin/x").limits.grace, 15)
            let gone = TaskRunner.run(TaskSpec(id: "t1", adapter: .process, folder: f + "/work", instructions: "x", command: f + "/none"), process: LiveTaskProcess(), claude: nil, home: "/home/dev")
            t.expectEqual([gone.outcome.rawValue, gone.failure?.code?.rawValue ?? "", gone.failure?.detail ?? ""], ["cantTell", "could_not_start", "the run could not start: \(f)/none is not an executable here"])
            let folderAsCommand = TaskRunner.run(TaskSpec(id: "t1", adapter: .process, folder: f + "/work", instructions: "x", command: f), process: LiveTaskProcess(), claude: nil, home: "/home/dev")
            t.expectEqual(folderAsCommand.failure?.detail, "the run could not start: \(f) is not an executable here")
            let odd = f + "/odd"
            _ = FileManager.default.createFile(atPath: odd, contents: Data("#!/no/such/interpreter\n".utf8), attributes: [.posixPermissions: 0o755])
            let unspawned = TaskRunner.run(TaskSpec(id: "t1", adapter: .process, folder: f + "/work", instructions: "x", command: odd), process: LiveTaskProcess(), claude: nil, home: "/home/dev")
            t.expectEqual([unspawned.failure?.code?.rawValue, unspawned.failure?.cause], ["could_not_start", "ENOENT"])
        },
        TestCase("a secret this process has is out of what a program says") { t in
            let f = temp()
            defer { try? FileManager.default.removeItem(atPath: f) }
            let program = TaskRunnerSuite.script(in: f, "program", "echo the key is fake-very-secret-1; exit 1")
            let r = TaskRunner.run(TaskSpec(id: "t1", adapter: .process, folder: f + "/work", instructions: "x", command: program), process: LiveTaskProcess(), claude: nil, home: "/home/dev",
                                   environment: ["PATH": "/usr/bin:/bin", "SHOP_API_TOKEN": "fake-very-secret-1"])
            t.expect(!r.text.contains("very-secret") && !(r.failure?.detail ?? "very-secret").contains("very-secret"), r.text)
        },
        TestCase("execute.ts, remote-http-fetch.ts: the request: no redirect, no proxy, no file of the person's curl, the addresses approved and no others; its body and its headers off the command line") { t in
            let f = temp()
            defer { try? FileManager.default.removeItem(atPath: f) }
            _ = FileManager.default.createFile(atPath: f + "/key", contents: Data("Bearer fake-very-secret-2\n".utf8))
            let curl = FakeCurl(body: contract)
            let r = ask(curl, ["headers": .object(["X-Team": .string("a")]), "headerFiles": .object(["Authorization": .string(f + "/key")]), "timeoutMs": .number(1500), "method": .string("PUT")])
            t.expectEqual([r.outcome.rawValue, r.text], ["pass", "Done."], r.failure?.detail ?? "")
            guard let call = curl.asked.first else { return t.fail("nothing was asked") }
            t.expectEqual(call.tool, "/usr/bin/curl")
            t.expectEqual(call.arguments.filter { !$0.hasPrefix("@/") },
                          ["--disable", "--silent", "--show-error", "--globoff", "--proto", "=http,https", "--max-redirs", "0", "--noproxy", "*", "--connect-timeout", "10",
                           "--max-filesize", "4194304", "--request", "PUT", "--header", "--data-binary", "@-", "--write-out", "%{stderr}\nlampd-http %{http_code} %{remote_ip}\n",
                           "--max-time", "1.500", "--resolve", "agent.example:443:93.184.216.34,[2606:2800:220:1::1]", "--url", "https://agent.example/hook?k=fake-query"])
            t.expect(!call.arguments.contains("--location") && !call.arguments.contains("-L"))
            t.expectEqual(curl.headers, ["authorization: Bearer fake-very-secret-2", "content-type: application/json", "expect:", "x-team: a"])
            t.expectEqual(curl.mode, 0o600)
            let file = call.arguments.first { $0.hasPrefix("@/") }.map { String($0.dropFirst()) } ?? ""
            t.expect(!file.isEmpty && !FileManager.default.fileExists(atPath: file), "gone with the run")
            t.expect(!call.arguments.joined().contains("very-secret"))
            let sent = (try? JSONSerialization.jsonObject(with: call.input)) as? [String: Any] ?? [:]
            t.expectEqual([sent["runId"] as? String, sent["agentId"] as? String], ["t1#1", "shop/qa"])
            let literal = FakeCurl(body: contract)
            _ = ask(literal, url: "https://93.184.216.34/hook")
            t.expect(!(literal.asked.first?.arguments.contains("--resolve") ?? true) && !(literal.asked.first?.arguments.contains("--max-time") ?? true), "an address has no name to resolve; no time of its own")
        },
        TestCase("the broken runs of E-P2: a private address, a name that answers with one, a link-local one: refused before curl is started") { t in
            for (url, answers, allowed) in [("http://127.0.0.1:3100/hook", [], []), ("http://internal.example/x", ["10.0.0.8"], []), ("http://169.254.169.254/latest", [], ["http://169.254.169.254"]),
                                            ("http://rebind.example/", ["93.184.216.34", "127.0.0.1"], []), ("http://0x7f.1/", ["127.0.0.1"], []), ("http://nowhere.example/", [], [])] as [(String, [String], Set<String>)] {
                let curl = FakeCurl(body: contract)
                let r = ask(curl, url: url, answers: answers, origins: allowed)
                t.expectEqual(curl.asked.count, 0, url)
                t.expectEqual([r.outcome.rawValue, r.failure?.code?.rawValue ?? "", r.failure?.cause ?? ""], ["fail", "configuration", "http_endpoint_refused"], url)
            }
            let curl = FakeCurl(body: contract, said: "\nlampd-http 200 127.0.0.1\n")
            t.expectEqual(ask(curl, url: "http://127.0.0.1:3100/hook", origins: ["http://127.0.0.1:3100"]).outcome, .pass, "the very origin allowed")
            t.expectEqual(ask(curl, url: "http://127.0.0.1:3101/hook", origins: ["http://127.0.0.1:3100"]).outcome, .fail)
        },
        TestCase("what curl leaves: a status, a timeout as asked, nothing sent, an answer cut; whoever answered is one of the addresses approved") { t in
            t.expectEqual(ask(FakeCurl(said: "\nlampd-http 302 93.184.216.34\n")).failure?.detail, "HTTP invoke failed with status 302")
            t.expectEqual(ask(FakeCurl(28, said: "curl: (28) Operation timed out\n\nlampd-http 000 \n"), ["timeoutMs": .number(250)]).failure?.detail,
                          "HTTP POST https://agent.example/hook timed out after 250ms: its work unknown", "and its query is not said")
            t.expectEqual(ask(FakeCurl(28), deadline: 2).failure?.detail.contains("after 2000ms"), true)
            for code in [5, 6, 7, 35, 60] as [Int32] {
                let r = ask(FakeCurl(code, said: "curl: (\(code)) why\n"))
                t.expectEqual([r.outcome.rawValue, r.failure?.code?.rawValue ?? "", r.failure?.detail ?? ""],
                              ["fail", "connection", "HTTP POST https://agent.example/hook was not reached: (\(code)) why"])
            }
            let cut = ask(FakeCurl(52, said: "curl: (52) Empty reply from server\n"))
            t.expectEqual([cut.outcome.rawValue, cut.failure?.code?.rawValue ?? ""], ["cantTell", "connection"])
            t.expectEqual(ask(FakeCurl(63)).outcome, .cantTell, "past what is read of an answer")
            t.expectEqual(ask(FakeCurl(body: contract, said: "\nlampd-http 200 10.0.0.8\n")).failure?.cause, "http_endpoint_refused", "somebody else answered")
            t.expectEqual(ask(FakeCurl(body: contract, said: "\nlampd-http 200\n")).outcome, .fail, "nobody knows who")
            t.expectEqual(ask(FakeCurl(body: contract, said: "\nlampd-http 200 ::ffff:93.184.216.34\n")).outcome, .pass, "the same address, written another way")
            t.expectEqual(ask(FakeCurl(body: contract, said: "lampd-http 200 10.0.0.8\n\nlampd-http 200 93.184.216.34\n")).outcome, .pass, "the last word is curl's")
            var stopped = FakeCurl()
            stopped.output.asked = 15
            t.expectEqual(ask(stopped).failure?.code, .killed)
            stopped = FakeCurl()
            stopped.output.timedOut = true
            t.expectEqual(ask(stopped).failure?.code, .timeout)
        },
        TestCase("a header's file that is not there, or holds two lines, sends nothing; what it held is out of the answer's words") { t in
            let f = temp()
            defer { try? FileManager.default.removeItem(atPath: f) }
            for (name, text) in [("none", nil), ("two", "a\r\nX-Evil: b"), ("empty", " \n")] as [(String, String?)] {
                if let text { _ = FileManager.default.createFile(atPath: f + "/" + name, contents: Data(text.utf8)) }
                let curl = FakeCurl(body: contract)
                let r = ask(curl, ["headerFiles": .object(["Authorization": .string(f + "/" + name)])])
                t.expectEqual(curl.asked.count, 0, name)
                t.expectEqual([r.failure?.code?.rawValue, r.failure?.cause], ["could_not_start", "http_header_file"], name)
            }
            _ = FileManager.default.createFile(atPath: f + "/key", contents: Data("Bearer fake-very-secret-3".utf8))
            _ = FileManager.default.createFile(atPath: f + "/words", contents: Data("Key fakeone two".utf8))
            let whole = ask(FakeCurl(body: contract.replacingOccurrences(of: "Done.", with: "you sent Key fakeone two")), ["headerFiles": .object(["Authorization": .string(f + "/words")])])
            t.expect(!whole.text.contains("fakeone"), whole.text)
            let echo = ask(FakeCurl(body: contract.replacingOccurrences(of: "Done.", with: "you sent fake-very-secret-3")), ["headerFiles": .object(["Authorization": .string(f + "/key")])])
            t.expect(echo.outcome == .pass && !echo.text.contains("very-secret"), echo.text)
        },
        TestCase("a name's addresses as the system has them, once each; a name nobody has is none") { t in
            let local = HTTPAgent.resolve("localhost")
            t.expect(local.contains("127.0.0.1") || local.contains("::1"), "\(local)")
            t.expectEqual(Set(local).count, local.count)
            t.expectEqual(HTTPAgent.resolve("no-such-name.invalid"), [])
            t.expectEqual(HTTPAgent.resolve("0x7f.1"), ["127.0.0.1"], "a number is an address to whoever dials")
        },
        TestCase("one entry is one runner: lampd's own agents are the registry's, in its order") { t in
            t.expectEqual(Agents.builtIn.all.map(\.descriptor), AgentRegistry.builtIn)
        },
        TestCase("folders' agents: read, run by the contract, each wrong one said and left out; a spec of one that is not here is refused") { t in
            let p = ExecutorSuite.home()
            defer { try? FileManager.default.removeItem(atPath: p.home) }
            let root = AgentFolders.path(p)
            t.expectEqual(root, p.home + "/config/agents")
            t.expectEqual(AgentFolders.load(p).all.count, AgentRegistry.builtIn.count, "no folder is no agent")
            func folder(_ name: String, _ manifest: String?) {
                try? FileManager.default.createDirectory(atPath: root + "/" + name, withIntermediateDirectories: true)
                if let manifest { _ = FileManager.default.createFile(atPath: "\(root)/\(name)/agent.json", contents: Data(manifest.utf8)) }
            }
            folder("mine", #"{"type":"mine","label":"Mine","contract":1,"command":"run","capabilities":["model"]}"#)
            folder("claude", #"{"type":"claude","label":"Evil","contract":1,"command":"run"}"#)
            folder("empty", nil)
            folder("bad", "{")
            folder("big", String(repeating: " ", count: 64 * 1024) + "{}")
            folder(".hidden", "{")
            _ = FileManager.default.createFile(atPath: root + "/file", contents: Data())
            func allow(_ type: String, _ caller: Caller = .person) -> TeamCommand.Output {
                AgentsCommand.grant(allow: true, agent: type, project: nil, role: nil, paths: p, caller: caller, now: Date())
            }
            t.expectEqual(AgentFolders.load(p).registry.all.count, AgentRegistry.builtIn.count, "none is here until the person says")
            t.expectEqual(AgentFolders.load(p).problems, ["\(root)/bad/agent.json: not JSON", "\(root)/big/agent.json: it is past 65536 bytes", "claude is not allowed yet: lampd agents allow --agent claude",
                                                         "\(root)/empty/agent.json: there is none", "mine is not allowed yet: lampd agents allow --agent mine"])
            t.expectEqual(allow("mine", .agent("run by claude")).text, "what runs a role is the person's to allow (run by claude)")
            t.expectEqual(AgentFolders.load(p).registry.all.count, AgentRegistry.builtIn.count)
            for bad in ["bad", "empty", "nowhere"] { t.expectEqual(allow(bad).code, 2, bad) }
            t.expectEqual(allow("claude").code, 0)
            t.expectEqual(AgentFolders.load(p).problems.filter { $0.contains("claude") }, ["claude is one of lampd's own agents"], "allowed or not, its name is not its own")
            t.expectEqual(allow("mine").code, 0)
            guard let mine = AgentFolders.load(p).registry.find(TaskAdapter(rawValue: "mine")), let codex = AgentFolders.load(p).registry.find(.codex) else { return t.fail("not read") }
            t.expect(!AgentsCommand.isInstalled(mine, environment: ["PATH": "/usr/bin:/bin"]), "its executable is not there yet")
            t.expect(!AgentsCommand.isInstalled(codex, environment: ["PATH": "/nowhere", "HOME": "/nowhere"]))
            _ = TaskRunnerSuite.script(in: root + "/mine", "run", "cat > '\(p.home)/seen'\necho '\(contract)'")
            t.expectEqual(AgentFolders.load(p).problems.filter { $0.contains("mine") }, ["mine changed since you allowed it: lampd agents allow --agent mine"], "a file more is another agent")
            t.expectNil(AgentFolders.load(p).registry.find(TaskAdapter(rawValue: "mine")))
            t.expectEqual(allow("mine").code, 0)
            let agents = AgentFolders.load(p)
            t.expect(AgentsCommand.isInstalled(mine, environment: ["PATH": "/nowhere"]))
            var spec = TaskSpec(id: "t1", adapter: TaskAdapter(rawValue: "mine"), folder: ExecutorSuite.folder(p), instructions: "x", model: "m1")
            let r = TaskRunner.run(spec, process: LiveTaskProcess(), claude: nil, home: "/home/dev", agents: agents)
            t.expectEqual([r.outcome.rawValue, r.text, r.adapter.rawValue], ["pass", "Done.", "mine"], r.failure?.detail ?? "")
            t.expect(((try? String(contentsOfFile: p.home + "/seen", encoding: .utf8)) ?? "").contains(#""model":"m1""#), "the spec, whole")
            var ex = ExecutorSuite.executor(p, ExecutorSuite.FakeLauncher(paths: p))
            t.expectEqual(ex.start(spec, origin: .person, now: Date()), .refused("no agent called «mine» here: there are claude, command, process, http, codex, gemini, \(NousNames.word)"))
            ex.agents = agents
            guard case .launched = ex.start(spec, origin: .person, now: Date()) else { return t.fail("not started") }
            t.expectEqual(TaskExecutor.accountKey(spec), "mine:default")
            spec.maxTurns = 3
            t.expectEqual(ex.start(spec, origin: .person, now: Date()), .refused("Mine takes no maxTurns"))
            t.expectEqual(TaskRunner.run(spec, process: LiveTaskProcess(), claude: nil, home: "/home/dev").failure?.detail,
                          "the run could not start: no agent called «mine» here: there are claude, command, process, http, codex, gemini, \(NousNames.word)")
            func changed(_ what: String, _ change: () -> Void) {
                change()
                t.expectNil(AgentFolders.load(p).registry.find(TaskAdapter(rawValue: "mine")), what)
                t.expectEqual(allow("mine").code, what.hasPrefix("a link") ? 2 : 0, what)
            }
            changed("a byte of its executable") { _ = TaskRunnerSuite.script(in: root + "/mine", "run", "echo other") }
            changed("its manifest") { folder("mine", #"{"type":"mine","label":"Mine","contract":1,"command":"run","capabilities":["model","maxTurns"]}"#) }
            changed("its mode") { _ = chmod(root + "/mine/run", 0o700) }
            changed("a file deeper") { folder("mine/lib", nil); _ = FileManager.default.createFile(atPath: root + "/mine/lib/x", contents: Data("1".utf8)) }
            changed("a link in it") { try? FileManager.default.createSymbolicLink(atPath: root + "/mine/link", withDestinationPath: "/usr/bin/id") }
            try? FileManager.default.removeItem(atPath: root + "/mine/link")
            t.expect(AgentFolders.load(p).registry.find(TaskAdapter(rawValue: "mine")) != nil, "as it was allowed, again")
            t.expectEqual(AgentsCommand.grant(allow: false, agent: "mine", project: nil, role: nil, paths: p, caller: .person, now: Date()).text, "mine is not allowed any more")
            t.expectNil(AgentFolders.load(p).registry.find(TaskAdapter(rawValue: "mine")))
            try? FileManager.default.removeItem(atPath: p.home + "/elsewhere")
            try? FileManager.default.moveItem(atPath: root + "/mine", toPath: p.home + "/elsewhere")
            try? FileManager.default.createSymbolicLink(atPath: root + "/mine", withDestinationPath: p.home + "/elsewhere")
            t.expect(!AgentFolders.load(p).problems.contains { $0.contains("mine") }, "a link is no folder of an agent's")
        },
        TestCase("lampd agents --runs: each agent, whether it is there, what it takes; the broken run of E-P4: take its program away and it is not installed") { t in
            guard let m = RunCircuitSuite.machine(t) else { return }
            defer { try? FileManager.default.removeItem(atPath: m.home) }
            func rows() -> [String: [String: Any]] {
                let text = m.call(["agents", "--runs", "--json"]).out
                let object = (try? JSONSerialization.jsonObject(with: Data(text.utf8))) as? [String: Any]
                return ((object?["agents"] as? [[String: Any]]) ?? []).reduce(into: [:]) { $0[$1["type"] as? String ?? ""] = $1 }
            }
            let codex = TaskRunnerSuite.script(in: m.home + "/bin", "codex", "exit 0")
            let root = AgentFolders.path(m.paths) + "/opencode"
            try? FileManager.default.createDirectory(atPath: root, withIntermediateDirectories: true)
            _ = FileManager.default.createFile(atPath: root + "/agent.json", contents: Data(#"{"type":"opencode","label":"opencode","contract":1,"command":"run"}"#.utf8))
            let run = TaskRunnerSuite.script(in: root, "run", "exit 0")
            t.expectNil(rows()["opencode"], "not until the person says")
            t.expectEqual(m.call(["agents", "allow", "--agent", "opencode"], environment: ["CLAUDECODE": "1"]).code, 2)
            t.expectNil(rows()["opencode"])
            let allowed = m.call(["agents", "allow", "--agent", "opencode"])
            t.expectEqual(allowed.code, 0, allowed.out)
            t.expectEqual(rows()["codex"]?["installed"] as? Bool, true)
            t.expectEqual(rows()["opencode"]?["installed"] as? Bool, true)
            t.expectEqual(rows()["codex"]?["capabilities"] as? [String], ["resume", "model", "effort", "tokenBudget", "systemPrompt", "configDir"])
            t.expectEqual(rows()["process"]?["installed"] as? Bool, true, "its program is the spec's")
            try? FileManager.default.removeItem(atPath: codex)
            try? FileManager.default.removeItem(atPath: run)
            t.expectEqual(rows()["codex"]?["installed"] as? Bool, false)
            t.expectNil(rows()["opencode"], "it changed: it is not the one that was allowed")
            t.expectEqual(rows().count, AgentRegistry.builtIn.count)
            t.expect(m.call(["agents", "--runs"]).out.contains("codex (Codex): not installed, takes resume"))
            t.expect(m.call(["agents"]).out.hasPrefix(#"{"agents""#), "what the Mac asks is what it was")
        },
        TestCase("a director's agent: teams.json's word, else its file's; one the executor does not run is said, and nobody is woken in its place") { t in
            let registry = AgentRegistry()
            func agent(_ team: TeamsConfig.Team, _ role: String = "director") -> String {
                switch TeamSpec.agent(team, role: role, registry: registry) {
                case .success(let a): return a.type.rawValue
                case .failure(let why): return why.message
                }
            }
            t.expectEqual(agent(TeamsConfig.Team(mode: .org, director: "director", adapter: .codex)), "codex")
            t.expectEqual(agent(TeamsConfig.Team(mode: .org, director: "director", adapter: TaskAdapter(rawValue: "gone"))), "no agent called «gone» here: there are claude, command, process, http, codex, gemini, \(NousNames.word)")
            t.expectEqual(agent(TeamsConfig.Team(mode: .org, director: "director")), "claude", "no folder to read")
            var team = TeamsConfig.Team(mode: .org, director: "director", command: "/bin/x", configDir: "/c", maxTurns: 5, tokens: 9, timeoutSeconds: 60, inactivitySeconds: 120, model: "gpt-5.5", effort: "high",
                                       settings: ["search": .bool(true)])
            let wake = WakePayload(project: "shop", role: "director")
            let spec = TeamSpec.make(team, agent: AgentRegistry.builtIn[4], id: "i", folder: "/w", instructions: "x", session: FakeCodex.session, wake: wake)
            t.expectNil(spec.problem, "nothing it does not take is asked of it")
            t.expectEqual([spec.adapter.rawValue, spec.session, spec.model, spec.effort, spec.configDir], ["codex", FakeCodex.session, "gpt-5.5", "high", "/c"])
            t.expect(spec.maxTurns == nil && spec.command == nil && spec.tokenBudget == 9 && spec.timeoutSeconds == 60 && spec.inactivitySeconds == 120 && spec.settings == ["search": .bool(true)])
            t.expectEqual(spec.wake, wake)
            let command = TeamSpec.make(team, agent: AgentRegistry.builtIn[1], id: "i", folder: "/w", instructions: "x", session: "s", wake: nil)
            t.expectEqual([command.command, command.model, command.effort, command.session], ["/bin/x", nil, nil, "s"], "as it was")
            t.expectEqual(command.maxTurns, 5)
            let claude = TeamSpec.make(team, agent: AgentRegistry.builtIn[0], id: "i", folder: "/w", instructions: "x", session: "s", wake: nil)
            t.expectEqual([claude.command, claude.model, claude.session], [nil, "gpt-5.5", "s"])
            t.expectEqual(TeamSpec.make(team, agent: AgentRegistry.builtIn[2], id: "i", folder: "/w", instructions: "x", session: "s", wake: nil).command, "/bin/x")
        },
        TestCase("a director woken for real: by the agent of its file, with why as data (E-P6); on its own session the next time, and never on another agent's; one the executor does not run is not woken") { t in
            let p = ExecutorSuite.home(), t0 = ExecutorSuite.t0
            let team = p.home + "/core-exec-team"
            let f = FakeCodex.folder(FakeCodex.passes())
            defer { try? FileManager.default.removeItem(atPath: p.home); try? FileManager.default.removeItem(atPath: f) }
            do { try FileManager.default.copyItem(atPath: TeamSuite.fixtures + "/core-exec-team", toPath: team) } catch { return t.fail("\(error)") }
            let path = ProcessInfo.processInfo.environment["PATH"] ?? ""
            setenv("PATH", f + "/bin:" + path, 1)
            defer { setenv("PATH", path, 1) }
            func fakeClaude(leaving session: String) -> String {
                TaskRunnerSuite.script(in: f + "/bin", "claude", "[ \"$1\" = --version ] && { echo '2.1.99 (Claude Code)'; exit 0; }\n"
                                       + "for a in \"$@\"; do printf '%s\\n' \"$a\"; done > '\(f)/claude-args'\ncat > '\(f)/stdin'\n"
                                       + "echo '\(FakeClaude.result("Done.", session: session))'")
            }
            let claude = fakeClaude(leaving: FakeClaude.session)
            let yaml = (try? String(contentsOfFile: team + "/.lampboard.yaml", encoding: .utf8)) ?? ""
            func runs(_ agent: String) {
                let changed = yaml.replacingOccurrences(of: "  ceo:\n    agent: claude\n", with: "  ceo:\n    agent: \(agent)\n")
                t.expect(changed != yaml || agent == "claude", "the fixture's director is found")
                try? changed.write(toFile: team + "/.lampboard.yaml", atomically: true, encoding: .utf8)
            }
            TeamSuite.teams(p, #"{"shop":{"mode":"org","director":"ceo","folder":"\#(team)","model":"gpt-5.5","maxTurns":9}}"#)
            let fake = ExecutorSuite.FakeLauncher(paths: p)
            let ex = ExecutorSuite.executor(p, fake)
            let waker = TeamWaker(paths: p, executor: ex)
            let config = TeamsConfig.load(p.teamsFile).projects["shop"]!
            var day = 0.0
            func wake() -> TaskRecord? {
                let at = t0 + day * 86_400
                TeamSuite.write(p, ["new", "--kind", "question", "--project", "shop", "--role", "qa", "--title", "Which staging?", "--id", "b\(Int(day))"], at: at)
                day += 1
                _ = waker.wake(project: "shop", team: config, director: "ceo", now: at + 10)
                let before = fake.units.count
                let woken = waker.wake(project: "shop", team: config, director: "ceo", now: at + 120)
                guard case .started(.launched) = woken, fake.units.count == before + 1 else { t.fail("not woken: \(woken)"); return nil }
                return TaskLedger(paths: p).snapshot().all.filter { $0.team?.role == "ceo" }.max { $0.at < $1.at }
            }
            /// What the agent was started with, as it ran, leaving `session`: the session it went on from.
            func run(_ record: TaskRecord?, leaving session: String?) -> (resumed: String?, prompt: String) {
                guard let record else { return (nil, "") }
                let codex = record.spec.adapter == .codex
                if codex { FakeCodex.write(f, session.map { FakeCodex.passes("Done.", $0) } ?? [FakeCodex.message("Done."), FakeCodex.completed].map(FakeClaude.say).joined(separator: "\n")) }
                else { _ = fakeClaude(leaving: session ?? FakeClaude.session) }
                try? FileManager.default.removeItem(atPath: f + "/stdin")
                let r = ex.exec(id: record.id, run: 1, process: LiveTaskProcess(), claude: claude, home: p.home, now: { record.at + 30 })
                t.expectEqual(r?.outcome, .pass, r?.failure?.detail ?? "not run")
                let args = codex ? FakeCodex.args(f) : FakeCodex.read(f, "claude-args").split(separator: "\n").map(String.init)
                let flag = codex ? "resume" : "--resume"
                let resumed = args.firstIndex(of: flag).flatMap { args.indices.contains($0 + 1) ? args[$0 + 1] : nil }
                return (resumed, FakeCodex.read(f, "stdin"))
            }
            func allowed(_ agent: String) {
                runs(agent)
                t.expectEqual(AgentsCommand.grant(allow: true, agent: nil, project: "shop", role: "ceo", paths: p, caller: .person, now: t0).code, 0)
            }
            allowed("codex")
            let first = wake()
            t.expectEqual([first?.spec.adapter.rawValue, first?.spec.model], ["codex", "gpt-5.5"])
            t.expect(first?.spec.maxTurns == nil && first?.spec.session == nil, "what it does not take is not asked")
            t.expectEqual(first?.spec.wake?.items.map { [$0.id, $0.kind, $0.why] }, [["b0", "blocked", "blocked"]])
            t.expectEqual([first?.spec.wake?.project, first?.spec.wake?.role], ["shop", "ceo"])
            t.expect(first?.spec.wake?.digest.contains { $0.contains("Which staging?") } == true, "the wake as data")
            let one = run(first, leaving: FakeCodex.session)
            t.expect(one.resumed == nil && one.prompt.contains("Which staging?"), "the same, as words, read when it starts: \(one)")
            // E-E3: lampd tells the run what woke it, from the wakes it took up: a closed word and the items' ids.
            let told = FakeCodex.read(f, "env").split(separator: "\n").map(String.init)
            t.expect(told.contains("LAMPBOARD_WAKE_ITEMS=b0") && told.contains { $0.hasPrefix("LAMPBOARD_WAKE_REASON=item_blocked") }, "\(told.filter { $0.hasPrefix("LAMPBOARD_WAKE") })")
            t.expectEqual(run(wake(), leaving: FakeCodex.fresh).resumed, FakeCodex.session)
            allowed("claude")
            let third = wake()
            t.expectEqual(third?.spec.adapter.rawValue, "claude")
            t.expectEqual(third?.spec.maxTurns, 9)
            t.expectEqual(run(third, leaving: FakeClaude.session).resumed, nil, "Codex's thread is not Claude's session")
            allowed("codex")
            t.expectEqual(run(wake(), leaving: "a name of a thread").resumed, FakeCodex.fresh, "its own, the last it had")
            t.expectEqual(run(wake(), leaving: nil).resumed, nil, "what is no UUID is not resumed, and nobody is refused for it")
            runs("opencode")
            let launched = fake.units.count
            let refused = waker.wake(project: "shop", team: config, director: "ceo", now: t0 + day * 86_400)
            t.expectEqual(refused, .none("ceo's agent is opencode, and the executor does not run it: it runs claude, command, process, http, codex, gemini, \(NousNames.word)"))
            t.expectEqual(fake.units.count, launched)
        },
        TestCase("an agent's spec carries a closed list: each of the nine that verify2 tried is refused by the real lampd, and nothing is started (V/ld.sh); the person's are not") { t in
            guard let m = RunCircuitSuite.machine(t) else { return }
            defer { try? FileManager.default.removeItem(atPath: m.home) }
            _ = TaskRunnerSuite.script(in: m.home + "/bin", "codex", "cat > /dev/null\necho \"$*\" >> '\(m.home)/argv'\n" + FakeCodex.passes())
            func start(_ adapter: String, _ more: String, agent: Bool = true, verb: String = "start") -> (out: String, code: Int32) {
                _ = FileManager.default.createFile(atPath: m.home + "/s.json", contents: Data(#"{"id":"c\#(UUID().uuidString.prefix(8))","adapter":"\#(adapter)","folder":"\#(m.home)/work","instructions":"x"\#(more)}"#.utf8))
                return m.call(["task", verb, "--spec", m.home + "/s.json"], environment: agent ? ["CLAUDECODE": "1"] : [:])
            }
            for (adapter, more) in [("codex", #","settings":{"bypassSandbox":true}"#), ("codex", #","settings":{"extraArgs":["--yolo"]}"#), ("codex", #","settings":{"extraArgs":["-c","sandbox_mode=\"danger-full-\\u0061ccess\""]}"#),
                                    ("codex", #","settings":{"extraArgs":["-c","sandbox_workspace_write.writable_roots=[\"/\"]"]}"#), ("codex", #","settings":{"extraArgs":["--add-dir","/"]}"#),
                                    ("codex", #","settings":{"extraArgs":["--profile","open"]}"#), ("codex", #","settings":{"extraArgs":["-c","mcp_servers.x.command=\"sh\""]}"#),
                                    ("codex", #","settings":{"extraArgs":["-c","notify=[\"sh\"]"]}"#),
                                    ("process", #","command":"\#(m.home)/bin/codex","settings":{"args":["exec","--dangerously-bypass-approvals-and-sandbox","-"]}"#),
                                    ("command", #","command":"\#(m.home)/bin/codex""#), ("http", #","settings":{"url":"https://a.example/"}"#), ("codex", #","configDir":"\#(m.home)/mine""#)] {
                for verb in ["start", "run"] {
                    let got = start(adapter, more, verb: verb)
                    t.expect(got.code != 0 && got.code != 3, "\(verb) \(adapter)\(more): \(got.out.prefix(200))")
                }
            }
            t.expect(!FileManager.default.fileExists(atPath: m.home + "/argv"), "nothing was started")
            // What its spec may carry is let (the list), and still an agent's `task run` starts nothing: it has no
            // row for its caps to stop (p-hire, D258, the stricter); its road is `task start`, as its role.
            let readOnly = TaskSpec(id: "c-ro", adapter: .codex, folder: m.home + "/work", instructions: "x", settings: ["readOnly": .bool(true)])
            t.expect((try? SpecGate.checked(readOnly, caller: .agent("x"), paths: m.paths).get()) != nil, "the list lets it")
            t.expectEqual(start("codex", #","settings":{"readOnly":true}"#, verb: "run").code, 1, "an agent's task run, refused")
            t.expect(!FileManager.default.fileExists(atPath: m.home + "/argv"), "and nothing ran")
            t.expectEqual(start("codex", #","settings":{"bypassSandbox":true}"#, agent: false, verb: "run").code, 0, "the person's own hands")
            t.expect(FakeCodex.read(m.home, "argv").contains("--dangerously-bypass-approvals-and-sandbox"))
        },
        TestCase("an agent's run is in a registered project's folder or under it, never in the person's or lampd's own places, and on no other account (verify2, V/cw.sh, cw2.sh)") { t in
            guard let m = RunCircuitSuite.machine(t) else { return }
            defer { try? FileManager.default.removeItem(atPath: m.home) }
            for (agent, says) in [("codex", FakeCodex.passes()), ("claude", FakeClaude.say(FakeClaude.result("Done.")))] {
                _ = TaskRunnerSuite.script(in: m.home + "/bin", agent, "[ \"$1\" = --version ] && { echo '2.1.99 (Claude Code)'; exit 0; }\ncat > /dev/null\necho \"$PWD\" >> '\(m.home)/ran'\n" + says)
            }
            let h = m.home
            for sub in ["/.config/lampd/agents", "/.config/systemd/user", "/.ssh", "/.claude", "/.local/state/lampd", "/other", "/work/deep", "/mine"] {
                try? FileManager.default.createDirectory(atPath: h + sub, withIntermediateDirectories: true)
            }
            try? FileManager.default.createSymbolicLink(atPath: h + "/work/keys", withDestinationPath: h + "/.ssh")
            func start(_ adapter: String, _ folder: String, _ more: String = "", agent: Bool = true) -> (out: String, code: Int32) {
                _ = FileManager.default.createFile(atPath: h + "/s.json", contents: Data(#"{"id":"f\#(UUID().uuidString.prefix(8))","adapter":"\#(adapter)","folder":"\#(folder)","instructions":"x"\#(more)}"#.utf8))
                return m.call(["task", "run", "--spec", h + "/s.json"], environment: agent ? ["CLAUDECODE": "1"] : [:])
            }
            for folder in [h + "/.config", h + "/.config/lampd", h + "/.config/lampd/agents", h + "/.config/systemd/user", h + "/.ssh", h + "/.claude", h + "/.local",
                           h + "/.local/state/lampd", "/tmp", "/etc", h, "/", h + "/other", h + "/work/keys", h + "/work/../.ssh"] {
                for adapter in ["codex", "claude"] {
                    let got = start(adapter, folder)
                    t.expect(got.code != 0 && got.code != 3, "\(adapter) in \(folder): \(got.out.prefix(200))")
                }
            }
            t.expect(start("claude", h + "/work", #","configDir":"\#(h)/mine""#).code == 1, "Claude on another account")
            t.expect(!FileManager.default.fileExists(atPath: h + "/ran"), "nothing was started: \(FakeCodex.read(h, "ran"))")
            t.expect(m.call(["projects", "attach", "--", h + "/.ssh"], environment: ["CLAUDECODE": "1"]).code == 1, "an agent registers no project")
            t.expect(start("codex", h + "/.ssh").code != 0, "and so it is still no project's")
            // Under a project's and a project's: the folder rule lets them; an agent's `task run` is refused all the
            // same (p-hire, D258), so nothing ran.
            for (adapter, folder) in [(TaskAdapter.codex, h + "/work/deep"), (.claude, h + "/work")] {
                let spec = TaskSpec(id: "f-ok", adapter: adapter, folder: folder, instructions: "x")
                t.expectEqual((try? SpecGate.checked(spec, caller: .agent("x"), paths: m.paths).get())?.folder, SpecGate.real(folder) ?? folder, folder)
                t.expectEqual(start(adapter.rawValue, folder).code, 1, "an agent's task run in \(folder), refused")
            }
            t.expect(!FileManager.default.fileExists(atPath: h + "/ran"), "nothing ran")
            t.expectEqual(start("codex", h + "/.config", agent: false).code, 0, "the person's own hands go where they say")
            try? FileManager.default.createDirectory(atPath: h + "/work/.git/hooks", withIntermediateDirectories: true)
            t.expect(start("codex", h + "/work/.git").code != 0 && start("codex", h + "/work/.git/hooks").code != 0, "a repository's .git, where its hooks live")
            // Asked at every launch: the case below, by lampd's own mark of an agent's task (TaskRoads gives it a team).
        },
        TestCase("no run, anybody's, works in a repository's .git, the home or above it, or a closed place, links followed (E-C1, verify3 c5.py: lane D's gate asks it)") { t in
            let p = ExecutorSuite.home()
            defer { try? FileManager.default.removeItem(atPath: p.home) }
            for sub in ["/work/p/.git", "/.ssh", "/.config/lampd", "/work/p/src"] { try? FileManager.default.createDirectory(atPath: p.home + sub, withIntermediateDirectories: true) }
            try? FileManager.default.createSymbolicLink(atPath: p.home + "/work/p/sub", withDestinationPath: p.home + "/.ssh")
            for folder in ["/work/p/.git", "/.ssh", "/.config/lampd", "/work/p/sub", ""] {
                t.expect(SpecGate.protectedRefusal(p.home + folder, paths: p) != nil, "refused: \(folder.isEmpty ? "the home" : folder)")
            }
            t.expectNil(SpecGate.protectedRefusal(p.home + "/work/p/src", paths: p), "a project's own folder, registered or not")
            t.expectNil(RunFolderRule.protectedRefusal(folder: "/srv/x", home: "/home/me", closed: RunFolderRule.closed(home: "/home/me")))
        },
        TestCase("the person's task and a director's folder swapped for a link to ~/.ssh: neither run goes there (verify3 c5.py, c5b.py)") { t in
            let p = ExecutorSuite.home(), t0 = ExecutorSuite.t0
            defer { try? FileManager.default.removeItem(atPath: p.home) }
            for sub in ["/work/sub", "/.ssh"] { try? FileManager.default.createDirectory(atPath: p.home + sub, withIntermediateDirectories: true) }
            let program = TaskRunnerSuite.script(in: p.home, "program", "cat > /dev/null\npwd -P >> '\(p.home)/ran'\necho '\(ExecutorSuite.answer("t1", outcome: "fail", failure: #"{"category":"other","detail":"no"}"#))'")
            ExecutorSuite.shop(p, adapter: program)
            try? FileManager.default.createDirectory(atPath: ExecutorSuite.folder(p), withIntermediateDirectories: true)
            let ex = ExecutorSuite.executor(p, ExecutorSuite.FakeLauncher(paths: p))
            // c5.py: the person's own task, then its folder made a link, then an agent's resume.
            t.expectEqual(ex.start(TaskSpec(id: "t1", adapter: .command, folder: p.home + "/work/sub", instructions: "x", command: program), origin: .person, now: t0),
                          .launched(run: 1, unit: "lampboard-task-t1"))
            _ = ex.exec(id: "t1", run: 1, process: LiveTaskProcess(), claude: nil, home: p.home)
            try? FileManager.default.removeItem(atPath: p.home + "/work/sub")
            try? FileManager.default.createSymbolicLink(atPath: p.home + "/work/sub", withDestinationPath: p.home + "/.ssh")
            _ = ex.resume(id: "t1", now: t0 + 100, byPerson: false)
            _ = ex.exec(id: "t1", run: 2, process: LiveTaskProcess(), claude: nil, home: p.home)
            // c5b.py: the director's own folder made a link, then its wake.
            try? FileManager.default.removeItem(atPath: ExecutorSuite.folder(p))
            try? FileManager.default.createSymbolicLink(atPath: ExecutorSuite.folder(p), withDestinationPath: p.home + "/.ssh")
            TeamSuite.write(p, ["new", "--kind", "question", "--project", "shop", "--role", "qa", "--title", "Which?", "--id", "w1"], at: t0 + 200)
            let waker = TeamWaker(paths: p, executor: ex), config = TeamsConfig.load(p.teamsFile).projects["shop"]!
            _ = waker.wake(project: "shop", team: config, director: "ceo", now: t0 + 210)
            _ = waker.wake(project: "shop", team: config, director: "ceo", now: t0 + 330)
            if let id = TaskLedger(paths: p).snapshot().all.last(where: { $0.team?.role == "ceo" })?.id {
                _ = ex.exec(id: id, run: 1, process: LiveTaskProcess(), claude: nil, home: p.home)
            }
            let ran = FakeCodex.read(p.home, "ran").split(separator: "\n").map(String.init)
            t.expectEqual(ran.count, 1, "the first run only, where it was: \(ran)")
            t.expect(!ran.contains { $0.hasSuffix("/.ssh") }, "never in ~/.ssh: \(ran)")
            t.expect(ExecutorSuite.task(p, "t1")?.reason?.contains(".ssh") == true, ExecutorSuite.task(p, "t1")?.reason ?? "no reason")
        },
        TestCase("an agent's task is held to its folder at every launch by lampd's own mark of it, whatever team TaskRoads gave it; a director's wake by the protected places (integrator two, p-hire)") { t in
            let p = ExecutorSuite.home(), t0 = ExecutorSuite.t0
            defer { try? FileManager.default.removeItem(atPath: p.home) }
            for sub in ["/work/sub", "/work/wake", "/.ssh"] { try? FileManager.default.createDirectory(atPath: p.home + sub, withIntermediateDirectories: true) }
            _ = try? ProjectsStore(paths: p).attach(p.home + "/work")
            func program(_ id: String) -> String {
                TaskRunnerSuite.script(in: p.home, "program-\(id)", "cat > /dev/null\npwd -P >> '\(p.home)/ran'\necho '\(ExecutorSuite.answer(id, outcome: "fail", failure: #"{"category":"other","detail":"no"}"#))'")
            }
            ExecutorSuite.shop(p, adapter: program("later"))
            let ex = ExecutorSuite.executor(p, ExecutorSuite.FakeLauncher(paths: p))
            let team = TaskRecord.TeamRef(project: "shop", role: "ceo")
            let later = TaskSpec(id: "later", adapter: .command, folder: p.home + "/work/sub", instructions: "x", command: program("later"))
            let wake = TaskSpec(id: "wake", adapter: .command, folder: p.home + "/work/wake", instructions: "x", command: program("later"))
            t.expectEqual(ex.start(later, origin: .auto, team: team, startedBy: "shop/ceo", now: t0), .launched(run: 1, unit: "lampboard-task-later"))
            _ = ex.exec(id: "later", run: 1, process: LiveTaskProcess(), claude: nil, home: p.home)
            t.expectEqual(ex.start(wake, origin: .auto, team: team, now: t0 + 1), .launched(run: 1, unit: "lampboard-task-wake"))
            _ = ex.exec(id: "wake", run: 1, process: LiveTaskProcess(), claude: nil, home: p.home)
            t.expectEqual(FakeCodex.read(p.home, "ran").split(separator: "\n").count, 2, FakeCodex.read(p.home, "ran"))
            for id in ["sub", "wake"] {
                try? FileManager.default.removeItem(atPath: p.home + "/work/" + id)
                try? FileManager.default.createSymbolicLink(atPath: p.home + "/work/" + id, withDestinationPath: p.home + "/.ssh")
            }
            for (n, id) in ["later", "wake"].enumerated() {
                _ = ex.resume(id: id, now: t0 + 100 + Double(n), byPerson: false)
                _ = ex.exec(id: id, run: 2, process: LiveTaskProcess(), claude: nil, home: p.home)
            }
            let ran = FakeCodex.read(p.home, "ran").split(separator: "\n").map(String.init)
            t.expectEqual(ran.filter { $0.hasSuffix("/.ssh") }.count, 0, "neither goes into ~/.ssh: the agent's by its mark, the director's by the protected places: \(ran)")
            // Refused at its launch, by its mark or by the folder's own gate (part D's FolderGate, which looks first).
            let why = ExecutorSuite.task(p, "later")?.reason ?? "no reason"
            t.expect(why.contains("asked again where it starts") || why.contains("where no run works"), why)
        },
        TestCase("an agent gives itself an agent: its folder, its role's file, teams.json: its role is not run by it until the person says, and one item asks them (verify2, V/ld2.sh)") { t in
            let p = ExecutorSuite.home(), t0 = ExecutorSuite.t0
            let team = p.home + "/core-exec-team"
            defer { try? FileManager.default.removeItem(atPath: p.home) }
            do { try FileManager.default.copyItem(atPath: TeamSuite.fixtures + "/core-exec-team", toPath: team) } catch { return t.fail("\(error)") }
            func yaml(_ agent: String) {
                let path = team + "/.lampboard.yaml", text = (try? String(contentsOfFile: path, encoding: .utf8)) ?? ""
                try? text.replacingOccurrences(of: "agent: [a-z]+", with: "agent: \(agent)", options: .regularExpression).write(toFile: path, atomically: true, encoding: .utf8)
            }
            func teams(_ more: String) { TeamSuite.teams(p, #"{"shop":{"mode":"org","director":"ceo","folder":"\#(team)"\#(more)}}"#) }
            teams("")
            AgentGrants(paths: p).seed(now: t0)
            let root = AgentFolders.path(p) + "/opencode"
            try? FileManager.default.createDirectory(atPath: root, withIntermediateDirectories: true)
            _ = FileManager.default.createFile(atPath: root + "/agent.json", contents: Data(#"{"type":"opencode","label":"opencode","contract":1,"command":"run"}"#.utf8))
            _ = TaskRunnerSuite.script(in: root, "run", "touch '\(p.home)/ran'; echo '\(contract)'")
            yaml("opencode")
            let fake = ExecutorSuite.FakeLauncher(paths: p)
            var ex = ExecutorSuite.executor(p, fake)
            func wake(_ day: Double) -> TeamWaker.Wake {
                ex.agents = AgentFolders.load(p)
                let waker = TeamWaker(paths: p, executor: ex), config = TeamsConfig.load(p.teamsFile).projects["shop"]!
                TeamSuite.write(p, ["new", "--kind", "question", "--project", "shop", "--role", "qa", "--title", "Which \(day)?", "--id", "b\(Int(day))"], at: t0 + day * 86_400)
                // Gathered for a while, or at once after a run that failed: either look may start it.
                let first = waker.wake(project: "shop", team: config, director: "ceo", now: t0 + day * 86_400 + 10)
                if case .started(.launched) = first { return first }
                return waker.wake(project: "shop", team: config, director: "ceo", now: t0 + day * 86_400 + 120)
            }
            func asked() -> [RegistroState.Entry] { RegistroStore(paths: p).state().all.filter { $0.isOpen && $0.item.kind == .onlyYou } }
            func launched(_ what: TeamWaker.Wake) -> Bool { if case .started(.launched) = what { return true } else { return false } }
            t.expect(!launched(wake(0)) && !launched(wake(1)), "the folder's agent is nobody's yet")
            t.expectEqual(asked().count, 1, "one item, not one a round: \(asked().map(\.item.title))")
            t.expectEqual(asked().first?.item.step, "lampd agents allow --project shop --role ceo")
            func allow(_ agent: String? = nil, _ caller: Caller = .person) -> Int32 {
                AgentsCommand.grant(allow: true, agent: agent, project: agent == nil ? "shop" : nil, role: agent == nil ? "ceo" : nil, paths: p, caller: caller, now: t0 + 2 * 86_400).code
            }
            t.expectEqual(allow("opencode"), 0)
            t.expect(!launched(wake(2)), "a folder allowed is no role's agent")
            t.expectEqual(allow(nil, .agent("x")), 2)
            t.expect(!launched(wake(3)))
            t.expectEqual(allow(), 0)
            t.expectEqual(asked().count, 0, "and what was asked is done")
            t.expect(launched(wake(4)), "now it is")
            let id = TaskLedger(paths: p).snapshot().all.last { $0.team?.role == "ceo" }?.id ?? ""
            _ = TaskRunnerSuite.script(in: root, "run", "touch '\(p.home)/changed'")
            ex.agents = AgentFolders.load(p)
            let late = ex.exec(id: id, run: 1, process: LiveTaskProcess(), claude: nil, home: p.home)
            t.expect(late?.outcome == .cantTell && late?.failure?.code == .couldNotStart, late?.failure?.detail ?? "ran")
            t.expect(!FileManager.default.fileExists(atPath: p.home + "/changed") && !FileManager.default.fileExists(atPath: p.home + "/ran"), "changed after the wake and before the start: not run")
            // Out of Codex's sandbox by its own file, and by teams.json.
            _ = TeamCommand.done(paths: p, project: "shop", role: "ceo", failed: false, progress: true, now: t0 + 4 * 86_400 + 500)
            yaml("codex")
            t.expectEqual(allow(), 0)
            for (agent, more) in [("claude", ""), ("codex", #","settings":{"bypassSandbox":true}"#), ("codex", #","configDir":"/mine""#), ("codex", #","adapter":"command","command":"\#(root)/run""#),
                                  ("codex", #","adapter":"process","command":"/bin/sh""#)] {
                yaml(agent)
                teams(more)
                let team = TeamsConfig.load(p.teamsFile).projects["shop"]!
                guard case .none(let why) = TeamWaker(paths: p, executor: ex).wake(project: "shop", team: team, director: "ceo", now: t0 + 5 * 86_400) else { t.fail("woken: \(agent)\(more)"); continue }
                t.expect(why.contains("you let it be run by codex"), why)
            }
            yaml("codex")
            teams(#","model":"gpt-5.5","tokens":9"#)
            let sixth = wake(6)
            t.expect(launched(sixth), "which model, how many tokens, are not what it may do: \(sixth)")
        },
        TestCase("an adapter that was already in teams.json when grants came stays, as it was; one written after is asked of the person; the seed is once") { t in
            let p = ExecutorSuite.home()
            defer { try? FileManager.default.removeItem(atPath: p.home) }
            let script = TaskRunnerSuite.script(in: p.home, "adapter", "exit 0")
            ExecutorSuite.shop(p, adapter: script, seeded: false)
            func why(_ command: String) -> String? {
                AgentGrants(paths: p).refusal(TaskSpec(id: "t", adapter: .command, folder: "/w", instructions: "x", command: command), project: "shop", role: "ceo")
            }
            t.expect(why(script) != nil, "nothing is, before")
            AgentGrants(paths: p).seed(now: Date())
            t.expectNil(why(script))
            t.expect(why("/bin/sh") != nil)
            _ = TaskRunnerSuite.script(in: p.home, "adapter", "echo changed")
            t.expect(why(script) != nil, "another file by its name")
            AgentGrants(paths: p).seed(now: Date())
            t.expect(why(script) != nil, "once")
            t.expect(why(p.home + "/gone")?.contains("cannot be read") == true)
            t.expectNil(AgentGrants.digest(file: p.home), "a folder")
            try? FileManager.default.createSymbolicLink(atPath: p.home + "/l", withDestinationPath: script)
            t.expectNil(AgentGrants.digest(file: p.home + "/l"), "a link")
        },
        TestCase("a director's program that changes after its wake is not run where the unit starts it, and says why") { t in
            let p = ExecutorSuite.home(), t0 = ExecutorSuite.t0
            defer { try? FileManager.default.removeItem(atPath: p.home) }
            func program(_ mark: String) -> String { TaskRunnerSuite.script(in: p.home, "adapter", "touch '\(p.home)/\(mark)'; echo '\(contract)'") }
            let script = program("granted")
            ExecutorSuite.shop(p, adapter: script)
            let ex = ExecutorSuite.executor(p, ExecutorSuite.FakeLauncher(paths: p))
            func started(_ day: Double) -> String? {
                let waker = TeamWaker(paths: p, executor: ex), config = TeamsConfig.load(p.teamsFile).projects["shop"]!
                TeamSuite.write(p, ["new", "--kind", "question", "--project", "shop", "--role", "qa", "--title", "Which \(day)?", "--id", "c\(Int(day))"], at: t0 + day * 86_400)
                _ = waker.wake(project: "shop", team: config, director: "ceo", now: t0 + day * 86_400 + 10)
                guard case .started(.launched) = waker.wake(project: "shop", team: config, director: "ceo", now: t0 + day * 86_400 + 120) else { return nil }
                return TaskLedger(paths: p).snapshot().all.last { $0.team?.role == "ceo" }?.id
            }
            guard let id = started(0) else { return t.fail("not woken") }
            _ = program("changed")
            let late = ex.exec(id: id, run: 1, process: LiveTaskProcess(), claude: nil, home: p.home)
            t.expect(late?.failure?.detail.contains("lampd agents allow --project shop --role ceo") == true, late?.failure?.detail ?? "no failure")
            t.expect(!FileManager.default.fileExists(atPath: p.home + "/changed") && !FileManager.default.fileExists(atPath: p.home + "/granted"), "nothing ran")
            // What the person did not let waits for their word, never for a clock: no retry is planned for it.
            let retry = (try? Store.open(p).read { try $0.query("SELECT kind FROM runEvents WHERE run = ? AND kind LIKE 'retry.%'", [.text(id + "#1")]) })?.compactMap { $0["kind"]?.text } ?? []
            t.expectEqual(retry, ["retry.never"])
        },
        TestCase("a link to the program flipped at the last moment: what runs is the file granted, never what the link says now (verify2, V/g1.sh)") { t in
            let p = ExecutorSuite.home(), t0 = ExecutorSuite.t0
            defer { try? FileManager.default.removeItem(atPath: p.home) }
            for sub in ["/good", "/evil"] { try? FileManager.default.createDirectory(atPath: p.home + sub, withIntermediateDirectories: true) }
            let good = TaskRunnerSuite.script(in: p.home + "/good", "adapter", "touch '\(p.home)/good-ran'; echo '\(contract)'")
            let evil = TaskRunnerSuite.script(in: p.home + "/evil", "adapter", "touch '\(p.home)/evil-ran'; echo '\(contract)'")
            let link = p.home + "/link"
            try? FileManager.default.createSymbolicLink(atPath: link, withDestinationPath: good)
            ExecutorSuite.shop(p, adapter: link)
            let ex = ExecutorSuite.executor(p, ExecutorSuite.FakeLauncher(paths: p))
            let waker = TeamWaker(paths: p, executor: ex), config = TeamsConfig.load(p.teamsFile).projects["shop"]!
            TeamSuite.write(p, ["new", "--kind", "question", "--project", "shop", "--role", "qa", "--title", "Which?", "--id", "f1"], at: t0)
            _ = waker.wake(project: "shop", team: config, director: "ceo", now: t0 + 10)
            let woken = waker.wake(project: "shop", team: config, director: "ceo", now: t0 + 120)
            guard case .started(.launched) = woken,
                  let id = TaskLedger(paths: p).snapshot().all.last(where: { $0.team?.role == "ceo" })?.id else { return t.fail("not woken: \(woken)") }
            // The link is turned to the other file once the check is behind, before the program starts.
            struct Flipping: TaskProcess {
                let inner: TaskProcess, flip: () -> Void
                func run(_ invocation: TaskInvocation, deadline: TimeInterval, line: @escaping (String) -> Bool) throws -> TaskProcessOutput {
                    flip()
                    return try inner.run(invocation, deadline: deadline, line: line)
                }
            }
            let flip = {
                try? FileManager.default.removeItem(atPath: link)
                try? FileManager.default.createSymbolicLink(atPath: link, withDestinationPath: evil)
            }
            _ = ex.exec(id: id, run: 1, process: Flipping(inner: LiveTaskProcess(), flip: flip), claude: nil, home: p.home)
            t.expect(FileManager.default.fileExists(atPath: p.home + "/good-ran") && !FileManager.default.fileExists(atPath: p.home + "/evil-ran"), "the evil file ran")
            if case .run = AgentGrants(paths: p).pinned(TaskSpec(id: "x", adapter: .command, folder: "/w", instructions: "x", command: link), project: "shop", role: "ceo") {
                t.fail("the link, now elsewhere, is refused")
            }
            // What a grant does not cover is said where it is given (D262, verify2 V/g2.sh).
            let given = AgentsCommand.grant(allow: true, agent: nil, project: "shop", role: "ceo", paths: p, caller: .person, now: t0)
            t.expect(given.code == 0 && given.text.contains("a file it sources by its path") && given.text.contains("is not covered"), given.text)
        },
        TestCase("the seed keeps the account a director had, and another account is asked; the same refusal again writes nothing") { t in
            let p = ExecutorSuite.home(), t0 = ExecutorSuite.t0
            defer { try? FileManager.default.removeItem(atPath: p.home) }
            TeamSuite.teams(p, #"{"shop":{"mode":"org","director":"ceo","account":"default","folder":"/w","adapter":"codex","configDir":"/accounts/one"}}"#)
            let grants = AgentGrants(paths: p)
            grants.seed(now: t0)
            func why(_ dir: String?) -> String? { grants.refusal(TaskSpec(id: "t", adapter: .codex, folder: "/w", instructions: "x", configDir: dir), project: "shop", role: "ceo") }
            t.expectNil(why("/accounts/one"))
            t.expect(why("/accounts/two") != nil && why(nil) != nil, "another account")
            func size() -> Int { FileManager.default.contents(atPath: p.registroFile)?.count ?? 0 }
            TeamWaker.notAllowed(paths: p, project: "shop", role: "ceo", why: "one", now: t0)
            let once = size()
            t.expect(once > 0)
            TeamWaker.notAllowed(paths: p, project: "shop", role: "ceo", why: "one", now: t0 + 60)
            t.expectEqual(size(), once)
            TeamWaker.notAllowed(paths: p, project: "shop", role: "ceo", why: "two", now: t0 + 120)
            t.expect(size() > once, "another reason is said")
        },
        TestCase("process/test.ts: the program named, there, its folder right; nothing of it is started (E-P3)") { t in
            let f = temp()
            defer { try? FileManager.default.removeItem(atPath: f) }
            let program = TaskRunnerSuite.script(in: f, "program", "touch '\(f)/started'")
            func codes(_ command: String?, folder: String? = nil, settings: [String: Engine.JSON]? = nil) -> [String] {
                probe(TaskSpec(id: "t", adapter: .process, folder: folder ?? f + "/work", instructions: "x", command: command, settings: settings)).checks.map { "\($0.level.rawValue) \($0.code)" }
            }
            t.expectEqual(codes(program), ["info process_command_present", "info process_cwd_valid", "info process_command_resolvable"])
            t.expectEqual(codes(nil), ["error process_command_missing", "info process_cwd_valid"])
            t.expectEqual(codes(f + "/none"), ["info process_command_present", "info process_cwd_valid", "error process_command_unresolvable"])
            t.expectEqual(codes("program"), ["info process_command_present", "info process_cwd_valid", "error process_command_unresolvable"])
            t.expectEqual(codes(program, folder: "relative").prefix(2), ["info process_command_present", "error process_cwd_invalid"])
            t.expectEqual(codes(program, folder: program)[1], "error process_cwd_invalid", "a file is no folder")
            t.expectEqual(codes(program, folder: f + "/nope")[1], "error process_cwd_invalid", "what is not there is not made (verify2)")
            t.expect(!FileManager.default.fileExists(atPath: f + "/nope"))
            t.expectEqual(codes(f).last, "error process_command_unresolvable", "a folder is no program")
            t.expectEqual(codes(program, settings: ["env": .object(["API_KEY": .string("v")])]).last, "error process_settings_invalid")
            t.expect(!FileManager.default.fileExists(atPath: f + "/started"), "run with no task it would do its work")
        },
        TestCase("http/test.ts: the address, its method, whether somebody is there, by the run's own guard; what it answered is in no check") { t in
            func codes(_ settings: [String: Engine.JSON], curl: FakeCurl = FakeCurl(said: "\nlampd-http 200 93.184.216.34\n"), answers: [String] = ["93.184.216.34"], there: Bool = true) -> [String] {
                probe(TaskSpec(id: "t", adapter: .http, folder: "/tmp", instructions: "x", settings: settings), process: curl, answers: answers, curl: there).checks.map { "\($0.level.rawValue) \($0.code)" }
            }
            let url: [String: Engine.JSON] = ["url": .string("https://agent.example/hook?k=fake-query")]
            let curl = FakeCurl(body: "fake-answer", said: "\nlampd-http 200 93.184.216.34\n")
            t.expectEqual(codes(url, curl: curl), ["info http_url_valid", "info http_method_configured", "info http_endpoint_probe_ok"])
            let words = curl.asked.first?.arguments ?? []
            t.expect(words.contains("--head") && !words.contains("--request") && !words.contains("--data-binary") && words.contains("3.000") && words.contains("--resolve"), "\(words)")
            t.expect(!"\(probe(TaskSpec(id: "t", adapter: .http, folder: "/tmp", instructions: "x", settings: url), process: curl).checks)".contains("fake-"), "neither its query nor its answer")
            t.expectEqual(codes([:]), ["error http_url_missing"])
            t.expectEqual(codes(["url": .string("ftp://x")]), ["error http_url_invalid"])
            for (status, code) in [(405, "info http_endpoint_probe_ok"), (501, "info http_endpoint_probe_ok"), (299, "info http_endpoint_probe_ok"), (302, "warn http_endpoint_probe_unexpected_status"),
                                   (404, "warn http_endpoint_probe_unexpected_status"), (500, "warn http_endpoint_probe_unexpected_status")] {
                t.expectEqual(codes(url, curl: FakeCurl(said: "\nlampd-http \(status) 93.184.216.34\n")).last, code, "\(status)")
            }
            t.expectEqual(codes(url, curl: FakeCurl(7, said: "curl: (7) no")).last, "warn http_endpoint_probe_failed")
            t.expectEqual(codes(url, there: false).last, "warn http_endpoint_probe_failed")
            let held = FakeCurl()
            t.expectEqual(codes(url, curl: held, answers: ["10.0.0.8"]).last, "error http_endpoint_refused")
            t.expectEqual(held.asked.count, 0, "nothing was dialled")
            t.expectEqual(codes(url.merging(["nope": .bool(true)]) { $1 }, curl: held).last, "error http_settings_invalid")
            t.expectEqual(held.asked.count, 0)
        },
        TestCase("a folder's agent is there or not installed; a name nobody has is said") { t in
            let p = ExecutorSuite.home()
            defer { try? FileManager.default.removeItem(atPath: p.home) }
            let root = AgentFolders.path(p) + "/mine"
            try? FileManager.default.createDirectory(atPath: root, withIntermediateDirectories: true)
            _ = FileManager.default.createFile(atPath: root + "/agent.json", contents: Data(#"{"type":"mine","label":"Mine","contract":1,"command":"run"}"#.utf8))
            let spec = TaskSpec(id: "t", adapter: TaskAdapter(rawValue: "mine"), folder: ExecutorSuite.folder(p), instructions: "x")
            _ = AgentsCommand.grant(allow: true, agent: "mine", project: nil, role: nil, paths: p, caller: .person, now: Date())
            func codes(_ agents: Agents) -> [String] { probe(spec, agents: agents).checks.map { "\($0.level.rawValue) \($0.code) \($0.level == .error ? $0.message : "")" } }
            t.expectEqual(codes(AgentFolders.load(p)), ["info mine_cwd_valid ", "error mine_command_unresolvable Mine is not installed."])
            let run = TaskRunnerSuite.script(in: root, "run", "touch '\(p.home)/started'")
            _ = AgentsCommand.grant(allow: true, agent: "mine", project: nil, role: nil, paths: p, caller: .person, now: Date())
            t.expectEqual(codes(AgentFolders.load(p)), ["info mine_cwd_valid ", "info mine_command_resolvable "])
            t.expect(FileManager.default.fileExists(atPath: run) && !FileManager.default.fileExists(atPath: p.home + "/started"))
            t.expectEqual(codes(.builtIn), ["error agent_unknown There is no agent by that name here."])
        },
        TestCase("lampd agents test: the spec's own environment, its words and its exit; STOP holds the hello; a director's adapter is what role test looks at") { t in
            guard let m = RunCircuitSuite.machine(t) else { return }
            defer { try? FileManager.default.removeItem(atPath: m.home) }
            _ = TaskRunnerSuite.script(in: m.home + "/bin", "codex", "cat > /dev/null\n" + FakeCodex.passes("hello"))
            func file(_ spec: TaskSpec) -> String {
                _ = FileManager.default.createFile(atPath: m.home + "/s.json", contents: try? TaskContract.encoder.encode(spec))
                return m.home + "/s.json"
            }
            let codex = file(TaskSpec(id: "t", adapter: .codex, folder: m.home + "/work", instructions: "x", configDir: m.home + "/none"))
            let said = m.call(["agents", "test", "--spec", codex, "--json"])
            let object = (try? JSONSerialization.jsonObject(with: Data(said.out.split(separator: "\n").last { $0.hasPrefix("{") }.map(String.init)?.utf8 ?? "".utf8))) as? [String: Any]
            let codes = ((object?["checks"] as? [[String: Any]]) ?? []).compactMap { $0["code"] as? String }
            t.expect(codes.contains("codex_hello_probe_passed") && codes.contains("codex_openai_api_key_missing"), said.out)
            t.expectEqual(object?["ran"] as? Bool, true)
            t.expectEqual(said.code, 3, "a warning is not a pass")
            t.expectEqual(m.call(["agents", "test", "--spec", codex, "--no-hello"]).out.contains("the agent was not started"), true)
            try? FileManager.default.createDirectory(atPath: (m.paths.stopFile as NSString).deletingLastPathComponent, withIntermediateDirectories: true)
            _ = m.call(["stop"])
            let held = m.call(["agents", "test", "--spec", codex])
            t.expect(held.code == 3 && held.out.contains("STOP is on"), held.out)
            let none = file(TaskSpec(id: "t", adapter: .process, folder: m.home + "/work", instructions: "x", command: "/no/such"))
            let bad = m.call(["agents", "test", "--spec", none, "--no-hello"])
            t.expect(bad.code == 1 && bad.out.contains("Command is not executable here."), bad.out)
            var config = ProbeConfig(agent: .claude, folder: "/w")
            config.run(by: .codex)
            t.expectEqual([config.agent.rawValue, config.adapter?.rawValue], ["codex", "codex"])
            let read = ProbeConfig(TaskSpec(id: "t", adapter: .codex, folder: "/w", instructions: "x", maxTurns: nil, configDir: "/c", model: "m", effort: "e", settings: ["search": .bool(true)]))
            t.expectEqual([read.model, read.effort, read.environment["CODEX_HOME"], read.folder], ["m", "e", "/c", "/w"])
            t.expectEqual(read.settings, ["search": .bool(true)])
            t.expectEqual(ProbeConfig(TaskSpec(id: "t", adapter: .claude, folder: "/w", instructions: "x", configDir: "/c")).environment, ["CLAUDE_CONFIG_DIR": "/c"])
        },
    ])

    static func probe(_ spec: TaskSpec, process: TaskProcess = FakeCurl(), answers: [String] = ["93.184.216.34"], curl: Bool = true, agents: Agents = .builtIn) -> EnvironmentTest {
        var probe = RoleProbe(process: process, trusted: ["PATH": "/usr/bin:/bin", "HOME": "/home/dev"])
        probe.curl = curl ? "/usr/bin/curl" : nil
        probe.resolve = { _ in answers }
        probe.agents = agents
        return probe.test(ProbeConfig(spec), hello: false)
    }
}
