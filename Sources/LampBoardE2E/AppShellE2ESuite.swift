import Foundation
import LampBoardCore
import TestKit

/// LampBoard as a regular app (D194), on instances of its own that ask for it:
/// what opens on which launch, the Hub into the lights and back, closing and
/// quitting, the Dock, the menu bar, and the frontmost application left alone.
/// Where a case needs macOS to bring something in front, it says what macOS
/// answered; a Mac with nobody logged in is said, not passed.
enum AppShellE2ESuite {

    static let tmuxed = "e1e2f3a4-1111-4aaa-8bbb-000000000001"
    static let read = "e1e2f3a4-2222-4aaa-8bbb-000000000002"
    static let folder = "/tmp/lbapp-e2e/shop"

    static func suite(binaryURL: URL, port: UInt16) -> TestSuite {
        TestSuite("E2E · the app", [

            TestCase("opening it opens the Hub; the lights stand aside; opening it again brings the Hub back") { a in
                let run = Run(binaryURL, port); defer { run.end() }
                guard run.start() else { return a.fail("no instance") }
                let app = run.app()
                a.expectEqual(app["presence"] as? String, "regular")
                a.expectEqual(app["inDock"] as? Bool, true, "in the Dock from its launch: \(app)")
                a.expectEqual((app["launch"] as? [String: Any])?["kind"] as? String, "person")
                a.expect(run.wait { run.app()["hubVisible"] as? Bool == true }, "the Hub: \(run.app())")
                a.expect(run.wait { run.app()["panelVisible"] as? Bool == false }, "the floating lights aside")
                a.expectEqual(run.app()["lightsChanges"] as? Int, 0, "never shown to be taken away: no flicker at launch")
                a.expectEqual(run.app()["hubPlace"] as? String, "open")
                a.expectEqual(run.wish(["closeWindow": true]), 204)
                a.expect(run.wait { run.app()["hubVisible"] as? Bool == false }, "closed")
                a.expect(run.wait { run.app()["panelVisible"] as? Bool == true }, "the lights are back")
                a.expect(run.instance.isRunning, "and LampBoard goes on")
                a.expectEqual(run.wish(["reopen": true]), 204)
                a.expect(run.wait { run.app()["hubVisible"] as? Bool == true }, "a second launch, the Dock: the Hub")
                a.expect(run.wait { run.app()["panelVisible"] as? Bool == false }, "the lights aside again")
            },

            TestCase("show lights only puts the Hub away with everything in it, and one click brings it back as it was") { a in
                let run = Run(binaryURL, port); defer { run.end() }
                guard run.start(), run.openTmux() else { return a.fail("no instance: \(run.hub())") }
                let before = run.attaches()
                a.expectEqual(run.wish(["choose": ["View", "Show lights only"]]), 204, "the menu's entry")
                a.expect(run.wait { run.app()["hubVisible"] as? Bool == false }, "away: \(run.app())")
                a.expectEqual(run.app()["lightsOnly"] as? Bool, true)
                a.expect(run.wait { run.app()["panelVisible"] as? Bool == true }, "the lights")
                a.expectEqual(run.app()["hubPlace"] as? String, "closed", "a relaunch finds only the lights")
                Thread.sleep(forTimeInterval: 1.5)
                a.expectEqual(run.live().count, 1, "its terminal is kept, as a minimised window's is")
                a.expectEqual(run.attaches(), before)
                a.expectEqual(run.wish(["openHub": true]), 204, "the panel's «Open the Hub»")
                a.expect(run.wait { run.app()["hubVisible"] as? Bool == true }, "back")
                a.expectEqual(run.hub()["selected"] as? String, tmuxed, "on what it was on")
                a.expectEqual(run.hub()["centre"] as? String, "terminal")
                a.expectEqual(run.attaches(), before, "the same attach")
                a.expect(run.wait { run.app()["panelVisible"] as? Bool == false }, "the lights aside")
            },

            TestCase("the lights asked for over the Hub come, and go aside again; kept beside it when Settings says so") { a in
                let run = Run(binaryURL, port); defer { run.end() }
                guard run.start() else { return a.fail("no instance") }
                a.expect(run.wait { run.app()["panelVisible"] as? Bool == false }, "aside")
                a.expectEqual(run.wish(["lampClick": true]), 204)
                a.expect(run.wait { run.app()["panelVisible"] as? Bool == true && run.app()["lightsFetched"] as? Bool == true }, "fetched: \(run.app())")
                a.expectEqual(run.wish(["lampClick": true]), 204)
                a.expect(run.wait { run.app()["panelVisible"] as? Bool == false }, "the lamp again puts them away")
                a.expectEqual(run.wish(["hotKey": true]), 204)
                a.expect(run.wait { run.app()["panelVisible"] as? Bool == true }, "the shortcut from any application")
                a.expectEqual(run.wish(["hubKey": true]), 204)
                a.expect(run.wait { run.app()["panelVisible"] as? Bool == false }, "looked elsewhere: aside (\(run.app()))")
                a.expectEqual(run.wish(["keepFloatingLights": true]), 204)
                a.expect(run.wait { run.app()["panelVisible"] as? Bool == true }, "kept")
                a.expectEqual(run.wish(["minimize": true]), 204)
                a.expect(run.wait { run.app()["hubMinimized"] as? Bool == true }, "minimised to the Dock")
                a.expectEqual(run.app()["panelVisible"] as? Bool, true)
            },

            TestCase("minimised and hidden, the Hub leaves the lights; and one change is one change") { a in
                let run = Run(binaryURL, port); defer { run.end() }
                guard run.start() else { return a.fail("no instance") }
                a.expect(run.wait { run.app()["panelVisible"] as? Bool == false }, "aside")
                a.expectEqual(run.wish(["minimize": true]), 204)
                a.expect(run.wait { run.app()["panelVisible"] as? Bool == true }, "minimised: \(run.app())")
                a.expectEqual(run.app()["hubPlace"] as? String, "minimized")
                a.expectEqual(run.wish(["reopen": true]), 204)
                a.expect(run.wait { run.app()["hubMinimized"] as? Bool == false && run.app()["panelVisible"] as? Bool == false }, "out of the Dock")
                a.expectEqual(run.wish(["hide": true]), 204)
                a.expect(run.wait { run.app()["hidden"] as? Bool == true && run.app()["panelVisible"] as? Bool == true }, "⌘H: \(run.app())")
                a.expectEqual(run.wish(["unhide": true]), 204)
                a.expect(run.wait { run.app()["panelVisible"] as? Bool == false }, "shown again: \(run.app())")
                a.expectEqual(run.app()["lightsChanges"] as? Int, 4, "four moves of the Hub, four of the lights")
            },

            TestCase("the first close says once what goes on") { a in
                let run = Run(binaryURL, port); defer { run.end() }
                run.instance.extraEnvironment["LAMPBOARD_SAY_CLOSE"] = "1"
                guard run.start() else { return a.fail("no instance") }
                a.expect(run.wait { run.app()["hubVisible"] as? Bool == true }, "the Hub")
                a.expectEqual(run.wish(["closeWindow": true]), 204)
                a.expect(run.wait { run.app()["saysClosing"] as? Bool == true }, "said: \(run.app())")
                a.expectEqual(run.app()["hubVisible"] as? Bool, true, "before it closes")
                a.expectEqual(run.wish(["endSheet": true]), 204)
                a.expect(run.wait { run.app()["hubVisible"] as? Bool == false }, "read, it closes")
                a.expectEqual(run.wish(["reopen": true]), 204)
                a.expect(run.wait { run.app()["hubVisible"] as? Bool == true }, "again")
                a.expectEqual(run.wish(["closeWindow": true]), 204)
                a.expect(run.wait { run.app()["hubVisible"] as? Bool == false }, "the second time nothing is said")
                a.expectEqual(run.app()["saysClosing"] as? Bool, false)
            },

            TestCase("closing detaches and ends nothing: the session in tmux goes on, the Hub comes back on it") { a in
                let run = Run(binaryURL, port); defer { run.end() }
                guard run.start(), run.openTmux() else { return a.fail("no instance") }
                a.expectEqual(run.wish(["closeWindow": true]), 204)
                a.expect(run.wait { run.live().isEmpty }, "detached: \(run.live())")
                a.expect(run.sleeperRuns(tmuxed), "its process runs")
                a.expect(!run.tmuxCalls().contains("kill-session"), "no tmux session closed")
                a.expectEqual(run.wish(["choose": ["Window", "Open the Hub"]]), 204)
                a.expect(run.wait { run.hub()["centre"] as? String == "terminal" }, "back on it: \(run.hub()["centre"] ?? "none")")
            },

            TestCase("quitting asks only when something ends with it, and touches nothing in tmux") { a in
                let run = Run(binaryURL, port); defer { run.end() }
                run.instance.extraEnvironment["LAMPBOARD_QUIT_ANSWER"] = "cancel"
                guard run.start(), run.openTmux() else { return a.fail("no instance") }
                a.expect(run.app()["quitAsks"] is NSNull, "a session in tmux: nothing to ask (\(run.app()["quitAsks"] ?? "none"))")
                a.expectEqual(run.post(["start": ["folder": folder, "keepsRunning": "false"]]), 204)
                a.expect(run.wait(15) { run.app()["quitAsks"] is [String: Any] }, "a session that ends when closed: \(run.app()["quitAsks"] ?? "none")")
                let asks = run.app()["quitAsks"] as? [String: Any]
                a.expectEqual(asks?["title"] as? String, "Quitting ends 1 session.")
                a.expect((asks?["message"] as? String)?.contains("• shop") == true, "\(asks ?? [:])")
                a.expectEqual(run.wish(["choose": ["LampBoard", "Quit LampBoard"]]), 204)
                Thread.sleep(forTimeInterval: 1)
                a.expect(run.instance.isRunning, "Cancel keeps it running")
                let pid = run.live().first { ($0["job"] as? String)?.hasPrefix("direct") == true }?["pid"] as? Int
                    ?? run.live().last?["pid"] as? Int ?? 0
                a.expect(pid > 1 && kill(pid_t(pid), 0) == 0, "and the session: \(run.live())")
                a.expect(!run.tmuxCalls().contains("kill-session"), "tmux untouched")
            },

            TestCase("with nothing to lose it just quits; with a yes it ends what it said and nothing else") { a in
                let run = Run(binaryURL, port); defer { run.end() }
                run.instance.extraEnvironment["LAMPBOARD_QUIT_ANSWER"] = "quit"
                guard run.start(), run.openTmux() else { return a.fail("no instance") }
                a.expectEqual(run.post(["start": ["folder": folder, "keepsRunning": "false"]]), 204)
                a.expect(run.wait(15) { run.app()["quitAsks"] is [String: Any] }, "one to lose")
                _ = run.wish(["choose": ["LampBoard", "Quit LampBoard"]])
                a.expect(run.wait { !run.instance.isRunning }, "quit")
                a.expect(run.sleeperRuns(tmuxed), "the session in tmux runs on")
                a.expect(!run.tmuxCalls().contains("kill-session"), "its tmux session too")
                let again = Run(binaryURL, port); defer { again.end() }
                guard again.start() else { return a.fail("no second instance") }
                _ = again.wish(["choose": ["LampBoard", "Quit LampBoard"]])
                a.expect(again.wait { !again.instance.isRunning }, "nothing to lose: it just quits")
            },

            TestCase("a relaunch after an update, or a crash, finds what was there; the person's own launch finds the Hub") { a in
                let run = Run(binaryURL, port); defer { run.end() }
                guard run.start() else { return a.fail("no instance") }
                a.expect(run.wait { run.app()["hubPlace"] as? String == "open" }, "the Hub open")
                run.instance.crash()
                a.expect(run.relaunch(afterUpdate: true), "back")
                a.expectEqual((run.app()["launch"] as? [String: Any])?["kind"] as? String, "update")
                a.expect(run.wait { run.app()["hubVisible"] as? Bool == true }, "crashed with the Hub open: the Hub")
                a.expectEqual(run.app()["askedFront"] as? Int, 0, "without asking to come in front")
                run.instance.stopKeepingHome()
                a.expect(run.relaunch(afterUpdate: true), "quit, and back")
                a.expect(run.wait { run.app()["hubVisible"] as? Bool == true }, "quit with the Hub open: the Hub, as after the crash")
                a.expectEqual(run.wish(["choose": ["View", "Show lights only"]]), 204)
                a.expect(run.wait { run.app()["hubPlace"] as? String == "closed" }, "only the lights")
                run.instance.stopKeepingHome()
                a.expect(run.relaunch(afterUpdate: true), "back again")
                Thread.sleep(forTimeInterval: 2)
                a.expectEqual(run.app()["hubVisible"] as? Bool, false, "only the lights: \(run.app())")
                a.expectEqual(run.app()["panelVisible"] as? Bool, true)
                run.instance.stopKeepingHome()
                a.expect(run.relaunch(afterUpdate: false), "opened by the person")
                a.expect(run.wait { run.app()["hubVisible"] as? Bool == true }, "the Hub, wherever it was")
            },

            TestCase("the Hub comes back as it was left: its conversation, its size, its columns") { a in
                let run = Run(binaryURL, port); defer { run.end() }
                guard run.start(), run.openTmux() else { return a.fail("no instance") }
                a.expectEqual(run.post(["files": true, "last": "team"]), 204)
                a.expect(run.wait { run.hub()["filesShown"] as? Bool == true && run.hub()["lastShown"] as? Bool == true }, "columns: \(run.hub())")
                let frame = run.app()["hubFrame"] as? String
                run.instance.stopKeepingHome()
                a.expect(run.relaunch(afterUpdate: false), "back")
                a.expect(run.wait { run.hub()["selected"] as? String == tmuxed }, "its conversation: \(run.hub()["selected"] ?? "none")")
                a.expectEqual(run.hub()["filesShown"] as? Bool, true, "the files")
                a.expectEqual(run.hub()["lastShown"] as? Bool, true, "the team")
                a.expectEqual(run.hub()["lastColumn"] as? String, "team")
                a.expectEqual(run.app()["hubFrame"] as? String, frame)
            },

            TestCase("the Dock says the Inbox's Needs you, and its menu lists what waits") { a in
                let run = Run(binaryURL, port); defer { run.end() }
                guard run.start(inbox: 3) else { return a.fail("no instance") }
                a.expect(run.wait { run.app()["badge"] as? String == "3" }, "the badge: \(run.app()["badge"] ?? "none")")
                a.expectEqual(run.app()["dockMenu"] as? [String], ["Inbox", "New session…", "Show lights only"], "nothing waits")
                run.ask()
                a.expect(run.wait { (run.app()["dockMenu"] as? [String])?.first?.hasSuffix("needs you") == true }, "what waits: \(run.app()["dockMenu"] ?? "none")")
                let first = (run.app()["dockMenu"] as? [String])?.first ?? ""
                a.expectEqual(run.wish(["dock": first]), 204)
                a.expect(run.wait { run.hub()["selected"] as? String == read }, "it opens there")
                a.expectEqual(run.wish(["dock": "Inbox"]), 204)
                a.expect(run.wait { run.hub()["centre"] as? String == "inbox" }, "the Inbox")
                let none = Run(binaryURL, port, home: "none"); defer { none.end() }
                run.instance.stop()
                guard none.start(inbox: 0) else { return a.fail("no second instance") }
                a.expect(none.wait { none.hub()["inboxRows"] as? Int == 0 }, "an empty Inbox")
                a.expect(none.app()["badge"] is NSNull, "no number at zero: \(none.app()["badge"] ?? "?")")
            },

            TestCase("every entry is there, and says what it can for a conversation, a project, or nothing chosen") { a in
                let run = Run(binaryURL, port); defer { run.end() }
                guard run.start(), run.openTmux() else { return a.fail("no instance") }
                a.expectEqual(run.wish(["menus": true]), 204)
                var menus = run.menus()
                a.expectEqual(menus.map(\.title), ["LampBoard", "File", "Edit", "View", "Session", "Project", "Window", "Help"])
                for (menu, entry) in AppMenus.items(presence: .regular).map({ ($0.menu, $0.title) })
                where !entry.hasPrefix("Show the") && !["Undo", "Redo", "Enter Full Screen"].contains(entry) && !entry.contains("Find") {
                    a.expect(run.entry(menus, menu, entry) != nil, "\(menu) › \(entry)")
                }
                a.expectEqual(run.entry(menus, "View", "Hide the column")?["enabled"] as? Bool, true, "the column is shown")
                a.expectEqual(run.entry(menus, "Session", "End session…")?["enabled"] as? Bool, true, "a session in tmux ends")
                a.expectEqual(run.entry(menus, "Session", "Move to LampBoard…")?["enabled"] as? Bool, false)
                a.expectEqual(run.entry(menus, "Session", "Move to LampBoard…")?["why"] as? String, "It runs in LampBoard already")
                a.expectEqual(run.entry(menus, "Project", "Project page")?["enabled"] as? Bool, true)
                a.expectEqual(run.entry(menus, "LampBoard", "Quit LampBoard")?["key"] as? String, "⌘Q")
                // The project's page: no conversation, its project.
                a.expectEqual(run.wish(["choose": ["Project", "Project page"]]), 204)
                a.expect(run.wait { (run.app()["page"] as? String)?.contains("project") == true }, "its page: \(run.app()["page"] ?? "none")")
                menus = run.menus()
                a.expectEqual(menus.first { $0.title == "Session" }?.items.compactMap { $0["title"] as? String }, [SelectionMenus.noSession])
                a.expect(run.entry(menus, "Project", "Add a team…")?["enabled"] as? Bool == true, "its team: \(menus)")
                // Nothing chosen: the Inbox.
                a.expectEqual(run.wish(["choose": ["View", "Inbox"]]), 204)
                a.expect(run.wait { run.hub()["centre"] as? String == "inbox" }, "the Inbox")
                menus = run.menus()
                a.expectEqual(menus.first { $0.title == "Project" }?.items.compactMap { $0["title"] as? String }, [SelectionMenus.noProject])
                a.expectEqual(run.entry(menus, "File", "Resume a past conversation…")?["enabled"] as? Bool, false)
                a.expectEqual(run.wish(["choose": ["File", "Resume a past conversation…"]]), 400, "disabled, it does nothing")
                // The Hub closed.
                a.expectEqual(run.wish(["closeWindow": true]), 204)
                a.expect(run.wait { run.app()["hubVisible"] as? Bool == false }, "closed")
                menus = run.menus()
                a.expectEqual(run.entry(menus, "View", "Show lights only")?["enabled"] as? Bool, false)
                a.expectEqual(run.entry(menus, "View", "Show the files")?["why"] as? String, AppMenus.hubFirst)
                a.expectEqual(menus.first { $0.title == "Session" }?.items.compactMap { $0["title"] as? String }, [AppMenus.hubFirst])
                a.expectEqual(run.wish(["choose": ["File", "New project…"]]), 204)
                a.expect(run.wait { run.app()["page"] as? String == "newProject" && run.app()["hubVisible"] as? Bool == true }, "from the menu, the Hub opens on it")
                a.expectEqual(run.wish(["choose": ["View", "Floating lights"]]), 204)
                a.expectEqual(run.app()["panelHome"] as? String, "menuBar")
            },

            TestCase("a project's menu and a conversation's read the same in the column, in the header and in the menu bar (D193)") { a in
                let run = Run(binaryURL, port); defer { run.end() }
                guard run.start(), run.openTmux() else { return a.fail("no instance") }
                a.expectEqual(run.wish(["menus": true]), 204)
                // The menu bar's entries as the column's report writes them.
                func flat(_ items: [[String: Any]], enabledOnly: Bool) -> [String] {
                    items.flatMap { item -> [String] in
                        let title = item["title"] as? String ?? ""
                        if title == "—" { return ["—"] }
                        if let inner = item["items"] as? [[String: Any]] { return flat(inner, enabledOnly: enabledOnly).map { title + " ▸ " + $0 } }
                        let enabled = item["enabled"] as? Bool == true
                        if enabledOnly, !enabled { return [] }
                        return [(item["checked"] as? Bool == true ? "✓ " : "") + title + (enabled ? "" : " ✕")]
                    }
                }
                let hub = run.hub()
                let chosen = hub["selected"] as? String ?? ""
                a.expect(!chosen.isEmpty, "a conversation is chosen")
                let rows = hub["projectRows"] as? [[String: Any]] ?? []
                let bar = run.menus()
                let project = flat(bar.first { $0.title == "Project" }?.items ?? [], enabledOnly: false)
                a.expect(project.count > 12 && rows.contains { $0["menu"] as? [String] == project }, "the project's: \(project) in \(rows.map { $0["menu"] ?? "" })")
                let header = (hub["menus"] as? [String: Any])?["header"] as? [String] ?? []
                // The menu bar also shows what it cannot do now; the rest is the menu, entry by entry.
                let session = flat(bar.first { $0.title == "Session" }?.items ?? [], enabledOnly: true)
                a.expectEqual(session.filter { $0 != "—" }, header.filter { $0 != "—" && !$0.hasSuffix("✕") }, "the header's")
                a.expect(rows.contains { $0["conversationMenu"] as? [String] == header }, "the line's")
                a.expectEqual((hub["menus"] as? [String: Any])?["plus"] as? [String],
                              ["New session…", "New project…", "Attach a project…", "—", "Talk to LampMaster", "New conversation with LampMaster…"])
                let foot = (hub["menus"] as? [String: Any])?["foot"] as? [String] ?? []
                a.expectEqual(Array(foot.prefix(7)), ["New session…", "New project…", "Attach a project…", "—", "History", "What the lights mean…", "What LampBoard can do…"])
                // Carried out from the menu bar, as the column's would be.
                a.expectEqual(run.wish(["choose": ["Project", "Hide"]]), 204)
                a.expect(run.wait { (run.hub()["projectRows"] as? [[String: Any]] ?? []).allSatisfy { $0["menu"] as? [String] != project } }, "hidden")
            },

            TestCase("a notification's click lands in the Hub on its conversation, read") { a in
                let run = Run(binaryURL, port); defer { run.end() }
                guard run.start() else { return a.fail("no instance") }
                a.expectEqual(run.wish(["choose": ["View", "Show lights only"]]), 204)
                a.expectEqual(run.wish(["notification": read]), 204)
                a.expect(run.wait { run.app()["hubVisible"] as? Bool == true && run.hub()["selected"] as? String == read }, "\(run.hub()["selected"] ?? "none")")
            },

            TestCase("a lamp turning amber, an Inbox item, an update, the Hub hidden: the frontmost application is left alone") { a in
                let run = Run(binaryURL, port); defer { run.end() }
                guard run.start(inbox: 2) else { return a.fail("no instance") }
                guard let front = run.putFinderInFront() else { return a.fail("no application could be put in front here") }
                a.expect(front != run.pid, "another application is in front")
                let asked = run.app()["askedFront"] as? Int
                run.ask()
                a.expect(run.wait { run.instance.status(of: read) == "awaiting" }, "amber")
                _ = run.wish(["wakeAlert": "Something at a bad moment"])
                Thread.sleep(forTimeInterval: 2)
                a.expectEqual(run.frontmost(), front, "in front after: \(run.frontmost() ?? -1)")
                a.expectEqual(run.app()["askedFront"] as? Int, asked, "nor did it ask to be")
                // The panel with the keyboard, another application in front: a ⌘Q is its.
                _ = run.wish(["hotKey": true])
                a.expect(run.wait { run.app()["panelKey"] as? Bool == true }, "the panel has the keys")
                a.expectEqual(run.frontmost(), front, "and nothing else")
                a.expectEqual(run.app()["quitKeyActs"] as? Bool, false, "⌘Q does not act")
                run.instance.crash()
                a.expect(run.relaunch(afterUpdate: true), "back after an update")
                a.expect(run.wait { run.app()["hubVisible"] as? Bool == true }, "with the Hub it had")
                Thread.sleep(forTimeInterval: 1)
                a.expectEqual(run.frontmost(), front, "in front after the relaunch: \(run.frontmost() ?? -1)")
            },

            TestCase("full screen: the Hub takes its Space, the lights stay aside, and it comes back so") { a in
                let run = Run(binaryURL, port); defer { run.end() }
                guard run.start() else { return a.fail("no instance") }
                a.expect(run.wait { run.app()["hubVisible"] as? Bool == true }, "the Hub")
                _ = run.wish(["openHub": true])
                Thread.sleep(forTimeInterval: 1)
                a.expectEqual(run.wish(["fullScreen": true]), 204)
                guard run.wait(6, { run.app()["hubFullScreen"] as? Bool == true }) else { return a.fail("macOS did not take it full screen here: \(run.app())") }
                Thread.sleep(forTimeInterval: 1.5)
                a.expectEqual(run.app()["panelVisible"] as? Bool, false)
                a.expectEqual(run.app()["lightsChanges"] as? Int, 0, "no light came and went on the way")
                a.expectEqual(run.wish(["choose": ["View", "Show lights only"]]), 204)
                a.expect(run.wait(8) { run.app()["hubVisible"] as? Bool == false && run.app()["hubFullScreen"] as? Bool == false }, "out of its Space, and away: \(run.app())")
                a.expect(run.wait { run.app()["panelVisible"] as? Bool == true }, "the lights")
                a.expectEqual(run.wish(["openHub": true]), 204)
                a.expect(run.wait(8) { run.app()["hubFullScreen"] as? Bool == true }, "back in full screen: \(run.app())")
                Thread.sleep(forTimeInterval: 1.5)
                a.expectEqual(run.wish(["fullScreen": true]), 204)
                a.expect(run.wait(8) { run.app()["hubFullScreen"] as? Bool == false }, "left by the person")
            },

            TestCase("out of the Dock it is what it was: the lights at launch, a Dock icon only with the Hub, no ⌘Q") { a in
                let run = Run(binaryURL, port, presence: "accessory"); defer { run.end() }
                guard run.start() else { return a.fail("no instance") }
                Thread.sleep(forTimeInterval: 1.5)
                var app = run.app()
                a.expectEqual(app["inDock"] as? Bool, false)
                a.expectEqual(app["hubVisible"] as? Bool, false, "no Hub at launch")
                a.expectEqual(app["panelVisible"] as? Bool, true, "the lights")
                a.expectEqual(app["lamp"] as? Bool, true, "and the lamp, the only way in")
                a.expectEqual(run.wish(["reopen": true]), 204)
                Thread.sleep(forTimeInterval: 0.6)
                a.expectEqual(run.app()["hubVisible"] as? Bool, false, "a second launch: the lights, as before")
                a.expectEqual(run.wish(["openHub": true]), 204)
                a.expect(run.wait { run.app()["hubVisible"] as? Bool == true && run.app()["inDock"] as? Bool == true }, "the Hub brings the icon (D138)")
                Thread.sleep(forTimeInterval: 0.6)
                a.expectEqual(run.app()["panelVisible"] as? Bool, true, "the lights do not move")
                a.expectEqual(run.wish(["menus": true]), 204)
                a.expect(run.entry(run.menus(), "LampBoard", "Quit LampBoard")?["key"] == nil, "no ⌘Q")
                a.expectEqual(run.wish(["closeWindow": true]), 204)
                a.expect(run.wait { run.app()["inDock"] as? Bool == false }, "closed, out of the Dock again")
                app = run.app()
                a.expectEqual(app["panelVisible"] as? Bool, true)
                a.expectEqual(run.wish(["showInDock": true]), 204, "switched on while it runs")
                a.expectEqual(run.app()["inDock"] as? Bool, true)
                a.expect(run.entry(run.menus(), "LampBoard", "Quit LampBoard")?["key"] as? String == "⌘Q", "with its ⌘Q")
            },

            TestCase("a test's instance is never in the Dock and never in front, whatever opens in it") { a in
                let run = Run(binaryURL, port, presence: nil); defer { run.end() }
                guard run.start() else { return a.fail("no instance") }
                a.expectEqual(run.app()["presence"] as? String, "quiet")
                a.expectEqual(run.app()["hubVisible"] as? Bool, false, "nothing opens, nothing is restored")
                a.expectEqual(run.wish(["openHub": true]), 204)
                a.expect(run.wait { run.app()["hubVisible"] as? Bool == true }, "the Hub, when the test opens it")
                a.expectEqual(run.app()["inDock"] as? Bool, false)
                a.expectEqual(run.app()["askedFront"] as? Int, 0)
                a.expectEqual((run.app()["dockMenu"] as? [String])?.count, 0)
            },

            TestCase("a session that ends when closed is not ended by its window: closed, it is back in the Hub (D168)") { a in
                let run = Run(binaryURL, port); defer { run.end() }
                guard run.start() else { return a.fail("no instance") }
                a.expectEqual(run.post(["start": ["folder": folder, "keepsRunning": "false"]]), 204)
                a.expect(run.wait(15) { run.hub()["centre"] as? String == "terminal" && run.live().count == 1 }, "its terminal: \(run.hub())")
                let pid = run.live().first?["pid"] as? Int ?? 0
                a.expectEqual(run.post(["popOut": true]), 204)
                a.expect(run.wait { run.live().first?["inHub"] as? Bool == false }, "a window of its own")
                let title = run.live().first?["title"] as? String ?? ""
                a.expectEqual(run.wish(["closeLive": title]), 204)
                a.expect(run.wait { run.live().first?["inHub"] as? Bool == true }, "back in the Hub: \(run.live())")
                a.expect(pid > 1 && kill(pid_t(pid), 0) == 0, "the same process, running")
                a.expect(run.wait { run.hub()["centre"] as? String == "terminal" }, "at the centre: \(run.hub()["centre"] ?? "none")")
            },
        ])
    }

