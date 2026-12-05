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

        // Item 93 of the 3.0.98 retest: Remove on a project of the machine with no team left a start held on the trust
        // question in a subfolder and a session running from the project's copy in the Trash: lampd knew no folder for it.
        // The Mac now names the folder with the project.
        TestCase("Remove of a project with no team, its folder named by the Mac: what runs below it and in its Trash copy stops") { t in
            guard let tmux = StartQuestionSuite.tmux() else { return t.fail("tmux is not here: nothing was observed") }
            let p = TeamSuite.home()
            defer { try? FileManager.default.removeItem(atPath: p.home) }
            let fm = FileManager.default
            let folder = p.home + "/prova98", copy = p.home + "/.local/share/Trash/files/prova98.2"
            for made in [folder + "/old", copy, p.home + "/.local/share/Trash/info"] { try? fm.createDirectory(atPath: made, withIntermediateDirectories: true) }
            _ = fm.createFile(atPath: folder + "/old/screen.txt", contents: Data(StartQuestionSuite.screen.utf8))
            _ = fm.createFile(atPath: p.home + "/.local/share/Trash/info/prova98.2.trashinfo", contents: Data("[Trash Info]\nPath=\(folder)\n".utf8))
            let socket = NSTemporaryDirectory() + "tmux-\(UUID().uuidString.prefix(8))"
            defer { _ = StartQuestionSuite.started(tmux, ["-S", socket, "kill-server"]) }
            func start(_ name: String, in at: String, _ command: String) {
                let made = StartQuestionSuite.started(tmux, ["-S", socket, "new-session", "-d", "-s", name, "-x", "150", "-y", "40", "-c", at, command])
                t.expectEqual(made.status, 0, "tmux did not start \(name): \(made.said)")
            }
            func alive() -> Set<String> {
                let listed = (try? Command.run(tmux, ["-u", "-S", socket, "list-sessions", "-F", "#{session_name}"], deadline: 5))?.output ?? ""
                return Set(listed.split(separator: "\n").map(String.init))
            }
            start("held-old", in: folder + "/old", "cat screen.txt; sleep 120")
            start("from-trash", in: copy, "exec bash -c 'exec -a claude sleep 120'")
            start("shell", in: folder, "sleep 120")
            var screen = ""
            for _ in 0..<40 where !StartQuestion.asks(screen) {
                screen = (try? Command.run(tmux, ["-u", "-S", socket, "capture-pane", "-p", "-t", "=held-old:"], deadline: 5))?.output ?? ""
                if !StartQuestion.asks(screen) { usleep(100_000) }
            }
            t.expect(StartQuestion.asks(screen), "the held start shows the question: \(screen)")
            // As the Mac sends it: the project and its folder.
            let line = Data(#"{"verb":"forget","project":"prova98","folder":"\#(folder)"}"#.utf8)
            guard let action = try? JSONDecoder().decode(TeamAction.self, from: line) else { return t.fail("lampd refuses the Mac's line with a folder") }
            t.expectNil(action.problem, "a project's own folder is taken")
            let out = TeamCommand.forget(paths: p, project: action.project, now: TeamSuite.t0, folder: action.folder, tmux: .on(socket: socket))
            t.expectEqual(out.code, 0, out.text)
            t.expect(out.text.contains("2 sessions closed"), out.text)
            var left = alive()
            for _ in 0..<30 where left != ["shell"] {
                usleep(100_000)
                left = alive()
            }
            t.expectEqual(left, ["shell"], "the held one below it and the one in the Trash stop; a shell stays")
            t.expect(fm.fileExists(atPath: folder), "the folder stays")
        },

        // Entry 102 (3.0.100): prova100/gone trashed while a session ran in it, the copy Trash/files/gone.2.
        TestCase("Remove stops a session running from a subfolder of the project thrown in the Trash, whatever the copy is called") { t in
            guard let tmux = StartQuestionSuite.tmux() else { return t.fail("tmux is not here: nothing was observed") }
            let p = TeamSuite.home()
            defer { try? FileManager.default.removeItem(atPath: p.home) }
            let fm = FileManager.default
            let folder = p.home + "/prova100", copy = p.home + "/.local/share/Trash/files/gone.2", other = p.home + "/.local/share/Trash/files/near"
            for made in [folder, copy, other, p.home + "/.local/share/Trash/info"] { try? fm.createDirectory(atPath: made, withIntermediateDirectories: true) }
            _ = fm.createFile(atPath: p.home + "/.local/share/Trash/info/gone.2.trashinfo", contents: Data("[Trash Info]\nPath=\(folder)/gone\n".utf8))
            _ = fm.createFile(atPath: p.home + "/.local/share/Trash/info/near.trashinfo", contents: Data("[Trash Info]\nPath=\(folder)-old\n".utf8))
            let socket = NSTemporaryDirectory() + "tmux-\(UUID().uuidString.prefix(8))"
            defer { _ = StartQuestionSuite.started(tmux, ["-S", socket, "kill-server"]) }
            for (name, at) in [("gone-run", copy), ("near-run", other)] {
                let made = StartQuestionSuite.started(tmux, ["-S", socket, "new-session", "-d", "-s", name, "-x", "150", "-y", "40", "-c", at,
                                                             "exec bash -c 'exec -a claude sleep 120'"])
                t.expectEqual(made.status, 0, "tmux did not start \(name): \(made.said)")
            }
            func alive() -> Set<String> {
                let listed = (try? Command.run(tmux, ["-u", "-S", socket, "list-sessions", "-F", "#{session_name}"], deadline: 5))?.output ?? ""
                return Set(listed.split(separator: "\n").map(String.init))
            }
            t.expectEqual(alive(), ["gone-run", "near-run"])
            let out = TeamCommand.forget(paths: p, project: "prova100", now: TeamSuite.t0, folder: folder, tmux: .on(socket: socket))
            t.expectEqual(out.code, 0, out.text)
            var left = alive()
            for _ in 0..<30 where left != ["near-run"] {
                usleep(100_000)
                left = alive()
            }
            t.expectEqual(left, ["near-run"], "the one from prova100/gone's copy stops; prova100-old's is another project's")
        },

        TestCase("The folder a Remove names is the project's own: never a relative path, the root, or another name's") { t in
            func problem(_ json: String) -> String?? {
                (try? JSONDecoder().decode(TeamAction.self, from: Data(json.utf8))).map(\.problem)
            }
            t.expectEqual(problem(#"{"verb":"forget","project":"prova98","folder":"/srv/prova98"}"#), .some(nil), "taken")
            for odd in [#"{"verb":"forget","project":"prova98","folder":"prova98"}"#, #"{"verb":"forget","project":"prova98","folder":"/"}"#,
                        #"{"verb":"forget","project":"prova98","folder":"/srv/other"}"#, #"{"verb":"forget","project":"prova98","folder":"/srv/../prova98"}"#,
                        #"{"verb":"stop","project":"prova98","folder":"/srv/prova98"}"#] {
                let said = problem(odd)
                t.expect(said != nil && said! != nil, "refused: \(odd)")
            }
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

        TestCase("Item 106: a forgotten project's routines go with it; another project's stay") { t in
            // 3.0.100: «Weekly Content Review» of prova-squadra stayed in Routines after Forget on its detached team.
            let p = TeamSuite.home()
            defer { try? FileManager.default.removeItem(atPath: p.home) }
            let folder = p.home + "/shop"
            try? FileManager.default.createDirectory(atPath: folder, withIntermediateDirectories: true)
            TeamSuite.teams(p, #"{"shop": {"mode": "flat", "folder": "\#(folder)"}, "docs": {"mode": "flat", "folder": "\#(p.home)/docs"}}"#)
            guard let desk = RoutineSuite.desk(t, p),
                  let weekly = try? desk.create(project: "shop", title: "Weekly Content Review", text: nil, role: nil, catchUp: .skip, inputs: RoutineInputs(), by: "you"),
                  let paused = try? desk.create(project: "shop", title: "Paused one", text: nil, role: nil, catchUp: .skip, inputs: RoutineInputs(), by: "you"),
                  let other = try? desk.create(project: "docs", title: "Elsewhere", text: nil, role: nil, catchUp: .skip, inputs: RoutineInputs(), by: "you")
            else { return t.fail("routines not made") }
            _ = try? desk.move(paused.id, .pause, by: "you")
            let out = TeamCommand.forget(paths: p, project: "shop", now: TeamSuite.t0, tmux: .on(socket: NSTemporaryDirectory() + "no-tmux-\(UUID().uuidString.prefix(8))"))
            t.expectEqual(out.code, 0, out.text)
            let shown = (try? desk.shown().routines.map(\.id)) ?? []
            t.expect(!shown.contains(weekly.id) && !shown.contains(paused.id), "shop's routines left Routines: \(shown)")
            t.expect(shown.contains(other.id), "docs' routine stays: \(shown)")
            t.expectEqual(try? desk.routine(weekly.id)?.state, .archived, "put away, not deleted: its history stays")
        },

        TestCase("Entry 114: at lampd's start, routines of a project it no longer knows are put away; a team's or a kept folder's stay") { t in
            // 3.0.102: prova-squadra's folder went to the Trash on 4/12, before Forget put routines away, and its paused
            // «Weekly Content Review» stayed in Routines with nothing in the app to take it out.
            let p = TeamSuite.home()
            defer { try? FileManager.default.removeItem(atPath: p.home) }
            let kept = p.home + "/notes"
            try? FileManager.default.createDirectory(atPath: kept, withIntermediateDirectories: true)
            _ = try? ProjectsStore(paths: p).attach(kept)
            guard let desk = RoutineSuite.desk(t, p),
                  let weekly = try? desk.create(project: "prova-squadra", title: "Weekly Content Review", text: nil, role: "editor", catchUp: .skip, inputs: RoutineInputs(), by: "you"),
                  let team = try? desk.create(project: "docs", title: "Team's", text: nil, role: nil, catchUp: .skip, inputs: RoutineInputs(), by: "you"),
                  let folder = try? desk.create(project: "notes", title: "Kept folder's", text: nil, role: nil, catchUp: .skip, inputs: RoutineInputs(), by: "you"),
                  let old = try? desk.create(project: "old-squad", title: "Put away before", text: nil, role: nil, catchUp: .skip, inputs: RoutineInputs(), by: "you")
            else { return t.fail("routines not made") }
            _ = try? desk.move(weekly.id, .pause, by: "you")
            _ = try? desk.move(old.id, .archive, by: "you")
            t.expectEqual(RoutineLeftovers.putAway(paths: p, now: TeamSuite.t0), [], "no teams.json read: no project known, nothing put away")
            TeamSuite.teams(p, #"{"docs": {"mode": "flat", "folder": "\#(p.home)/docs"}}"#)
            t.expectEqual(RoutineLeftovers.putAway(paths: p, now: TeamSuite.t0), ["old-squad", "prova-squadra"])
            t.expectEqual(try? desk.routine(weekly.id)?.state, .archived, "put away, its history kept")
            let shown = (try? desk.shown().routines.map(\.id)) ?? []
            t.expect(!shown.contains(weekly.id) && !shown.contains(old.id) && shown.contains(team.id) && shown.contains(folder.id), "out of Routines, the one put away before too: \(shown)")
            t.expectEqual(RoutineLeftovers.putAway(paths: p, now: TeamSuite.t0 + 60), [], "the next start finds nothing left")
        },
    ])
}
