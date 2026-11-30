import Foundation
import LampBoardCore
import LampDKit
import TestKit

/// Put away, put off, taken back, given, by the real `lampd` and its file: no word is lost,
/// nothing is decided for the person, and each has its way back.
enum ArchiveCircuitSuite {

    typealias A = AnswerCourierSuite

    /// A home of the real lampd with a question of a conversation's, and that conversation's box.
    final class Desk {
        let lampd: RealLampD
        let box: A.FakeBox
        let home: A.Home

        init?(_ t: Assertions) {
            guard let lampd = RealLampD(t) else { return nil }
            let home = A.Home(root: lampd.home, paths: LampDPaths(home: lampd.home, stateDirectory: lampd.home + "/.local/state/lampd",
                                                                 configDirectory: lampd.home + "/.config/lampd", runtimeDirectory: lampd.home + "/run"))
            try? FileManager.default.createDirectory(atPath: home.sessions, withIntermediateDirectories: true)
            // A socket's path is short: a home's may not be.
            let socket = "/tmp/lb-arch-\(UUID().uuidString.prefix(8)).sock"
            guard let box = A.FakeBox(path: socket) else { t.fail("no fake box"); return nil }
            A.startSession(home, socket: socket)
            (self.lampd, self.box, self.home) = (lampd, box, home)
        }

        deinit {
            box.stop()
            try? FileManager.default.removeItem(atPath: box.path)
        }

        func ask(_ t: Assertions, _ id: String, _ title: String = "Keep the old checkout?", _ more: [String] = [], identity: String? = nil) {
            let out = lampd.run(["item", "new", "--kind", "question", "--project", "shop", "--title", title, "--session", A.session, "--id", id, "--identity", identity ?? id,
                                 "--option", "keep=Keep it", "--option", "drop=Drop it"] + more)
            t.expect(out.code == 0, out.err)
        }

        func item(_ words: String...) -> RealLampD.Out { lampd.run(["item"] + words) }
        func rows(_ view: String) -> [String] {
            let out = lampd.run(["item", "done", "--view", view])
            let json = (try? JSONSerialization.jsonObject(with: Data(out.out.utf8))) as? [String: Any]
            return (json?["rows"] as? [[String: Any]] ?? []).compactMap { $0["id"] as? String }
        }
        var inbox: [String: Any] { (try? JSONSerialization.jsonObject(with: Data(lampd.run(["inbox", "--json"]).out.utf8))) as? [String: Any] ?? [:] }
        var shown: [String] { (((inbox["rows"] as? [[String: Any]]) ?? []) + ((inbox["more"] as? [[String: Any]]) ?? [])).compactMap { $0["id"] as? String } }
        var todo: Int { let counts = inbox["counts"] as? [String: Int] ?? [:]; return (counts["decide"] ?? 0) + (counts["do"] ?? 0) + (counts["know"] ?? 0) }
        var told: [String] { box.received.compactMap { A.content($0) }.map { A.text($0.user) } }
    }

