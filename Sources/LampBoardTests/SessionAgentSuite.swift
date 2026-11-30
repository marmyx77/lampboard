@testable import LampBoardCore
import Foundation
import TestKit

/// Choosing the agent when a session opens (r5.3 §21): which agents a machine
/// offers, what each start runs, the row another agent's tmux session gets,
/// and opencode's state read from its own storage.
enum SessionAgentSuite {

    static let id = "0b1c2d3e-4f50-4a6b-8c7d-9e0f1a2b3c4d"
    static let launch = "0123456789abcdef"

    static let fixtures = URL(fileURLWithPath: #filePath)
        .deletingLastPathComponent().deletingLastPathComponent().deletingLastPathComponent()
        .appendingPathComponent("Tests/opencode")

    static let suite = TestSuite("Choosing the agent of a session", [

        TestCase("The known agents, and a command the person writes, checked") { t in
            t.expectEqual(SessionAgent.known.map(\.id), ["claude", "codex", "opencode", "agy"])
            t.expectEqual(SessionAgent.antigravity.name, "Antigravity")
            t.expectEqual(SessionAgent.antigravity.binary, "agy")
            let scout = SessionAgent.command(name: " Scout ", line: " scout chat ")
            t.expectEqual(scout?.id, "command:Scout")
            t.expectEqual(scout?.line, "scout chat")
            t.expectNil(scout?.binary, "a command is the person's: nothing is looked for")
            t.expectNil(SessionAgent.command(name: "", line: "x"), "a name")
            t.expectNil(SessionAgent.command(name: "a\tb", line: "x"), "one word of tmux's format")
            t.expectNil(SessionAgent.command(name: "x", line: "a\nb"), "one line")
            t.expectNil(SessionAgent.command(name: "Codex", line: "x"), "never a known agent's name")
            t.expectNil(SessionAgent.command(name: String(repeating: "a", count: 41), line: "x"))
            t.expectEqual(SessionAgent.name(ofId: "agy"), "Antigravity")
            t.expectEqual(SessionAgent.name(ofId: "command:Scout"), "Scout")
            t.expectNil(SessionAgent.name(ofId: "rm -rf"), "an id that is neither")
        },

        TestCase("Settings' text of commands: one per line, name = command, the rest said") { t in
            let read = SessionAgent.commands(fromText: "# mine\nScout = scout chat --profile 'work'\n\nbroken line\nScout = again\nLocal Qwen = llama-cli -m qwen.gguf")
            t.expectEqual(read.commands.map(\.name), ["Scout", "Local Qwen"])
            t.expectEqual(read.commands.first?.line, "scout chat --profile 'work'")
            t.expectEqual(read.refused, ["broken line", "Scout = again"], "a line not a command, and a name twice")
            t.expectEqual(SessionAgent.text(of: read.commands), "Scout = scout chat --profile 'work'\nLocal Qwen = llama-cli -m qwen.gguf")
        },

        TestCase("A machine offers Claude Code, the known agents it has, and its commands") { t in
            let scout = SessionAgent.command(name: "Scout", line: "scout chat")!
            let offered = AgentRoster.offered(isInstalled: { $0 == "opencode" || $0 == "agy" }, commands: [scout])
            t.expectEqual(offered.map(\.id), ["claude", "opencode", "agy", "command:Scout"])
            t.expectEqual(AgentRoster.offered(isInstalled: { _ in false }, commands: []), [.claudeCode],
                          "Claude Code always, as today")
            let folders = AgentRoster.folders(path: "/usr/bin:relative:/opt/tools", home: "/home/dev")
            t.expect(folders.starts(with: ["/usr/bin", "/opt/tools"]), "the PATH first, a relative entry dropped: \(folders)")
            t.expect(folders.contains("/home/dev/.local/bin") && folders.contains("/home/dev/.opencode/bin"),
                     "where the installers put them: \(folders)")
            t.expectEqual(folders.filter { $0 == "/usr/bin" }.count, 1, "each folder once")
        },

        TestCase("A program is installed when a folder holds it executable, or a Node version of nvm does") { t in
            let home = NSTemporaryDirectory() + "lb-agents-\(UUID().uuidString.prefix(8))"
            let fm = FileManager.default
            defer { try? fm.removeItem(atPath: home) }
            try? fm.createDirectory(atPath: home + "/bin", withIntermediateDirectories: true)
            try? fm.createDirectory(atPath: home + "/.nvm/versions/node/v22.1.0/bin", withIntermediateDirectories: true)
            for (path, mode) in [("/bin/opencode", 0o755), ("/bin/agy", 0o644), ("/.nvm/versions/node/v22.1.0/bin/codex", 0o755)] {
                _ = fm.createFile(atPath: home + path, contents: Data("#!/bin/sh\n".utf8), attributes: [.posixPermissions: mode])
            }
            let folders = [home + "/bin"]
            t.expect(AgentRoster.isInstalled("opencode", folders: folders, home: home), "an executable in a folder")
            t.expect(!AgentRoster.isInstalled("agy", folders: folders, home: home), "a file that does not run is not installed")
            t.expect(AgentRoster.isInstalled("codex", folders: folders, home: home), "npm -g under nvm")
            t.expect(!AgentRoster.isInstalled("../bin/opencode", folders: folders, home: home), "a name, never a path")
        },

        TestCase("lampd agents' answer read back, past what a login shell prints, with nothing taken on trust") { t in
            let printed = AgentRoster.json([.claudeCode, .opencode, SessionAgent.command(name: "Scout", line: "scout chat")!])
            t.expect(printed.hasPrefix(#"{"agents":["#), printed)
            let parsed = AgentRoster.parse("Welcome back!\n" + printed + "\n")
            t.expectEqual(parsed?.map(\.id), ["claude", "opencode", "command:Scout"])
            t.expectEqual(parsed?.last?.line, "scout chat")
            let forged = #"{"agents":[{"id":"opencode","name":"x","line":"rm -rf ~"},{"id":"command:Bad","line":"a\nb"},{"id":"zsh"}]}"#
            t.expectEqual(AgentRoster.parse(forged), [.claudeCode, .opencode],
                          "a known agent runs the line LampBoard knows; a command not one, and an unknown id, are dropped")
            t.expectNil(AgentRoster.parse("lampd: command not found"), "no answer is not an empty machine")
        },

        TestCase("Each agent's start runs its own program; Claude Code's is its own, in its mode") { t in
            t.expectEqual(NewSession.line(.agent(.opencode, sessionId: id)), "opencode")
            t.expectEqual(NewSession.line(.agent(.antigravity, sessionId: id.uppercased())), "agy")
            t.expectEqual(NewSession.line(.new(sessionId: id)), "claude --session-id \(id) --permission-mode auto")
            t.expectNil(NewSession.line(.agent(.claudeCode, sessionId: id)), "Claude Code starts as .new, with its id")
            t.expectNil(NewSession.line(.agent(.opencode, sessionId: "x; rm -rf ~")), "only LampBoard's id")
            t.expectNil(NewSession.claudeLine(.agent(.opencode, sessionId: id)))
            let start = NewSession.Start.agent(.opencode, sessionId: id)
            t.expectEqual(start.with(.bypass), start, "no permission mode of LampBoard's")
            t.expectEqual(start.with(account: NewSession.Account(name: "work")), start, "no account")
            t.expectEqual(start.agent, .opencode)
            t.expectEqual(NewSession.Start.new(sessionId: id).agent, .claudeCode)

            let claude = NewSession.remoteCommand(folder: "/home/dev/web", name: "web", launch: launch, start: .new(sessionId: id))
            t.expect(!claude.contains(AgentPane.agentOption), "a Claude Code start carries no agent tag: \(claude)")
            let remote = NewSession.remoteCommand(folder: "/home/dev/web", name: "web", launch: launch, start: start, attach: false)
            t.expect(remote.contains(NewSession.shellQuoted(#""$SHELL" -ilc 'opencode || exec "$SHELL" -l'"#)), remote)
            t.expect(remote.contains("  tmux set-option -t \"=$n:\" @lampboard-agent 'opencode'"), remote)
            t.expect(remote.contains("  tmux set-option -t \"=$n:\" @lampboard-session \(id)"), remote)
            let local = NewSession.localCommand(folder: "/Users/dev/web", name: "web", launch: launch, start: start)
            t.expect(local?.contains("@lampboard-agent 'opencode'") == true, local ?? "nil")
            t.expect(LiveTarget.starting(host: "node", folder: "/home/dev/web", name: "web", start: start) != nil,
                     "another machine's terminal starts it")
        },

        TestCase("A command with quotes of its own reaches the shell as one word, and runs as written") { t in
            let agent = SessionAgent.command(name: "Echo", line: #"printf '%s|' "it's" a"#)!
            let line = NewSession.line(.agent(agent, sessionId: id))!
            // The pane's word, as tmux hands it to `sh -c`, with a shell that prints.
            let pane = NewSession.shellQuoted(#""$SHELL" -ilc "# + NewSession.shellQuoted(line + #" || exec "$SHELL" -l"#))
            let script = NewSession.remoteCommand(folder: "/tmp", name: "x", launch: launch, start: .agent(agent, sessionId: id))
            t.expect(script.contains(pane), script)
            // bash: the pane's `-ilc` is a login shell's, which dash does not take.
            // As tmux runs a pane's command: one word, handed to a shell's `-c`.
            let ran = run("/bin/bash", ["-c", "SHELL=/bin/bash /bin/sh -c \(pane)"])
            t.expectEqual(ran, "it's|a|", "the person's quotes kept")
        },

        TestCase("A device asks a machine for its agents, and starts one by its known name only") { t in
            guard case .success(let ask) = NodeAction.agents.command() else { return t.fail("no command") }
            t.expect(ask.contains("lampd") && ask.contains(" agents"), ask)
            t.expectEqual(NodeAction.agents.name, "agents")
            let start = NodeAction.start(folder: "/home/dev/web", name: "web", launch: launch, start: .agent(.opencode, sessionId: id))
            t.expectEqual(start.name, "new-session")
            guard case .success(let made) = start.command() else { return t.fail("no start") }
            t.expect(made.contains("@lampboard-agent"), made)
            let call = MacActionCall(start)
            t.expectEqual(call?.agent, "opencode")
            t.expectEqual(call?.action, start, "the Mac's bridge reads it back the same")
            let scout = SessionAgent.command(name: "Scout", line: "scout chat")!
            t.expectNil(MacActionCall(.start(folder: "/w", name: "w", launch: launch, start: .agent(scout, sessionId: id))),
                        "a phone never hands the Mac a command line")
            var forged = MacActionCall(start)!
            forged.agent = "command:Scout"
            t.expectNil(forged.action, "nor a command's id")
            t.expectNil(MacActionCall(.agents), "the Mac's own agents are not asked through the bridge")
        },

        TestCase("Another agent's tmux session is a row, open, named after the agent; Claude Code's is not") { t in
            let lines = [
                "opencode\t\(id.uppercased())\t\(launch)\t1795000000\t1\t0\tweb\t/home/dev/my web",
                "opencode\t\(id)\t\(launch)\t1795000000\t0\t0\tweb\t/home/dev/my web",
                "codex\t6f1c2d3e-4a5b-4c6d-8e7f-0123456789ab\t\t1795000000\t0\t0\tx\t/home/dev/a\tb",
                "claude\t6f1c2d3e-4a5b-4c6d-8e7f-0123456789ab\t\(launch)\t1795000000\t0\t0\tc\t/home/dev/c",
                "\t\t\t1795000000\t0\t0\tplain\t/home/dev",
                "command:Scout\tnot-an-id\t\t1\t0\t0\th\t/home/dev",
                "agy\t6f1c2d3e-4a5b-4c6d-8e7f-0123456789ab\t\t1795000000\t0\t0\tag\trelative",
            ]
            let panes = AgentPane.panes(lines.joined(separator: "\n"))
            t.expectEqual(panes.count, 1, "one per session, never Claude Code's, never a pane a start did not tag: \(panes)")
            guard let pane = panes.first else { return }
            t.expectEqual(pane.place.window, 0, "its first pane")
            t.expectEqual(pane.folder, "/home/dev/my web", "the folder last, whole; one with a control character is none")
            t.expectEqual(pane.place.launch, launch)
            let row = pane.row(host: "node", now: Date())
            t.expectEqual(row.status, .idle, "open: at rest, never painted from the pane alone")
            t.expectEqual(row.harness, .agent)
            t.expect(row.wasFound, "no hook moves it")
            t.expectEqual(row.workspace.host, "node")
            let column = ColumnRow(id: row.id, workspace: row.workspace, sessions: [row])
            t.expectEqual(RowActivity.line(for: column, now: Date()), "opencode · @node · open")
            let working = pane.with(reading: AgentReading(status: .working, at: Date())).row(host: nil, now: Date())
            t.expectEqual(RowActivity.line(for: ColumnRow(id: id, workspace: working.workspace, sessions: [working]), now: Date()),
                          "opencode · working")
        },

        TestCase("opencode's state from its messages: working, ready, failed and at rest, fixture by fixture") { t in
            guard let manifest = json(fixtures.appendingPathComponent("expected.json")) as? [String: Any],
                  let expected = manifest["expected"] as? [String: Any], let now = (manifest["now"] as? NSNumber)?.doubleValue
            else { return t.fail("no manifest in \(fixtures.path)") }
            t.expect(expected.count >= 8, "every fixture listed")
            for (file, status) in expected.sorted(by: { $0.key < $1.key }) {
                guard let records = json(fixtures.appendingPathComponent(file)) as? [[String: Any]] else {
                    t.fail("\(file) is not a list"); continue
                }
                let reading = OpencodeState.reading(OpencodeState.messages(records), now: Date(timeIntervalSince1970: now / 1000))
                t.expectEqual(reading?.status.rawValue, status as? String, file)
                // The small body the remote probe sends reads the same.
                let small = records.map { ["type": $0["type"] ?? "", "data": OpencodeState.Message.small(($0["data"] as? [String: Any]) ?? [:])] }
                t.expectEqual(OpencodeState.reading(OpencodeState.messages(small), now: Date(timeIntervalSince1970: now / 1000))?.status,
                              reading?.status, "\(file), small")
            }
            let stale = [["type": "user", "data": ["time": ["created": 1_795_000_000_000]]]]
            t.expectEqual(OpencodeState.reading(OpencodeState.messages(stale), now: Date(timeIntervalSince1970: 1_795_000_600))?.status,
                          .idle, "a prompt nothing answered for ten minutes is not work")
            t.expectEqual(OpencodeState.database(home: "/home/dev", dataHome: nil), "/home/dev/.local/share/opencode/opencode.db")
            t.expectEqual(OpencodeState.database(home: "/home/dev", dataHome: "/data"), "/data/opencode/opencode.db")
            t.expectEqual(OpencodeState.database(home: "/home/dev", dataHome: "relative"), "/home/dev/.local/share/opencode/opencode.db")
        },

        TestCase("The probe finds another agent's session in tmux and reads opencode's database there") { t in
            let fm = FileManager.default
            let home = NSTemporaryDirectory() + "lb-agentprobe-\(UUID().uuidString.prefix(8))"
            defer { try? fm.removeItem(atPath: home) }
            try? fm.createDirectory(atPath: home + "/bin", withIntermediateDirectories: true)
            try? fm.createDirectory(atPath: home + "/.claude/sessions", withIntermediateDirectories: true)
            try? fm.createDirectory(atPath: home + "/.local/share/opencode", withIntermediateDirectories: true)
            let now = Int(Date().timeIntervalSince1970)
            // A tmux that answers the agents' format with one pane, and nothing else.
            let pane = "opencode\t\(id)\t\(launch)\t\(now - 60)\t0\t0\tweb\t/home/dev/web"
            let tmux = "#!/bin/sh\ncase \"$*\" in *lampboard-agent*) printf '%s\\n' '\(pane)';; esac\nexit 0\n"
            _ = fm.createFile(atPath: home + "/bin/tmux", contents: Data(tmux.utf8), attributes: [.posixPermissions: 0o755])
            guard let records = json(fixtures.appendingPathComponent("finished.json")) as? [[String: Any]] else {
                return t.fail("no fixture")
            }
            // opencode's two tables, in the columns the query reads; the
            // fixture's messages with times moved to now.
            let rows = records.reversed().enumerated().map { index, record -> [Any] in
                var body = (record["data"] as? [String: Any]) ?? [:]
                body["time"] = ["created": (now - 30 + index) * 1000, "completed": (now - 30 + index) * 1000]
                let data = String(decoding: try! JSONSerialization.data(withJSONObject: body), as: UTF8.self)
                return [index, record["type"] ?? "", data]
            }
            let make = """
            import sqlite3, json, sys
            con = sqlite3.connect(sys.argv[1])
            con.execute("CREATE TABLE session_v2 (id TEXT, directory TEXT, parent_id TEXT, time_created INTEGER, time_updated INTEGER, time_archived INTEGER)")
            con.execute("CREATE TABLE session_message (id TEXT, session_id TEXT, type TEXT, seq INTEGER, data TEXT)")
            con.execute("INSERT INTO session_v2 VALUES ('old', '/home/dev/web', NULL, ?, ?, NULL)", ((\(now) - 3600) * 1000, (\(now) - 3600) * 1000))
            con.execute("INSERT INTO session_message VALUES ('o1', 'old', 'user', 0, '{}')")
            con.execute("INSERT INTO session_v2 VALUES ('ses', '/home/dev/web', NULL, ?, ?, NULL)", ((\(now) - 40) * 1000, \(now) * 1000))
            for seq, kind, data in json.loads(sys.argv[2]):
                con.execute("INSERT INTO session_message VALUES (?, 'ses', ?, ?, ?)", ("m%d" % seq, kind, seq, data))
            con.commit()
            """
            let encoded = String(decoding: try! JSONSerialization.data(withJSONObject: rows), as: UTF8.self)
            _ = run("/usr/bin/env", ["python3", "-c", make, home + "/.local/share/opencode/opencode.db", encoded])
            guard let output = RemoteActivitySuite.runProbe(home: home),
                  let report = try? RemoteSessionsDecoder.report(from: Data(output.utf8), host: "node", at: Date())
            else { return t.fail("the probe did not answer") }
            t.expectEqual(report.agents.count, 1, output)
            t.expectEqual(report.agents.first?.sessionId, id)
            t.expectEqual(report.agents.first?.folder, "/home/dev/web")
            t.expectEqual(report.agents.first?.reading?.status, .ready, "its run closed with succeeded: \(output)")
            let rowsOut = V1ProbeSource.rows(from: report, identity: V1SourceIdentity(kind: .node, name: "node"), at: Date())
            t.expectEqual(rowsOut.map(\.id), [id])
            t.expectEqual(rowsOut.first?.session.harness, "agent")
            t.expectEqual(rowsOut.first?.session.entrypoint, "opencode")
            t.expectEqual(rowsOut.first?.extras.terminal, "tmux:web")
        },

        TestCase("In a real tmux, a start of another agent tags its session, and the tags read back as its row") { t in
            guard let tmux = ["/opt/homebrew/bin/tmux", "/usr/local/bin/tmux", "/usr/bin/tmux"]
                .first(where: { FileManager.default.isExecutableFile(atPath: $0) }) else {
                return t.fail("tmux is needed for this case, and is not installed here")
            }
            let fm = FileManager.default
            let base = NSTemporaryDirectory() + "lb-agenttmux-\(UUID().uuidString.prefix(8))"
            defer { _ = run(tmux, ["kill-server"], env: ["TMUX_TMPDIR": base]); try? fm.removeItem(atPath: base) }
            try? fm.createDirectory(atPath: base + "/web", withIntermediateDirectories: true)
            let folder = (realpath(base + "/web", nil).map { String(cString: $0) }) ?? base + "/web"
            // An agent that stays: a command the person could have written.
            let agent = SessionAgent.command(name: "Sleeper", line: "sleep 30")!
            let script = NewSession.remoteCommand(folder: folder, name: "web", launch: launch,
                                                  start: .agent(agent, sessionId: id), attach: false)
            // Through python's launcher: a tmux server started under Foundation's
            // Process on Linux went with it (measured in the Linux gate).
            let launcher = "import subprocess, sys; sys.exit(subprocess.call(['/bin/sh', '-c', sys.argv[1]]))"
            let made = run("/usr/bin/env", ["python3", "-c", launcher, script], env: ["TMUX_TMPDIR": base, "SHELL": "/bin/bash",
                                                            "PATH": (tmux as NSString).deletingLastPathComponent + ":/usr/bin:/bin"])
            t.expectEqual(made.trimmingCharacters(in: .whitespacesAndNewlines), "web", "the session it made")
            let listed = run(tmux, ["-u", "list-panes", "-a", "-F", AgentPane.format], env: ["TMUX_TMPDIR": base])
            let panes = AgentPane.panes(listed)
            t.expectEqual(panes.map(\.agent), ["command:Sleeper"], listed)
            t.expectEqual(panes.first?.sessionId, id)
            t.expectEqual(panes.first?.folder, folder)
            t.expectEqual(panes.first?.place.launch, launch)
            t.expectEqual(panes.first?.row(host: nil, now: Date()).entrypoint, "command:Sleeper")
        },
    ])

    static func json(_ url: URL) -> Any? {
        (try? Data(contentsOf: url)).flatMap { try? JSONSerialization.jsonObject(with: $0) }
    }

    /// What a program prints, its errors left out. Into a file, not a pipe: a
    /// tmux server it starts keeps a pipe open for as long as its panes live.
    @discardableResult
    static func run(_ executable: String, _ arguments: [String], env: [String: String] = [:]) -> String {
        let process = Process()
        process.executableURL = URL(fileURLWithPath: executable)
        process.arguments = arguments
        var environment = ProcessInfo.processInfo.environment
        environment["TMUX"] = nil
        for (key, value) in env { environment[key] = value }
        process.environment = environment
        let file = NSTemporaryDirectory() + "lb-run-\(UUID().uuidString)"
        guard FileManager.default.createFile(atPath: file, contents: nil), let output = FileHandle(forWritingAtPath: file)
        else { return "" }
        defer { try? FileManager.default.removeItem(atPath: file) }
        process.standardOutput = output
        process.standardError = FileHandle.nullDevice
        process.standardInput = FileHandle.nullDevice
        guard (try? process.run()) != nil else { return "" }
        process.waitUntilExit()
        try? output.close()
        return (try? String(contentsOfFile: file, encoding: .utf8)) ?? ""
    }
}
