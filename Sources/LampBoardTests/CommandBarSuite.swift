import LampBoardCore
import Foundation
import TestKit

/// The bar at the top of the panel: what was typed, and what it finds (UX §2).
enum CommandBarSuite {

    private static let t0 = Date(timeIntervalSince1970: 1_800_000_000)

    private static func row(_ name: String, _ status: SessionStatus = .idle, title: String? = nil,
                            message: String? = nil) -> ColumnRow {
        let session = SessionState(id: "id-\(name)", status: status, workspace: Workspace(path: "/home/dev/\(name)"),
                                   lastMessage: message, updatedAt: t0, statusSince: t0, origin: .terminal, title: title)
        return ColumnRow(id: "row-\(name)", workspace: session.workspace, sessions: [session])
    }

    private static let rows = [
        row("docs-site", .ready, message: "Guide rewritten: 42 pages."),
        row("api", .awaiting), row("api-gateway"), row("mobile-client", .failed), row("events", .working),
    ]

    private static func titles(_ query: String, lampMaster: Bool = true) -> [String] {
        CommandBar.results(for: CommandBar.parse(query), rows: rows, now: t0, lampMasterEnabled: lampMaster).map(\.title)
    }

    static let suite = TestSuite("The command bar", [

        TestCase("The Hub's places and forms are found by their words (P15)") { t in
            func found(_ text: String) -> [CommandBar.Action] {
                CommandBar.results(for: CommandBar.parse(text), rows: [], now: Date(timeIntervalSince1970: 0), lampMasterEnabled: false).compactMap(\.action)
            }
            t.expect(found("inbox").contains(.inbox) && found("needs").contains(.inbox) && found("broken").contains(.inbox), "Inbox")
            t.expect(found("today").contains(.today) && found("digest").contains(.today), "Today")
            t.expect(found("new session").contains(.newSession) && found("start").contains(.newSession), "New session…")
            t.expect(found("new project").contains(.newProject) && found("project").contains(.newProject), "New project…")
            t.expectEqual(CommandBar.Action.newSession.title, ActionName.newSession.label)
            t.expectEqual(CommandBar.Action.newProject.title, ActionName.newProject.label)
        },

        TestCase("What was typed is read as text, a mention, a question or a command") { t in
            t.expectEqual(CommandBar.parse(""), .empty)
            t.expectEqual(CommandBar.parse("  "), .empty)
            t.expectEqual(CommandBar.parse("docs"), .text("docs"))
            t.expectEqual(CommandBar.parse("@api how is it going"), .mention(name: "api", message: "how is it going"))
            t.expectEqual(CommandBar.parse("?who renamed the slots"), .ask("who renamed the slots"))
            t.expectEqual(CommandBar.parse("/settings now"), .command(name: "settings", argument: "now"))
        },

        TestCase("open and empty, the Hub's field offers LampMaster; words are searched and can be asked as they are") { t in
            guard let hit = CommandBar.results(for: .command(name: "settings", argument: ""), rows: [], now: Date(), lampMasterEnabled: false).first
            else { return t.fail("no result to list") }
            t.expectEqual(CommandBar.hubEntries("", isOpen: false, results: []), [], "closed: nothing")
            t.expectEqual(CommandBar.hubEntries("  ", isOpen: true, results: []), [.talkToLampMaster])
            t.expectEqual(CommandBar.hubEntries("lampm", isOpen: true, results: [hit]), [.talkToLampMaster, .result(hit), .ask("lampm")])
            t.expectEqual(CommandBar.hubEntries("Talk to", isOpen: true, results: []).first, .talkToLampMaster)
            t.expectEqual(CommandBar.hubEntries("docs", isOpen: true, results: [hit]), [.result(hit), .ask("docs")], "found first")
            t.expectEqual(CommandBar.hubEntries("what waits?", isOpen: true, results: [hit]), [.ask("what waits?"), .result(hit)], "a question first")
            t.expectEqual(CommandBar.hubEntries("nothing like it", isOpen: true, results: []), [.ask("nothing like it")], "Enter asks")
            t.expectEqual(CommandBar.hubEntries("@a hi", isOpen: true, results: [hit]), [.result(hit)], "a mention is the bar's own")
        },

        // Real use, 5 December 2026 (3.0.97), item 91: «Talk to LampMaster» stayed under the field on another page, pushing the column down.
        TestCase("Item 91: the Hub's field closes and lets the keyboard go when the centre moves; LampMaster's answer stays") { t in
            t.expectEqual(CommandBar.hubFieldOnMove(hasAnswer: false), .closes, "the list was for the page left behind")
            t.expectEqual(CommandBar.hubFieldOnMove(hasAnswer: true), .stays, "an answer is said over the centre until closed")
        },

        TestCase("Names first: exact, then from the start, then from a word, then anywhere") { t in
            t.expectEqual(Array(titles("api").prefix(2)), ["api", "api-gateway"])
            t.expectEqual(titles("gate").first, "api-gateway", "from a word inside the name")
            t.expectEqual(titles("client").first, "mobile-client")
        },

        TestCase("A session is found by what it says, too, after the names") { t in
            t.expectEqual(titles("guide").first, "docs-site", "its answer mentions the guide")
        },

        TestCase("Empty, the bar lists what needs you, the most urgent first") { t in
            t.expectEqual(titles(""), ["api", "docs-site", "mobile-client"])
        },

        TestCase("Actions answer to their words, after the sessions") { t in
            let found = CommandBar.results(for: CommandBar.parse("settings"), rows: rows, now: t0, lampMasterEnabled: true)
            t.expectEqual(found.first?.action, .settings)
            let command = CommandBar.results(for: CommandBar.parse("/up"), rows: rows, now: t0, lampMasterEnabled: true)
            t.expectEqual(command.map(\.action), [.checkForUpdates], "a command names only actions")
            for word in ["week", "recap", "summary"] {
                let week = CommandBar.results(for: CommandBar.parse(word), rows: rows, now: t0, lampMasterEnabled: true)
                t.expect(week.contains { $0.action == .week }, "\(word) finds the week's summary (D90)")
            }
        },

        TestCase("@ names only sessions") { t in
            let found = CommandBar.results(for: CommandBar.parse("@ev hi"), rows: rows, now: t0, lampMasterEnabled: true)
            t.expectEqual(found.map(\.sessionId), ["id-events"])
        },

        TestCase("@ with words after the name sends them, once the switch is on") { t in
            let on = CommandBar.results(for: CommandBar.parse("@api run the tests"), rows: rows, now: t0,
                                        lampMasterEnabled: true, sendingEnabled: true)
            t.expectEqual(on.first?.kind, .send)
            t.expectEqual(on.first?.sessionId, "id-api", "the exact name first")
            t.expectEqual(on.first?.title, "Send to api: run the tests")
            t.expectEqual(on.map(\.kind), [.send, .send], "api and api-gateway, each a send")
            let off = CommandBar.results(for: CommandBar.parse("@api run the tests"), rows: rows, now: t0, lampMasterEnabled: true)
            t.expectEqual(off.first?.kind, .send)
            t.expectEqual(off.first?.detail, "Turn on \"Send messages to sessions\" in Settings › Acting on sessions first")
            let bare = CommandBar.results(for: CommandBar.parse("@api"), rows: rows, now: t0, lampMasterEnabled: true, sendingEnabled: true)
            t.expectEqual(bare.first?.kind, .session, "a name alone finds the session")
        },

        TestCase("@ then ? asks a session without disturbing it, when its mod can answer") { t in
            let can = CommandBar.results(for: CommandBar.parse("@api ?what are you on"), rows: rows, now: t0,
                                         lampMasterEnabled: true, sendingEnabled: true, askable: ["id-api"])
            t.expectEqual(can.first?.kind, .askSession)
            t.expectEqual(can.first?.title, "Ask api without disturbing it: what are you on")
            t.expectEqual(can.first?.sessionId, "id-api")
            t.expectEqual(can.first?.detail, "answered from its conversation, with no turn")
            let cannot = can.first { $0.title.contains("api-gateway") }
            t.expectNil(cannot?.sessionId, "its mod has not said it can")
            t.expectEqual(cannot?.detail, "Its session needs the LampBoard helper 1.5.0: restart it after the update")
            let off = CommandBar.results(for: CommandBar.parse("@api ?what are you on"), rows: rows, now: t0,
                                         lampMasterEnabled: true, askable: ["id-api"])
            t.expectEqual(off.first?.detail, "Turn on \"Send messages to sessions\" in Settings › Acting on sessions first")
        },

        TestCase("A session on another machine is sent to there, and the result says where") { t in
            let away = SessionState(id: "id-node", status: .idle, workspace: Workspace(path: "/home/dev/nodeapp", host: "node"),
                                    updatedAt: t0, statusSince: t0, origin: .terminal)
            let row = ColumnRow(id: "row-node", workspace: away.workspace, sessions: [away])
            let found = CommandBar.results(for: CommandBar.parse("@nodeapp deploy"), rows: [row], now: t0,
                                           lampMasterEnabled: true, sendingEnabled: true)
            t.expectEqual(found.first?.kind, .send)
            t.expectEqual(found.first?.sessionId, "id-node")
            t.expectEqual(found.first?.detail, "into its conversation on node, as you")
            let asked = CommandBar.results(for: CommandBar.parse("@nodeapp ?what now"), rows: [row], now: t0,
                                           lampMasterEnabled: true, sendingEnabled: true, askable: ["id-node"])
            t.expectEqual(asked.first?.detail, "answered from its conversation on node, with no turn")
        },

        TestCase("What was said is found after what is open; a conversation that is a row is that row") { t in
            let found = [
                CommandBar.Found(sessionId: "old-1", title: "Slots rename", cwd: "/home/dev/events", snippet: "renamed «slots» to v2"),
                CommandBar.Found(sessionId: "id-api", title: "api", cwd: nil, snippet: "the «slots» endpoint"),
            ]
            let results = CommandBar.results(for: CommandBar.parse("slots"), rows: rows, now: t0, lampMasterEnabled: true, found: found)
            t.expectEqual(results.map(\.kind), [.conversation], "the row's own conversation is not repeated")
            t.expectEqual(results.first?.title, "Slots rename")
            t.expectEqual(results.first?.sessionId, "old-1")
        },

        TestCase("A project is found by its name, with no session in it, and its result opens the project") { t in
            let projects = [CommandBar.ProjectHit(name: "2026-12-04-libri-da-leggere", root: "/srv/esperimenti/2026-12-04-libri-da-leggere", host: "node"),
                            CommandBar.ProjectHit(name: "ricette", root: "/Users/dev/ricette", host: nil)]
            let found = CommandBar.results(for: CommandBar.parse("libri"), rows: rows, now: t0, lampMasterEnabled: true, projects: projects)
            t.expectEqual(found.map(\.kind), [.project], "from a word of its name")
            t.expectEqual(found.first?.title, "2026-12-04-libri-da-leggere")
            t.expectEqual(found.first?.project, projects[0], "the result carries where the project is")
            t.expectEqual(found.first?.detail, "Project on node")
            t.expectEqual(CommandBar.results(for: CommandBar.parse("ricette"), rows: rows, now: t0, lampMasterEnabled: true, projects: projects)
                .first?.detail, "Project on this Mac")
            let api = CommandBar.results(for: CommandBar.parse("api"), rows: rows, now: t0, lampMasterEnabled: true,
                                         projects: [CommandBar.ProjectHit(name: "api", root: "/home/dev/api", host: nil)])
            t.expectEqual(api.map(\.kind).prefix(3), [.session, .session, .project], "the open conversations first, then the project")
            t.expectEqual(CommandBar.results(for: CommandBar.parse("@libri hi"), rows: rows, now: t0, lampMasterEnabled: true, projects: projects)
                .filter { $0.kind == .project }, [], "a mention names sessions only")
            t.expectEqual(CommandBar.results(for: CommandBar.parse("zzz"), rows: rows, now: t0, lampMasterEnabled: true, projects: projects), [])
        },

        TestCase("A past conversation found in the field is taken up in the Hub, in its folder; a command to paste only when no folder is known") { t in
            let id = "bae41ee6-1dcb-4484-b530-aea5aec7b980"
            t.expectEqual(CommandBar.reach(sessionId: id, open: true, cwd: "/home/dev/prova-squadra"), .open, "a row: opened")
            t.expectEqual(CommandBar.reach(sessionId: id, open: false, cwd: "/home/dev/prova-squadra"), .resume(folder: "/home/dev/prova-squadra"))
            t.expectEqual(CommandBar.reach(sessionId: id, open: false, cwd: nil), .command, "nowhere to start it")
            t.expectEqual(CommandBar.reach(sessionId: id, open: false, cwd: ""), .command)
            t.expectEqual(CommandBar.reach(sessionId: id, open: false, cwd: "prova-squadra"), .command, "not a folder's whole path")
            t.expectEqual(CommandBar.reach(sessionId: id, open: false, cwd: "/home/dev/a\nb"), .command, "a line break in a folder is nobody's")
            t.expectEqual(CommandBar.reach(sessionId: "x; rm -rf ~", open: false, cwd: "/home/dev/p"), .command, "an id of no session's shape is not started")
        },

        TestCase("Row 43: a past conversation found by the search is taken up on the machine it was born on") { t in
            // Real use, 4 December 2026: «Lista partecipanti summit con profili», read from a copy Claude Code keeps on
            // the Mac, said «There is no folder /home/dev/Contents/work/summit on this Mac»; it is on box.
            t.expectEqual(CommandBar.birthplace(host: "box", folderHere: false, machinesWithFolder: []), .machine("box"),
                          "read from its machine: there")
            t.expectEqual(CommandBar.birthplace(host: nil, folderHere: true, machinesWithFolder: ["box"]), .here, "its folder is here")
            t.expectEqual(CommandBar.birthplace(host: nil, folderHere: false, machinesWithFolder: ["box"]), .machine("box"),
                          "the one machine that has the folder")
            t.expectEqual(CommandBar.birthplace(host: nil, folderHere: false, machinesWithFolder: []), .unknown, "nowhere: said, never started here")
            t.expectEqual(CommandBar.birthplace(host: nil, folderHere: false, machinesWithFolder: ["a", "b"]), .unknown, "two: not guessed")
        },

        TestCase("101: a found conversation whose folder its machine no longer has is not offered, and is never started there") { t in
            // The 3.0.99 retest: «SALUTO.md file creation» of another machine, of a project removed and its folder put in the Trash,
            // opened a session stuck on «starting» with «There is no folder … on this machine».
            let gone = CommandBar.Found(sessionId: "s-gone", title: "SALUTO.md file creation", cwd: "/home/dev/prova-revisione", snippet: "ciao", host: "box")
            let kept = CommandBar.Found(sessionId: "s-kept", title: "Release notes", cwd: "/home/dev/shop", snippet: "ciao", host: "box")
            let keys: Set<String> = [ProjectList.key(path: "/home/dev/prova-revisione", host: "box")]
            let shown = CommandBar.results(for: .text("ciao"), rows: [], now: t0, lampMasterEnabled: false, found: [gone, kept], gone: keys)
            t.expectEqual(shown.compactMap(\.sessionId), ["s-kept"])
            let elsewhere = CommandBar.results(for: .text("ciao"), rows: [], now: t0, lampMasterEnabled: false, found: [gone], gone: [ProjectList.key(path: "/home/dev/prova-revisione", host: nil)])
            t.expectEqual(elsewhere.compactMap(\.sessionId), ["s-gone"], "the same path on another machine is another folder")
            t.expectEqual(CommandBar.birthplace(host: "box", folderHere: false, machinesWithFolder: [], folderOnHost: false), .gone("box"))
            t.expectEqual(CommandBar.birthplace(host: "box", folderHere: false, machinesWithFolder: [], folderOnHost: nil), .machine("box"), "not answered: tried there")
        },

        TestCase("? goes to LampMaster, or says it is off") { t in
            let on = CommandBar.results(for: .ask("who renamed slots"), rows: rows, now: t0, lampMasterEnabled: true)
            t.expectEqual(on.first?.kind, .ask)
            t.expectEqual(on.first?.title, "Ask LampMaster: who renamed slots")
            let off = CommandBar.results(for: .ask("who renamed slots"), rows: rows, now: t0, lampMasterEnabled: false)
            t.expectEqual(off.first?.detail, "LampMaster is switched off in Settings")
        },

        TestCase("A session's title reaches the bar as one clean line") { t in
            let named = row("raw", title: "Fix\u{202E}nigol\nthe login")
            let found = CommandBar.results(for: .text("fix"), rows: [named], now: t0, lampMasterEnabled: true)
            t.expectEqual(found.first?.title, "Fix nigol the login")
        },

        TestCase("The shortcut from anywhere is off unless one is chosen, and never ⌘K alone") { t in
            t.expectEqual(BarShortcut.stored(nil), .off)
            t.expectEqual(BarShortcut.stored("commandK"), .off, "an unknown value is off, not a guess")
            t.expectNil(BarShortcut.off.keyCode)
            t.expectEqual(BarShortcut.stored("optionCommandK").keyCode, 40)
            for shortcut in BarShortcut.allCases where shortcut != .off {
                t.expect(shortcut.carbonModifiers & 0x1800 != 0, "\(shortcut.label) carries ⌥ or ⌃, so VS Code keeps ⌘K")
            }
        },

        TestCase("While the same words are typed, a row stays where it was drawn: one that comes, goes, or changes shape moves nothing under the pointer") { t in
            func hit(_ id: String) -> CommandBar.Found { CommandBar.Found(sessionId: id, title: "Talk \(id)", cwd: "/home/dev/\(id)", snippet: "squadra", host: nil) }
            let projects = [CommandBar.ProjectHit(name: "prova-squadra", root: "/home/dev/prova-squadra", host: "node")]
            let live = row("squadra-live")
            func ranked(_ rows: [ColumnRow], _ found: [CommandBar.Found]) -> [CommandBar.Result] {
                CommandBar.results(for: .text("squadra"), rows: rows, now: t0, lampMasterEnabled: true, found: found, projects: projects)
            }
            let first = ranked([live], [hit("old-1"), hit("old-2")])
            t.expectEqual(first.map(\.id), ["session:row-squadra-live", "project:node:/home/dev/prova-squadra", "found:old-1", "found:old-2"])
            // The live session ends: ranked alone, its past conversation goes to the end and everything below it moves up.
            let ended = ranked([], [hit("id-squadra-live"), hit("old-1"), hit("old-2")])
            t.expectEqual(ended.first?.kind, .project, "ranked afresh, the rows move")
            let kept = CommandBar.steady(first, ended)
            t.expectEqual(kept.map(\.sessionId), [live.sessions[0].id, nil, "old-1", "old-2"], "its place kept by its session")
            t.expectEqual(kept.first?.kind, .conversation, "drawn as what it is now")
            // A row that comes goes at the end; one that went stays until the words change.
            let came = CommandBar.steady(kept, ranked([live], [hit("old-1"), hit("old-2")]))
            t.expectEqual(came.map(\.sessionId), kept.map(\.sessionId), "the session, back, takes the place its conversation had")
            t.expectEqual(came.first?.kind, .session)
            let gone = CommandBar.steady(first, ranked([live], [hit("old-1")]))
            t.expectEqual(gone.map(\.id), first.map(\.id), "old-2 left the index's answer: still under the pointer")
            let new = CommandBar.steady(first, ranked([live, row("squadra-two")], [hit("old-1"), hit("old-2")]))
            t.expectEqual(Array(new.map(\.id).prefix(4)), first.map(\.id), "nothing above moves")
            t.expectEqual(new.last?.id, "session:row-squadra-two", "the newcomer at the end")
            t.expectEqual(CommandBar.steady([], first), first, "nothing shown: as ranked")
        },

        TestCase("The selection moves within the results and stops at the ends") { t in
            t.expectEqual(CommandBar.move(0, by: -1, count: 3), 0)
            t.expectEqual(CommandBar.move(0, by: 1, count: 3), 1)
            t.expectEqual(CommandBar.move(2, by: 1, count: 3), 2)
            t.expectEqual(CommandBar.move(5, by: 0, count: 2), 1, "kept in range when the list shrinks")
            t.expectEqual(CommandBar.move(0, by: 1, count: 0), 0)
        },
    ])
}
