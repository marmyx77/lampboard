import AppKit
import Foundation
import LampBoardCore
import TestKit

/// The conversation opened from an item (D199, D201): the item over it, the way back,
/// and what counts as the person's word there. With real key presses, so on an
/// instance that comes in front: never a quiet one.
enum InboxTalkE2ESuite {

    static let talk = "d1e2f3a4-3333-4aaa-8bbb-000000000003"

    static func suite(binaryURL: URL, port: UInt16) -> TestSuite {
        let app = AppUnderTest(binaryURL: binaryURL, port: port)
        app.headless = false
        app.extraArguments = ["--presence", "accessory"]
        let machine = InboxMachine(app)
        let domain = "com.lampboard.app.test.\(app.home.lastPathComponent)"
        let bin = app.home.appendingPathComponent(".local/bin"), folder = "/tmp/lbtalk-e2e/shop"
        var sleeper: Process?
        var started = false

        app.beforeLaunch = { home in
            try? FileManager.default.createDirectory(at: bin, withIntermediateDirectories: true)
            try? FileManager.default.createDirectory(atPath: folder, withIntermediateDirectories: true)
            let tmux = """
            #!/bin/sh
            here="$(dirname "$0")"
            printf '%s\\n' "$*" >> "$here/tmux-calls.txt"
            [ "$1" = "-u" ] && shift
            case "$1" in
              list-panes) cat "$here/panes.txt" 2>/dev/null ;;
              attach-session) echo $$ > "$here/attach.pid"; printf '\\033[?2004h'; stty raw -echo 2>/dev/null; exec dd bs=1 of="$here/typed.txt" 2>/dev/null ;;
              has-session) exit 1 ;;
              display-message) t="$4"; t="${t#=}"; printf '%s:0.0\\n' "${t%:}" ;;
            esac
            """
            try? tmux.write(to: bin.appendingPathComponent("tmux"), atomically: true, encoding: .utf8)
            try? FileManager.default.setAttributes([.posixPermissions: 0o755], ofItemAtPath: bin.appendingPathComponent("tmux").path)
            let process = Process()
            process.executableURL = URL(fileURLWithPath: "/bin/sleep")
            process.arguments = ["600"]
            try? process.run()
            sleeper = process
            try? "\(process.processIdentifier)\tshop\t0\t0\n".write(to: bin.appendingPathComponent("panes.txt"), atomically: true, encoding: .utf8)
            app.writeTranscript(sessionId: talk, cwd: folder, title: "Director")
            app.writeLiveSession(sessionId: talk, cwd: folder, entrypoint: "cli", pid: process.processIdentifier)
            machine.routes = ["shop": ItemRoute(.live, name: "director", session: talk, folder: folder)]
            machine.targets = ["shop": [InboxFixture.director]]
            machine.add(InboxFixture.item("cover", .question, "shop", "Covers: which of the two?", "A or B.") { $0.options = InboxFixture.options([("a", "The first", "")]) })
            let data = try? JSONSerialization.data(withJSONObject: machine.payload)
            try? data?.write(to: home.appendingPathComponent(".lampboard/test-inbox.json"))
        }

        func report() -> [String: Any] { machine.report() }
        func ready() -> Bool {
            if app.isRunning { return true }
            // Started once: one that is gone is a failure to say, not to start again.
            guard !started else { return false }
            started = true
            let defaults = UserDefaults(suiteName: domain)
            defaults?.removePersistentDomain(forName: domain)
            defaults?.set(true, forKey: "terminal.sessions")
            defaults?.synchronize()
            guard (try? app.start()) != nil else { return false }
            app.sendHook(HookPayloads.sessionStart(sessionId: talk, cwd: folder), entrypoint: "cli")
            // The conversation is opened in its terminal once its pane was looked for.
            func looked() -> Bool {
                let calls = (try? String(contentsOf: bin.appendingPathComponent("tmux-calls.txt"), encoding: .utf8)) ?? ""
                return calls.components(separatedBy: "list-panes").count > 2
            }
            return wait(10) { (app.sessions()?.sessions.count ?? 0) >= 1 } && wait(15, until: looked)
                && wait(10) { app.raw(method: "POST", path: AppConfig.hubOpenPath, body: #"{"session":"inbox"}"#).status == 204 }
                && wait(8) { report()["centre"] as? String == "inbox" }
        }
        func inbox() -> Bool {
            machine.wish(["backToInbox": true])
            _ = app.raw(method: "POST", path: AppConfig.hubOpenPath, body: #"{"session":"inbox"}"#)
            machine.wish(["app": ["hubKey": true]])
            return wait(8) { report()["centre"] as? String == "inbox" && (report()["app"] as? [String: Any])?["hubKey"] as? Bool == true }
        }
        func at(_ id: String) -> [String: Any]? {
            var found: AccessReader.Element?
            _ = wait(5) { found = AccessReader.element(id, pid: pid_t(app.processIdentifier)); return found != nil }
            return found.map { ["x": Double($0.middle.x), "y": Double($0.middle.y)] }
        }
        func drop(_ file: String, on id: String) -> Int { at(id).map { machine.wish(["dropAt": $0.merging(["files": [file]]) { a, _ in a }]) } ?? -1 }
        func click(_ id: String) -> Bool {
            var found: AccessReader.Element?
            _ = wait(5) { found = AccessReader.element(id, pid: pid_t(app.processIdentifier)); return found != nil }
            found.map(AccessReader.press)
            return found != nil
        }
        func hasKeys() -> Bool { (report()["app"] as? [String: Any])?["fieldHasKeys"] as? Bool == true }
        func attached() -> Int { machine.page["attached"] as? Int ?? -1 }
        func key(_ code: Int, _ characters: String) { machine.wish(["key": ["code": code, "characters": characters]]); Thread.sleep(forTimeInterval: 0.15) }
        func spoke() -> Int { machine.list("pressed").filter { $0 == "spoke cover" }.count }
        func typed() -> String { (try? String(contentsOf: bin.appendingPathComponent("typed.txt"), encoding: .utf8)) ?? "" }
        func inTerminal() -> Bool {
            machine.wish(["app": ["hubKey": true]])
            return wait(5) { (report()["app"] as? [String: Any])?["hubKey"] as? Bool == true && machine.wish(["terminalKeys": true]) == 204 }
        }

        return TestSuite("The Inbox's conversation", [

            TestCase("Open conversation: the item over it, a line of theirs told once, and Back to Inbox is the item") { a in
                guard ready() else { return a.fail("no instance") }
                machine.press(["choose": "test/cover"])
                a.expectEqual(machine.text("conversation"), "Open conversation")
                a.expectEqual(machine.press(["press": "open"]), 204)
                a.expect(wait(8) { report()["centre"] as? String == "terminal" }, "\(report()["centre"] ?? "-")")
                a.expectEqual(report()["fromItem"] as? String, "test/cover")
                guard inTerminal() else { return a.fail("the terminal never had the keys") }
                key(0, "a")
                key(1, "s")
                a.expectEqual(spoke(), 0, "not before the line leaves")
                key(36, "\r")
                a.expect(wait(4) { spoke() == 1 }, "\(machine.list("pressed"))")
                a.expect(wait(4) { typed().contains("as") }, "the keys went to the terminal: \(typed())")
                // The machine keeps it as their word, with no way of its own.
                machine.receive()
                a.expect(wait(4) { machine.list("thread").contains { $0.contains(ItemMessage.spokeText) } }, "\(machine.list("thread"))")
                machine.resolve("cover", "The first.")
                machine.wish(["backToInbox": true])
                a.expect(wait(8) { report()["centre"] as? String == "inbox" }, "back")
                a.expectEqual(machine.text("chosen"), "test/cover")
                a.expect(machine.list("boxes").first?.hasPrefix("Done at") == true, "\(machine.list("boxes"))")
            },

            TestCase("a Return alone, a paste, a drop and a text put there by something else are not told") { a in
                guard ready() else { return a.fail("no instance") }
                machine.add(InboxFixture.item("cover2", .question, "shop", "Covers again?", "A or B.") { $0.options = InboxFixture.options([("a", "The first", "")]) })
                machine.say()
                machine.press(["view": "todo"])
                a.expect(wait(4) { machine.list("list").contains("test/cover2") }, "\(machine.list("list"))")
                machine.press(["choose": "test/cover2"])
                machine.press(["press": "open"])
                a.expect(wait(8) { report()["centre"] as? String == "terminal" }, "\(report()["centre"] ?? "-")")
                guard inTerminal() else { return a.fail("the terminal never had the keys") }
                let told = machine.list("pressed").filter { $0.hasPrefix("spoke") }.count
                key(36, "\r")
                machine.wish(["drop": ["text": "put here"]])
                key(1, "s")
                key(36, "\r")
                Thread.sleep(forTimeInterval: 1)
                a.expectEqual(machine.list("pressed").filter { $0.hasPrefix("spoke") }.count, told, "\(machine.list("pressed"))")
                key(1, "s")
                key(36, "\r")
                a.expect(wait(4) { machine.list("pressed").last == "spoke cover2" }, "the next line is theirs: \(machine.list("pressed"))")
                // The same conversation opened from the column is not the item's.
                machine.wish(["backToInbox": true])
                a.expect(wait(8) { report()["centre"] as? String == "inbox" }, "back")
                _ = app.raw(method: "POST", path: AppConfig.hubOpenPath, body: #"{"session":"\#(talk)"}"#)
                a.expect(wait(8) { report()["centre"] as? String == "terminal" }, "\(report()["centre"] ?? "-")")
                a.expect(report()["fromItem"] is NSNull, "no item over it")
                guard inTerminal() else { return a.fail("the terminal never had the keys") }
                let now = machine.list("pressed").count
                key(1, "s")
                key(36, "\r")
                Thread.sleep(forTimeInterval: 1)
                a.expectEqual(machine.list("pressed").count, now, "nothing is said of it")
            },

            TestCase("a line typed into an attach that ended is not told: nothing reached its agent") { a in
                guard ready() else { return a.fail("no instance") }
                machine.add(InboxFixture.item("cover3", .question, "shop", "And now?", "A or B.") { $0.options = InboxFixture.options([("a", "The first", "")]) })
                machine.say()
                guard inbox() else { return a.fail("the Inbox never had the keys") }
                machine.press(["view": "todo"])
                a.expect(wait(4) { machine.list("list").contains("test/cover3") }, "\(machine.list("list"))")
                machine.press(["choose": "test/cover3"])
                machine.press(["press": "open"])
                a.expect(wait(8) { report()["centre"] as? String == "terminal" }, "\(report()["centre"] ?? "-")")
                guard inTerminal() else { return a.fail("the terminal never had the keys") }
                let pid = (try? String(contentsOf: bin.appendingPathComponent("attach.pid"), encoding: .utf8)).flatMap { Int32($0.trimmingCharacters(in: .whitespacesAndNewlines)) }
                guard let pid else { return a.fail("no attach") }
                kill(pid, SIGKILL)
                Thread.sleep(forTimeInterval: 1)
                let told = machine.list("pressed").count
                key(1, "s")
                key(36, "\r")
                Thread.sleep(forTimeInterval: 1)
                a.expectEqual(machine.list("pressed").count, told, "\(machine.list("pressed"))")
            },

            TestCase("the keys as they are pressed: j and k, a number, r, Esc, o; none while something is written") { a in
                guard ready() else { return a.fail("no instance") }
                machine.reset()
                for name in ["one", "two", "three"] {
                    machine.add(InboxFixture.item(name, .question, "shop", "Question \(name)?", "A or B.") { $0.options = InboxFixture.options([("a", "The first", ""), ("b", "The second", "")]) })
                }
                machine.say()
                guard inbox() else { return a.fail("the Inbox never had the keys") }
                machine.press(["view": "todo"])
                a.expect(wait(4) { machine.list("list").count == 3 }, "\(machine.list("list"))")
                machine.press(["choose": machine.list("list")[0]])
                key(38, "j")
                a.expect(wait(3) { machine.text("chosen") == machine.list("list")[1] }, machine.text("chosen"))
                key(40, "k")
                a.expect(wait(3) { machine.text("chosen") == machine.list("list")[0] }, machine.text("chosen"))
                key(19, "2")
                a.expect(wait(3) { machine.list("boxes").first?.hasPrefix("Sending to director in") == true }, "\(machine.list("boxes"))")
                machine.press(["press": "cancel"])
                key(15, "r")
                a.expect(wait(3) { hasKeys() }, "r takes the keys to the field")
                key(38, "j")
                a.expect(wait(3) { machine.text("draft") == "j" }, "written, not moved: \(machine.text("draft"))")
                key(53, "\u{1B}")
                a.expect(wait(3) { !hasKeys() }, "Esc gives them back")
                key(38, "j")
                a.expect(wait(3) { machine.text("chosen") == machine.list("list")[1] }, machine.text("chosen"))
                key(31, "o")
                a.expect(wait(8) { report()["centre"] as? String == "terminal" }, "o opens its conversation")
                _ = inbox()
            },

            TestCase("a picture pasted with ⌘V, dropped on the page and on a slot; the open panel asks for one, or for several") { a in
                guard ready() else { return a.fail("no instance") }
                machine.reset()
                machine.add(InboxFixture.item("shots", .onlyYou, "shop", "Send two screenshots", "One visit.") { $0.slots = ["The reasons", "The stats"] })
                machine.say()
                guard inbox() else { return a.fail("the Inbox never had the keys") }
                a.expect(wait(4) { machine.list("list") == ["test/shots"] }, "\(machine.list("list"))")
                machine.press(["choose": "test/shots"])
                let picture = "/tmp/lbtalk-e2e/picture.png"
                let png = Data(base64Encoded: "iVBORw0KGgoAAAANSUhEUgAAAAEAAAABCAYAAAAfFcSJAAAADUlEQVR42mNk+M9QDwADhgGAWjR9awAAAABJRU5ErkJggg==") ?? Data()
                try? png.write(to: URL(fileURLWithPath: picture))
                let board = NSPasteboard.general
                let kept = board.pasteboardItems?.map { item in
                    item.types.reduce(into: NSPasteboardItem()) { copy, type in if let data = item.data(forType: type) { copy.setData(data, forType: type) } }
                } ?? []
                defer { board.clearContents(); board.writeObjects(kept) }
                board.clearContents()
                board.setData(png, forType: .png)
                machine.wish(["key": ["code": 9, "characters": "v", "command": true]])
                a.expect(wait(4) { attached() == 1 }, "pasted with no field open: \(attached())")
                key(15, "r")
                a.expect(wait(3) { hasKeys() }, "the field has the keys")
                machine.wish(["key": ["code": 9, "characters": "v", "command": true]])
                a.expect(wait(4) { attached() == 2 }, "pasted in the field: \(attached())")
                key(53, "\u{1B}")
                a.expectEqual(drop(picture, on: "hub.inbox.item.title"), 204)
                a.expect(wait(4) { attached() == 3 }, "let go on the page: \(attached())")
                a.expectEqual(drop(picture, on: "hub.inbox.slot.1"), 204)
                a.expect(wait(4) { machine.list("slots") == ["- The reasons", "+ The stats"] }, "the slot it was let go on, and only that: \(machine.list("slots"))")
                a.expectEqual(attached(), 3, "and not the page's")
                machine.press(["choosing": true])
                defer { machine.press(["choosing": false]) }
                a.expect(click("hub.inbox.slot.0"), "pressed")
                a.expect(wait(5) { (report()["choosing"] as? [String: Any])?["several"] as? Bool == false }, "a slot asks for one")
                machine.wish(["cancelChoosing": true])
                a.expect(wait(4) { report()["choosing"] is NSNull }, "cancelled")
                a.expect(click("hub.inbox.attach"), "pressed")
                a.expect(wait(5) { (report()["choosing"] as? [String: Any])?["several"] as? Bool == true }, "the message asks for several")
                machine.wish(["cancelChoosing": true])
                a.expect(wait(4) { report()["choosing"] is NSNull }, "cancelled")
                a.expectEqual(attached(), 3, "cancelling changes nothing")
            },

            TestCase("VoiceOver meets a page in the order it is read: who, what, what is asked, the buttons, the field, where it goes") { a in
                guard ready() else { return a.fail("no instance") }
                machine.reset()
                machine.add(InboxFixture.item("one", .question, "shop", "Which host?", "Two are free.") {
                    $0.options = InboxFixture.options([("a", "The first", "Cheaper"), ("b", "The second", "")])
                    $0.ifNothing = "Nothing moves."
                })
                machine.say()
                guard inbox() else { return a.fail("the Inbox never had the keys") }
                machine.press(["choose": "test/one"])
                guard AccessReader.allowed else { return a.fail("this machine lets nothing read accessibility: the order was not looked at") }
                var heard: [String] = []
                _ = wait(6) {
                    heard = AccessReader.elements(pid: pid_t(app.processIdentifier), inside: "hub.inbox.page").map { "\($0.role) \($0.id): \($0.says)" }
                    return heard.contains { $0.contains("hub.inbox.send") }
                }
                // The page's own words, not the row's excerpt of them in the list (A-A26, an excerpt on the row).
                func at(_ words: String) -> Int {
                    heard.firstIndex { $0.contains(words) && (words.hasPrefix("hub.") || !$0.contains("hub.inbox.row")) } ?? -1
                }
                let order = ["hub.inbox.tab.todo", "hub.inbox.lead", "hub.inbox.row.test/one", "hub.inbox.keys", "hub.inbox.item.who", "hub.inbox.session", "hub.inbox.item.title", "Two are free.", "Nothing moves.", "The first, Cheaper", "The second", "hub.inbox.close",
                             "Write to director…", "hub.inbox.attach", "hub.inbox.send", "hub.inbox.goes"].map(at)
                a.expect(!order.contains(-1) && order == order.sorted(), "\(order) in \(heard)")
            },

            TestCase("the project's name in the item's header opens the project's page") { a in
                guard ready() else { return a.fail("no instance") }
                machine.reset()
                machine.add(InboxFixture.item("named", .question, "shop", "Which name?", "Two are free.") {
                    $0.options = InboxFixture.options([("a", "The first", "")])
                })
                machine.say()
                guard inbox() else { return a.fail("the Inbox never had the keys") }
                machine.press(["choose": "test/named"])
                guard AccessReader.allowed else { return a.fail("this machine lets nothing read accessibility: the header was not pressed") }
                a.expect(click("hub.inbox.item.project"), "the project's name is a button")
                func page() -> String? { (report()["teams"] as? [String: Any])?["page"] as? String }
                a.expect(wait(6) { page() == "project:" + folder }, "\(page() ?? "-")")
            },

            TestCase("closing the instance leaves nothing behind") { a in
                app.stop()
                sleeper?.terminate()
                UserDefaults(suiteName: domain)?.removePersistentDomain(forName: domain)
                try? FileManager.default.removeItem(atPath: "/tmp/lbtalk-e2e")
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
