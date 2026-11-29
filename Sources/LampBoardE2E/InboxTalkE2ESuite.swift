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
              attach-session) printf '\\033[?2004h'; stty raw -echo 2>/dev/null; exec dd bs=1 of="$here/typed.txt" 2>/dev/null ;;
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
            let defaults = UserDefaults(suiteName: domain)
            defaults?.removePersistentDomain(forName: domain)
            defaults?.set(true, forKey: "terminal.sessions")
            defaults?.synchronize()
            guard (try? app.start()) != nil else { return false }
            app.sendHook(HookPayloads.sessionStart(sessionId: talk, cwd: folder), entrypoint: "cli")
            return wait(10) { (app.sessions()?.sessions.count ?? 0) >= 1 }
                && wait(10) { app.raw(method: "POST", path: AppConfig.hubOpenPath, body: #"{"session":"inbox"}"#).status == 204 }
                && wait(8) { report()["centre"] as? String == "inbox" }
        }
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
