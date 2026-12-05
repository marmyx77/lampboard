import Foundation
import LampBoardCore
@testable import LampDKit
import TestKit

/// Row 41 of the Mac round of 4 December 2026: «Start it now» on prova-squadra's chat took
/// content-lead's conversation up in tmux on the other machine, and Claude Code sat on «Do you trust this
/// folder?» — lampd's team folder is a repository, and ~/Development trusted above it does not cover
/// one — while the Mac said «Starting content-lead…» for ever. lampd says the question before a
/// start, and where a start waits on it, from a settings file and a tmux server of the test's own.
enum StartQuestionSuite {

    /// A home with a repository under a trusted folder, the way the other machine has it.
    static func home(trusted: [String]) -> (home: String, repo: String, config: String) {
        let home = NSTemporaryDirectory() + "question-\(UUID().uuidString)"
        let repo = home + "/Development/personale/squad"
        try? FileManager.default.createDirectory(atPath: repo + "/.git", withIntermediateDirectories: true)
        let projects = Dictionary(uniqueKeysWithValues: trusted.map { (home + $0, ["hasTrustDialogAccepted": true]) })
        let config = home + "/.claude.json"
        _ = FileManager.default.createFile(atPath: config, contents: try? JSONSerialization.data(withJSONObject: ["projects": projects]))
        return (home, repo, config)
    }

    /// The question as Claude Code 2.1.336 draws it (tmux capture-pane on the other machine, 04/12).
    static let screen = """
         Accessing workspace:
         /home/dev/Development/personale/prova-squadra
         Quick safety check: Is this a project you created or one you trust?
         Claude Code'll be able to read, edit, and execute files here.
         ❯ No, exit
           Yes, I trust this folder
         Enter to confirm · Esc to cancel
        """

    static func tmux() -> String? {
        ["/usr/bin/tmux", "/usr/local/bin/tmux", "/opt/homebrew/bin/tmux"].first { FileManager.default.isExecutableFile(atPath: $0) }
    }

    /// A tmux that starts its server, its status and what it said. The server keeps every descriptor
    /// it is given, and a pipe read to its end (`Command.run`) waits for the server, not the client:
    /// python3 (in the suite's image) starts it with none but its own.
    static func started(_ tool: String, _ arguments: [String]) -> (status: Int32?, said: String) {
        let call = "import subprocess, sys; r = subprocess.run(sys.argv[1:], stdin=subprocess.DEVNULL, capture_output=True, close_fds=True, timeout=10); "
            + "sys.stdout.write(r.stdout.decode() + r.stderr.decode()); sys.exit(r.returncode)"
        do {
            let result = try Command.run("/usr/bin/env", ["python3", "-c", call, tool] + arguments, deadline: 20, capturingStandardError: true)
            return (result.status, result.output)
        } catch { return (nil, "\(error)") }
    }

