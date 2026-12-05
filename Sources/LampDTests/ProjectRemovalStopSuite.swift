import Foundation
import LampBoardCore
@testable import LampDKit
import TestKit

/// Rows 74–75 of the Mac round of 5 December 2026: Remove on prova-notte left its tmux sessions
/// running, and the project came back to the column; prova-revisione's start held on Claude Code's
/// trust question, and prova-squadra's running from its folder in the Trash, were not stopped either.
/// The decision: Remove means LampBoard forgets the project, and stops its sessions. A tmux
/// server of the test's own stands for the machine's.
enum ProjectRemovalStopSuite {

    static let suite = TestSuite("lampd: Remove stops the project's sessions (rows 74–75)", [

        TestCase("Remove stops a running session, one held on the trust question and one running from the Trash; another project's and a shell stay") { t in
            guard let tmux = StartQuestionSuite.tmux() else { return t.fail("tmux is not here: nothing was observed") }
            let p = TeamSuite.home()
            defer { try? FileManager.default.removeItem(atPath: p.home) }
            let fm = FileManager.default
            let notte = p.home + "/Development/prova-notte", cafe = p.home + "/Development/cafe", squad = p.home + "/Development/prova-squadra"
            for folder in [notte, cafe, squad] { try? fm.createDirectory(atPath: folder, withIntermediateDirectories: true) }
            _ = fm.createFile(atPath: notte + "/screen.txt", contents: Data(StartQuestionSuite.screen.utf8))
            TeamSuite.teams(p, #"{"prova-notte": {"mode": "flat", "folder": "\#(notte)"}, "cafe": {"mode": "flat", "folder": "\#(cafe)"}, "#
                + #""prova-squadra": {"mode": "flat", "folder": "\#(squad)"}}"#)
            _ = try? ProjectsStore(paths: p).attach(notte, at: TeamSuite.t0)

            let socket = NSTemporaryDirectory() + "tmux-\(UUID().uuidString.prefix(8))"
            defer { _ = StartQuestionSuite.started(tmux, ["-S", socket, "kill-server"]) }
            func start(_ name: String, in folder: String, _ command: String) {
                let made = StartQuestionSuite.started(tmux, ["-S", socket, "new-session", "-d", "-s", name, "-x", "150", "-y", "40", "-c", folder, command])
                t.expectEqual(made.status, 0, "tmux did not start \(name): \(made.said)")
            }
            func alive() -> Set<String> {
                let listed = (try? Command.run(tmux, ["-u", "-S", socket, "list-sessions", "-F", "#{session_name}"], deadline: 5))?.output ?? ""
                return Set(listed.split(separator: "\n").map(String.init))
            }
            start("night-run", in: notte, "exec bash -c 'exec -a claude sleep 120'")
            start("held-start", in: notte, "cat screen.txt; sleep 120")
            start("shell", in: notte, "sleep 120")
            start("cafe", in: cafe, "exec bash -c 'exec -a claude sleep 120'")
            start("trashed-run", in: squad, "exec bash -c 'exec -a claude sleep 120'")
            // prova-squadra's folder goes to the Trash, the way a file manager puts it there.
            let trash = p.home + "/.local/share/Trash"
            try? fm.createDirectory(atPath: trash + "/files", withIntermediateDirectories: true)
            try? fm.createDirectory(atPath: trash + "/info", withIntermediateDirectories: true)
            _ = fm.createFile(atPath: trash + "/info/prova-squadra.trashinfo",
                              contents: Data("[Trash Info]\nPath=\(squad.addingPercentEncoding(withAllowedCharacters: .urlPathAllowed) ?? squad)\nDeletionDate=2026-12-04T22:16:00\n".utf8))
            t.expect((try? fm.moveItem(atPath: squad, toPath: trash + "/files/prova-squadra")) != nil, "the folder could not be trashed")
            // Named as the app never names a session for these folders: what the app named is closed by name
            // (item 58); these are found by what runs in them, and where.
            // The panes are placed before anything is asked of them.
            var screen = ""
            for _ in 0..<40 where !StartQuestion.asks(screen) {
                screen = (try? Command.run(tmux, ["-u", "-S", socket, "capture-pane", "-p", "-t", "=held-start:"], deadline: 5))?.output ?? ""
                if !StartQuestion.asks(screen) { usleep(100_000) }
            }
            t.expect(StartQuestion.asks(screen), "the held start shows the question: \(screen)")
            t.expectEqual(alive(), ["held-start", "night-run", "shell", "cafe", "trashed-run"])

            let out = TeamCommand.forget(paths: p, project: "prova-notte", now: TeamSuite.t0 + 60, tmux: .on(socket: socket))
            t.expectEqual(out.code, 0, out.text)
            t.expect(out.text.contains("2 sessions closed"), out.text)
            let trashed = TeamCommand.forget(paths: p, project: "prova-squadra", now: TeamSuite.t0 + 61, tmux: .on(socket: socket))
            t.expectEqual(trashed.code, 0, trashed.text)
            var left = alive()
            for _ in 0..<30 where left != ["shell", "cafe"] {
                usleep(100_000)
                left = alive()
            }
            t.expectEqual(left, ["shell", "cafe"], "the running one, the held one and the one in the Trash stop; a shell and another project's stay")
            t.expect(fm.fileExists(atPath: notte), "the folder stays")
            t.expect(fm.fileExists(atPath: trash + "/files/prova-squadra"), "the Trash is not emptied")
        },

        TestCase("A removed project whose machine has no tmux server is forgotten all the same") { t in
            let p = TeamSuite.home()
            defer { try? FileManager.default.removeItem(atPath: p.home) }
            let folder = p.home + "/shop"
            try? FileManager.default.createDirectory(atPath: folder, withIntermediateDirectories: true)
            TeamSuite.teams(p, #"{"shop": {"mode": "flat", "folder": "\#(folder)"}}"#)
            let out = TeamCommand.forget(paths: p, project: "shop", now: TeamSuite.t0, tmux: .on(socket: NSTemporaryDirectory() + "no-tmux-\(UUID().uuidString.prefix(8))"))
            t.expectEqual(out.code, 0, out.text)
            t.expect(out.text.contains("removed"), out.text)
            t.expectNil(TeamsConfig.load(p.teamsFile).projects["shop"], "forgotten")
        },
    ])
}