    // MARK: - An instance

    /// One LampBoard that asks to be a regular app, with a session in tmux and
    /// one it only reads, under a fake home.
    final class Run {
        let instance: AppUnderTest
        private let presence: String?
        private var sleepers: [String: Process] = [:]
        private var bin: URL { instance.home.appendingPathComponent(".local/bin") }

        init(_ binaryURL: URL, _ port: UInt16, home: String? = nil, presence: String? = "regular") {
            instance = AppUnderTest(binaryURL: binaryURL, port: port, home: home.map {
                FileManager.default.temporaryDirectory.appendingPathComponent("lampboard-e2e-app-\($0)-\(ProcessInfo.processInfo.processIdentifier)")
            })
            instance.headless = false
            self.presence = presence
            instance.extraArguments = presence.map { ["--presence", $0] } ?? []
        }

        private var domain: String { "com.lampboard.app.test.\(instance.home.lastPathComponent)" }

        func start(inbox: Int? = nil) -> Bool {
            let defaults = UserDefaults(suiteName: domain)
            defaults?.removePersistentDomain(forName: domain)
            defaults?.set(true, forKey: "terminal.sessions")
            defaults?.synchronize()
            instance.beforeLaunch = { [self] _ in prepare(inbox: inbox) }
            guard (try? instance.start()) != nil else { return false }
            for (id, cwd) in [(tmuxed, folder), (read, "/tmp/lbapp-e2e/blog")] {
                try? FileManager.default.createDirectory(atPath: cwd, withIntermediateDirectories: true)
                let sleeper = Process()
                sleeper.executableURL = URL(fileURLWithPath: "/bin/sleep")
                sleeper.arguments = ["900"]
                try? sleeper.run()
                sleepers[id] = sleeper
                instance.writeLiveSession(sessionId: id, cwd: cwd, entrypoint: "cli", pid: sleeper.processIdentifier)
                if id == tmuxed {
                    try? "\(sleeper.processIdentifier)\tshop\t0\t0\n".write(to: bin.appendingPathComponent("panes.txt"), atomically: true, encoding: .utf8)
                }
                // A session needs a conversation to earn a row.
                let transcript = instance.home.appendingPathComponent(".claude/projects/e2e/\(id).jsonl")
                try? FileManager.default.createDirectory(at: transcript.deletingLastPathComponent(), withIntermediateDirectories: true)
                let line = #"{"type":"user","uuid":"u1","sessionId":"\#(id)","timestamp":"2026-10-10T10:00:00.000Z","message":{"role":"user","content":"Check the till."}}"#
                try? (line + "\n").write(to: transcript, atomically: true, encoding: .utf8)
                instance.sendHook(HookPayloads.sessionStart(sessionId: id, cwd: cwd)
                    .merging(["transcript_path": transcript.path]) { _, new in new }, entrypoint: "cli")
            }
            return wait(10) { (self.instance.sessions()?.sessions.count ?? 0) >= 2 && !self.app().isEmpty }
        }

