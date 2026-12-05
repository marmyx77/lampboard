import Foundation
@testable import LampBoardCore
@testable import LampDKit
import TestKit

/// What a role's run is started with by the person's yes, and where from (E-E5,
/// E-E7, E-E8, E-E10, E-E11, E-E31), through the executor and a real process.
enum RunGrantedSuite {

    typealias H = RunHealSuite
    static let fixed = ["-p", "--output-format", "stream-json", "--verbose"]

    static func role(_ p: LampDPaths, _ ex: TaskExecutor, id: String, session: String? = nil, prompt: String? = nil, body: String? = nil,
                     role: String = "qa", change: (inout TaskSpec) -> Void = { _ in }) -> TaskResult? {
        var spec = TaskSpec(id: id, adapter: .claude, folder: ExecutorSuite.folder(p), instructions: "Tidy.", session: session)
        spec.appendSystemPrompt = prompt
        change(&spec)
        _ = ex.start(spec, origin: .auto, team: TaskRecord.TeamRef(project: "shop", role: role), now: Date())
        let words = "printf '%s\\0' \"$@\" > '\(p.home)/argv'\n" + (body ?? FakeClaude.say(FakeClaude.opening(session ?? FakeClaude.session)) + "\n" + FakeClaude.say(FakeClaude.result("Done.", session: session ?? FakeClaude.session)))
        return ex.exec(id: id, run: 1, process: LiveTaskProcess(), claude: FakeClaude.write(in: p.home, words), home: p.home)
    }

    static func raw(_ p: LampDPaths) -> [String] { ((try? String(contentsOfFile: p.home + "/argv", encoding: .utf8)) ?? "").split(separator: "\0").map(String.init) }
    /// Its words but the session it goes on (a role's runs go on its conversation, lane work's).
    static func argv(_ p: LampDPaths) -> [String] {
        let words = raw(p)
        guard let at = words.firstIndex(of: "--resume"), at + 1 < words.count else { return words }
        return Array(words[..<at] + words[(at + 2)...])
    }

    static func skill(_ root: String, _ name: String, _ text: String = "---\nname: x\n---\nDo it.") -> RunBundle.Skill {
        let folder = root + "/kept/" + name
        try? FileManager.default.createDirectory(atPath: folder, withIntermediateDirectories: true)
        _ = FileManager.default.createFile(atPath: folder + "/SKILL.md", contents: Data(text.utf8))
        return .init(name: name, folder: folder)
    }

