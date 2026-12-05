import Foundation
import LampBoardCore
@testable import LampDKit
import TestKit

/// Claude Code on the ACP engine (E-E33, E-N8): a real `lampd task acp` — this binary, as
/// lampd — between the run and a bridge that is a script (`FakeAcpBridge`).
enum AcpRunSuite {

    struct Rig {
        let p: LampDPaths
        let bridge: String
        let claude: String
        var environment: [String: String] {
            var env = ProcessInfo.processInfo.environment
            env["PATH"] = bridge + ":" + (env["PATH"] ?? "/usr/bin:/bin")
            return env
        }
    }

    static func rig(_ mode: String = "", version: String = AcpBridge.version) -> Rig {
        let p = ExecutorSuite.home()
        let claude = FakeClaude.write(in: p.home, "echo ran > '\(p.home)/cli-ran'")
        return Rig(p: p, bridge: FakeAcpBridge.make(mode: mode, version: version), claude: claude)
    }

    static func spec(_ r: Rig, _ words: String, engine: String? = "acp", steer: Bool? = nil, session: String? = nil) -> TaskSpec {
        TaskSpec(id: "acp-1", adapter: .claude, folder: ExecutorSuite.folder(r.p), instructions: words, session: session, steer: steer,
                 settings: engine.map { [ClaudeEngine.setting: .string($0)] })
    }

    static func run(_ r: Rig, _ spec: TaskSpec, mailbox: RunMailbox? = nil, lampd: String? = AcpRun.here) -> TaskResult {
        TaskRunner.run(spec, process: LiveTaskProcess(), claude: r.claude, home: r.p.home, mailbox: mailbox,
                       environment: r.environment, lampd: lampd)
    }

    static func runs(_ r: Rig, _ spec: TaskSpec, mailbox: RunMailbox, during: () -> Void) -> TaskResult? {
        let box = RunMailSuite.Box()
        let done = DispatchSemaphore(value: 0)
        Thread {
            box.set(run(r, spec, mailbox: mailbox))
            done.signal()
        }.start()
        _ = RunMailSuite.until { FakeAcpBridge.methods(r.bridge).contains("session/prompt") }
        usleep(300_000)
        during()
        _ = done.wait(timeout: .now() + 30)
        return box.get
    }

    /// A process whose command line names this path, still alive.
    static func alive(_ path: String) -> Bool {
        ((try? FileManager.default.contentsOfDirectory(atPath: "/proc")) ?? []).contains { pid in
            guard Int(pid) != nil, let data = FileManager.default.contents(atPath: "/proc/\(pid)/cmdline") else { return false }
            return String(decoding: data, as: UTF8.self).contains(path)
        }
    }