        private func prepare(inbox: Int?) {
            try? FileManager.default.createDirectory(at: bin, withIntermediateDirectories: true)
            func script(_ name: String, _ text: String) {
                let url = bin.appendingPathComponent(name)
                try? ("#!/bin/sh\n" + text).write(to: url, atomically: true, encoding: .utf8)
                try? FileManager.default.setAttributes([.posixPermissions: 0o755], ofItemAtPath: url.path)
            }
            script("tmux", """
            here="$(dirname "$0")"
            printf '%s\\n' "$*" >> "$here/tmux-calls.txt"
            [ "$1" = "-u" ] && shift
            case "$1" in
              list-panes) cat "$here/panes.txt" 2>/dev/null ;;
              attach-session) printf '\\033[?2004h'; exec sleep 600 ;;
              has-session) exit 1 ;;
            esac
            """)
            script("claude", "[ \"$1\" = --help ] && exit\nprintf 'claude %s' \"$*\"; exec sleep 600\n")
            guard let inbox else { return }
            let rows = (0..<inbox).map { n in
                #"{"id":"q\#(n)","section":"needsYou","mark":"amber","title":"Question \#(n)?","project":"shop","account":"personal","count":1,"time":"2030-01-01T00:00:00Z","maybeAnswered":false,"directorUnseen":false}"#
            }.joined(separator: ",")
            let payload = #"{"headline":"\#(inbox) need you","needsYou":\#(inbox),"broken":0,"cantCheck":false,"heartbeat":"2030-01-01T00:00:00Z","rows":[\#(rows)]}"#
            try? payload.write(to: instance.home.appendingPathComponent(".lampboard/test-inbox.json"), atomically: true, encoding: .utf8)
        }