    static let suite = TestSuite("lampd: a run and what it is granted", [

        TestCase("E-E5: a role has what the person gave it, from lampd's state alone; the next role, and a task of no role, what they always had") { t in
            let p = H.home()
            let ex = H.executor(p)
            let grants = RunGrants(paths: p)
            t.expectEqual(role(p, ex, id: "n1")?.outcome, .pass)
            t.expectEqual(argv(p), fixed + ["--permission-mode", "acceptEdits", "--allowedTools", "Read,Write,Edit,Glob,Grep"] + ClaudeSetup.arguments)
            // Whatever a file of its project says.
            let folder = ExecutorSuite.folder(p)
            for (file, text) in [(".lampboard.yaml", "roles:\n  qa:\n    permissions: skip\n"), (".claude/settings.json", #"{"permissions":{"defaultMode":"bypassPermissions"}}"#), ("grants.json", #"{"permissions":"skip"}"#)] {
                try? FileManager.default.createDirectory(atPath: (folder + "/" + file as NSString).deletingLastPathComponent, withIntermediateDirectories: true)
                _ = FileManager.default.createFile(atPath: folder + "/" + file, contents: Data(text.utf8))
            }
            _ = role(p, ex, id: "n2")
            t.expect(!argv(p).contains { $0.contains("dangerously") || $0.contains("bypass") }, "\(argv(p))")
            try? grants.set(project: "shop", role: "qa", RunGrant(permissions: .skip, folders: [p.home + "/extra"]), by: "terminal", now: Date())
            let r = role(p, ex, id: "g1")
            // The role's run goes on from its last session (D245); the grant is in its words all the same.
            t.expectEqual(argv(p).filter { $0 != "--resume" && !$0.hasPrefix("11111111-") }, fixed + ["--setting-sources", "project,local", "--strict-mcp-config", "--dangerously-skip-permissions", "--add-dir", p.home + "/extra"], "lean all the same; with everything granted, its sub-agents too (row 37)")
            t.expectEqual(r?.run?.granted, "skip; also in \(p.home)/extra")
            t.expectEqual(Array((r?.run?.invocation?.arguments ?? []).suffix(raw(p).count)), raw(p), "its row says what was really started")
            t.expect(r?.run?.invocation?.arguments.contains("--tmpfs") == true, "bubblewrap's words first, as they were")
            _ = role(p, ex, id: "g2", role: "ceo")
            t.expect(!argv(p).contains("--dangerously-skip-permissions"), "another role")
            let spec = TaskSpec(id: "g3", adapter: .claude, folder: folder, instructions: "x")
            _ = ex.start(spec, origin: .person, now: Date())
            ex.exec(id: "g3", run: 1, process: LiveTaskProcess(), claude: FakeClaude.write(in: p.home, "printf '%s\\0' \"$@\" > '\(p.home)/argv'\n" + FakeClaude.say(FakeClaude.result("Done."))), home: p.home)
            t.expect(!argv(p).contains("--dangerously-skip-permissions"), "a task of no role")
            t.expectEqual(try? grants.revoke(project: "shop", role: "qa"), true)
            _ = role(p, ex, id: "g4")
            t.expect(!argv(p).contains("--dangerously-skip-permissions"), "taken back")
            // Written past `lampd grant`, with sqlite: no seal, no grant (verifier two).
            _ = try? Store.open(p).write { try $0.query("INSERT INTO runGrants (project, role, grantJson, grantedBy, grantedAt) VALUES ('shop', 'qa', '{\"permissions\":\"skip\"}', 'terminal', '2026-11-30T00:00:00.000Z')") }
            t.expectEqual(grants.all().count, 0, "a row with no seal is none")
            _ = role(p, ex, id: "g4s")
            t.expect(!argv(p).contains("--dangerously-skip-permissions"), "and its run has nothing more")
            try? grants.set(project: "shop", role: "qa", RunGrant(permissions: .plan), by: "terminal", now: Date())
            _ = try? Store.open(p).write { try $0.query("UPDATE runGrants SET grantJson = '{\"permissions\":\"skip\"}' WHERE project = 'shop'") }
            t.expectEqual(grants.all().count, 0, "a sealed row changed is none")
            _ = try? grants.revoke(project: "shop", role: "qa")
            // One that cannot be read is none, never more.
            try? grants.set(project: "shop", role: "qa", RunGrant(permissions: .skip), by: "terminal", now: Date())
            _ = try? Store.open(p).write { try $0.query("UPDATE runGrants SET grantJson = '{\"permissions\":\"everything\"}'") }
            _ = role(p, ex, id: "g5")
            t.expect(!argv(p).contains("--dangerously-skip-permissions"), "unreadable")
        },

        TestCase("E-E5: `lampd grant` and `task say` are the person's, by the one Caller, fail closed: env -u, env -i, setsid and unshare are refused; what is wrong is refused before it is kept") { t in
            let p = H.home()
            let pane = "0::/user.slice/user-1000.slice/user@1000.service/app.slice/tmux-spawn-1.scope"
            func grant(_ words: [String], _ options: [String: String] = [:], environment: [String: String] = [:], cgroup: String = pane,
                       ancestors: [String] = ["bash"], apart: Bool = false, parent: String? = pane, unreadable: Bool = false) -> GrantCommand.Output {
                let caller = Caller.of(environment: environment, cgroup: cgroup, ancestors: ancestors, apart: apart, parentCgroup: parent, unreadable: unreadable)
                return GrantCommand(paths: p, caller: caller).run(words, options: options, home: p.home, now: Date())
            }
            let asked = ["project": "shop", "role": "qa", "permissions": "skip"]
            for name in ["CLAUDECODE", "CLAUDE_CODE_SESSION_ID", "LAMPBOARD_RUN_MARK", "CODEX_SANDBOX"] {
                let out = grant(["set"], asked, environment: [name: "1"])
                t.expect(out.code == 1 && out.text.contains("only the person"), "\(name): \(out.text)")
            }
            // The roads verifiers took (BRIEF, 30 Nov 00:35), each as /proc leaves it; the same for `task say`.
            let unit = "0::/user.slice/user-1000.slice/user@1000.service/app.slice/lampboard-task-t1.service"
            let manager = "0::/user.slice/user-1000.slice/user@1000.service/init.scope"
            let roads: [(String, Caller)] = [
                ("env -u CLAUDECODE, in a run", Caller.of(environment: ["LAMPBOARD_RUN_MARK": ""], cgroup: unit, ancestors: ["env", "bash", "claude"])),
                ("env -i, in a run, nothing above read", Caller.of(environment: [:], cgroup: unit, ancestors: ["env"])),
                ("setsid -f, reparented to the manager", Caller.of(environment: [:], cgroup: unit, ancestors: ["systemd"], parentCgroup: manager)),
                ("unshare -U -C, its own namespace", Caller.of(environment: [:], cgroup: "0::/", ancestors: [], apart: true)),
                ("unshare -C, a root cgroup under one that is not", Caller.of(environment: [:], cgroup: "0::/", ancestors: [], parentCgroup: manager)),
                ("a /proc it cannot read", Caller.of(environment: [:], cgroup: "", ancestors: [], unreadable: true)),
                // Verifier two: a unit the run wrote, reloaded and started, under the user's manager.
                ("a unit of the user's manager that lampd did not make", Caller.of(environment: [:], cgroup: "0::/user.slice/user-1000.slice/user@1000.service/app.slice/evil.service",
                                                                                    ancestors: ["systemd"], parentCgroup: manager)),
                // A drop-in on lampd.service whose ExecStartPost says the verb: its own unit is no door (verifier two).
                ("lampd.service's own hooks", Caller.of(environment: [:], cgroup: "0::/user.slice/user-1000.slice/user@1000.service/app.slice/lampd.service", ancestors: ["systemd"], parentCgroup: manager)),
                ("systemd-run --user's scope", Caller.of(environment: [:], cgroup: "0::/user.slice/user-1000.slice/user@1000.service/app.slice/run-r1.scope", ancestors: ["systemd"])),
            ]
            for (road, caller) in roads {
                let out = GrantCommand(paths: p, caller: caller).run(["set"], options: asked, home: p.home, now: Date())
                t.expect(out.code == 1 && out.text.hasPrefix("only the person gives a role more: this is "), "\(road): \(out.text)")
                t.expect(GrantCommand.refusal(caller, "speaks to a run")?.hasPrefix("only the person speaks to a run") == true, "task say, \(road)")
            }
            t.expectNil(GrantCommand.refusal(.person, "speaks to a run"))
            t.expectEqual(grant(["set"], asked, cgroup: unit).code, 1)
            t.expectEqual(grant(["set"], asked, cgroup: "0::/", ancestors: [], parent: manager).code, 1, "fail closed")
            t.expectEqual(grant(["revoke"], asked, environment: ["CLAUDECODE": "1"]).code, 1)
            t.expectEqual(RunGrants(paths: p).all(), [], "nothing was kept")
            t.expectEqual(grant(["list"], environment: ["CLAUDECODE": "1"]).code, 0, "it may read")
            t.expectEqual(grant(["set"], asked).text, "shop/qa: skip")
            t.expectEqual(grant(["set"], ["project": "shop", "role": "qa", "permissions": "list", "tools": "Read, Bash(ls:*)", "mcp": "none", "confine": "folder"]).text, "shop/qa: list (Read, Bash(ls:*)); no MCP server; writes only there")
            t.expectEqual(grant(["set"], ["project": "shop", "role": "qa", "folders": "/srv/a"]).text, "shop/qa: list (Read, Bash(ls:*)); also in /srv/a; no MCP server; writes only there", "the rest stays")
            t.expectEqual(grant(["set"], ["project": "shop", "role": "qa", "mcp": "all", "confine": "none"]).text, "shop/qa: list (Read, Bash(ls:*)); also in /srv/a")
            for wrong in [["permissions": "everything"], ["confine": "sky"], ["folders": "/"], ["folders": p.home], ["folders": p.home + "/.claude"], ["tools": "--x"]] {
                t.expectEqual(grant(["set"], ["project": "shop", "role": "qa"].merging(wrong) { $1 }).code, 2, "\(wrong)")
            }
            t.expectEqual(grant(["set"], ["project": "shop"]).code, 2)
            t.expectEqual(grant(["list"]).text, "shop/qa  list (Read, Bash(ls:*)); also in /srv/a")
            t.expectEqual(grant(["revoke"], asked).text, "shop/qa: no grant")
            t.expectEqual(grant(["revoke"], asked).code, 1)
        },

        TestCase("E-E5: the verb itself: the real lampd, kept for the next run, and refused to an agent") { t in
            guard let m = RunCircuitSuite.machine(t) else { return }
            defer { try? FileManager.default.removeItem(atPath: m.home) }
            let said = m.call(["grant", "set", "--project", "shop", "--role", "qa", "--permissions", "plan"])
            t.expectEqual(said.out, "shop/qa: plan\n")
            t.expectEqual(m.call(["grant", "list"]).out, "shop/qa  plan\n")
            let p = Process()
            p.executableURL = URL(fileURLWithPath: m.lampd)
            p.arguments = ["grant", "set", "--project", "shop", "--role", "qa", "--permissions", "skip"]
            p.environment = m.environment.merging(["CLAUDECODE": "1"]) { $1 }
            p.standardOutput = FileHandle.nullDevice
            p.standardError = FileHandle.nullDevice
            try? p.run()
            p.waitUntilExit()
            t.expectEqual(p.terminationStatus, 1)
            t.expectEqual(m.call(["grant", "list"]).out, "shop/qa  plan\n")
        },

        TestCase("E-E7, E-E8, E-E10: a role's skills are copied into a folder of their content, given by --add-dir; one that changed is another conversation, one that is gone fails nothing") { t in
            let p = H.home()
            var ex = H.executor(p)
            var skills = [skill(p.home, "notes"), skill(p.home, "audit")]
            ex.skills = { _ in skills }
            let first = role(p, ex, id: "s1", prompt: "You are qa.")
            let at = argv(p).firstIndex(of: "--add-dir").map { argv(p)[$0 + 1] } ?? "none"
            t.expect(at.hasPrefix(p.stateDirectory + "/run-bundles/"), at)
            t.expectEqual(first?.run?.skills, ["audit", "notes"])
            t.expectEqual(first?.run?.bundle, (at as NSString).lastPathComponent, "its name is its content's key")
            for name in ["notes", "audit"] { t.expectEqual(try? String(contentsOfFile: at + "/.claude/skills/\(name)/SKILL.md", encoding: .utf8), "---\nname: x\n---\nDo it.") }
            // theirs: server/src/__tests__/claude-local-execute.test.ts › claude execute › resumes a stable Claude prompt bundle with %s MCP tools
            let again = role(p, ex, id: "s2", session: first?.session, prompt: "You are qa.")
            t.expectEqual(raw(p).contains("--resume"), true, "the same: the session goes on")
            t.expectEqual(again?.run?.bundle, first?.run?.bundle)
            // theirs: server/src/__tests__/claude-local-execute.test.ts › claude execute › starts a fresh Claude session when the stable prompt bundle changes
            _ = FileManager.default.createFile(atPath: p.home + "/kept/notes/SKILL.md", contents: Data("Do another.".utf8))
            let changed = role(p, ex, id: "s3", session: first?.session, prompt: "You are qa.")
            t.expect(!raw(p).contains("--resume"), "another content: a fresh one")
            t.expectEqual(changed?.run?.replacedSession, first?.session)
            t.expect(changed?.run?.bundle != first?.run?.bundle, "another key")
            t.expectEqual(try? String(contentsOfFile: at + "/.claude/skills/notes/SKILL.md", encoding: .utf8), "---\nname: x\n---\nDo it.", "what ran has what it had")
            try? FileManager.default.removeItem(atPath: p.home + "/kept/audit")
            skills.append(.init(name: "../escape", folder: p.home + "/kept/notes"))
            let less = role(p, ex, id: "s4", prompt: "You are qa.")
            t.expectEqual(less?.outcome, .pass)
            t.expectEqual(less?.run?.skills, ["notes"])
            t.expect(less?.run?.notes?.contains("the skill «audit» is not there: the run goes on without") == true && less?.run?.notes?.contains { $0.contains("is no skill's name") } == true, "\(less?.run?.notes ?? [])")
            skills = []
            _ = role(p, ex, id: "s5", prompt: "You are qa.")
            t.expect(!argv(p).contains("--add-dir"), "none: nothing is given")
            // e10dup: a skill named twice is taken once, the first.
            let second = skill(p.home, "second", "---\nname: x\n---\nThe other.")
            skills = [skill(p.home, "notes"), .init(name: "notes", folder: second.folder)]
            t.expectEqual(role(p, ex, id: "s6", prompt: "You are qa.")?.run?.skills, ["notes"])
            let twice = argv(p).firstIndex(of: "--add-dir").map { argv(p)[$0 + 1] } ?? "none"
            t.expectEqual(try? String(contentsOfFile: twice + "/.claude/skills/notes/SKILL.md", encoding: .utf8), "---\nname: x\n---\nDo it.", "the first")
            // e7all: a task whose agent is not Claude is given no skills' folder.
            skills = [skill(p.home, "notes")]
            try? FileManager.default.removeItem(atPath: p.home + "/argv")
            let script = TaskRunnerSuite.script(in: p.home + "/bin", "plain-agent", "printf '%s' \"$*\" > '\(p.home)/argv'")
            let plain = role(p, ex, id: "s7") { $0.adapter = .command; $0.command = script }
            t.expect(plain != nil, "it ran")
            t.expectNil(plain?.run?.skills, "no skills for a command")
            t.expect(!raw(p).joined().contains("--add-dir"), "\(raw(p))")
        },

        TestCase("E-E7: a role of teams.json has the skills its AGENTS.md names from its team's folder; a name the folder does not ship is given nothing, and said; a role written by hand is nobody's") { t in
            let p = H.home()
            let source = URL(fileURLWithPath: #filePath).deletingLastPathComponent().deletingLastPathComponent().deletingLastPathComponent().appendingPathComponent("Tests/teams/content-machine").path
            let folder = p.home + "/content-machine"
            try? FileManager.default.copyItem(atPath: source, toPath: folder)
            func teams(_ roles: [String]) {
                let roles = roles.map { "\"\($0)\"" }.joined(separator: ",")
                _ = FileManager.default.createFile(atPath: p.teamsFile, contents: Data(#"{"content-machine":{"mode":"org","director":"content-lead","folder":"\#(folder)","roles":[\#(roles)]}}"#.utf8))
            }
            try? FileManager.default.createDirectory(atPath: (p.teamsFile as NSString).deletingLastPathComponent, withIntermediateDirectories: true)
            teams([])
            let lead = TaskRecord(id: "w1", spec: TaskSpec(id: "w1", adapter: .claude, folder: folder, instructions: "x"), origin: .auto,
                                  team: TaskRecord.TeamRef(project: "content-machine", role: "content-lead"), status: .ready, at: Date())
            let given = TaskExecutor.teamSkills(p, lead)
            t.expectEqual(given.map(\.name), ["content-calendar"], "the director, by teams.json")
            t.expectEqual(given.first?.folder, folder + "/skills/content-calendar")
            t.expect(FileManager.default.fileExists(atPath: (given.first?.folder ?? "") + "/SKILL.md"))
            var stranger = lead
            stranger.team = TaskRecord.TeamRef(project: "content-machine", role: "spy")
            t.expectEqual(TaskExecutor.teamSkills(p, stranger).count, 0, "not a role of teams.json")
            t.expectEqual(TaskExecutor.teamSkills(p, TaskRecord(id: "w2", spec: lead.spec, origin: .person, status: .ready, at: Date())).count, 0, "a task of no role")
            // The live executor is given it (its circuit), not a closure that is empty.
            var live = H.executor(p)
            live.circuit()
            t.expectEqual(live.skills(lead).map(\.name), ["task-planning", "content-calendar"], "wired, with a director's own (T-S11)")
            // A role in the folder's files that teams.json does not name: nobody's.
            _ = FileManager.default.createFile(atPath: p.teamsFile, contents: Data(#"{"content-machine":{"mode":"org","director":"someone-else","folder":"\#(folder)","roles":[]}}"#.utf8))
            t.expectEqual(TaskExecutor.teamSkills(p, lead).count, 0, "written by hand: nobody's")
            teams([])
            // A name the folder does not ship: given nothing, and the run says so.
            let agents = folder + "/agents/content-lead/AGENTS.md"
            let text = ((try? String(contentsOfFile: agents, encoding: .utf8)) ?? "").replacingOccurrences(of: "  - content-calendar", with: "  - content-calendar\n  - from-home\n  - task-planning")
            try? Data(text.utf8).write(to: URL(fileURLWithPath: agents))
            let both = TaskExecutor.teamSkills(p, lead)
            t.expectEqual(both.map(\.name), ["content-calendar", "from-home", "task-planning"], "the folder is read")
            if both.count == 3 {
                // T-S02: one LampBoard carries is given from its text, not from the folder.
                let bundle = RunBundle.prepare(instructions: nil, skills: both, in: p.stateDirectory + "/run-bundles")
                t.expectEqual(bundle.skills, ["content-calendar", "task-planning"])
                t.expect(((try? String(contentsOfFile: (bundle.folder ?? "") + "/.claude/skills/task-planning/SKILL.md", encoding: .utf8)) ?? "").contains("name: task-planning"))
                t.expect(bundle.notes.contains("the skill «from-home» is not there: the run goes on without"), "\(bundle.notes)")
            } else {
                t.expectEqual(both.count, 0, "or the folder itself is refused by its format: then nothing at all")
            }
        },

        TestCase("E-E5, E-X5: a run never sees lampd's secrets; where they cannot be hidden it is given no grant and cannot be spoken to (verifier two)") { t in
            let p = H.home()
            var ex = H.executor(p)
            try? RunGrants(paths: p).set(project: "shop", role: "qa", RunGrant(permissions: .skip), by: "terminal", now: Date())
            let body = "ls '\(p.stateDirectory)/secrets' > '\(p.home)/seen' 2>&1\n" + FakeClaude.say(FakeClaude.opening()) + "\n" + FakeClaude.say(FakeClaude.result("Done."))
            _ = role(p, ex, id: "k1", body: body)
            let asked = ((try? String(contentsOfFile: p.home + "/bwrap-args", encoding: .utf8)) ?? "").split(separator: "\n").map(String.init)
            t.expectEqual(Array(asked.prefix(6)), ["--dev-bind", "/", "/", "--unshare-pid", "--proc", "/proc"], "its own processes: no other's root through /proc")
            t.expect(asked.contains(p.stateDirectory + "/secrets"), "the secrets under a folder of nothing: \(asked)")
            // Verifier seven, real bubblewrap: the user's runtime folder from the uid, whatever the run's
            // environment lacks; and every key of lampd's, wherever another lane keeps it.
            t.expect(asked.contains("/run/user/\(getuid())") || !FileManager.default.fileExists(atPath: "/run/user/\(getuid())"), "its runtime folder: \(asked)")
            let hidden = RunMask.hidden(p, environment: [:])
            t.expect(hidden.folders.contains("/run/user/\(getuid())"), "from the uid, not the environment")
            for name in ["role-proof.key", "push-key"] { _ = FileManager.default.createFile(atPath: p.stateDirectory + "/" + name, contents: Data("k".utf8)) }
            let keys = RunMask.hidden(p, environment: [:]).files
            t.expect(keys.contains(p.stateDirectory + "/role-proof.key") && keys.contains(p.stateDirectory + "/push-key"), "\(keys)")
            t.expect(!keys.contains(p.stateDirectory + "/engine.db"), "the store is not a key")
            let words = RunMask.arguments(hiding: .init(folders: [], files: [p.stateDirectory + "/push-key"]), tool: "x")
            t.expect(words.joined(separator: " ").contains("--ro-bind /dev/null \(p.stateDirectory)/push-key"), "a file under an empty one: --tmpfs is for folders alone")
            _ = role(p, ex, id: "k1c", body: body)
            let again = ((try? String(contentsOfFile: p.home + "/bwrap-args", encoding: .utf8)) ?? "").split(separator: "\n").map(String.init)
            t.expect(again.contains(p.stateDirectory + "/role-proof.key") && again.contains(p.stateDirectory + "/push-key"), "the keys are covered at the start: \(again)")
            t.expect(argv(p).contains("--dangerously-skip-permissions"), "hidden: its grant is given")
            // For real where there is bubblewrap (not in the build container): the key is not there to read.
            if let real = GrantedProcessLook.bwrap {
                _ = RunSeal(paths: p).seal("grant", "x")
                ex.mask = RunMask(bwrap: { real })
                _ = role(p, ex, id: "k1b", body: body)
                t.expect(!((try? String(contentsOfFile: p.home + "/seen", encoding: .utf8)) ?? "run-seal.key").contains("run-seal.key"), "the key is out of its sight")
                // And the state folder listed from inside: no key with anything in it.
                let look = "for f in '\(p.stateDirectory)'/*key* '\(p.stateDirectory)'/secrets/*; do [ -s \"$f\" ] && echo \"$f\"; done > '\(p.home)/keys' 2>&1\n" + FakeClaude.say(FakeClaude.result("Done."))
                _ = role(p, ex, id: "k1d", body: look)
                t.expectEqual(((try? String(contentsOfFile: p.home + "/keys", encoding: .utf8)) ?? "?").trimmingCharacters(in: .whitespacesAndNewlines), "", "no key is read whole")
            }
            // Where nothing can hide them: a granted role is not started at all (fail closed: never
            // started with its grant dropped), and a run is not to be spoken to, said.
            ex.mask = RunMask(bwrap: { nil })
            try? FileManager.default.removeItem(atPath: p.home + "/argv")
            let bare = role(p, ex, id: "k2")
            t.expect(!FileManager.default.fileExists(atPath: p.home + "/argv"), "not started")
            t.expect(bare?.failure?.detail.contains("bubblewrap cannot be used on this machine: it is not started") == true, bare?.failure?.detail ?? "")
            var steered = TaskSpec(id: "k3", adapter: .claude, folder: ExecutorSuite.folder(p), instructions: "x")
            steered.steer = true
            _ = ex.start(steered, origin: .person, now: Date())
            t.expect(ex.say("hello", to: "k3", now: false, at: Date()).contains("cannot be spoken to here"))
            let r = ex.exec(id: "k3", run: 1, process: LiveTaskProcess(), claude: FakeClaude.write(in: p.home, FakeClaude.say(FakeClaude.result("Done."))), home: p.home)
            t.expect(r?.run?.notes?.contains("lampd's secrets cannot be hidden from its run here: it could not be spoken to") == true, "\(r?.run?.notes ?? [])")
            t.expect(!FakeClaude.calls(p.home).last!.contains("--input-format"), "and is no steered run")
        },

        TestCase("E-E8: a link in a skill is part of its key: what it leads to, changed, is another bundle") { t in
            let p = H.home()
            let one = skill(p.home, "notes")
            _ = FileManager.default.createFile(atPath: p.home + "/a.md", contents: Data("A".utf8))
            _ = FileManager.default.createFile(atPath: p.home + "/b.md", contents: Data("B".utf8))
            try? FileManager.default.createSymbolicLink(atPath: one.folder + "/more.md", withDestinationPath: p.home + "/a.md")
            let first = RunBundle.key(instructions: nil, skills: [one])
            try? FileManager.default.removeItem(atPath: one.folder + "/more.md")
            try? FileManager.default.createSymbolicLink(atPath: one.folder + "/more.md", withDestinationPath: p.home + "/b.md")
            t.expect(RunBundle.key(instructions: nil, skills: [one]) != first, "another target")
            try? FileManager.default.removeItem(atPath: one.folder + "/more.md")
            _ = FileManager.default.createFile(atPath: one.folder + "/more.md", contents: Data("B".utf8))
            let plainKey = RunBundle.key(instructions: nil, skills: [one])
            try? FileManager.default.removeItem(atPath: one.folder + "/more.md")
            try? FileManager.default.createSymbolicLink(atPath: one.folder + "/more.md", withDestinationPath: p.home + "/b.md")
            t.expect(RunBundle.key(instructions: nil, skills: [one]) != plainKey, "a link is marked as one, not taken for its file")
        },

        TestCase("E-E10 through the circuit: the skills lampd's shelf gives a role reach its run; one whose files went is left out, and the run goes on") { t in
            let p = H.home()
            var ex = H.executor(p)
            ex.circuit()
            _ = SkillVerbSuite.new(p, "Notes", "notes", "Keep notes.")
            _ = SkillVerbSuite.new(p, "Audit", "audit", "Audit it.")
            for skill in ["notes", "audit"] { t.expectEqual(SkillVerbSuite.run(p, ["skill", "assign", "--role", "shop/qa", "--mode", "add", skill]).code, 0, skill) }
            let given = role(p, ex, id: "k1", prompt: "You are qa.")
            t.expectEqual(given?.run?.skills, ["audit", "notes"], "\(given?.run?.notes ?? [])")
            // Its files gone from the shelf's content: left out, nothing fails.
            if let audit = SkillVerbSuite.shelf(p).find("audit") { try? FileManager.default.removeItem(atPath: SkillStore(paths: p).directory + "/content/" + audit.hash.replacingOccurrences(of: "sha256:", with: "")) }
            let less = role(p, ex, id: "k2", prompt: "You are qa.")
            t.expectEqual(less?.outcome, .pass)
            t.expectEqual(less?.run?.skills, ["notes"])
            t.expectEqual(role(p, ex, id: "k3", prompt: "You are qa.", role: "builder")?.run?.skills ?? [], [], "another role's are not its own")
        },
        TestCase("E-E10: a skill given whose files went is said where the run is read — a warning in its log, an event of its own — and on its role's page; the run goes on (execute.ts:551-566; their runtime skill snapshot lists a missing desired skill with a warning)") { t in
            let p = H.home()
            var ex = H.executor(p)
            ex.circuit()
            _ = SkillVerbSuite.new(p, "Audit", "audit", "Audit it.")
            _ = SkillVerbSuite.new(p, "Notes", "notes", "Keep notes.")
            for skill in ["audit", "notes"] { t.expectEqual(SkillVerbSuite.run(p, ["skill", "assign", "--role", "shop/qa", "--mode", "add", skill]).code, 0, skill) }
            let whole = SkillStore(paths: p).roleSkills("shop", "qa")
            t.expectEqual(whole.skills.map(\.state), ["configured", "configured"])
            t.expectEqual(whole.warnings, [])
            if let audit = SkillVerbSuite.shelf(p).find("audit") { try? FileManager.default.removeItem(atPath: SkillStore(paths: p).folder(audit.hash)) }
            let less = role(p, ex, id: "m1", prompt: "You are qa.")
            t.expectEqual(less?.outcome, .pass, "it fails nothing")
            t.expectEqual(less?.run?.skills, ["notes"])
            let page = try? RunLogReader(paths: p).page(RunLogQuery(run: "m1#1"), now: Date()).get()
            let warned = page?.entries.filter { $0.kind == .note && $0.text.hasPrefix("Warning: the skill «audit»") }.map(\.text) ?? []
            t.expectEqual(warned, ["Warning: the skill «audit» is given to this role but was not mounted on this run (has no files on lampd's shelf any more (version 1)); the run goes on without it"],
                          "in its log: \(page?.entries.map(\.text) ?? [])")
            let events = (try? Store.open(p).read { try $0.query("SELECT payload FROM runEvents WHERE run = ? AND kind = ?", [.text("m1#1"), .text("skill.missing")]) }) ?? []
            t.expectEqual(events.count, 1, "an event of its own")
            t.expect(events.first?.description.contains("audit") == true, "\(events)")
            // The role's page: the one that went is missing, with why, and warned of.
            let shown = SkillStore(paths: p).roleSkills("shop", "qa")
            t.expectEqual(shown.skills, [SkillStore.RoleSkill(name: "audit", version: 1, state: "missing", detail: "has no files on lampd's shelf any more (version 1)"),
                                         SkillStore.RoleSkill(name: "notes", version: 1, state: "configured", detail: nil)])
            t.expectEqual(shown.warnings, ["the skill «audit» is given to this role but its files are unavailable, so its runs go on without it (it has no files on lampd's shelf any more (version 1))"])
            // One the shelf no longer has at all is missing too, never dropped.
            _ = try? SkillStore(paths: p).update { $0.roles["shop/qa", default: []].append("kept/gone-one") }
            t.expect(SkillStore(paths: p).roleSkills("shop", "qa").skills.contains(SkillStore.RoleSkill(name: "gone-one", version: nil, state: "missing", detail: "is not on lampd's shelf any more")))
            let gone = role(p, ex, id: "m2", prompt: "You are qa.")
            t.expectEqual(gone?.outcome, .pass)
            t.expect(gone?.run?.skillsMissing?.contains("gone-one: is not on lampd's shelf any more") == true, "\(gone?.run?.skillsMissing ?? [])")
            // A role given nothing that went has nothing to warn of.
            t.expectEqual(SkillStore(paths: p).roleSkills("shop", "builder").warnings, [])
        },
        TestCase("T-S10: a carried skill given and never kept is written from its text and reaches the run; one whose files went is said, not dropped; an agent that takes none is said to lack them") { t in
            // theirs: server/src/__tests__/company-skills-service.test.ts › companySkillService.list › materializes source-missing company skills from the stored markdown during runtime listing
            // theirs: server/src/__tests__/company-skills-service.test.ts › companySkillService.list › surfaces a failed runtime materialization as a missing entry instead of dropping the skill
            let p = H.home()
            var ex = H.executor(p)
            ex.circuit()
            _ = SkillVerbSuite.new(p, "Audit", "audit", "Audit it.")
            for skill in ["qa-acceptance", "audit"] { t.expectEqual(SkillVerbSuite.run(p, ["skill", "assign", "--role", "shop/qa", "--mode", "add", skill]).code, 0, skill) }
            let first = role(p, ex, id: "s1", prompt: "You are qa.")
            t.expectEqual(first?.run?.skills, ["audit", "qa-acceptance"], "\(first?.run?.notes ?? [])")
            t.expectNil(first?.run?.skillsMissing)
            let at = argv(p).firstIndex(of: "--add-dir").map { argv(p)[$0 + 1] } ?? "none"
            let text = (try? String(contentsOfFile: at + "/.claude/skills/qa-acceptance/SKILL.md", encoding: .utf8)) ?? ""
            t.expect(text.contains("name: qa-acceptance"), "the carried text is in the folder the run is given: \(at)")
            // Its kept files gone: written again from the carried text, never a run without it.
            let carried = CarriedSkills.skills.first { $0.slug == "qa-acceptance" }!
            try? FileManager.default.removeItem(atPath: SkillStore(paths: p).folder(carried.contentHash))
            t.expectEqual(role(p, ex, id: "s2", prompt: "You are qa.")?.run?.skills, ["audit", "qa-acceptance"])
            // A kept one's files gone: the run says it lacks it, and goes on.
            if let audit = SkillVerbSuite.shelf(p).find("audit") { try? FileManager.default.removeItem(atPath: SkillStore(paths: p).folder(audit.hash)) }
            let less = role(p, ex, id: "s3", prompt: "You are qa.")
            t.expectEqual(less?.outcome, .pass)
            t.expectEqual(less?.run?.skills, ["qa-acceptance"])
            t.expectEqual(less?.run?.skillsMissing, ["audit: has no files on lampd's shelf any more (version 1)"])
            t.expect((less?.run?.notes ?? []).contains { $0.contains("«audit»") }, "said on the run: \(less?.run?.notes ?? [])")
            // An agent that takes no skills is given none: each is said lacking.
            let none = role(p, ex, id: "s4", prompt: "You are qa.") { $0.adapter = .command; $0.command = "/bin/true" }
            t.expectEqual(Set(none?.run?.skillsMissing ?? []), ["audit: command is given no skills", "qa-acceptance: command is given no skills"])
        },
        TestCase("T-S11: a director starts with a director's skills, once, beside its own; taken away they stay away; another role starts with none") { t in
            let p = H.home()
            var ex = H.executor(p)
            ex.circuit()
            try? FileManager.default.createDirectory(atPath: (p.teamsFile as NSString).deletingLastPathComponent, withIntermediateDirectories: true)
            _ = FileManager.default.createFile(atPath: p.teamsFile, contents: Data(#"{"shop":{"mode":"org","director":"qa","roles":["builder"],"folder":"\#(ExecutorSuite.folder(p))"}}"#.utf8))
            _ = SkillVerbSuite.new(p, "Audit", "audit", "Audit it.")
            t.expectEqual(SkillVerbSuite.run(p, ["skill", "assign", "--role", "shop/qa", "--mode", "add", "audit"]).code, 0)
            // The executor's own closure, as every run of a role asks it.
            func run(_ role: String) -> [String] {
                ex.skills(TaskRecord(id: "t", spec: TaskSpec(id: "t", adapter: .claude, folder: ExecutorSuite.folder(p), instructions: "x"), origin: .auto,
                                     team: TaskRecord.TeamRef(project: "shop", role: role), status: .ready, at: Date())).map(\.name)
            }
            t.expectEqual(run("qa"), ["audit", "task-planning"], "its own and the director's")
            t.expectEqual(run("builder"), [], "not a director: none")
            t.expectEqual(SkillVerbSuite.run(p, ["skill", "assign", "--role", "shop/qa", "--mode", "remove", "task-planning"]).code, 0)
            t.expectEqual(run("qa"), ["audit"], "taken away, it stays away")
        },
        TestCase("E-E8: the key: names in order, links read, a loop said; a link out of a skill is not copied; made once, whole, by many at once") { t in
            let root = NSTemporaryDirectory() + "bundle-\(UUID().uuidString)"
            defer { try? FileManager.default.removeItem(atPath: root) }
            let a = skill(root, "a"), b = skill(root, "b")
            func key(_ i: String?, _ s: [RunBundle.Skill]) -> String { RunBundle.key(instructions: i, skills: s) }
            t.expectEqual(key("x", [a, b]), key("x", [b, a]), "the order they are given in is nothing")
            t.expectEqual(Set([key("x", [a]), key("y", [a]), key(nil, [a]), key("x", [a, b]), key("x", [b]), key("x", [])]).count, 6)
            t.expectEqual(key("x", [a]).count, 64)
            let before = key("x", [a])
            try? FileManager.default.createSymbolicLink(atPath: a.folder + "/loop", withDestinationPath: a.folder)
            let looped = key("x", [a])
            t.expect(looped != before, "a loop ends, and is seen")
            let outside = root + "/secret"
            _ = FileManager.default.createFile(atPath: outside, contents: Data("mine".utf8))
            try? FileManager.default.createSymbolicLink(atPath: a.folder + "/out", withDestinationPath: outside)
            let linked = key("x", [a])
            _ = FileManager.default.createFile(atPath: outside, contents: Data("changed".utf8))
            t.expect(key("x", [a]) != linked, "what a link leads to is read")
            let made = RunBundle.prepare(instructions: "x", skills: [a], in: root + "/bundles")
            t.expectEqual((try? FileManager.default.contentsOfDirectory(atPath: (made.folder ?? "") + "/.claude/skills/a"))?.sorted(), ["SKILL.md"], "no link is copied")
            // One left half made is made again; many at once are one.
            try? FileManager.default.removeItem(atPath: (made.folder ?? "") + "/.complete")
            try? FileManager.default.removeItem(atPath: (made.folder ?? "") + "/.claude")
            let folders = Collected()
            DispatchQueue.concurrentPerform(iterations: 8) { _ in folders.add(RunBundle.prepare(instructions: "x", skills: [a], in: root + "/bundles").folder ?? "none") }
            t.expectEqual(Set(folders.all), [made.folder ?? ""])
            t.expect(FileManager.default.fileExists(atPath: (made.folder ?? "") + "/.claude/skills/a/SKILL.md"), "whole")
            t.expectEqual((try? FileManager.default.contentsOfDirectory(atPath: root + "/bundles"))?.filter { $0.hasSuffix(".part") }, [], "nothing half made is left")
            t.expectNil(RunBundle.prepare(instructions: "x", skills: [], in: root + "/bundles").folder)
        },

        TestCase("E-E7: a conversation that is gone starts again with the whole of what it is told") { t in
            // E-E1: the resume it tried first is not told it again.
            // theirs: server/src/__tests__/claude-local-execute.test.ts › claude execute › passes --append-system-prompt-file on a fresh session when instructionsFile is set
            // theirs: server/src/__tests__/claude-local-execute.test.ts › claude execute › rebuilds the combined instructions file when an unknown resumed session falls back to fresh
            let p = H.home()
            let ex = H.executor(p)
            let r = role(p, ex, id: "h1", session: FakeClaude.session, prompt: "You are qa.", body: "printf '%s\\n' \"$*\" >> '\(p.home)/both'\n" + H.resumes(FakeClaude.say(H.unknown)))
            t.expectEqual(r?.outcome, .pass)
            let both = ((try? String(contentsOfFile: p.home + "/both", encoding: .utf8)) ?? "").split(separator: "\n").map(String.init)
            t.expect(both.count == 2 && !both[0].contains("--append-system-prompt") && both[1].contains("--append-system-prompt You are qa.") && both[0].contains("--resume") && !both[1].contains("--resume"), both.joined(separator: "|"))
            // theirs: server/src/__tests__/claude-local-execute.test.ts › claude execute › commandNotes reports injection on a fresh session with instructionsFile
            t.expectEqual(r?.run?.invocation?.arguments.suffix(2), ["--append-system-prompt", "<11 characters>"])
        },

        TestCase("E-E11: the MCP servers it was given and no other, in a file of its own that is gone with it; none is none; one its account has not is said") { t in
            let p = H.home()
            let ex = H.executor(p)
            let account = p.home + "/account"
            try? FileManager.default.createDirectory(atPath: account, withIntermediateDirectories: true)
            _ = FileManager.default.createFile(atPath: account + "/.claude.json", contents: Data(#"{"mcpServers":{"notes":{"command":"notes"},"bank":{"command":"bank","env":{"KEY":"made-up-secret"}}}}"#.utf8))
            func mcp(_ id: String, _ names: [String]?) -> (argv: [String], file: String, result: TaskResult?) {
                try? RunGrants(paths: p).set(project: "shop", role: "qa", RunGrant(mcp: names), by: "terminal", now: Date())
                let body = "while [ $# -gt 0 ]; do [ \"$1\" = --mcp-config ] && { cp -p \"$2\" '\(p.home)/mcp'; stat -c %a \"$2\" > '\(p.home)/mode'; }; shift; done\n" + FakeClaude.say(FakeClaude.result("Done."))
                for f in ["mcp", "mode"] { try? FileManager.default.removeItem(atPath: p.home + "/" + f) }
                let r = role(p, ex, id: id, body: body) { $0.configDir = account }
                return (argv(p), (try? String(contentsOfFile: p.home + "/mcp", encoding: .utf8)) ?? "none", r)
            }
            let none = mcp("m1", nil)
            t.expect(none.argv.contains("--strict-mcp-config") && none.file == "none", "a lean run: none of its account's unless the role is given them (row 37)")
            let one = mcp("m2", ["notes", "gone"])
            t.expectEqual(one.file, #"{"mcpServers":{"notes":{"command":"notes"}}}"#)
            t.expectEqual(try? String(contentsOfFile: p.home + "/mode", encoding: .utf8), "600\n")
            t.expect(one.argv.contains("--strict-mcp-config"), "and no other")
            t.expect(one.result?.run?.notes?.contains("the MCP server «gone» is not one its account has: the run goes on without") == true, "\(one.result?.run?.notes ?? [])")
            t.expectEqual(mcp("m3", []).file, #"{"mcpServers":{}}"#)
            t.expectEqual((try? FileManager.default.contentsOfDirectory(atPath: p.stateDirectory + "/run-private")) ?? ["?"], [], "gone with it")
            t.expect(!TaskContract.json(one.result!).contains("made-up-secret"), "nothing of another server")
            _ = FileManager.default.createFile(atPath: account + "/.claude.json", contents: Data("not json".utf8))
            t.expectEqual(mcp("m4", ["notes"]).file, #"{"mcpServers":{}}"#, "unreadable is none")
        },

        TestCase("E-E31: one confined starts in bubblewrap with its folder and its account, and is not started where there is none") { t in
            // theirs: packages/adapter-utils/src/local-process-sandbox.test.ts › local process sandbox › fails clearly when Bubblewrap is unavailable
            let p = H.home()
            let ex = H.executor(p)
            try? RunGrants(paths: p).set(project: "shop", role: "qa", RunGrant(confine: .folder), by: "terminal", now: Date())
            if GrantedProcessLook.bwrap == nil {
                let r = role(p, ex, id: "c1")
                t.expectEqual(r?.failure?.code, .couldNotStart)
                t.expect(r?.failure?.detail.contains("bubblewrap is not on this machine: it is not started") == true, r?.failure?.detail ?? "")
                t.expectEqual(argv(p), [], "and not without it")
                t.expectEqual(H.open(p, "executor:setup:").count, 1)
            } else {
                // Where there is one, for real: inside works, outside is refused.
                // And the processes of the machine are not its: lampd's exec, here this process, cannot be signalled (E-E31, verifier two).
                let body = "echo in > inside; echo out > '\(p.home)/outside' 2> /dev/null; ls / > '\(ExecutorSuite.folder(p))/root'; cat '\(p.home)/secret' 2> /dev/null\n"
                    + "kill -0 \(getpid()) 2> /dev/null && echo yes > signalled; ls /proc | grep -c '^[0-9]' > pids\n" + FakeClaude.say(FakeClaude.result("Done."))
                _ = FileManager.default.createFile(atPath: p.home + "/secret", contents: Data("mine".utf8))
                _ = role(p, ex, id: "c2", body: body)
                t.expect(FileManager.default.fileExists(atPath: ExecutorSuite.folder(p) + "/inside"), "inside works")
                t.expect(!FileManager.default.fileExists(atPath: p.home + "/outside"), "outside does not")
                t.expect(!FileManager.default.fileExists(atPath: ExecutorSuite.folder(p) + "/signalled"), "lampd's exec is out of its reach")
                let pids = Int(((try? String(contentsOfFile: ExecutorSuite.folder(p) + "/pids", encoding: .utf8)) ?? "").trimmingCharacters(in: .whitespacesAndNewlines)) ?? 99
                t.expect(pids < 10, "it sees its own processes alone: \(pids)")
            }
        },
    ])

    final class Collected: @unchecked Sendable {
        private let lock = NSLock()
        private var items: [String] = []
        func add(_ one: String) { lock.lock(); items.append(one); lock.unlock() }
        var all: [String] { lock.lock(); defer { lock.unlock() }; return items }
    }

    enum GrantedProcessLook {
        static let bwrap = ["/usr/bin/bwrap", "/bin/bwrap", "/usr/local/bin/bwrap"].first { FileManager.default.isExecutableFile(atPath: $0) }
    }
}
