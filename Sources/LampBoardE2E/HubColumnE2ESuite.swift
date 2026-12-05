import Foundation
import LampBoardCore
import TestKit

/// The Hub's column says what the panel's rows say. Redrawn to a mock (2.5.1), it had
/// lost every mark that depends on a condition, the cards, the modifiers and a hidden
/// project's light, and no test went red. On an instance of its own, asked of the views
/// drawn and clicked with the app's own events.
enum HubColumnE2ESuite {

    static func suite(binaryURL: URL, port: UInt16) -> TestSuite {
        let app = AppUnderTest(binaryURL: binaryURL, port: port)
        // It clicks with events of the app's own, so it comes in front: never a quiet instance.
        app.extraArguments = ["--presence", "accessory"]
        app.headless = false
        // Its log is what a failure is read by.
        app.extraEnvironment["LAMPBOARD_DEBUG"] = "1"
        // Outside the fake home's temporary folder, where conversations are not listed, as the Hub's own suite does.
        let base = "/tmp/lbcolumn-e2e-\(app.home.lastPathComponent)"
        let domain = "com.lampboard.app.test.\(app.home.lastPathComponent)"
        func folder(_ name: String) -> String { base + "/" + name }
        func id(_ n: Int) -> String { "5555555\(n)-4444-4444-8444-444444444444" }
        let projects: [String] = ["alpha", "alpha", "bravo", "charlie", "delta", "echo", "golf", "rested"]
        var sleepers: [Process] = []
        /// The page a click on a heading of the panel opened, with the Hub never opened before.
        var opened: String?

        let bin = app.home.appendingPathComponent(".local/bin", isDirectory: true)
        func tmuxCalls() -> String {
            (try? String(contentsOf: bin.appendingPathComponent("tmux-calls.txt"), encoding: .utf8)) ?? ""
        }

        app.beforeLaunch = { _ in
            try? FileManager.default.createDirectory(at: bin, withIntermediateDirectories: true)
            let tmux = """
            #!/bin/sh
            here="$(dirname "$0")"
            printf '%s\\n' "$*" >> "$here/tmux-calls.txt"
            [ "$1" = "-u" ] && shift
            case "$1" in
              list-panes) cat "$here/panes.txt" 2>/dev/null ;;
              attach-session) printf '\\033[?2004h'; stty raw -echo 2>/dev/null; exec cat ;;
              has-session) exit 1 ;;
              display-message) t="$4"; t="${t#=}"; printf '%s:0.0\\n' "${t%:}" ;;
            esac
            """
            try? tmux.write(to: bin.appendingPathComponent("tmux"), atomically: true, encoding: .utf8)
            try? FileManager.default.setAttributes([.posixPermissions: 0o755], ofItemAtPath: bin.appendingPathComponent("tmux").path)
            for (n, name) in projects.enumerated() {
                try? FileManager.default.createDirectory(atPath: folder(name), withIntermediateDirectories: true)
                let sleeper = Process()
                sleeper.executableURL = URL(fileURLWithPath: "/bin/sleep")
                sleeper.arguments = ["600"]
                try? sleeper.run()
                sleepers.append(sleeper)
                // Alpha's second conversation runs in tmux.
                if n == 1 { try? "\(sleeper.processIdentifier)\talphas\t0\t0\n".write(to: bin.appendingPathComponent("panes.txt"), atomically: true, encoding: .utf8) }
                app.writeTranscript(sessionId: id(n + 1), cwd: folder(name), title: "Talk \(n + 1)")
                app.writeLiveSession(sessionId: id(n + 1), cwd: folder(name), entrypoint: "cli", pid: sleeper.processIdentifier)
            }
            // Bravo's last reply wrote the prompt cache for an hour.
            let warm = TranscriptLocator.candidateURL(sessionId: id(3), cwd: folder("bravo"), home: app.home)
            let stamp = ISO8601DateFormatter().string(from: Date())
            let reply = #"{"type":"assistant","uuid":"a1","sessionId":"\#(id(3))","timestamp":"\#(stamp)","message":{"role":"assistant","model":"claude-opus-5-5","content":[{"type":"text","text":"Done."}],"usage":{"input_tokens":12,"cache_creation_input_tokens":4000,"cache_read_input_tokens":150000,"output_tokens":30,"cache_creation":{"ephemeral_1h_input_tokens":4000,"ephemeral_5m_input_tokens":0}}}}"# + "\n"
            let before = (try? String(contentsOf: warm, encoding: .utf8)) ?? ""
            try? (before + reply).write(to: warm, atomically: true, encoding: .utf8)
            // At rest since yesterday: its transcript's own time.
            let rested = TranscriptLocator.candidateURL(sessionId: id(8), cwd: folder("rested"), home: app.home)
            let then = ISO8601DateFormatter().string(from: Date().addingTimeInterval(-20 * 3_600))
            let line = #"{"type":"user","uuid":"u1","sessionId":"\#(id(8))","timestamp":"\#(then)","message":{"role":"user","content":"Hello"}}"# + "\n"
            let text = (try? String(contentsOf: rested, encoding: .utf8)) ?? ""
            try? (text + line).write(to: rested, atomically: true, encoding: .utf8)
            try? FileManager.default.setAttributes([.modificationDate: Date().addingTimeInterval(-20 * 3_600)], ofItemAtPath: rested.path)
        }

        func ready() -> Bool {
            if app.isRunning { return true }
            let defaults = UserDefaults(suiteName: domain)
            defaults?.removePersistentDomain(forName: domain)
            defaults?.set(true, forKey: "terminal.sessions")
            defaults?.set([folder("delta")], forKey: "panel.hiddenWorkspaces")
            defaults?.set([folder("charlie")], forKey: "panel.calmBlink")
            defaults?.set([folder("echo")], forKey: "notify.mutedWorkspaces")
            defaults?.set(id(6), forKey: "focus.session")
            defaults?.synchronize()
            guard (try? app.start()) != nil else { return false }
            func say(_ payload: [String: Any]) { _ = app.sendHook(payload, entrypoint: "cli") }
            for n in [1, 3, 4, 5, 6, 7] { say(HookPayloads.userPromptSubmit(sessionId: id(n), cwd: folder(projects[n - 1]))) }
            // Alpha: two answers unread, and green over a conversation that still works.
            say(HookPayloads.stop(sessionId: id(1), cwd: folder("alpha")))
            say(HookPayloads.preToolUse(sessionId: id(1), cwd: folder("alpha")))
            say(HookPayloads.stop(sessionId: id(1), cwd: folder("alpha")))
            say(HookPayloads.userPromptSubmit(sessionId: id(2), cwd: folder("alpha")))
            for n in [3, 4, 5] { say(HookPayloads.notification(sessionId: id(n), cwd: folder(projects[n - 1]), kind: "permission_prompt")) }
            say(HookPayloads.subagentStart(sessionId: id(6), cwd: folder("echo"), agentId: "helper-1"))
            say(HookPayloads.stop(sessionId: id(7), cwd: folder("golf")))
            // Two sessions wrote one file.
            for n in [3, 7] {
                let wrote = #"{"v":1,"kind":"tool","session":"\#(id(n))","id":"toolu_col_\#(n)","tool":"Edit","detail":"\#(base)/shared/routes.ts","phase":"start"}"#
                _ = app.raw(method: "POST", path: AppConfig.modPath, body: wrote)
            }
            // The tool's event is a sign of life: bravo waits again.
            say(HookPayloads.notification(sessionId: id(3), cwd: folder("bravo"), kind: "permission_prompt"))
            // The Hub never opened yet: a click on a heading of the panel opens it on that project.
            _ = wish(["panelSummon": true])
            _ = wait(8) { ((report()["panel"] as? [String: Any])?["drawn"] as? [String] ?? []).contains { $0.hasPrefix("golf\n") } }
            _ = wish(["panelClick": ["on": "golf\n", "keys": [], "clicks": 1] as [String: Any]])
            opened = wait(6) { report()["open"] as? Bool == true && page() != nil } ? page() : nil
            return wait(10) { app.raw(method: "POST", path: AppConfig.hubOpenPath, body: #"{"session":"inbox"}"#).status == 204 }
        }

        func wish(_ object: [String: Any]) -> Int {
            let body = (try? JSONSerialization.data(withJSONObject: object)).map { String(decoding: $0, as: UTF8.self) } ?? "{}"
            return app.raw(method: "POST", path: AppConfig.hubFilesPath, body: body).status
        }

        func report() -> [String: Any] {
            let body = app.raw(method: "GET", path: AppConfig.hubPath).body
            return (try? JSONSerialization.jsonObject(with: Data(body.utf8)) as? [String: Any]) ?? [:]
        }

        func log() -> String {
            let text = (try? String(contentsOf: app.home.appendingPathComponent(".lampboard/debug.log"), encoding: .utf8)) ?? "no log"
            return text.split(separator: "\n").filter { $0.contains("test ") || $0.contains("column:") }.suffix(6).joined(separator: " / ")
        }
        func drawn() -> [String] { report()["tooltips"] as? [String] ?? [] }
        func page() -> String? { (report()["teams"] as? [String: Any])?["page"] as? String }
        func selected() -> String? { report()["selected"] as? String }
        func click(_ on: String, keys: [String] = [], clicks: Int = 1) { _ = wish(["click": ["on": on, "keys": keys, "clicks": clicks] as [String: Any]]) }

        return TestSuite("E2E · the Hub's column", [

            TestCase("the marks that hold are drawn, each saying what it is") { a in
                guard ready() else { return a.fail("the instance did not come up") }
                a.expectEqual(opened ?? "-", "project:" + folder("golf"), "the panel's heading opens the Hub on its page")
                a.expect(wait(10) { drawn().contains("lamp:awaiting:blinks") }, "\(drawn())")
                let seen = drawn()
                a.expect(seen.contains { $0.hasPrefix("lamp:awaiting") && !$0.contains("blinks") }, "«Don't blink» holds its lamp still: \(seen)")
                a.expect(seen.contains("fact:ready:1") && !seen.contains("fact:working:2"), "green over yellow on its heading: \(seen)")
                a.expect(seen.contains("lamp:working"), "and the one that works on its own line, folded or not: \(seen)")
                a.expect(seen.contains("2 answers since you last looked"), "unread: \(seen)")
                a.expect(seen.contains("1 sub-agents at work"), "its sub-agents: \(seen)")
                a.expect(seen.contains { $0.hasPrefix("In focus") }, "the focus: \(seen)")
                a.expect(seen.contains("Alerts are off for this project."), "muted: \(seen)")
                a.expect(seen.contains { $0.hasPrefix("The prompt cache stays warm 60") || $0.hasPrefix("The prompt cache stays warm 59") }, "the cache's minutes: \(seen)")
                a.expect(seen.contains { $0.hasPrefix("Two sessions on the same file: routes.ts") }, "a file two sessions wrote: \(seen)")
                let golf = (report()["projectRows"] as? [[String: Any]])?.first { $0["name"] as? String == "golf" }
                a.expect((golf?["children"] as? [[String: Any]])?.first?["name"] as? String == "Talk 7", "a project is named as its page is, its conversation under it: \(golf ?? [:])")
                a.expect(seen.contains { $0.hasPrefix("ring:") }, "the context's ring: \(seen)")
                a.expect(seen.contains { $0.hasPrefix("Talk 7 | ") }, "a line's card: \(seen)")
                a.expect(seen.contains { $0.hasPrefix("golf\n") && $0.contains("1 live: 1 ready") }, "a heading's card is the project's: \(seen)")
            },

            TestCase("Hide: a hidden project stays in the closed zone «Hidden» below «No session» while it asks; opened, it is there; Show brings it back") { a in
                guard ready() else { return a.fail("no instance") }
                func delta() -> [String: Any]? {
                    let rows = (report()["hiddenRows"] as? [[String: Any]] ?? []) + (report()["projectRows"] as? [[String: Any]] ?? [])
                    return rows.first { $0["name"] as? String == "delta" }
                }
                a.expect(wait(8) { drawn().contains("zone:Hidden · 1 waiting") }, "the header's count: \(drawn().filter { $0.lowercased().contains("hid") })")
                a.expect(drawn().contains("hidden:awaiting"), "its lamp, as it asks")
                a.expect(drawn().contains { $0.hasPrefix("Hidden projects: delta") && $0.contains("One of them") }, "\(drawn())")
                a.expect(!drawn().contains { $0.hasPrefix("delta\n") }, "closed by default: no heading of its own")
                a.expectEqual(delta()?["hidden"] as? Bool, true, "it waits, and stays hidden: \(delta() ?? [:])")
                a.expect((delta()?["menu"] as? [String] ?? []).contains("Show") && !(delta()?["menu"] as? [String] ?? []).contains("Hide"), "its menu offers Show: \(delta()?["menu"] ?? "-")")
                click("Hidden projects: delta")
                a.expect(wait(5) { drawn().contains { $0.hasPrefix("delta\n") } }, "opened, its heading: \(drawn())")
                // Show, from the menu bar's Project on its page, as from the heading's menu.
                _ = wish(["projectPage": ["root": folder("delta")]])
                a.expect(wait(5) { page() == "project:" + folder("delta") }, "its page: \(page() ?? "-")")
                a.expectEqual(wish(["app": ["choose": ["Project", "Show"]]]), 204)
                a.expect(wait(5) { delta()?["hidden"] == nil && delta()?["lamp"] as? String == "awaiting" }, "back in the main part: \(delta() ?? [:])")
                func stored() -> [String] { UserDefaults(suiteName: domain)?.stringArray(forKey: "panel.hiddenWorkspaces") ?? [] }
                a.expect(wait(3) { !stored().contains(folder("delta")) }, "and so it is stored for this Mac: \(stored())")
                a.expect(!drawn().contains { $0.hasPrefix("zone:Hidden") }, "no zone when nothing is hidden")
                // Hidden again from the same menu: stored, and back in the zone.
                a.expectEqual(wish(["app": ["choose": ["Project", "Hide"]]]), 204)
                a.expect(wait(5) { delta()?["hidden"] as? Bool == true }, "hidden again: \(delta() ?? [:])")
                a.expect(wait(3) { stored().contains(folder("delta")) }, "stored: \(stored())")
                _ = app.raw(method: "POST", path: AppConfig.hubOpenPath, body: #"{"session":"inbox"}"#)
            },

            TestCase("a silent project is its heading, with the ring; opened, its slim line; no Resting line in the Hub") { a in
                guard ready() else { return a.fail("no instance") }
                func rested() -> [String: Any]? { (report()["projectRows"] as? [[String: Any]])?.first { $0["name"] as? String == "rested" } }
                a.expect(wait(8) { drawn().contains { $0.hasPrefix("rested\n") } && drawn().contains("fact:silent:1") }, "\(drawn())")
                a.expectEqual((rested()?["children"] as? [Any])?.count, 0, "folded, no line")
                a.expect(!drawn().contains { $0.hasPrefix("Resting") }, "\(drawn())")
                click("rested\n")
                _ = wait(3) { page() == "project:" + folder("rested") }
                _ = wish(["openProject": ["root": folder("rested")]])
                a.expect(wait(5) { (rested()?["children"] as? [Any])?.count == 1 && !drawn().contains("fact:silent:1") }, "\(rested() ?? [:])")
                a.expect(drawn().contains("Fold the silent ones"), "and a chevron to fold it")
            },

            TestCase("a project with no session is in «No session», folded and remembered; it moves up with a session and back when it ends") { a in
                guard ready() else { return a.fail("no instance") }
                func row() -> [String: Any]? { (report()["projectRows"] as? [[String: Any]])?.first { $0["name"] as? String == "empty" } }
                try? FileManager.default.createDirectory(atPath: folder("empty"), withIntermediateDirectories: true)
                a.expectEqual(wish(["addProject": ["path": folder("empty")]]), 204)
                a.expect(wait(5) { row()?["none"] as? Bool == true }, "\(row() ?? [:])")
                a.expect(!drawn().contains { $0.hasPrefix("empty\n") }, "folded")
                click("Projects where no session runs")
                a.expect(wait(5) { drawn().contains { $0.hasPrefix("empty\n") && $0.contains("No session running") } }, "\(drawn())")
                click("empty\n")
                a.expect(wait(5) { page() == "project:" + folder("empty") }, "\(page() ?? "-"): \(log())")
                let sleeper = Process()
                sleeper.executableURL = URL(fileURLWithPath: "/bin/sleep")
                sleeper.arguments = ["600"]
                try? sleeper.run()
                sleepers.append(sleeper)
                app.writeLiveSession(sessionId: id(9), cwd: folder("empty"), entrypoint: "cli", pid: sleeper.processIdentifier)
                app.writeTranscript(sessionId: id(9), cwd: folder("empty"), title: "Talk 9")
                _ = app.sendHook(HookPayloads.userPromptSubmit(sessionId: id(9), cwd: folder("empty")), entrypoint: "cli")
                a.expect(wait(6) { row()?["none"] == nil && (row()?["children"] as? [Any])?.count == 1 }, "moved up: \(row() ?? [:])")
                sleeper.terminate()
                _ = app.sendHook(HookPayloads.sessionEnd(sessionId: id(9), cwd: folder("empty")), entrypoint: "cli")
                a.expect(wait(6) { row()?["none"] as? Bool == true }, "and back: \(row() ?? [:])")
                a.expect(drawn().contains { $0.hasPrefix("empty\n") }, "the list is still open")
            },

            TestCase("row 44: of two kept projects of one name, the one whose folder went away is drawn nowhere") { a in
                guard ready() else { return a.fail("no instance") }
                func rows() -> [[String: Any]] { (report()["projectRows"] as? [[String: Any]])?.filter { $0["name"] as? String == "invoices" } ?? [] }
                let kept = folder("invoices"), taken = folder("work/invoices/invoices")
                for path in [kept, taken] {
                    try? FileManager.default.createDirectory(atPath: path, withIntermediateDirectories: true)
                    a.expectEqual(wish(["addProject": ["path": path]]), 204)
                }
                a.expect(wait(5) { rows().count == 2 }, "both kept: \(rows())")
                try? FileManager.default.removeItem(atPath: folder("work"))
                // A list that changed is asked again at once: the next project kept makes the column ask.
                try? FileManager.default.createDirectory(atPath: folder("invoices-2"), withIntermediateDirectories: true)
                a.expectEqual(wish(["addProject": ["path": folder("invoices-2")]]), 204)
                a.expect(wait(8) { rows().count == 1 }, "once: \(rows()): \(log())")
                a.expectEqual(rows().first?["key"] as? String, Workspace(path: kept).key)
            },

            TestCase("a project made in the Hub is a heading at once with no session, the field finds it by name, and its result opens it") { a in
                guard ready() else { return a.fail("no instance") }
                let root = folder("libri-da-leggere")
                func row() -> [String: Any]? { (report()["projectRows"] as? [[String: Any]])?.first { $0["name"] as? String == "libri-da-leggere" } }
                // «Start empty»: no team, nothing running in it.
                a.expectEqual(wish(["createProject": ["name": "Libri da leggere", "parent": base]]), 204)
                a.expect(wait(8) { row()?["standing"] as? Bool == true }, "\(row() ?? [:]): \(log())")
                a.expect(row()?["none"] as? Bool != true, "not folded under «No session»")
                a.expect(wait(5) { drawn().contains { $0.hasPrefix("libri-da-leggere\n") } }, "drawn as a heading: \(drawn())")
                _ = wish(["ask": ["text": "libri"]])
                func entries() -> [String] { report()["askEntries"] as? [String] ?? [] }
                a.expect(wait(5) { entries().contains("libri-da-leggere") }, "\(entries())")
                _ = wish(["ask": ["text": "libri", "choose": "project::" + root]])
                a.expect(wait(5) { page() == "project:" + root }, "\(page() ?? "-"): \(log())")
            },

            // Here and not in «the Hub»: a key reaches only an app that can come in front, and this suite's
            // instance is an accessory; in a quiet one the Escape was never delivered, whatever the app did.
            TestCase("item 63: Escape closes the field's list, though the keys are not in the field") { a in
                guard ready() else { return a.fail("no instance") }
                a.expectEqual(wish(["ask": ["text": "escape-sixty-three"]]), 204)
                a.expect(wait(4) { !(report()["askEntries"] as? [String] ?? []).isEmpty }, "listed: \(report()["askEntries"] ?? "")")
                a.expectEqual(wish(["key": ["code": 53, "characters": "\u{1b}"] as [String: Any]]), 204)
                a.expect(wait(4) { report()["askEntries"] as? [String] == [] }, "closed by Escape: \(report()["askEntries"] ?? "")")
            },

            // A message (a conversation not taken up) closes the bar; its OK gives the keys back to the
            // field without a new focus, and what is typed next must open the list again.
            TestCase("item 109: typed into the field after a message's OK, the list comes back") { a in
                guard ready() else { return a.fail("no instance") }
                func entries() -> [String] { report()["askEntries"] as? [String] ?? [] }
                _ = wish(["ask": ["text": "golf"]])
                a.expect(wait(5) { !entries().isEmpty }, "listed: \(entries())")
                a.expectEqual(wish(["clickAsk": true]), 204, "the field is there to click")
                a.expectEqual(wish(["ask": ["clear": true, "text": ""] as [String: Any]]), 204)
                a.expect(wait(4) { entries().isEmpty }, "closed, as the message leaves it: \(entries())")
                a.expectEqual(wish(["key": ["code": 7, "characters": "x"] as [String: Any]]), 204)
                a.expect(wait(5) { !entries().isEmpty }, "typed into the field, listed again: \(entries()) \(log())")
            },

            TestCase("item 63: a click on the field keeps the search's list; a click on the column closes it") { a in
                guard ready() else { return a.fail("no instance") }
                func entries() -> [String] { report()["askEntries"] as? [String] ?? [] }
                _ = wish(["ask": ["text": "golf"]])
                a.expect(wait(5) { !entries().isEmpty }, "listed: \(entries())")
                a.expectEqual(wish(["clickAsk": true]), 204, "the field is there to click")
                a.expect(!wait(1.5) { entries().isEmpty }, "a click in the field leaves the list: \(entries()) \(log())")
                click("golf\n")
                a.expect(wait(5) { entries().isEmpty }, "a click on the column closes it: \(entries()) \(log())")
                // Again, with golf's page already at the centre: nothing moves there, the click alone closes it.
                _ = wait(3) { page() == "project:" + folder("golf") }
                _ = wish(["ask": ["text": "golf"]])
                a.expect(wait(5) { !entries().isEmpty }, "listed again: \(entries())")
                click("golf\n")
                a.expect(wait(5) { entries().isEmpty }, "a click that moves nothing at the centre closes it too: \(entries()) \(log())")
            },

            TestCase("a project of two conversations, dragged onto another, takes its place, and the order is stored") { a in
                guard ready() else { return a.fail("no instance") }
                func order() -> [String] { (report()["projectRows"] as? [[String: Any]] ?? []).filter { $0["none"] == nil }.compactMap { $0["name"] as? String } }
                let before = order()
                // The order projects are first seen in is nobody's: whichever end alpha is not at.
                guard let from = before.firstIndex(of: "alpha"), let target = from == before.count - 1 ? before.first : before.last else { return a.fail("\(before)") }
                a.expectEqual(wish(["dragProject": ["project": "alpha", "onto": target + "\n"]]), 204)
                var wanted = before
                let to = before.firstIndex(of: target) ?? 0
                wanted.remove(at: from)
                wanted.insert("alpha", at: to)
                a.expect(wait(5) { order() == wanted }, "\(before) → \(order()): \(log())")
                let stored = UserDefaults(suiteName: domain)?.stringArray(forKey: "panel.rowOrder") ?? []
                a.expectEqual(stored.filter { wanted.map(folder).contains($0) }, wanted.map(folder), "\(stored)")
            },

            TestCase("the gestures: the page on a click, the session on two, ⌘ in the Hub, ⌥ unread, Return, and no click that does nothing") { a in
                guard ready() else { return a.fail("no instance") }
                click("bravo\n")
                a.expect(wait(5) { page() == "project:" + folder("bravo") }, "\(page() ?? "-") after \(report()["columnClick"] ?? "-"): \(log())")
                // The click gave the window the keys: «Search or ask…» must not have taken them.
                let shell = report()["app"] as? [String: Any] ?? [:]
                a.expectEqual(shell["hubKey"] as? Bool, true, "the Hub has the keys")
                a.expectEqual(shell["fieldHasKeys"] as? Bool, false, "and no field took them by itself")
                _ = wish(["show": true])
                a.expect(!wait(1.5) { page() != "project:" + folder("bravo") }, "opened again, the Hub is where it was: \(page() ?? "-")")
                click("golf\n", keys: ["option"])
                a.expect(wait(5) { report()["columnClick"] as? String == "golf peek" }, "\(report()["columnClick"] ?? "-")")
                a.expect(drawn().contains("lamp:ready"), "peeked at, it is still green")
                click("golf\n", keys: ["command"])
                a.expect(wait(5) { selected() == id(7) }, "\(selected() ?? "-")")
                _ = wish(["teamPage": "newProject"])
                a.expect(wait(4) { page() == "newProject" }, "the form is over it")
                click("golf\n", keys: ["command"])
                a.expect(wait(5) { page() == nil }, "the same session chosen again: the form goes")
                click("charlie\n")
                a.expect(wait(5) { page() == "project:" + folder("charlie") }, "\(page() ?? "-")")
                _ = wish(["return": true])
                a.expect(wait(5) { selected() == id(4) }, "Return opens its most urgent: \(selected() ?? "-")")
                click("alpha\n", clicks: 2)
                a.expect(wait(5) { selected() == id(1) }, "two clicks, its most urgent: \(selected() ?? "-")")
                a.expect(wait(5) { !drawn().contains("2 answers since you last looked") }, "opened, it is read")
            },

            TestCase("the panel reads the same way: headings with their mark, whoever speaks under them, the rest folded; never past the screen") { a in
                guard ready() else { return a.fail("no instance") }
                _ = wish(["panelSummon": true])
                func panel() -> [String: Any] { report()["panel"] as? [String: Any] ?? [:] }
                func seen() -> [String] { panel()["drawn"] as? [String] ?? [] }
                a.expect(wait(6) { seen().contains { $0.hasPrefix("bravo\n") } }, "\(seen())")
                let all = seen()
                a.expect(all.contains { $0.hasPrefix("alpha\n") } && all.contains("fact:working:1"), "a heading with its mark: \(all)")
                a.expect(!all.contains { $0.hasPrefix("fact:team") }, "the team's mark is the Hub's")
                for talk in ["Talk 2", "Talk 3", "Talk 6"] { a.expect(all.contains { $0.hasPrefix(talk + " | ") }, "\(talk) speaks: its row is there: \(all)") }
                a.expect(all.contains("In focus: the other sessions' notifications wait until you take it off"), "the focus is on its conversation")
                a.expect(all.contains { $0.hasPrefix("Two sessions on the same file") }, "and the conflict")
                a.expect(!all.contains { $0.hasPrefix("empty\n") }, "no project with no session here")
                let height = panel()["height"] as? Double ?? 0, wanted = panel()["wanted"] as? Double ?? 0, ceiling = panel()["ceiling"] as? Double ?? 0
                a.expectEqual(height, min(wanted, ceiling), "as tall as what it draws, never past the screen")
            },

            TestCase("the panel's headings: the page on a click, with the Hub; two, the session; dragged, one order with the Hub's") { a in
                guard ready() else { return a.fail("no instance") }
                func panelClick(_ on: String, keys: [String] = [], clicks: Int = 1) { _ = wish(["panelClick": ["on": on, "keys": keys, "clicks": clicks] as [String: Any]]) }
                panelClick("charlie\n")
                a.expect(wait(5) { page() == "project:" + folder("charlie") }, "\(page() ?? "-"): \(report()["columnClick"] ?? "-")")
                panelClick("bravo\n", keys: ["command"])
                a.expect(wait(5) { report()["columnClick"] as? String == "bravo panel openInHub" && selected() == id(3) }, "\(report()["columnClick"] ?? "-")")
                panelClick("echo\n", clicks: 2)
                a.expect(wait(5) { report()["columnClick"] as? String == "echo panel open" }, "\(report()["columnClick"] ?? "-")")
                panelClick("echo\n", keys: ["option"])
                a.expect(wait(5) { report()["columnClick"] as? String == "echo panel peek" }, "\(report()["columnClick"] ?? "-")")
                func order() -> [String] { (report()["projectRows"] as? [[String: Any]] ?? []).filter { $0["none"] == nil }.compactMap { $0["name"] as? String } }
                let before = order().filter { $0 != "rested" }
                guard let first = before.first, let last = before.last else { return a.fail("\(before)") }
                _ = wish(["panelDrag": ["on": first + "\n", "onto": last + "\n"]])
                a.expect(wait(5) { order().filter { $0 != "rested" } == Array(before.dropFirst()) + [first] }, "\(before) → \(order())")
                // Moved in the Hub, the panel's headings are the same and are not drawn again: a handle
                // that kept the list of when it was drawn would put it where it would have gone then.
                for _ in 0..<2 {
                    let now = order().filter { $0 != "rested" }
                    guard now.count > 3 else { return a.fail("\(now)") }
                    _ = wish(["dragProject": ["project": now[now.count - 1], "onto": now[1] + "\n"]])
                    a.expect(wait(5) { order().filter { $0 != "rested" } != now }, "the Hub's drag: \(now) → \(order())")
                    let moved = order().filter { $0 != "rested" }
                    _ = wish(["panelDrag": ["on": moved[0] + "\n", "onto": moved[moved.count - 1] + "\n"]])
                    let wanted = Array(moved.dropFirst()) + [moved[0]]
                    a.expect(wait(5) { order().filter { $0 != "rested" } == wanted }, "\(moved) → \(order()), not \(wanted): \(log())")
                }
            },

            TestCase("the projects fold, and the label lights up while one asks") { a in
                guard ready() else { return a.fail("no instance") }
                click("Click to fold the projects")
                a.expect(wait(5) { drawn().contains("folded:awaiting") }, "\(drawn())")
                a.expect(!drawn().contains { $0.hasPrefix("bravo\n") }, "no rows")
                click("Click to list the projects")
                a.expect(wait(5) { drawn().contains { $0.hasPrefix("bravo\n") } }, "\(drawn())")
            },

            TestCase("a line that did not change is not drawn again, and its menu still says what holds now") { a in
                guard ready() else { return a.fail("no instance") }
                let panes = bin.appendingPathComponent("panes.txt")
                let before = (try? String(contentsOf: panes, encoding: .utf8)) ?? ""
                func menu(_ at: String, _ name: String = "Talk 6") -> [String] {
                    // Opened again until it is read: a window just brought in front may miss the first click.
                    _ = wait(12) {
                        _ = wish(["menuOn": ["on": name + " | ", "where": at]])
                        return wait(2) { !(report()["menuOn"] as? [String] ?? []).isEmpty }
                    }
                    return report()["menuOn"] as? [String] ?? []
                }
                for at in ["hub", "panel"] {
                    let said = menu(at)
                    a.expect(said.contains("Show in its terminal"), "\(at): \(said) \(drawn().filter { $0.hasPrefix("Talk") }) / \(((report()["panel"] as? [String: Any])?["drawn"] as? [String] ?? []).filter { $0.hasPrefix("Talk") }) \(log())")
                }
                // A silent one, whose line says nothing that moves by itself.
                let still = menu("hub", "Talk 8")
                a.expect(still.contains("Show in its terminal"), "the silent one: \(still) \(drawn().filter { $0.hasPrefix("Talk") })")
                // What changes it draws it again.
                for n in 1...2 { app.sendHook(HookPayloads.subagentStart(sessionId: id(6), cwd: folder("echo"), agentId: "line-\(n)"), entrypoint: "cli") }
                a.expect(wait(5) { drawn().contains("3 sub-agents at work") }, "the Hub's line: \(drawn())")
                // It is found in tmux: nothing of its line says so.
                try? (before + "\(sleepers[5].processIdentifier)\techos\t0\t0\n\(sleepers[7].processIdentifier)\trests\t0\t0\n").write(to: panes, atomically: true, encoding: .utf8)
                defer { try? before.write(to: panes, atomically: true, encoding: .utf8) }
                a.expect(wait(14) { (report()["targets"] as? [String: String])?[id(6)] == "tmux::echos:0.0" && (report()["targets"] as? [String: String])?[id(8)] == "tmux::rests:0.0" }, "\(report()["targets"] ?? "")")
                // Any hook draws the column.
                app.sendHook(HookPayloads.subagentStart(sessionId: id(2), cwd: folder("alpha"), agentId: "other"), entrypoint: "cli")
                a.expect(wait(5) { drawn().filter { $0 == "1 sub-agents at work" }.count == 1 }, "the column was drawn: \(drawn())")
                for at in ["hub", "panel"] {
                    let said = menu(at)
                    a.expect(!said.isEmpty && !said.contains("Show in its terminal"), "\(at): \(said) \(report()["targets"] ?? "")")
                }
                let moved = menu("hub", "Talk 8")
                a.expect(!moved.isEmpty && !moved.contains("Show in its terminal"), "the silent one, its menu after: \(moved)")
            },

            TestCase("End session… on a conversation's line is the one everywhere: its tmux session closes, the same words; nothing reachable says so") { a in
                guard ready() else { return a.fail("no instance") }
                func alerts() -> [String] { report()["alerts"] as? [String] ?? [] }
                a.expect(wait(14) { (report()["targets"] as? [String: String])?[id(2)] == "tmux::alphas:0.0" }, "\(report()["targets"] ?? "")")
                _ = wish(["endLine": ["id": id(2), "answer": false] as [String: Any]])
                let asked = alerts().last ?? ""
                a.expect(asked.hasPrefix("End “Talk 2”?") && asked.contains("its tmux session “alphas” closes with it"), asked)
                a.expect(asked.contains("The conversation is kept") && asked.hasSuffix("| End session"), asked)
                a.expect(!tmuxCalls().contains("kill-session"), "Cancel ends nothing")
                _ = wish(["endLine": ["id": id(2), "answer": true] as [String: Any]])
                a.expect(wait(6) { tmuxCalls().contains("kill-session -t =alphas") }, "its tmux session closes: \(tmuxCalls().suffix(300))")
                a.expect(wait(6) { !(app.sessions()?.sessions.contains { $0.id == id(2) } ?? true) }, "its row goes")
                a.expectEqual(app.runCommand(["remote", "add", "node"]).status, 0, "the machine configured")
                defer { app.runCommand(["remote", "remove", "node"]) }
                // One on another machine LampBoard has no terminal into: said as it is, not as Codex's.
                app.sendHook(HookPayloads.userPromptSubmit(sessionId: id(9), cwd: "/srv/far"), entrypoint: "cli", host: "node")
                a.expect(wait(8) { app.sessions()?.sessions.contains { $0.id == id(9) } ?? false }, "its row")
                _ = wish(["endLine": ["id": id(9), "answer": true] as [String: Any]])
                a.expect(wait(4) { alerts().last?.hasPrefix("Nothing to end here") == true && alerts().last?.contains("Codex") == false }, "\(alerts())")
            },

            TestCase("Remove on a project with an agent at work names it and says «Stop and remove»; its session stops and the project is in no section after (rows 74–75)") { a in
                guard ready() else { return a.fail("no instance") }
                func alerts() -> [String] { report()["alerts"] as? [String] ?? [] }
                func listed() -> Bool {
                    ((report()["projectRows"] as? [[String: Any]]) ?? []).contains { $0["name"] as? String == "golf" }
                        || drawn().contains { $0.hasPrefix("golf\n") }
                }
                // Golf's conversation runs in tmux, as prova-notte's did.
                let panes = bin.appendingPathComponent("panes.txt")
                let before = (try? String(contentsOf: panes, encoding: .utf8)) ?? ""
                try? (before + "\(sleepers[6].processIdentifier)\tgolfs\t0\t0\n").write(to: panes, atomically: true, encoding: .utf8)
                defer { try? before.write(to: panes, atomically: true, encoding: .utf8) }
                a.expect(wait(14) { (report()["targets"] as? [String: String])?[id(7)] == "tmux::golfs:0.0" }, "\(report()["targets"] ?? "")")
                app.sendHook(HookPayloads.userPromptSubmit(sessionId: id(7), cwd: folder("golf")), entrypoint: "cli")
                a.expect(wait(8) { listed() && app.sessions()?.sessions.first { $0.id == id(7) }?.status == "working" }, "golf works, in the column first")
                _ = wish(["projectPage": ["root": folder("golf")]])
                a.expect(wait(4) { page() == "project:" + folder("golf") }, "its page is open: \(page() ?? "-")")
                _ = wish(["removeProject": ["root": folder("golf"), "answer": false] as [String: Any]])
                let asked = alerts().last ?? ""
                a.expect(asked.hasPrefix("Remove “golf” from Projects? | Talk 7 is working now: it stops."), asked)
                a.expect(asked.contains("its conversations stop") && !asked.contains("Its conversations go on"), asked)
                a.expect(asked.contains("Its folder stays: nothing in it is deleted.") && asked.hasSuffix("| Stop and remove"), asked)
                a.expect(!tmuxCalls().contains("kill-session -t =golfs") && listed(), "Cancel stops nothing and removes nothing")
                _ = wish(["removeProject": ["root": folder("golf"), "answer": true] as [String: Any]])
                a.expect(wait(8) { tmuxCalls().contains("kill-session -t =golfs") }, "its tmux session closes, with nothing more asked: \(tmuxCalls().suffix(300))")
                a.expect(wait(4) { page() != "project:" + folder("golf") && selected() == "inbox" }, "its page leaves for the Inbox: \(page() ?? "-") \(selected() ?? "-")")
                a.expect(wait(8) { !(app.sessions()?.sessions.contains { $0.id == id(7) } ?? true) }, "its row goes")
                a.expect(wait(6) { !listed() }, "in no section of the column: \(report()["projectRows"] ?? "")")
                Thread.sleep(forTimeInterval: 4)
                a.expect(!listed(), "and it does not come back: \(report()["projectRows"] ?? "")")
                a.expect(FileManager.default.fileExists(atPath: folder("golf")), "the folder stays")
                a.expect(((report()["projectRows"] as? [[String: Any]]) ?? []).contains { $0["name"] as? String == "bravo" }, "another project stays")
            },

            TestCase("the last sessions to die without a word leave no row, not for twelve hours") { a in
                guard ready() else { return a.fail("no instance") }
                func local() -> Set<String> { Set(app.sessions()?.sessions.map(\.id) ?? []).intersection((1...8).map { id($0) }) }
                a.expect(!local().isEmpty, "some are there")
                // Every one of them, at once: the reader then lists nobody.
                sleepers.forEach { $0.terminate(); $0.waitUntilExit() }
                a.expect(wait(15) { local().isEmpty }, "\(local())")
            },

            TestCase("closing the instance leaves nothing behind") { a in
                app.stop()
                sleepers.forEach { $0.terminate() }
                UserDefaults(suiteName: domain)?.removePersistentDomain(forName: domain)
                try? FileManager.default.removeItem(atPath: base)
                a.expect(!app.isRunning, "stopped")
            },
        ])
    }

    private static func wait(_ seconds: TimeInterval, until condition: () -> Bool) -> Bool {
        let deadline = Date().addingTimeInterval(seconds)
        while Date() < deadline {
            if condition() { return true }
            Thread.sleep(forTimeInterval: 0.2)
        }
        return condition()
    }
}