        /// Started again on the same home: by the updater, as its mark says, or by the person.
        func relaunch(afterUpdate: Bool) -> Bool {
            _ = wait(3) { !self.instance.isRunning }
            let defaults = UserDefaults(suiteName: domain)
            if afterUpdate { defaults?.set(Date(), forKey: "app.updateAt") } else { defaults?.removeObject(forKey: "app.updateAt") }
            defaults?.synchronize()
            guard instance.startAgain() else { return false }
            return wait(10) { !self.app().isEmpty }
        }

        func end() {
            for (_, sleeper) in sleepers where sleeper.isRunning { sleeper.terminate() }
            for view in live() { if let pid = view["pid"] as? Int, pid > 1 { kill(pid_t(pid), SIGKILL) } }
            instance.stop()
        }

        // MARK: Asking

        func hub() -> [String: Any] {
            let body = instance.raw(method: "GET", path: AppConfig.hubPath).body
            return (try? JSONSerialization.jsonObject(with: Data(body.utf8)) as? [String: Any]) ?? [:]
        }

        func app() -> [String: Any] { hub()["app"] as? [String: Any] ?? [:] }

        func live() -> [[String: Any]] {
            let body = instance.raw(method: "GET", path: AppConfig.livePath).body
            return (try? JSONSerialization.jsonObject(with: Data(body.utf8)) as? [String: Any])?["views"] as? [[String: Any]] ?? []
        }

