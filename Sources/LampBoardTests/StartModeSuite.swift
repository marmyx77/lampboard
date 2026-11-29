import Foundation
import LampBoardCore
import TestKit

/// The permission mode a session starts in (D169, D202): Auto unless the
/// person chose another, said to Claude Code by name, and only to a Claude Code
/// that offers it. The lines run for real, in the shells this machine has, with
/// a `claude` of their own.
enum StartModeSuite {

    static let id = "4b138f7d-67ab-4d4c-9396-77adaed0f851"
    static let from = "6f1c2d3e-4a5b-4c6d-8e7f-0123456789ab"
    static let start = NewSession.Start.new(sessionId: id)

    /// `claude --help` as 2.1.332 says it, and as one older than Auto would.
    static let help = """
      --output-format <format>              Output format (choices: "text", "auto")
      --permission-mode <mode>              Permission mode to use for the session
                                            (choices: "acceptEdits", "auto",
                                            "bypassPermissions", "manual",
                                            "dontAsk", "plan")
      --plugin-dir <path>                   Load a plugin
    """
    static let oldHelp = """
      --output-format <format>              Output format (choices: "text", "auto")
      --permission-mode <mode>              Permission mode, not automatic
                                            (choices: "acceptEdits",
                                            "bypassPermissions", "default", "plan")
      --theme <theme>                       The theme (choices: "auto", "manual")
    """

    /// The shells of a person's that this machine has. Not `sh`: a pane's `-ilc`
    /// is a login shell's, which dash does not take.
    static let shells = ["/bin/bash", "/bin/zsh", "/usr/bin/fish", "/opt/homebrew/bin/fish"]
        .filter { FileManager.default.isExecutableFile(atPath: $0) }

    /// A home whose `claude` prints `help` (or fails when `nil`) and, started,
    /// its words, one line.
    static func home(help: String?) -> String {
        let home = FileManager.default.temporaryDirectory.appendingPathComponent("startmode-\(UUID().uuidString)").path
        let files = FileManager.default
        try? files.createDirectory(atPath: home + "/bin", withIntermediateDirectories: true)
        try? files.createDirectory(atPath: home + "/.config/fish", withIntermediateDirectories: true)
        let path = "export PATH=\"$HOME/bin:$PATH\"\n"
        for profile in [".profile", ".zprofile", ".bash_profile"] {
            try? path.write(toFile: home + "/" + profile, atomically: true, encoding: .utf8)
        }
        try? "set -gx PATH $HOME/bin $PATH\n".write(toFile: home + "/.config/fish/config.fish", atomically: true, encoding: .utf8)
        if let help { try? help.write(toFile: home + "/help.txt", atomically: true, encoding: .utf8) }
        let claude = "#!/bin/sh\nif [ \"$1\" = --help ]; then cat \"$HOME/help.txt\" 2>/dev/null; exit; fi\necho \"started: $*\"\n"
        _ = files.createFile(atPath: home + "/bin/claude", contents: Data(claude.utf8), attributes: [.posixPermissions: 0o755])
        return home
    }

    /// `executable` run in `home` under `shell`: what it printed.
    static func run(_ executable: String, _ arguments: [String], home: String, shell: String) -> String {
        let process = Process()
        process.executableURL = URL(fileURLWithPath: executable)
        process.arguments = arguments
        process.environment = ["HOME": home, "SHELL": shell, "PATH": "/usr/bin:/bin", "TERM": "xterm"]
        let out = Pipe()
        process.standardOutput = out
        process.standardError = FileHandle.nullDevice
        process.standardInput = FileHandle.nullDevice
        guard (try? process.run()) != nil else { return "not run" }
        let data = out.fileHandleForReading.readDataToEndOfFile()
        process.waitUntilExit()
        return String(decoding: data, as: UTF8.self)
    }

    /// The command tmux gives its pane in `script`, as tmux would run it.
    static func pane(of script: String, home: String, shell: String) -> String {
        // A `tmux` that runs the last word of `new-session`, as a pane would.
        let tmux = """
        #!/bin/sh
        [ "$1" = has-session ] && exit 1
        [ "$1" = new-session ] || exit 0
        while [ $# -gt 1 ]; do shift; done
        exec "$SHELL" -c "$1"
        """
        _ = FileManager.default.createFile(atPath: home + "/bin/tmux", contents: Data(tmux.utf8), attributes: [.posixPermissions: 0o755])
        return run("/bin/sh", ["-c", "PATH=\"$HOME/bin:$PATH\"\n" + script], home: home, shell: shell)
    }