    static let suite = TestSuite("lampd: put away, taken back, and back again", [

        TestCase("Archived from a device: out of every list and the badge, still open, found in its place, back when it changes, and by hand") { t in
            guard let desk = Desk(t) else { return }
            desk.ask(t, "shop-q1")
            t.expectEqual(desk.todo, 1)
            let refused = desk.item("archive", "--item", "shop-q1")
            t.expect(refused.code != 0 && refused.err.contains("put away by the person"), refused.err)
            let agent = desk.lampd.run(["item", "archive", "--item", "shop-q1", "--device", "mac"], session: A.session)
            t.expect(agent.code != 0, "a conversation does not put away, whatever device it names")
            t.expectEqual(desk.todo, 1)
            let away = desk.item("archive", "--item", "shop-q1", "--device", "mac")
            t.expect(away.code == 0, away.err)
            t.expectEqual(desk.shown, [])
            t.expectEqual(desk.todo, 0)
            t.expectEqual(desk.rows("archived"), ["shop-q1"])
            t.expectEqual(desk.rows("done"), [], "not decided")
            t.expect(desk.item("show", "--item", "shop-q1").out.contains(#""open":true"#), "its agent reads it open")
            t.expect(desk.item("archive", "--item", "shop-q1", "--device", "mac").code != 0, "twice is refused in words")
            t.expectEqual(desk.told, [], "nobody is told: it is still asked")
            desk.ask(t, "shop-q2", "Keep the old checkout?", identity: "shop-q1")
            t.expectEqual(desk.todo, 0, "the same words again leave it where it is")
            desk.ask(t, "shop-q3", "Keep the old checkout until Friday?", identity: "shop-q1")
            t.expectEqual(desk.shown, ["shop-q1"])
            t.expectEqual(desk.rows("archived"), [])
            t.expect(desk.item("archive", "--item", "shop-q1", "--device", "phone").code == 0, "from the phone")
            t.expect(desk.item("restore", "--item", "shop-q1", "--device", "mac").code == 0, "and back from the Mac")
            t.expectEqual(desk.todo, 1)
            t.expect(desk.item("answer", "--item", "shop-q1", "--option", "keep@2", "--device", "mac").code == 0, "answered as ever")
        },

        TestCase("An answer from another device reaches its agent while it is put away here") { t in
            guard let desk = Desk(t) else { return }
            desk.ask(t, "shop-q1")
            _ = desk.item("archive", "--item", "shop-q1", "--device", "mac")
            t.expect(desk.item("answer", "--item", "shop-q1", "--option", "keep", "--device", "phone").code == 0, "answered")
            t.expectEqual(desk.box.settle(1).count, 1, "its agent has it")
            t.expect(desk.told.first?.contains("Keep it") == true, "\(desk.told)")
            t.expectEqual(desk.rows("archived"), [])
        },

        TestCase("Put off to a day that has passed is refused; to one to come, it is there") { t in
            guard let desk = Desk(t) else { return }
            desk.ask(t, "shop-q1")
            let past = desk.item("snooze", "--item", "shop-q1", "--until", "2020-01-01T09:00:00Z")
            t.expect(past.code != 0 && past.err.contains("that day has passed"), past.err)
            t.expectEqual(desk.todo, 1)
            t.expect(desk.item("snooze", "--item", "shop-q1", "--until", "+60m").code == 0, "put off")
            t.expectEqual(desk.todo, 0)
            desk.ask(t, "shop-q2", "Keep the old checkout until Friday?", identity: "shop-q1")
            t.expectEqual(desk.todo, 1, "changed, it is back before its time")
            // The Mac's own press, with the same rule.
            let action = RegistroAction(item: "shop-q1", verb: .snooze, until: Date().addingTimeInterval(-60))
            t.expectEqual((try? ItemDesk(paths: desk.home.paths).take(action, device: "mac", now: Date()))??.code, .past)
        },

        // theirs: server/src/__tests__/attention-close.test.ts › attention close, transfer and approval cancel (PAP-749 task 2b) › withdraws approvals and decisions through their own cancel, recording who and why
        TestCase("Withdrawn: its agent is told why, once; opened again, it is told that too; what cannot be withdrawn says what to do") { t in
            guard let desk = Desk(t) else { return }
            desk.ask(t, "shop-q1")
            let out = desk.item("withdraw", "--item", "shop-q1", "--device", "mac", "--text", "No longer needed")
            t.expect(out.code == 0, out.err)
            t.expectEqual(desk.box.settle(1).count, 1)
            t.expect(desk.told.first?.contains("withdrew") == true && desk.told.first?.contains("No longer needed") == true, "\(desk.told)")
            t.expectEqual(desk.todo, 0)
            t.expectEqual(desk.rows("done"), ["shop-q1"])
            let state = desk.home.store.state()["shop-q1"]
            t.expectEqual(state?.closed?.reason, .withdrawn)
            t.expectEqual(state?.answer, nil, "no yes and no no")
            let again = desk.item("withdraw", "--item", "shop-q1", "--device", "phone")
            t.expect(again.code != 0 && again.err.contains("closed by Mac first"), again.err)
            t.expect(desk.item("reopen", "--item", "shop-q1", "--device", "mac").code == 0, "opened again")
            t.expectEqual(desk.box.settle(2).count, 2)
            t.expect(desk.told.last?.contains("again after withdrawing it") == true, "\(desk.told)")
            t.expectEqual(desk.todo, 1)
            // An agent's own withdrawal is as it was.
            t.expect(desk.lampd.run(["item", "withdraw", "--item", "shop-q1"], session: A.session).code == 0, "an agent takes its own back")
            t.expectEqual(desk.home.store.state()["shop-q1"]?.closed?.reason, .superseded)
            desk.ask(t, "shop-sign", "Sign it?", ["--only-you-option", "keep"])
            let sign = desk.item("withdraw", "--item", "shop-sign", "--device", "mac")
            t.expect(sign.code != 0 && sign.err.contains("It needs your answer. Choose one above."), sign.err)
        },

        TestCase("With no conversation to tell, a withdrawal is kept for it, and nothing is said to have gone") { t in
            guard let desk = Desk(t) else { return }
            desk.ask(t, "shop-q1")
            A.endSession(desk.home)
            t.expect(desk.item("withdraw", "--item", "shop-q1", "--device", "mac", "--text", "Old").code == 0, "closed for the person")
            t.expectEqual(desk.box.received.count, 0)
            A.startSession(desk.home, socket: desk.box.path)
            AnswerCourier(paths: desk.home.paths).run(now: Date())
            t.expectEqual(desk.box.settle(1).count, 1, "told when it runs again")
            AnswerCourier(paths: desk.home.paths).run(now: Date())
            usleep(100_000)
            t.expectEqual(desk.box.received.count, 1, "and once")
        },

        // theirs: server/src/__tests__/attention-close.test.ts › attention close, transfer and approval cancel (PAP-749 task 2b) › does not claim work already routed by %s
        TestCase("Given from two devices at once: one has it, the other is told who") { t in
            guard let desk = Desk(t) else { return }
            desk.ask(t, "shop-q1")
            let paths = desk.home.paths, now = Date()
            let one = "shop#" + A.session
            func give(_ to: String, _ holder: String) -> ItemRefusal? {
                (try? ItemDesk(paths: paths).take(RegistroAction(item: "shop-q1", verb: .give, to: to, holder: holder), device: "mac", now: now)) ?? nil
            }
            t.expectEqual(give(one, "")?.code, nil)
            let late = give("shop#ffffffff-0000-4000-8000-000000000009", "")
            t.expectEqual(late?.code, .alreadyGiven)
            t.expect(late?.why.contains("first") == true && late?.why.contains("It stays there") == true, late?.why ?? "")
            t.expectEqual(give(one, "")?.code, nil, "the same gift again is the same gift")
        },

        TestCase("By when: an agent says it, the person's stands; a word that is no day is refused") { t in
            guard let desk = Desk(t) else { return }
            desk.ask(t, "shop-q1")
            t.expect(desk.lampd.run(["item", "decide-by", "--item", "shop-q1", "--by", "this_week", "--as", "events"], session: A.session).code == 0, "an agent's")
            t.expect(desk.item("decide-by", "--item", "shop-q1", "--by", "2026-12-04", "--device", "mac").code == 0, "the person's")
            // A device's name is the person's word: from an agent it is refused, and nothing is written (A-D07, PersonVerbs).
            let named = desk.lampd.run(["item", "decide-by", "--item", "shop-q1", "--by", "today", "--as", "events", "--device", "mac"], session: A.session)
            t.expect(named.code != 0 && named.err.contains("is the person's"), "an agent naming a device: \(named.err)")
            let triage = desk.home.store.state()["shop-q1"]?.triage ?? []
            t.expectEqual(triage.last?.by, "2026-12-04")
            t.expectEqual(triage.map(\.isPersons), [false, true], "a conversation never writes as a device, whatever device it names")
            let odd = desk.item("decide-by", "--item", "shop-q1", "--by", "tomorrow", "--device", "mac")
            t.expect(odd.code != 0 && odd.err.contains("by when is"), odd.err)
        },

        TestCase("Ninety days later the round puts it away by itself and its agent is told; kept, it stays") { t in
            guard let desk = Desk(t) else { return }
            desk.ask(t, "shop-q1")
            desk.ask(t, "shop-q2", "Another?")
            t.expect(desk.item("keep", "--item", "shop-q2", "--device", "mac").code == 0, "kept")
            let round = RegistroRound(paths: desk.home.paths)
            _ = try? round.run(now: Date().addingTimeInterval(89 * 86400))
            t.expectEqual(desk.rows("archived"), [])
            _ = try? round.run(now: Date().addingTimeInterval(91 * 86400))
            t.expectEqual(desk.rows("archived"), ["shop-q1"])
            t.expectEqual(desk.home.store.state()["shop-q1"]?.answer, nil)
            t.expect(desk.told.contains { $0.contains("Put away by itself") }, "\(desk.told)")
            t.expect(desk.item("restore", "--item", "shop-q1", "--device", "mac").code == 0, "and back")
        },

        // theirs: server/src/__tests__/issue-blocker-attention.test.ts › issue blocker attention › orders terminal blockers by the work they hold
        TestCase("Holds N tasks: the deferred tasks that wait on an item, said on its row, the heaviest first; none when they go on") { t in
            guard let desk = Desk(t) else { return }
            desk.ask(t, "shop-keys", "Payment keys are missing")
            desk.ask(t, "shop-logo", "New logo?")
            let spec = { (id: String) in TaskSpec(id: id, adapter: .claude, folder: "/work/shop", instructions: "Build it.") }
            let tasks = (0..<4).map { TaskRecord(id: "t\($0)", spec: spec("t\($0)"), origin: .person, status: .deferred, waitingOn: $0 < 3 ? ["shop-keys"] : ["shop-logo"], at: Date()) }
                + [TaskRecord(id: "t9", spec: spec("t9"), origin: .person, status: .done, waitingOn: ["shop-logo"], at: Date())]
            t.expect((try? TaskLedger(paths: desk.home.paths).write(tasks: tasks, runs: [])) != nil, "written")
            let rows = (desk.inbox["rows"] as? [[String: Any]]) ?? []
            func holds(_ id: String) -> Int? { (rows.first { $0["id"] as? String == id }?["facts"] as? [String: Any])?["holds"] as? Int }
            t.expectEqual(holds("shop-keys"), 3)
            t.expectEqual(holds("shop-logo"), 1, "a task done holds nothing")
            t.expectEqual(rows.compactMap { $0["id"] as? String }.filter { $0.hasPrefix("shop-") }.count, 2)
        },

        TestCase("Killed between any two of its writes, an item is where it was or where it was put, never in between") { t in
            guard let desk = Desk(t) else { return }
            for i in 0..<12 {
                desk.ask(t, "shop-k\(i)", "Question \(i)?")
                let process = Process()
                process.executableURL = URL(fileURLWithPath: desk.lampd.binary)
                process.arguments = ["item", "withdraw", "--item", "shop-k\(i)", "--device", "mac", "--text", "Old"]
                process.environment = ["HOME": desk.lampd.home, "LAMPBOARD_HOME": desk.lampd.home, "PATH": "/usr/bin:/bin"]
                process.standardOutput = FileHandle.nullDevice
                process.standardError = FileHandle.nullDevice
                guard (try? process.run()) != nil else { return t.fail("did not start") }
                usleep(UInt32(i) * 2500)
                kill(process.processIdentifier, SIGKILL)
                process.waitUntilExit()
                let entry = desk.home.store.state()["shop-k\(i)"]
                let told = entry?.thread.contains { $0.message.what == ItemMessage.withdrawn } == true
                t.expect(entry?.isOpen == !told, "\(i): closed with nobody told, or told and not closed")
            }
        },
    ])
}