        func menus() -> [(title: String, items: [[String: Any]])] {
            (app()["menus"] as? [[String: Any]] ?? []).map { ($0["title"] as? String ?? "", $0["items"] as? [[String: Any]] ?? []) }
        }

        func entry(_ menus: [(title: String, items: [[String: Any]])], _ menu: String, _ title: String) -> [String: Any]? {
            menus.first { $0.title == menu }?.items.first { $0["title"] as? String == title }
        }

        func tmuxCalls() -> String { (try? String(contentsOf: bin.appendingPathComponent("tmux-calls.txt"), encoding: .utf8)) ?? "" }

        func attaches() -> Int { tmuxCalls().split(separator: "\n").filter { $0.contains("attach-session") }.count }

        func sleeperRuns(_ id: String) -> Bool { sleepers[id]?.isRunning == true }

        // MARK: Doing

        func post(_ wish: [String: Any]) -> Int {
            let body = (try? JSONSerialization.data(withJSONObject: wish)).map { String(decoding: $0, as: UTF8.self) } ?? "{}"
            return instance.raw(method: "POST", path: AppConfig.hubFilesPath, body: body).status
        }

        func wish(_ wish: [String: Any]) -> Int { post(["app": wish]) }

        /// The session in tmux, at the Hub's centre.
        func openTmux() -> Bool {
            _ = instance.raw(method: "POST", path: AppConfig.hubOpenPath, body: #"{"session":"\#(tmuxed)"}"#)
            return wait(16) { self.hub()["centre"] as? String == "terminal" } && wait(4) { self.attaches() >= 1 }
        }

        /// A session asks for a permission.
        func ask() {
            instance.sendHook(HookPayloads.userPromptSubmit(sessionId: read, cwd: "/tmp/lbapp-e2e/blog"), entrypoint: "cli")
            instance.sendHook(HookPayloads.notification(sessionId: read, cwd: "/tmp/lbapp-e2e/blog", kind: "permission_prompt"), entrypoint: "cli")
        }

        // MARK: What macOS says

        var pid: Int { instance.processIdentifier }

        /// The process in front, as macOS tells the app (`NSWorkspace`).
        func frontmost() -> Int? { app()["frontmostPid"] as? Int }

        func putFinderInFront() -> Int? {
            _ = command("/usr/bin/open", ["-a", "Finder"])
            var front: Int?
            _ = wait(5) { front = self.frontmost(); return front != nil && front != self.pid }
            Thread.sleep(forTimeInterval: 0.5)
            front = frontmost()
            return front == pid ? nil : front
        }

        private func command(_ path: String, _ arguments: [String]) -> String {
            let process = Process(), pipe = Pipe()
            process.executableURL = URL(fileURLWithPath: path)
            process.arguments = arguments
            process.standardOutput = pipe
            process.standardError = FileHandle.nullDevice
            guard (try? process.run()) != nil else { return "" }
            let data = pipe.fileHandleForReading.readDataToEndOfFile()
            process.waitUntilExit()
            return String(decoding: data, as: UTF8.self)
        }

        func wait(_ seconds: TimeInterval = 6, _ condition: () -> Bool) -> Bool { instance.waitUntil(timeout: seconds, condition) }
    }
}
