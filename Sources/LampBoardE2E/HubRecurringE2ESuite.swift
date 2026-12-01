import Foundation
import LampBoardCore
import TestKit

/// Recurring work in the Hub (parity mock 6), on an instance of its own under a
/// fake home whose machine «test» is a file. What the real `lampd` does with each
/// question is `RoutineLinkSuite`'s.
enum HubRecurringE2ESuite {

    static func id(_ n: Int) -> String { "routine-00000000-0000-4000-8000-" + String(format: "%012d", n) }

    static func routine(_ n: Int, _ title: String, project: String = "docs-site", role: String? = "docs", cron: String? = "0 9 * * 1", state: RoutineWire.State = .active) -> RoutineWire {
        RoutineWire(id: id(n), project: project, title: title, text: "Do it.", role: role, state: state,
                    triggers: cron.map { [RoutineTriggerWire(id: id(n).replacingOccurrences(of: "routine", with: "trigger"), cron: $0, zone: "Europe/Rome")] } ?? [])
    }

    static func payload(can: [String] = ["list", "history", "create", "reschedule", "pause", "resume", "archive", "restore", "run", "edit", "back", "key", "test", "live", "trust", "offer",
                              "pauseAll", "resumeAll", "clock", "run.once", "create.way"], _ routines: [RoutineWire]? = nil, calls: String? = nil, carries: Bool = false) -> Any {
        let all = routines ?? [routine(1, "Check every link"), routine(2, "Weekly sales note", project: "shop", role: "writer", cron: "0 17 * * 5"),
                               routine(3, "Read new papers", project: "research", role: "reading", cron: "0 7 * * 1-5", state: .paused)]
        var said = RoutinesWire(at: Date(), can: can, carries: carries, routines: all)
        said.calls = calls
        let text = MacNodeLink.encode(said) ?? "{}"
        let wire = (try? JSONSerialization.jsonObject(with: Data(text.utf8))) ?? [:]
        return ["wire": wire]
    }