    static let suite = TestSuite("The permission mode of a start", [

        TestCase("Nothing stored is Auto; a stored choice is the person's, and one nobody knows asks") { t in
            t.expectEqual(NewSession.Permissions.named(nil).rawValue, "auto")
            t.expectEqual(NewSession.Permissions.named("ask"), .ask)
            t.expectEqual(NewSession.Permissions.named("allowBypass"), .allowBypass)
            t.expectEqual(NewSession.Permissions.named("bypass"), .bypass)
            t.expectEqual(NewSession.Permissions.named("rm -rf"), .ask, "an unknown stored value never skips nor widens")
        },

        TestCase("A start nobody gave a mode starts in Auto; an explicit Ask is said to Claude Code, not left to its settings") { t in
            t.expectEqual(NewSession.claudeLine(.new(sessionId: id)), "claude --session-id \(id) --permission-mode auto")
            t.expectEqual(NewSession.claudeLine(.resume(sessionId: id)), "claude --resume \(id) --permission-mode auto")
            t.expectEqual(NewSession.claudeLine(.fork(from: from, sessionId: id)),
                          "claude --resume \(from) --fork-session --session-id \(id) --permission-mode auto")
            t.expectEqual(NewSession.claudeLine(.new(sessionId: id, permissions: .ask)), "claude --session-id \(id) --permission-mode manual")
            t.expectEqual(NewSession.claudeLine(.resume(sessionId: id, permissions: .bypass)), "claude --resume \(id) --dangerously-skip-permissions",
                          "skipping wins, with no mode beside it")
        },

        TestCase("In tmux, Auto and Ask reach a Claude Code that offers them, whatever the shell") { t in
            let home = home(help: help)
            defer { try? FileManager.default.removeItem(atPath: home) }
            t.expect(!shells.isEmpty, "a shell to run in")
            for shell in shells {
                for (start, mode) in [(NewSession.Start.new(sessionId: id), "--session-id \(id) --permission-mode auto"),
                                      (.resume(sessionId: id), "--resume \(id) --permission-mode auto"),
                                      (.fork(from: from, sessionId: id), "--resume \(from) --fork-session --session-id \(id) --permission-mode auto"),
                                      (.new(sessionId: id, permissions: .ask), "--session-id \(id) --permission-mode manual")] {
                    let local = NewSession.localCommand(folder: home, name: "web", launch: "0123456789abcdef", start: start) ?? ""
                    t.expectEqual(pane(of: local, home: home, shell: shell).trimmingCharacters(in: .newlines), "started: " + mode, "\(shell), here")
                    let remote = NewSession.remoteCommand(folder: home, name: "web", launch: "0123456789abcdef", start: start, attach: false)
                    t.expect(pane(of: remote, home: home, shell: shell).hasPrefix("started: " + mode + "\n"), "\(shell), over there")
                }
            }
        },

        TestCase("A Claude Code that does not offer the mode, or does not say, starts without it, and one line says so") { t in
            for (said, why) in [(Optional(oldHelp), "older than Auto"), (nil, "its help fails"), ("", "its help is empty")] {
                let home = home(help: said)
                defer { try? FileManager.default.removeItem(atPath: home) }
                for shell in shells {
                    for mode in [NewSession.Permissions.auto, .ask] {
                        let local = NewSession.localCommand(folder: home, name: "web", launch: "0123456789abcdef",
                                                            start: .new(sessionId: id, permissions: mode)) ?? ""
                        let lines = pane(of: local, home: home, shell: shell).split(separator: "\n").map(String.init)
                        t.expectEqual(lines, [NewSession.unofferedNotice(mode), "started: --session-id \(id)"], "\(shell), \(mode): \(why)")
                    }
                }
            }
        },

        TestCase("A shell LampBoard cannot write a check for starts as before, and says so") { t in
            let home = home(help: help)
            defer { try? FileManager.default.removeItem(atPath: home) }
            // Named like no shell known here, and a shell all the same.
            try? FileManager.default.createSymbolicLink(atPath: home + "/bin/oddshell", withDestinationPath: "/bin/bash")
            let local = NewSession.localCommand(folder: home, name: "web", launch: "0123456789abcdef", start: .new(sessionId: id)) ?? ""
            t.expectEqual(pane(of: local, home: home, shell: home + "/bin/oddshell").split(separator: "\n").map(String.init),
                          [NewSession.unofferedNotice(.auto), "started: --session-id \(id)"])
        },

        TestCase("A Claude Code that fails leaves a shell in its pane, checked or not (D168)") { t in
            for said in [help, oldHelp] {
                let home = home(help: said)
                defer { try? FileManager.default.removeItem(atPath: home) }
                let failing = "#!/bin/sh\nif [ \"$1\" = --help ]; then cat \"$HOME/help.txt\"; exit; fi\nexit 3\n"
                _ = FileManager.default.createFile(atPath: home + "/bin/claude", contents: Data(failing.utf8), attributes: [.posixPermissions: 0o755])
                // The shell left is the person's: here, one that says it was started.
                let shell = home + "/bin/bash"
                let left = "#!/bin/sh\nif [ \"$1\" = -l ]; then echo 'a shell is left'; exit; fi\nexec /bin/bash \"$@\"\n"
                _ = FileManager.default.createFile(atPath: shell, contents: Data(left.utf8), attributes: [.posixPermissions: 0o755])
                let local = NewSession.localCommand(folder: home, name: "web", launch: "0123456789abcdef", start: .new(sessionId: id)) ?? ""
                t.expect(pane(of: local, home: home, shell: shell).contains("a shell is left"), "failed: something to read")
            }
        },

        TestCase("A session that ends when closed and one in the background start in the mode too, or say why not") { t in
            for (said, offered) in [(help, true), (oldHelp, false)] {
                let home = home(help: said)
                defer { try? FileManager.default.removeItem(atPath: home) }
                let claude = home + "/bin/claude"
                for shell in shells {
                    let base = ["SHELL": shell, "PATH": "/usr/bin:/bin"]
                    for host in [nil, "box"] as [String?] {
                        guard let target = LiveTarget.temporary(host: host, folder: home, start: .resume(sessionId: id)),
                              let command = LiveLaunch.command(for: target, claude: claude, environment: base, home: home)
                        else { t.fail("no command"); continue }
                        let ran = host == nil
                            ? run(command.executable, command.arguments, home: home, shell: command.environment["SHELL"] ?? "")
                            : run("/bin/sh", ["-c", command.arguments.last ?? ""], home: home, shell: shell)
                        t.expectEqual(ran.split(separator: "\n").map(String.init),
                                      offered ? ["started: --resume \(id) --permission-mode auto"]
                                              : [NewSession.unofferedNotice(.auto), "started: --resume \(id)"], "\(shell) \(host ?? "here")")
                    }
                }
                guard let command = LiveLaunch.start(directory: home, name: "web", resume: id, claude: claude, environment: [:], home: home)
                else { t.fail("no background start"); continue }
                let said = run(command.executable, command.arguments, home: home, shell: "/bin/sh")
                t.expectEqual(NewSession.unoffered(in: said), offered ? nil : NewSession.unofferedNotice(.auto), "kept in the log")
                t.expectEqual(said.split(separator: "\n").map(String.init),
                              offered ? ["started: --bg --resume \(id) --name web --permission-mode auto"]
                                      : [NewSession.unofferedNotice(.auto), "started: --bg --resume \(id) --name web"], "in the background")
            }
        },

        TestCase("The same from the phone: its starts on a machine, and through the Mac") { t in
            let action = NodeAction.start(folder: "/home/dev/web", name: "web", launch: "0123456789abcdef", start: .resume(sessionId: id))
            if case .success(let command) = action.command() {
                t.expect(command.contains("--resume \(id) --permission-mode auto"), command)
            } else { t.fail("no command") }
            let call = MacActionCall(action)
            t.expectEqual(call?.permissions, "auto", "its name travels to the Mac")
            t.expectEqual(call?.action, action, "and is read back")
        },

        TestCase("The phone starts in the mode the Mac stored, in Auto where none is known, and never in Bypass unasked") { t in
            t.expectEqual(MacNodeSettings().startMode.rawValue, "auto")
            t.expectEqual(MacNodeSettings(permissionMode: "ask").startMode, .ask)
            t.expectEqual(MacNodeSettings(permissionMode: "allowBypass").startMode, .allowBypass)
            t.expectEqual(MacNodeSettings(permissionMode: "bypass").startMode.rawValue, "auto", "skipping is chosen there, each time")
            t.expect(!MacNodeSettings(permissionMode: "auto").bypassAllowed, "Auto allows no Bypass")
        },

        TestCase("No other agent is given a mode") { t in
            for agent in [SessionAgent.codex, .opencode, .antigravity] {
                let start = NewSession.Start.agent(agent, sessionId: id).with(.auto)
                let script = (NewSession.localCommand(folder: "/home/dev/web", name: "web", launch: "0123456789abcdef", start: start) ?? "permission")
                    + NewSession.remoteCommand(folder: "/home/dev/web", name: "web", launch: "0123456789abcdef", start: start)
                t.expect(!script.contains("permission") && !script.contains("--help"), script)
                let direct = LiveTarget.temporary(host: nil, folder: "/home/dev/web", start: start)
                    .flatMap { LiveLaunch.command(for: $0, claude: "/x/claude", environment: [:], home: "/home/dev") }
                t.expectEqual(direct?.arguments.last, agent.line)
            }
        },

        // The panel's gate already leaves an Auto session's asks to its own
        // decider (D139). When Auto pauses after its refusals, Claude Code shows
        // its dialog, and the notification of it is what makes the row wait.
        TestCase("A session whose Auto paused to ask waits for the person, on every screen") { t in
            let at = Date(timeIntervalSince1970: 1_800_000_000)
            let workspace = Workspace(path: "/home/dev/shop")
            func signal(_ event: HookEventKind, _ kind: NotificationKind? = nil) -> HookSignal {
                HookSignal(sessionId: id, event: event, cwd: "/home/dev/shop", notificationKind: kind, permissionMode: "auto")
            }
            var state = TrafficLightState()
            state = StateReducer.reduce(state, action: .signal(signal(.userPromptSubmit), workspace: workspace), now: at)
            t.expectEqual(state.sessions[id]?.status, .working)
            state = StateReducer.reduce(state, action: .signal(signal(.notification, .permissionPrompt), workspace: workspace), now: at.addingTimeInterval(5))
            t.expectEqual(state.sessions[id]?.status, .awaiting, "amber, though its mode says auto")
        },
    ])
}
