import Foundation
@testable import LampBoardCore
@testable import LampDKit
import TestKit

/// Which engine a role's runs start on, and the words around it (E-E33, E-N8): the person's
/// word kept by lampd, the verbs, the plan read off the CLI's command line, the role's test.
enum AcpChoiceSuite {

    static func shop() -> LampDPaths {
        let p = ExecutorSuite.home()
        var team = TeamsConfig.Team(mode: .org, director: "ceo")
        team.roles = ["ceo", "qa"]
        try? TeamsConfig(projects: ["shop": team]).encoded().write(to: URL(fileURLWithPath: p.teamsFile))
        return p
    }

    static let suite = TestSuite("lampd: which engine Claude Code runs on", [
        TestCase("E-E33: ACP unless said; the person says cli, an agent says nothing; default takes the word back") { t in
            // As the product runs: this binary's suites run on the CLI unless they ask.
            let before = ClaudeEngine.fallback
            ClaudeEngine.fallback = ClaudeEngine.product
            defer { ClaudeEngine.fallback = before }
            t.expectEqual(ClaudeEngine.product, .acp)
            t.expectEqual(ClaudeEngine.selection(nil as String?), .init(.acp, explicit: false))
            let p = shop()
            t.expectEqual(RoleEngines.selection(paths: p, project: "shop", role: "qa"), .init(.acp, explicit: false))
            let agent = RoleEngines.run(paths: p, project: "shop", role: "qa", engine: "cli", json: false, caller: .agent("a run"))
            t.expectEqual(agent.code, 2, agent.text)
            t.expectNil(RoleEngines.said(paths: p, project: "shop", role: "qa"), "an agent changed nothing")
            t.expectEqual(RoleEngines.run(paths: p, project: "shop", role: "qa", engine: "cli", json: false, caller: .person).code, 0)
            t.expectEqual(RoleEngines.selection(paths: p, project: "shop", role: "qa"), .init(.cli, explicit: true))
            let spec = TaskSpec(id: "x", adapter: .claude, folder: "/w", instructions: "x")
            t.expectEqual(RoleEngines.placed(spec, paths: p, team: ("shop", "qa")).text(ClaudeEngine.setting), "cli", "written on its run's spec")
            t.expectEqual(RoleEngines.placed(spec, paths: p, team: ("shop", "ceo")).text(ClaudeEngine.setting), nil, "another role is its own")
            t.expectEqual((try? RoleSwitches.state(paths: p, project: "shop", role: "qa"))?.overrides[RoleEngines.name], nil, "the engine is no switch of what it may do")
            t.expectEqual(RoleEngines.run(paths: p, project: "shop", role: "qa", engine: "default", json: true, caller: .person).text, #"{"engine":"acp","explicit":false}"#)
            t.expectEqual(RoleEngines.run(paths: p, project: "shop", role: "qa", engine: "cloud", json: false, caller: .person).code, 2)
            t.expectEqual(TaskExecutor.passed([ClaudeEngine.machineVariable: "cli", "SECRET": "x"]), [ClaudeEngine.machineVariable: "cli"],
                          "the machine's default reaches the run's unit, and nothing else of lampd's does")
        },
        TestCase("E-E33: the verbs: the run's own engine takes the CLI's words as they are; cancel-turn and role engine are checked") { t in
            t.expectEqual(LampDArguments.check(["task", "acp", "--bridge", "/b", "--claude", "/c", "--", "-p", "--output-format", "stream-json", "--allowedTools", "Read"]), .run)
            t.expect(LampDArguments.check(["task", "acp", "--bridge", "/b", "-p"]) != .run, "the CLI's words only after --")
            t.expectEqual(LampDArguments.check(["task", "cancel-turn", "--id", "t1"]), .run)
            t.expectEqual(LampDArguments.check(["role", "engine", "--project", "shop", "--role", "qa", "--engine", "cli"]), .run)
            t.expectEqual(AcpRun.words(["--bridge", "/b", "--node", "/n", "--claude", "/c", "--", "-p"]), AcpRun.Words(bridge: "/b", node: "/n", claude: "/c", rest: ["-p"]))
            t.expectNil(AcpRun.words(["--bridge", "/b", "--claude", "/c", "-p"]))
            t.expect(RunScope(project: "shop").refusal(["task", "acp", "--bridge", "/b", "--claude", "/c", "--"], state: { RegistroState() }, product: { _ in nil }) != nil,
                     "no verb on a run's list")
            let own = RunScope.current(["task", "acp", "--bridge", "/b", "--claude", "/c", "--"], environment: [:], paths: ExecutorSuite.home())
            t.expect(own.scope == nil && own.refusal == nil, "the run's own engine, as task exec is the unit's")
        },
        TestCase("E-N8: the plan is the CLI's words; a word it cannot give refuses the run; the system prompt and the turns go too") { t in
            // theirs (adapted): packages/adapters/claude-local/src/server/acp.quota.test.ts › does not infer quota from the historical generic terminal-limit error
            let fresh = TaskSpec(id: "p", adapter: .claude, folder: "/w", instructions: "x", maxTurns: 7, model: "claude-sonnet-4-5", effort: "high",
                                 appendSystemPrompt: "Be brief.")
            let plan = try? AcpPlan.read(TaskRunner.invocation(fresh, claude: "/c").arguments + ["--add-dir", "/skills", "--mcp-config", "/m.json", "--strict-mcp-config"])
            t.expectEqual(plan?.mode, .acceptEdits)
            t.expectEqual(plan?.maxTurns, 7)
            t.expectEqual(plan?.effort, "high")
            t.expectEqual(plan?.directories, ["/skills"])
            t.expectEqual(plan?.strictMcp, true)
            t.expectNil(plan?.resume)
            let meta = plan?.meta(mcpServers: ["one": ["command": "x"]])
            t.expectEqual((meta?["systemPrompt"] as? [String: String])?["append"], "Be brief.")
            let options = (meta?["claudeCode"] as? [String: Any])?["options"] as? [String: Any]
            t.expectEqual(options?["strictMcpConfig"] as? Bool, true)
            t.expectEqual((options?["mcpServers"] as? [String: Any])?.keys.sorted(), ["one"])
            t.expectEqual(options?["additionalDirectories"] as? [String], ["/skills"])
            let resumed = TaskSpec(id: "p", adapter: .claude, folder: "/w", instructions: "x", session: FakeClaude.session)
            t.expectEqual(try? AcpPlan.read(TaskRunner.invocation(resumed, claude: "/c").arguments).resume, FakeClaude.session)
            for odd in [["--chrome"], ["--output-format", "json"], ["--permission-mode", "yolo"], ["--mcp-config", "/a", "--mcp-config", "/b"]] {
                t.expect((try? AcpPlan.read(odd)) == nil, "\(odd) is refused, not dropped")
            }
            t.expect(AcpPlan().holds(mode: "default") && !AcpPlan().holds(mode: "bypassPermissions"))
            t.expectEqual(AcpFailure.kind(code: -32603, message: "This Claude turn reached its configured limit.", resuming: false), .other, "a limit of turns is no quota")
            t.expectEqual(AcpFailure.kind(code: -32603, message: AcpFailure.quotaFallback, resuming: false), .quota)
        },
        TestCase("Row 37: a run is lean unless its team says full, on the command line and on ACP alike") { t in
            let lean = TaskSpec(id: "p", adapter: .claude, folder: "/w", instructions: "x")
            let words = TaskRunner.invocation(lean, claude: "/c").arguments
            t.expectEqual(Array(words.suffix(5)), ["--setting-sources", "project,local", "--strict-mcp-config", "--disallowedTools", "Task,Agent,Workflow"])
            var full = lean
            full.settings = [ClaudeSetup.setting: .string("full")]
            let all = TaskRunner.invocation(full, claude: "/c").arguments
            t.expect(!all.contains("--setting-sources") && !all.contains("--strict-mcp-config") && !all.contains("--disallowedTools"), "full is the run as it was: \(all)")
            t.expectNil(AgentRegistry().problem(full), "a setting Claude Code takes")
            var odd = lean
            odd.settings = [ClaudeSetup.setting: .string("thin")]
            t.expectNotNil(AgentRegistry().problem(odd))
            guard let plan = try? AcpPlan.read(words) else { return t.fail("the ACP engine refused a lean run") }
            let options = (plan.meta(mcpServers: nil)["claudeCode"] as? [String: Any])?["options"] as? [String: Any]
            t.expectEqual(options?["settingSources"] as? [String], ["project", "local"])
            t.expectEqual(options?["strictMcpConfig"] as? Bool, true)
            t.expectNil(options?["mcpServers"], "no server unless its grant names one")
            t.expectEqual(options?["disallowedTools"] as? [String], AcpPlan.notOnTheCommandLine + ["Task", "Agent", "Workflow"])
            t.expectNil((try? AcpPlan.read(TaskRunner.invocation(full, claude: "/c").arguments)).flatMap { ($0.meta(mcpServers: nil)["claudeCode"] as? [String: Any])?["options"] as? [String: Any] }?["settingSources"],
                        "full: the bridge's own sources")
            t.expect((try? AcpPlan.read(["--setting-sources", "user,everything"])) == nil, "a source it does not know is refused")
        },
        TestCase("E-E33: a turn cancelled is an interrupt alone, answered by the CLI's control_response; it is never carried to the next run") { t in
            let cancel = RunMail.cancelTurn(at: Date())
            t.expectNil(cancel.problem)
            t.expectEqual(cancel.written, RunMail.interrupt(id: cancel.id))
            let now = RunMail(text: "go", at: Date(), now: true)
            t.expectEqual(now.written, now.line + RunMail.interrupt(id: now.id))
            t.expectEqual(RunMail.taken(#"{"type":"control_response","response":{"subtype":"success","request_id":"ABC"}}"#), "abc")
            let p = ExecutorSuite.home()
            let box = RunMailbox(paths: p, task: "t", run: 1)
            _ = box.say(cancel)
            _ = box.say(RunMail(text: "kept", at: Date()))
            t.expectEqual(box.settle(p, owner: "o").map(\.text), ["kept"])
        },
        TestCase("D405: the bridge is looked for first where lampd's installer puts it, then on the PATH") { t in
            let p = ExecutorSuite.home()
            let fm = FileManager.default
            let own = p.home + "/.local/lib/lampd/acp/node_modules/.bin", other = p.home + "/elsewhere"
            for folder in [own, other] {
                try? fm.createDirectory(atPath: folder, withIntermediateDirectories: true)
                _ = fm.createFile(atPath: folder + "/" + AcpBridge.program, contents: Data("#!/usr/bin/env node\n".utf8), attributes: [.posixPermissions: 0o755])
            }
            let environment = ["HOME": p.home, "PATH": other + ":/usr/local/bin:/usr/bin:/bin"]
            guard case .success(let found) = AcpLaunch.find(lampd: "/l", environment: environment, version: { _ in AcpBridge.version }) else { return t.fail("not found") }
            t.expectEqual(found.bridge, own + "/" + AcpBridge.program)
            t.expect(found.node != nil, "a node program is run by node")
            try? fm.removeItem(atPath: own + "/" + AcpBridge.program)
            guard case .success(let path) = AcpLaunch.find(lampd: "/l", environment: environment, version: { _ in AcpBridge.version }) else { return t.fail("not found on the PATH") }
            t.expectEqual(path.bridge, other + "/" + AcpBridge.program)
        },
        TestCase("E-N8: a role's test says its engine, and that ACP cannot start here, before any hello") { t in
            // theirs (adapted): packages/adapters/claude-local/src/server/acp.test.ts › claude_local ACP lane › reports ACP prerequisites for the ACP lane
            var probe = RoleProbe(process: TaskRunnerSuite.FakeProcess(lines: []), trusted: [:])
            probe.acp = { _ in .failure(AcpUnavailable("claude-agent-acp is not on this machine.")) }
            let tool = RoleProbe.Tool(path: "/c", environment: [:])
            var config = ProbeConfig(agent: .claude, folder: "/w")
            t.expectEqual(probe.engineCheck(config, tool).code, "claude_engine_cli", "the suites' default is the CLI")
            config.settings = [ClaudeEngine.setting: .string("acp")]
            let check = probe.engineCheck(config, tool)
            t.expectEqual(check.code, "claude_acp_unavailable")
            t.expectEqual(check.level, .error)
            probe.acp = { _ in .success(AcpLaunch(lampd: "/l", bridge: "/b", node: nil)) }
            t.expectEqual(probe.engineCheck(config, tool).code, "claude_acp_ready")
        },
    ])
}