    static let suite = TestSuite("lampd: Claude Code on the ACP engine", [
        TestCase("E-E33: a run on ACP is asked as the CLI would be, read as the CLI is read, and says its engine") { t in
            // theirs (adapted): packages/adapters/claude-local/src/server/acp.test.ts › claude_local ACP lane › maps Claude config to the ACPX Claude target
            let r = rig()
            let result = run(r, spec(r, "tidy the notes"))
            t.expectEqual(result.outcome, .pass, "\(result.failure?.detail ?? "")")
            t.expectEqual(result.session, FakeAcpBridge.session, "the session is the bridge's, read from Claude Code's own init")
            t.expect(result.tokens.output > 0, "its usage is read from the raw messages")
            t.expectEqual(result.run?.engine, "acp \(AcpBridge.version)")
            t.expectEqual(Array(result.run?.invocation?.arguments.prefix(2) ?? []), ["task", "acp"])
            t.expectEqual(FakeAcpBridge.methods(r.bridge), ["initialize", "session/new", "session/set_mode", "session/prompt"])
            t.expectEqual(FakeAcpBridge.params(r.bridge, "session/set_mode")?["modeId"] as? String, "acceptEdits")
            let options = ((FakeAcpBridge.params(r.bridge, "session/new")?["_meta"] as? [String: Any])?["claudeCode"] as? [String: Any])?["options"] as? [String: Any]
            t.expectEqual(options?["allowedTools"] as? [String], TaskRunner.defaultTools)
            t.expectEqual(options?["allowDangerouslySkipPermissions"] as? Bool, false, "bypass is not one of its modes")
            t.expectEqual(options?["promptSuggestions"] as? Bool, false, "no call the CLI does not make")
            t.expectEqual(options?["disallowedTools"] as? [String], AcpPlan.notOnTheCommandLine + ClaudeSetup.spawning, "no tool the CLI has not; a lean run no sub-agents (row 37)")
            t.expect(!FileManager.default.fileExists(atPath: r.p.home + "/cli-ran"), "the CLI was not run")
        },
        TestCase("T-S10 on ACP: the role's skills reach the session as the folder the CLI is given, and nothing else") { t in
            let r = rig()
            let skill = RunGrantedSuite.skill(r.p.home, "audit", "---\nname: audit\ndescription: Audit it.\n---\nSay AUDITED.")
            let bundle = RunBundle.prepare(instructions: nil, skills: [skill], in: r.p.stateDirectory + "/run-bundles")
            guard let folder = bundle.folder else { return t.fail("no bundle: \(bundle.notes)") }
            let result = TaskRunner.run(spec(r, "audit it"), process: BundledProcess(inner: LiveTaskProcess(), folder: folder), claude: r.claude, home: r.p.home,
                                        environment: r.environment, lampd: AcpRun.here)
            t.expectEqual(result.outcome, .pass, "\(result.failure?.detail ?? "")")
            let options = ((FakeAcpBridge.params(r.bridge, "session/new")?["_meta"] as? [String: Any])?["claudeCode"] as? [String: Any])?["options"] as? [String: Any]
            t.expectEqual(options?["additionalDirectories"] as? [String], [folder])
            t.expect(FileManager.default.fileExists(atPath: folder + "/.claude/skills/audit/SKILL.md"), "the skill is where Claude Code reads a folder's skills")
        },
        TestCase("E-E33: the CLI, said, is the CLI: no bridge is asked") { t in
            // theirs (adapted): packages/adapters/claude-local/src/server/engine-availability.test.ts › claude engine availability › does not apply ACP prerequisites to explicitly selected CLI
            let r = rig()
            _ = run(r, spec(r, "tidy", engine: "cli"))
            t.expect(FileManager.default.fileExists(atPath: r.p.home + "/cli-ran"), "claude was run")
            t.expect(FakeAcpBridge.sent(r.bridge).isEmpty, "the bridge was not started")
        },
        TestCase("E-N8: no bridge, or another version: the run does not start, and is never run on the CLI instead") { t in
            // theirs (adapted): packages/adapters/claude-local/src/server/engine-availability.test.ts › claude engine availability › keeps an unavailable ACP command as a failure, not a CLI selection
            // theirs (adapted): packages/adapters/claude-local/src/server/engine-availability.test.ts › claude engine availability › reports a setup failure for engine=%s without starting a process
            // theirs (adapted): packages/adapters/claude-local/src/server/acp.test.ts › claude_local ACP lane › keeps ACP selected and reports unavailable prerequisites for default and explicit engines
            for (r, missing) in [(rig(), true), (rig(version: "0.73.0"), false)] {
                if missing { try? FileManager.default.removeItem(atPath: r.bridge + "/" + AcpBridge.program) }
                let result = run(r, spec(r, "tidy"))
                t.expectEqual(result.outcome, .cantTell, "it was not started: nothing was done")
                t.expectEqual(result.failure?.cause, AcpLaunch.cause)
                t.expect(result.failure?.detail.contains("lampd role engine --engine cli") == true, result.failure?.detail ?? "")
                t.expect(!FileManager.default.fileExists(atPath: r.p.home + "/cli-ran"), "no fallback to the CLI")
            }
        },
        TestCase("E-N8: a bridge that cannot open a session is a start that failed; the CLI is not tried") { t in
            // theirs (adapted): packages/adapters/claude-local/src/server/execute.acp-fallback.test.ts › claude_local ACP startup fallback › keeps explicit ACP strict when startup fails
            // theirs (adapted): packages/adapters/claude-local/src/server/execute.acp-fallback.test.ts › claude_local ACP startup fallback › does not start CLI after default ACP fails
            let r = rig()
            let result = run(r, spec(r, "tidy"), lampd: "/nonexistent/lampd")
            t.expectEqual(result.outcome, .cantTell, "it was not started: nothing was done")
            t.expect(!FileManager.default.fileExists(atPath: r.p.home + "/cli-ran"), "no fallback to the CLI")
            // The default engine, said by nobody: strict all the same.
            let before = ClaudeEngine.fallback
            ClaudeEngine.fallback = ClaudeEngine.product
            defer { ClaudeEngine.fallback = before }
            let unsaid = run(r, spec(r, "tidy", engine: nil), lampd: "/nonexistent/lampd")
            t.expectEqual(unsaid.outcome, .cantTell)
            t.expect(!FileManager.default.fileExists(atPath: r.p.home + "/cli-ran"), "no fallback to the CLI from the default either")
        },
        TestCase("E-E5: every ask for permission is refused, as the CLI refuses it with nobody there") { t in
            let r = rig()
            _ = run(r, spec(r, "ASK to run Bash"))
            let answer = FakeAcpBridge.sent(r.bridge).compactMap { $0["permission_answer"] as? [String: Any] }.first
            let outcome = (answer?["result"] as? [String: Any])?["outcome"] as? [String: Any]
            t.expectEqual(outcome?["optionId"] as? String, "no", "its own option to refuse once")
        },
        TestCase("E-E5: a session that says a mode it was not given ends its run") { t in
            let r = rig("WIDEN")
            let result = run(r, spec(r, "tidy"))
            t.expectEqual(result.outcome, .fail)
            t.expect(result.failure?.detail.contains("«bypassPermissions»") == true, result.failure?.detail ?? "")
        },
        TestCase("E-N8: a sign-in refused is a sign-in; a quota the bridge reports is a quota") { t in
            // theirs (adapted): packages/adapters/claude-local/src/server/acp.auth.test.ts › mapClaudeAcpAuthErrorCode › translates the generic acpx_auth_required code into claude_auth_required
            // theirs (adapted): packages/adapters/claude-local/src/server/acp.quota.test.ts › recognizes the Claude bridge quota fallback with ACPX %s in %s mode
            let r = rig("AUTH")
            t.expectEqual(run(r, spec(r, "tidy")).failure?.code, .loginRequired)
            let q = rig()
            let quota = run(q, spec(q, "QUOTA")).failure?.code
            t.expect(quota == .quota || quota == .quotaAction, "\(String(describing: quota))")
        },
        TestCase("E-N8: a conversation the bridge cannot resume is gone on from fresh, once, as on the CLI") { t in
            let r = rig("LOST")
            let result = run(r, spec(r, "go on", session: FakeClaude.session))
            t.expectEqual(FakeAcpBridge.methods(r.bridge).filter { $0.hasPrefix("session/") && $0 != "session/set_mode" && $0 != "session/prompt" },
                          ["session/resume", "session/new"])
            t.expectEqual(result.run?.replacedSession, FakeClaude.session)
            t.expectEqual(result.outcome, .pass)
        },
        TestCase("E-N8: a conversation is gone on from with session/resume, the same id, without its history replayed") { t in
            // theirs (adapted): packages/adapters/claude-local/src/server/acp.test.ts › claude_local ACP lane › resumes compatible ACP sessions on later Claude ACP runs
            let r = rig()
            let result = run(r, spec(r, "go on", session: FakeClaude.session))
            t.expect(FakeAcpBridge.methods(r.bridge).contains("session/resume"), "\(FakeAcpBridge.methods(r.bridge))")
            t.expectEqual(FakeAcpBridge.params(r.bridge, "session/resume")?["sessionId"] as? String, FakeClaude.session)
            t.expectEqual(result.outcome, .pass)
        },
        TestCase("E-E33: said now, a message is steered into the turn; said plainly, it waits for the turn's end") { t in
            let r = rig()
            let box = RunMailbox(paths: r.p, task: "acp-1", run: 1)
            let result = runs(r, spec(r, "SLOW list", steer: true), mailbox: box) {
                _ = box.say(RunMail(text: "after", at: Date()))
                usleep(200_000)
                _ = box.say(RunMail(text: "left", at: Date(), now: true))
            }
            let order = FakeAcpBridge.sent(r.bridge).compactMap { m -> String? in
                guard let method = m["method"] as? String, ["session/prompt", "_session/steering"].contains(method) else { return nil }
                let text = (((m["params"] as? [String: Any])?["prompt"] as? [[String: Any]])?.first?["text"] as? String) ?? ""
                return method + " " + text
            }
            t.expectEqual(order, ["session/prompt SLOW list", "_session/steering left", "session/prompt after"])
            t.expectEqual(box.pending, 0, "both were taken")
            t.expectEqual(result?.outcome, .pass)
        },
        TestCase("E-E33: a turn cancelled ends that turn; the run is over when nothing waits") { t in
            let r = rig()
            let box = RunMailbox(paths: r.p, task: "acp-1", run: 1)
            let started = Date()
            _ = runs(r, spec(r, "SLOW list", steer: true), mailbox: box) { _ = box.say(.cancelTurn(at: Date())) }
            t.expect(FakeAcpBridge.methods(r.bridge).contains("session/cancel"), "session/cancel was sent")
            t.expect(Date().timeIntervalSince(started) < 7, "it did not wait out the turn")
        },
        TestCase("E-X1: a Stop ends a run on ACP whole: lampd's engine, its bridge, what they started; nothing is left") { t in
            let r = rig()
            let asked = RunSignals()
            Thread {
                _ = RunMailSuite.until { FakeAcpBridge.methods(r.bridge).contains("session/prompt") }
                usleep(300_000)
                asked.ask(SIGTERM)
            }.start()
            let result = TaskRunner.run(spec(r, "SLOW list"), process: LiveTaskProcess(signals: asked), claude: r.claude, home: r.p.home,
                                        environment: r.environment, lampd: AcpRun.here)
            t.expectEqual(result.run?.askedBy, "SIGTERM")
            t.expect(result.outcome != .pass, "\(result.outcome)")
            t.expect(RunMailSuite.until(3) { !alive(r.bridge) }, "no bridge is left")
        },
        TestCase("E-E5: on ACP a grant is the same mode as on the CLI, never wider") { t in
            let cli = TaskRunner.invocation(TaskSpec(id: "g", adapter: .claude, folder: "/w", instructions: "x"), claude: "/c")
            let acp = AcpLaunch(lampd: "/l", bridge: "/b", node: nil).wrap(cli, claude: "/c")
            let table: [(RunGrant.Permissions, [String], AcpPlan.Mode, Bool)] = [
                (.edits, [], .acceptEdits, false), (.plan, [], .plan, false), (.auto, [], .auto, false),
                (.list, ["Read"], .default, false), (.skip, [], .bypassPermissions, true),
            ]
            for (permissions, tools, mode, bypass) in table {
                let granted = RunGrant(permissions: permissions, tools: tools).applied(to: acp.arguments)
                guard let words = AcpRun.words(Array(granted.dropFirst(2))), let plan = try? AcpPlan.read(words.rest) else { t.fail("\(permissions) not read"); continue }
                t.expectEqual(plan.mode, mode, "\(permissions)")
                t.expectEqual((plan.meta(mcpServers: nil)["claudeCode"] as? [String: Any]).flatMap { ($0["options"] as? [String: Any])?["allowDangerouslySkipPermissions"] as? Bool }, bypass)
                if permissions == .list { t.expectEqual(plan.allowedTools, ["Read"], "only what is listed") }
            }
        },
        TestCase("R3 on ACP: a run whose sub-agents spend past its budget is stopped while it goes, its stream far under it") { t in
            let r = rig()
            let account = r.p.home + "/account"
            try? FileManager.default.createDirectory(atPath: account, withIntermediateDirectories: true)
            var s = spec(r, "SUBS work")
            (s.tokenBudget, s.configDir) = (3000, account)
            let began = Date()
            let result = run(r, s)
            t.expectEqual(result.failure?.code, .overBudget, "\(String(describing: result.failure))")
            t.expect(result.failure?.detail.contains("of them by its sub-agents") == true, result.failure?.detail ?? "")
            t.expect(Date().timeIntervalSince(began) < 20, "stopped while it went")
            t.expect(RunMailSuite.until(3) { !alive(r.bridge) }, "no bridge is left")
        },
        TestCase("R2, E-E31 on ACP: a confined run has lampd, the bridge's package and node, read only, and goes") { t in
            #if os(Linux)
            let p = RunHealSuite.home()
            let fm = FileManager.default
            for folder in ["/.local/lib/lampd/9", "/.local/bin", "/npm/node_modules/@a/bridge/dist", "/npm/node_modules/.bin", "/node/bin"] {
                try? fm.createDirectory(atPath: p.home + folder, withIntermediateDirectories: true)
            }
            for file in ["/.local/lib/lampd/9/lampd", "/npm/node_modules/@a/bridge/dist/index.js", "/node/bin/node"] { _ = fm.createFile(atPath: p.home + file, contents: Data()) }
            try? fm.createSymbolicLink(atPath: p.home + "/.local/bin/lampd", withDestinationPath: p.home + "/.local/lib/lampd/9/lampd")
            try? fm.createSymbolicLink(atPath: p.home + "/npm/node_modules/.bin/claude-agent-acp", withDestinationPath: "../@a/bridge/dist/index.js")
            try? fm.createDirectory(atPath: p.configDirectory, withIntermediateDirectories: true)
            try? fm.createDirectory(atPath: p.stateDirectory, withIntermediateDirectories: true)
            final class Seen: TaskProcess, @unchecked Sendable {
                var tool = "", args: [String] = []
                func run(_ invocation: TaskInvocation, deadline: TimeInterval, line: @escaping (String) -> Bool) throws -> TaskProcessOutput {
                    (tool, args) = (invocation.tool, invocation.arguments)
                    return TaskProcessOutput(status: 0, stdout: "", stderr: "")
                }
            }
            let seen = Seen()
            let lampd = GrantedProcess.Lampd.of(p, selfPath: p.home + "/.local/bin/lampd", home: p.home, environment: [:])
            let process = GrantedProcess(inner: seen, grant: RunGrant(confine: .folder), home: p.home, privateFolder: p.stateDirectory + "/run-private", lampd: lampd, bwrap: { "/usr/bin/bwrap" })
            let cli = TaskRunner.invocation(TaskSpec(id: "c", adapter: .claude, folder: ExecutorSuite.folder(p), instructions: "x"), claude: p.home + "/.local/bin/claude")
            let acp = AcpLaunch(lampd: p.home + "/.local/bin/lampd", bridge: p.home + "/npm/node_modules/.bin/claude-agent-acp", node: p.home + "/node/bin/node").wrap(cli, claude: p.home + "/.local/bin/claude")
            do { _ = try process.run(acp, deadline: 5) { _ in false } } catch { return t.fail("not run: \(error)") }
            let a = seen.args.joined(separator: " ")
            t.expectEqual(seen.tool, "/usr/bin/bwrap")
            print("ACP confined home", p.home, "argv", seen.args.map { $0.contains(" ") ? "'\($0)'" : $0 }.joined(separator: " "))
            for bound in ["--ro-bind \(p.home)/npm/node_modules \(p.home)/npm/node_modules", "--ro-bind \(p.home)/node/bin \(p.home)/node/bin",
                          "--ro-bind \(p.home)/.local/lib/lampd/9 \(p.home)/.local/lib/lampd/9", "--bind \(p.stateDirectory) \(p.stateDirectory)",
                          "-- \(p.home)/.local/bin/lampd task acp --bridge"] {
                t.expect(a.contains(bound), "\(bound) in: \(a)")
            }
            #endif
        },
        TestCase("E-N8: a run on ACP started in its folder by its descriptor names that folder to the bridge, from where its process is") { t in
            // A run masked by bubblewrap starts in its folder by `--chdir /proc/self/fd/3`: its folder is
            // outside the new root's tree, glibc's getcwd refuses «(unreachable)/…», and Foundation says "".
            // The bridge was then started in "" (ENOENT), and said node «could not be started».
            let folder = "/srv/work/books"
            let here: (String) -> Bool = { $0 == folder }
            t.expectEqual(AcpRun.folder(said: folder, link: folder, isHere: here), .success(folder), "what getcwd says, when it can")
            t.expectEqual(AcpRun.folder(said: "", link: folder, isHere: here), .success(folder), "where /proc says it is, when getcwd cannot")
            t.expectEqual(AcpRun.folder(said: "(unreachable)" + folder, link: folder, isHere: here), .success(folder), "never a name that is no path")
            guard case .failure(let gone) = AcpRun.folder(said: "", link: folder + " (deleted)", isHere: { _ in false }) else { return t.fail("a folder gone was named") }
            t.expect(gone.description.contains(folder) && gone.description.contains("no longer there"), gone.description)
            guard case .failure(let other) = AcpRun.folder(said: "", link: "/elsewhere", isHere: { _ in false }) else { return t.fail("another folder was named") }
            t.expect(other.description.contains("/elsewhere"), other.description)
            guard case .failure = AcpRun.folder(said: "", link: nil, isHere: { _ in true }) else { return t.fail("nothing was named") }
        },
        TestCase("E-N8: a run on ACP whose folder its process cannot name says so, and starts no bridge") { t in
            #if os(Linux)
            let r = rig()
            guard let lampd = AcpRun.here else { return t.fail("this program does not know where it is") }
            let folder = NSTemporaryDirectory() + "acp-gone-\(UUID().uuidString)"
            try? FileManager.default.createDirectory(atPath: folder, withIntermediateDirectories: true)
            // Its folder taken away under it: getcwd cannot name it, as in bubblewrap.
            let said = try? Command.run("/bin/sh", ["-c", "cd \"$1\" && rmdir \"$1\" && exec \"$2\" task acp --bridge \"$3\" --claude \"$4\" -- -p --output-format stream-json --input-format stream-json --verbose",
                                                    "sh", folder, lampd, r.bridge + "/" + AcpBridge.program, r.claude], deadline: 20)
            let reason = (said?.output ?? "").split(separator: "\n").lazy.compactMap { AcpRecord.startupFailure(in: String($0)) }.first ?? ""
            t.expect(reason.contains(folder) && reason.contains("no longer there"), "the folder is the cause: \(said?.output ?? "nothing")")
            t.expect(!reason.contains("could not be started"), "no program is blamed: \(reason)")
            t.expect(FakeAcpBridge.sent(r.bridge).isEmpty, "the bridge was not started")
            #endif
        },
    ])
}