    static func suite(binaryURL: URL, port: UInt16) -> TestSuite {
        let app = AppUnderTest(binaryURL: binaryURL, port: port)
        app.headless = false
        app.beforeLaunch = { _ in
            let folder = app.home.appendingPathComponent(".lampboard")
            try? FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
            if let data = try? JSONSerialization.data(withJSONObject: payload()) { try? data.write(to: folder.appendingPathComponent("test-routines.json")) }
        }

        func ready() -> Bool {
            if app.isRunning { return true }
            guard (try? app.start()) != nil else { return false }
            return wait(10) { app.raw(method: "POST", path: AppConfig.hubOpenPath, body: #"{"session":"inbox"}"#).status == 204 }
        }
        func wish(_ object: [String: Any]) -> Int {
            let data = (try? JSONSerialization.data(withJSONObject: ["recurring": object])) ?? Data()
            return app.raw(method: "POST", path: AppConfig.hubFilesPath, body: String(decoding: data, as: UTF8.self)).status
        }
        func hub() -> [String: Any] {
            let body = app.raw(method: "GET", path: AppConfig.hubPath).body
            return (try? JSONSerialization.jsonObject(with: Data(body.utf8)) as? [String: Any]) ?? [:]
        }
        func shown() -> [String: Any] { hub()["recurring"] as? [String: Any] ?? [:] }
        func rows() -> [String] { shown()["rows"] as? [String] ?? [] }
        func asked() -> [String] { shown()["asked"] as? [String] ?? [] }
        func page() -> String? { (hub()["teams"] as? [String: Any])?["page"] as? String }
        func said(_ words: String) -> Bool { wait(4) { shown()["toast"] as? String == words } }
        func again() { _ = wish(["payload": payload(), "offline": false, "look": [String: String](), "toast": false]) }

        return TestSuite("E2E · recurring work in the Hub", [

            TestCase("the list: each with its time, who does it and what it is; nothing said to run by itself while no timer looks") { a in
                guard ready() else { return a.fail("the instance did not come up") }
                a.expectEqual(wish(["page": "list"]), 204)
                a.expect(wait(6) { rows().count == 3 }, "\(shown())")
                a.expectEqual(page(), "recurring")
                a.expect(rows().first?.hasPrefix("docs-site | Check every link | Every Monday at 09:00 · docs | Mon ") == true, "\(rows())")
                a.expectEqual(rows().last, "research | Read new papers | Every weekday at 07:00 · reading | paused | Paused")
                a.expectEqual(shown()["notes"] as? [String], ["Nothing starts by itself yet | test keeps these times and no timer looks at them. Run now is kept and waits."])
            },
            TestCase("search, filters, no match; a machine that does not answer keeps its rows, faded, and is asked nothing") { a in
                guard ready() else { return a.fail("no instance") }
                _ = wish(["look": ["query": "sales"]])
                a.expect(wait(3) { rows().count == 1 }, "\(rows())")
                _ = wish(["look": ["filter": "paused"]])
                a.expect(wait(3) { rows().count == 1 && rows()[0].contains("Read new papers") }, "\(rows())")
                _ = wish(["look": ["query": "zzz"]])
                a.expect(wait(3) { rows().isEmpty && shown()["shape"] as? String == "list" }, "\(shown())")
                _ = wish(["look": [String: String](), "offline": true])
                a.expect(wait(3) { rows().count == 3 && rows().allSatisfy { $0.hasSuffix("| faded") } }, "\(rows())")
                let before = asked().count
                _ = wish(["all": true])
                a.expectEqual(asked().count, before, "nothing is asked of it")
                again()
            },
            TestCase("Pause all pauses the ones on; Resume all those alone, and the one paused before stays paused") { a in
                guard ready() else { return a.fail("no instance") }
                _ = wish(["page": "list", "all": true])
                a.expect(said("All paused. Runs going now finish."), "\(shown())")
                a.expect(wait(3) { rows().allSatisfy { $0.contains("| paused |") } }, "\(rows())")
                a.expectEqual(asked().last, "pauseAll test", "one question, and the machine remembers which")
                a.expectEqual(shown()["allPaused"] as? Bool, true)
                _ = wish(["all": true])
                a.expect(said("All resumed, the ones you had paused alone stay paused"), "\(shown())")
                a.expectEqual(rows().filter { $0.contains("| paused |") }.count, 1)
                again()
            },
            TestCase("Pause and its Undo, put away and its Undo: as it was, and on only if it was on") { a in
                guard ready() else { return a.fail("no instance") }
                _ = wish(["page": id(1), "routine": id(1), "press": "pause"])
                a.expect(said("Paused"), "\(shown())")
                _ = wish(["undo": true])
                a.expect(said("On again. What was missed is not made up."), "\(shown())")
                _ = wish(["routine": id(3), "press": "archive"])
                a.expect(said("\"Read new papers\" put away"), "\(shown())")
                a.expectEqual(rows().count, 2)
                _ = wish(["undo": true])
                a.expect(wait(4) { rows().count == 3 && rows().last?.contains("| paused |") == true }, "\(rows())")
                again()
            },
            TestCase("Run now is received, and said to wait; it is never called running") { a in
                guard ready() else { return a.fail("no instance") }
                _ = wish(["page": id(1), "routine": id(1), "askRun": true])
                _ = wish(["routine": id(1), "run": true])
                a.expect(said("Received. It waits: nothing carries it out yet."), "\(shown())")
                a.expect(rows().first?.hasSuffix("| Received, waiting") == true, "\(rows())")
                again()
            },
            TestCase("a refusal is said on the page with the machine's words; silence is said as silence, and nothing as done") { a in
                guard ready() else { return a.fail("no instance") }
                _ = wish(["page": id(3), "refuse": "0 7 * * 1-5 never comes", "routine": id(3), "press": "resume"])
                a.expect(wait(4) { shown()["refused"] as? String == "Not on | 0 7 * * 1-5 never comes" }, "\(shown())")
                a.expect(rows().last?.contains("| paused |") == true, "\(rows())")
                _ = wish(["silent": true, "toast": false, "routine": id(3), "press": "resume"])
                a.expect(wait(12) { (shown()["refused"] as? String)?.contains("test did not say whether it was done") == true }, "\(shown())")
                a.expect(shown()["toast"] is NSNull, "\(shown())")
                _ = wish(["silent": false])
                again()
            },
            TestCase("Edit: a date that never comes stops Save; another time is asked alone; one that fired meanwhile is a conflict, and Keep is not silent") { a in
                guard ready() else { return a.fail("no instance") }
                _ = wish(["page": id(1), "tab": "edit", "form": ["repeat": "own", "own": "0 9 30 2 *"]])
                a.expect(wait(3) { shown()["problems"] as? [String] == ["That date does not exist in the next 5 years."] }, "\(shown())")
                let before = asked().count
                _ = wish(["save": true])
                a.expectEqual(asked().count, before, "nothing is asked")
                _ = wish(["page": id(1), "tab": "edit", "form": ["at": "08:00"], "refuse": "it fired meanwhile: read it again", "save": true])
                a.expect(wait(4) { shown()["refused"] as? String == "Changed while you were editing | Nothing of yours is saved." }, "\(shown())")
                _ = wish(["save": true])
                a.expect(said("Saved"), "\(shown())")
                a.expectEqual(asked().last, "edit test \(id(1))", "words and time in one change")
                a.expect(rows().first?.contains("Every Monday at 08:00") == true, "\(rows())")
                again()
            },
            TestCase("the words of one are edited, and going back to a change is asked by its number") { a in
                guard ready() else { return a.fail("no instance") }
                _ = wish(["page": id(2), "tab": "edit", "form": ["name": "Weekly note", "text": "Ten lines."], "save": true])
                a.expect(said("Saved"), "\(shown())")
                a.expect(rows().contains { $0.contains("| Weekly note |") }, "\(rows())")
                _ = wish(["toast": false, "routine": id(2), "back": 1])
                a.expect(said("Restored as a new change"), "\(shown())")
                a.expectEqual(asked().contains("back test \(id(2))"), true)
                again()
            },
            TestCase("a new one is made on the machine, paused, and its page opens") { a in
                guard ready() else { return a.fail("no instance") }
                _ = wish(["page": "new"])
                a.expect(wait(3) { page() == "newRoutine" && shown()["cron"] as? String == "0 9 * * 1" }, "\(shown())")
                _ = wish(["form": ["name": "Spelling", "role": "docs", "text": "Read every page."]])
                _ = wish(["save": true])
                a.expect(said("Saved"), "\(shown())")
                a.expect(wait(4) { page()?.hasPrefix("routine:") == true }, page() ?? "no page")
                a.expect(rows().contains { $0.contains("| Spelling | Every Monday at 09:00 · docs | paused |") }, "\(rows())")
                again()
            },
            TestCase("Stop on a run going now: its task's Stop, done only when the machine says so; refused, in its words; a machine that does not stop is asked nothing") { a in
                guard ready() else { return a.fail("the instance did not come up") }
                var going = routine(1, "Check every link")
                going.live = RoutineRunWire(id: "run-1", state: .running, at: Date().addingTimeInterval(-60), item: "task-1")
                let stops = ["list", "history", "pause", "resume", "archive", "restore", "run", "edit", "stop"]
                // This machine's lampd does not stop runs: off, and nothing goes.
                _ = wish(["payload": payload(can: Array(stops.dropLast()), [going]), "offline": false, "toast": false, "page": id(1)])
                a.expect(wait(4) { shown()["live"] as? [String] == [id(1)] }, "\(shown())")
                _ = wish(["routine": id(1), "press": "stop"])
                Thread.sleep(forTimeInterval: 1)
                a.expect(shown()["toast"] is NSNull && shown()["refused"] is NSNull, "nothing asked: \(shown())")
                a.expectEqual(shown()["live"] as? [String], [id(1)], "still going")
                // Refused (not the person): the machine's words, and it still goes.
                _ = wish(["payload": payload(can: stops, [going])])
                Thread.sleep(forTimeInterval: 0.5) // the machine's new word reaches the page
                _ = wish(["refuse": "only the person stops a run", "routine": id(1), "press": "stop"])
                a.expect(wait(4) { (shown()["refused"] as? String) == "Not stopped | Only the person stops a run" }, "\(shown())")
                a.expectEqual(shown()["live"] as? [String], [id(1)])
                a.expectEqual(shown()["stopping"] as? [String], [])
                // Asked, not yet proven: said in its words, and it is not drawn as stopped.
                _ = wish(["stopAs": "stopping", "routine": id(1), "press": "stop"])
                a.expect(wait(4) { (shown()["toast"] as? String)?.hasPrefix("Asked task-1 to stop") == true }, "\(shown())")
                a.expectEqual(shown()["live"] as? [String], [id(1)])
                // Stopped: the toast of the mock, and the run is no longer going.
                _ = wish(["stopAs": "stopped", "toast": false, "routine": id(1), "press": "stop"])
                a.expect(said("Stopped"), "\(shown())")
                a.expect(wait(4) { shown()["live"] as? [String] == [] }, "\(shown())")
                again()
            },

            TestCase("five hundred routines, searched and scrolled through, hold the main thread for no longer than the Hub's own pages") { a in
                guard ready() else { return a.fail("no instance") }
                _ = wish(["page": "list", "payload": payload((1...500).map { routine($0, "Work \($0)", project: "p\($0 % 7)") })])
                a.expect(wait(6) { rows().count == 60 && shown()["more"] as? Int == 440 }, "\(rows().count)")
                let hold = app.raw(method: "POST", path: AppConfig.hubFilesPath, body: #"{"resetWatch":true}"#).status
                a.expectEqual(hold, 204)
                for n in 1...8 { _ = wish(["look": ["query": "work \(n)"]]) }
                _ = wish(["look": [String: String]()])
                let longest = hub()["mainLongestMs"] as? Int ?? 9999
                a.expect(longest < 300, "\(longest) ms")
                again()
            },
            TestCase("a call's address is whole, with who can reach it, only when its machine hears calls from outside; else only its machine can call it, and the Mac says so (R08)") { a in
                guard ready() else { return a.fail("no instance") }
                var hooked = routine(4, "Deploy on push", project: "shop", role: "writer", cron: nil)
                hooked.hook = RoutineHook(trigger: "trigger-4", address: "/r/abcd1234", trust: .nothing)
                func hooks() -> [String] { shown()["hooks"] as? [String] ?? [] }
                _ = wish(["payload": payload([hooked]), "offline": false])
                a.expect(wait(4) { hooks() == ["/r/abcd1234 | Only test itself can call it: calls from outside are off there (routineCalls in lampd's configuration). | Anything on its machine that has the address can start it"] }, "\(hooks())")
                _ = wish(["payload": payload([hooked], calls: "192.0.2.7:31010", carries: true), "offline": false])
                a.expect(wait(4) { hooks() == ["http://192.0.2.7:31010/r/abcd1234 | Heard on 192.0.2.7 only. | Anyone who can reach its machine and has the address can start it"] }, "\(hooks())")
                a.expect(wait(4) { (shown()["notes"] as? [String])?.contains { $0.contains("Run now is kept and waits") } == false }, "a machine that carries runs out does not say Run now waits: \(shown()["notes"] ?? "")")
                again()
            },
            TestCase("the routine clock is turned from the list, by the person: its words and its one button follow the machine; a picture of each (D300)") { a in
                guard ready() else { return a.fail("no instance") }
                func clocks() -> [String] { shown()["clocks"] as? [String] ?? [] }
                again()
                _ = wish(["page": "list", "size": [1280, 820]])
                a.expect(wait(4) { clocks() == ["test | off | The clock is off: test keeps these times and starts nothing by itself. | Turn the clock on"] }, "\(clocks())")
                a.expect(wish(["picture": "recurring-clock-off"]) == 204, "a picture")
                let before = asked().count
                _ = wish(["clock": true])
                a.expect(said("The clock is on: due times start by themselves"), "\(shown())")
                a.expectEqual(asked().count, before + 1)
                a.expectEqual(asked().last, "clock test")
                a.expect(wait(4) { clocks() == ["test | on | The clock is on: due times start by themselves on test. | Turn the clock off"] }, "\(clocks())")
                a.expect(wish(["picture": "recurring-clock-on"]) == 204, "a picture")
                for name in ["recurring-clock-off", "recurring-clock-on"] {
                    let from = app.home.appendingPathComponent(".lampboard/" + name)
                    if let folder = ProcessInfo.processInfo.environment["LAMPBOARD_E2E_OUT"] { try? FileManager.default.copyItem(at: from, to: URL(fileURLWithPath: folder + "/" + name + ".png")) }
                    a.expect(FileManager.default.fileExists(atPath: from.path), "\(name) drawn")
                }
                _ = wish(["clock": false])
                a.expect(wait(4) { clocks().first?.contains("| off |") == true }, "\(clocks())")
                again()
            },
            TestCase("the instance ends") { a in
                app.stop()
                a.expect(!app.isRunning, "it stopped")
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