    static let suite = TestSuite("lampd: a start held on «Do you trust this folder?» is said", [

        TestCase("The question is read off a pane's screen, and a pane is found by the folder it works in") { t in
            t.expect(StartQuestion.asks(screen), "the question")
            t.expect(!StartQuestion.asks("❯ \n  ? for shortcuts"), "Claude Code's prompt")
            let listing = "squad\t%3\t/home/dev/squad\nother\t%4\t/home/dev/squad-two\nsquad-2\t%7\t/home/dev/squad\n"
            t.expectEqual(StartQuestion.panes(listing, folder: "/home/dev/squad").map { "\($0.session) \($0.pane)" }, ["squad %3", "squad-2 %7"])
            t.expectEqual(StartQuestion.panes("garbage\n", folder: "/home/dev/squad").count, 0)
        },

        TestCase("At rest in a repository nobody trusted, under a trusted folder: the route says Claude Code will ask") { t in
            let (_, repo, config) = home(trusted: ["/Development"])
            let look = StartQuestion.Look(configFile: config, socket: NSTemporaryDirectory() + "no-tmux-\(UUID().uuidString)")
            let rest = look.annotate(ItemRoute(.rest, name: "content-lead", session: "s1", folder: repo))
            t.expectEqual(rest.asksTrust, true, "a repository is its own")
            t.expectNil(rest.heldIn, "no start waits on it")
            t.expectEqual(look.annotate(ItemRoute(.wake, name: "content-lead", session: "s1", folder: repo)).asksTrust, true, "woken, too")
            t.expectNil(look.annotate(ItemRoute(.live, name: "content-lead", session: "s1", folder: repo)).asksTrust, "running: it was answered")
            t.expectNil(look.annotate(ItemRoute(.rest, name: "x", session: "s1", folder: repo + "/nowhere")).asksTrust, "a folder that is not here")
            let (_, own, ownConfig) = home(trusted: ["/Development/personale/squad"])
            t.expectNil(StartQuestion.Look(configFile: ownConfig).annotate(ItemRoute(.rest, name: "c", session: "s1", folder: own)).asksTrust,
                        "trusted itself: nothing to say")
        },

        TestCase("A start sitting on the question in tmux is found, and named on the route") { t in
            guard let tmux = tmux() else { return t.fail("tmux is not here: nothing was observed") }
            let (_, repo, config) = home(trusted: ["/Development"])
            let socket = NSTemporaryDirectory() + "tmux-\(UUID().uuidString.prefix(8))"
            let file = repo + "/screen.txt"
            _ = FileManager.default.createFile(atPath: file, contents: Data(screen.utf8))
            let made = started(tmux, ["-S", socket, "new-session", "-d", "-s", "squad", "-x", "150", "-y", "40", "-c", repo,
                                      "cat screen.txt; sleep 60"])
            defer { _ = started(tmux, ["-S", socket, "kill-server"]) }
            t.expectEqual(made.status, 0, "tmux did not run: \(made.said)")
            var held: String?
            for _ in 0..<40 where held == nil {
                held = StartQuestion.Look(configFile: config, socket: socket).held(repo)
                if held == nil { usleep(100_000) }
            }
            t.expectEqual(held, "squad", "the pane that shows the question")
            let route = StartQuestion.Look(configFile: config, socket: socket).annotate(ItemRoute(.rest, name: "content-lead", session: "s1", folder: repo))
            t.expectEqual(route.heldIn, "squad")
            t.expectEqual(route.asksTrust, true)
            t.expectNil(StartQuestion.Look(configFile: config, socket: socket).held(repo + "-other"), "another folder's pane is not it")
        },

        TestCase("The Inbox's routes come through the look: an item whose conversation is at rest in a repository says it") { t in
            let p = TeamSuite.home()
            let folder = p.home + "/Development/squad"
            try? FileManager.default.createDirectory(atPath: folder + "/.git", withIntermediateDirectories: true)
            _ = FileManager.default.createFile(atPath: p.home + "/.claude.json",
                                               contents: Data(#"{"projects":{"\#(p.home)/Development":{"hasTrustDialogAccepted":true}}}"#.utf8))
            // The conversation lampd knows, not running: its transcript says where it worked.
            let session = "0b582466-1111-4aaa-8bbb-000000000041"
            let transcripts = p.claudeDirectory + "/projects/-squad"
            try? FileManager.default.createDirectory(atPath: transcripts, withIntermediateDirectories: true)
            _ = FileManager.default.createFile(atPath: transcripts + "/\(session).jsonl", contents: Data(#"{"cwd":"\#(folder)"}"#.utf8 + [10]))
            let item = RegistroItem(id: "squad-1", kind: .question, title: "Which name?", owner: ItemOwner(project: "squad", chain: [session]),
                                    account: "default", author: "agent", source: ItemSource(text: "Which name?", via: "ask_person"),
                                    createdAt: ReadyTeamChatSuite.t0)
            try? RegistroStore(paths: p).append(RegistroEvent(at: ReadyTeamChatSuite.t0, .created(item)))
            let state = RegistroStore(paths: p).state()
            guard let entry = state["squad-1"] else { return t.fail("no item") }
            t.expectEqual(ItemReach(paths: p, state: state).route(entry).kind, .rest, "at rest, with its folder")
            t.expectNil(ItemReach(paths: p, state: state).route(entry).asksTrust, "the courier's route reads no settings")
            let said = ItemReach.context(paths: p, state: state, now: ReadyTeamChatSuite.t0, heartbeat: nil).route(entry)
            t.expectEqual(said?.folder, folder)
            t.expectEqual(said?.asksTrust, true, "the Inbox's says the question will come")
        },
    ])
}
