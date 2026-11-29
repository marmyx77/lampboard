import Foundation
import LampBoardCore
@testable import LampDKit
import TestKit
#if canImport(Glibc)
import Glibc
#elseif canImport(Musl)
import Musl
#elseif canImport(Darwin)
import Darwin
#endif

/// The trip of an answer (A-I24): the row, its lease and its fence, the proof that its
/// agent has it, the wake that carries it, and the courier killed in the middle.
enum DeliverySuite {

    static let t0 = AnswerCourierSuite.t0
    static let session = AnswerCourierSuite.session
    typealias Home = AnswerCourierSuite.Home

    /// A conversation: a box, its session file, and the transcript it writes what it took to.
    final class Conversation {
        let home: Home
        let box: AnswerCourierSuite.FakeBox
        private var taken = 0
        var busy = false { didSet { file() } }
        init?(_ home: Home) {
            self.home = home
            guard let box = AnswerCourierSuite.FakeBox(path: home.socket) else { return nil }
            self.box = box
            try? FileManager.default.createDirectory(atPath: folder, withIntermediateDirectories: true)
            _ = FileManager.default.createFile(atPath: path, contents: Data())
            file()
        }
        var folder: String { home.root + "/.claude/projects/-work-shop" }
        var path: String { folder + "/\(DeliverySuite.session).jsonl" }
        private func file() {
            AnswerCourierSuite.startSession(home)
            guard busy, let text = try? String(contentsOfFile: home.sessions + "/\(getpid()).json", encoding: .utf8) else { return }
            try? text.replacingOccurrences(of: #""status":"idle""#, with: #""status":"busy""#).write(toFile: home.sessions + "/\(getpid()).json", atomically: false, encoding: .utf8)
        }
        /// What its box has, taken into the conversation.
        func take(_ now: Date) {
            for data in box.settle(taken + 1).dropFirst(taken) {
                taken += 1
                guard let wire = AnswerCourierSuite.content(data) else { continue }
                record(AnswerCourierSuite.text(wire.user), at: now)
            }
        }
        func record(_ text: String, at: Date, from: String = AnswerCourier.sender) {
            let object: [String: Any] = ["type": "user", "isMeta": true, "timestamp": ISO8601DateFormatter().string(from: at),
                                         "origin": ["kind": "peer", "from": from], "message": ["role": "user", "content": text]]
            guard let data = try? JSONSerialization.data(withJSONObject: object) else { return }
            try? Store.append(data + Data([0x0A]), to: path)
        }
        func end() { AnswerCourierSuite.endSession(home); box.stop() }
        func got(_ item: String) -> Int { box.received.filter { String(decoding: $0, as: UTF8.self).contains(item + " ") }.count }
    }

    static func rows(_ h: Home) -> [Engine.AnswerDelivery] { (try? Store.open(h.paths).read { try $0.all(Engine.AnswerDelivery.self, order: "createdAt, id") }) ?? [] }
    static func said(_ h: Home) -> [String] { rows(h).map { "\($0.item) \($0.state.rawValue) \($0.mode?.rawValue ?? "-") g\($0.generation) e\($0.errors)" } }
    static func courier(_ h: Home, _ now: Date) { _ = AnswerCourier(paths: h.paths).run(now: now) }

    static func with(_ t: Assertions, _ body: (Home) throws -> Void) {
        let h = AnswerCourierSuite.home()
        defer { try? FileManager.default.removeItem(atPath: h.root) }
        do { try body(h) } catch { t.fail("threw: \(error)") }
    }

    static let suite = TestSuite("lampd: the trip of an answer", [

        TestCase("written to the box it is not delivered; it is when the conversation has it, with the moment it took it") { t in
            with(t) { h in
                guard let c = Conversation(h) else { return t.fail("no box") }
                defer { c.end() }
                AnswerCourierSuite.ask(h)
                courier(h, t0 + 61)
                t.expectEqual(said(h), ["shop-q1 delivering steered g1 e0"])
                t.expectEqual(rows(h)[0].targetSession, session); t.expectNil(rows(h)[0].leaseUntil); t.expectNil(rows(h)[0].acknowledgedAt)
                for s in [120.0, 4000, 9000] { courier(h, t0 + s) }
                t.expectEqual(c.got("shop-q1"), 1, "never written twice while that conversation lives")
                t.expectEqual(said(h), ["shop-q1 delivering steered g1 e0"])
                c.take(t0 + 9050)
                courier(h, t0 + 9060)
                t.expectEqual(said(h), ["shop-q1 delivered steered g1 e0"]); t.expectEqual(rows(h)[0].acknowledgedAt, t0 + 9050)
                courier(h, t0 + 9500)
                t.expectEqual(c.got("shop-q1"), 1)
                // Nobody's to claim any more; and no wake is let go for a claim that is not had.
                let store = try Store.open(h.paths)
                try store.write { try $0.insert(Engine.Wake(id: "w", project: "-", role: "task:x", source: .automation, reason: "person_answered", item: "shop-q1", actorKind: "person", actor: "you", at: t0)) }
                guard let word = DeliveryDesk.answer(h.store.state()["shop-q1"]!) else { return t.fail("no word") }
                t.expectNil(DeliveryDesk(paths: h.paths).claim(word, session: "other", now: t0 + 9600))
                t.expectEqual(try store.read { try $0.get(Engine.Wake.self, "w")?.state }, .requested)
            }
        },

        TestCase("a conversation that ended before it took it: given back, said, and it goes once to the next one") { t in
            with(t) { h in
                guard let c = Conversation(h) else { return t.fail("no box") }
                AnswerCourierSuite.ask(h)
                courier(h, t0 + 61)
                c.end()
                courier(h, t0 + 100)
                t.expectEqual(said(h), ["shop-q1 pending - g1 e0"], "the world, not an error: nothing is spent")
                let entry = h.store.state()["shop-q1"]
                t.expect(entry?.delivery.delivered == false, "no longer said delivered")
                t.expect(entry?.delivery.note?.contains("its conversation ended before taking it") == true, entry?.delivery.note ?? "")
                guard let again = Conversation(h) else { return t.fail("no box") }
                defer { again.end() }
                courier(h, t0 + 200)
                t.expectEqual(again.got("shop-q1"), 1); t.expectEqual(said(h), ["shop-q1 delivering steered g2 e0"])
                again.take(t0 + 201); courier(h, t0 + 210)
                t.expectEqual(said(h), ["shop-q1 delivered steered g2 e0"]); t.expect(h.store.state()["shop-q1"]?.delivery.delivered == true, "delivered")
            }
            // It had taken it, and ended: that is delivered, and not sent again.
            with(t) { h in
                guard let c = Conversation(h) else { return t.fail("no box") }
                AnswerCourierSuite.ask(h)
                courier(h, t0 + 61); c.take(t0 + 62); c.end()
                courier(h, t0 + 100)
                t.expectEqual(said(h), ["shop-q1 delivered steered g1 e0"])
            }
            // No transcript here: nothing is known, nothing is sent again.
            with(t) { h in
                guard let c = Conversation(h) else { return t.fail("no box") }
                AnswerCourierSuite.ask(h)
                courier(h, t0 + 61); c.end()
                try FileManager.default.removeItem(atPath: c.path)
                courier(h, t0 + 100)
                t.expectEqual(said(h), ["shop-q1 delivering steered g1 e0"])
            }
        },

        TestCase("what is proof: our own message, with these words, since they were sent — not another's, an older one, or another item's") { t in
            with(t) { h in
                guard let c = Conversation(h) else { return t.fail("no box") }
                defer { c.end() }
                AnswerCourierSuite.ask(h)
                c.record("Answer from the person on shop-q1 «Keep the old checkout?»: Keep it (option keep). Act", at: t0 + 50)
                courier(h, t0 + 61)
                c.record("Answer from the person on shop-q1 «Keep the old checkout?»: Keep it (option keep). As \(AnswerCourier.sender) said.", at: t0 + 62, from: "somebody")
                c.record("Answer from the person on shop-q12 «Keep the old checkout?»: Keep it (option keep).", at: t0 + 62)
                c.record("Answer from the person on shop-q1 «Keep the old checkout?»: Drop it (option drop).", at: t0 + 62)
                courier(h, t0 + 70)
                t.expectEqual(said(h), ["shop-q1 delivering steered g1 e0"], "none of these")
                c.take(t0 + 71); courier(h, t0 + 72)
                t.expectEqual(said(h), ["shop-q1 delivered steered g1 e0"])
            }
        },

        // theirs: server/src/__tests__/question-response-delivery.test.ts › keeps a long wake claim leased while the side effect is active
        // theirs: server/src/__tests__/question-response-delivery.test.ts › fences a stale worker after a newer claim generation takes ownership
        TestCase("a claim is its owner's for thirty seconds; an older one, come back, writes nothing over the newer (:982, :1057)") { t in
            with(t) { h in
                AnswerCourierSuite.ask(h)
                let one = DeliveryDesk(paths: h.paths, owner: "one"), two = DeliveryDesk(paths: h.paths, owner: "two")
                let entry = h.store.state()["shop-q1"]!
                guard let word = DeliveryDesk.answer(entry), let first = one.claim(word, session: session, now: t0 + 61) else { return t.fail("not claimed") }
                t.expectEqual(first.generation, 1); t.expectEqual(first.leaseUntil, t0 + 91); t.expectEqual(first.leaseOwner, "one")
                t.expect(two.claim(word, session: session, now: t0 + 62) == nil, "one at a time")
                let boxes = SessionBoxes(directory: h.sessions)
                try FileManager.default.createDirectory(atPath: h.root + "/.claude/projects/-work-shop", withIntermediateDirectories: true)
                _ = FileManager.default.createFile(atPath: h.root + "/.claude/projects/-work-shop/\(session).jsonl", contents: Data("{}\n".utf8))
                two.prove(boxes: boxes, now: t0 + 90)
                t.expectEqual(rows(h)[0].state, .delivering, "while the lease lasts it is the other's")
                two.prove(boxes: boxes, now: t0 + 91)
                t.expectEqual(rows(h)[0].state, .pending, "the lease over, and no conversation to have it")
                guard let second = two.claim(word, session: session, now: t0 + 92) else { return t.fail("not claimed again") }
                t.expectEqual(second.generation, 2)
                one.written(first, now: t0 + 93); one.refused(first, code: "late", now: t0 + 94)
                t.expectEqual(said(h), ["shop-q1 delivering - g2 e0"], "the fence")
                two.written(second, now: t0 + 95)
                t.expectEqual(said(h), ["shop-q1 delivering steered g2 e0"])
            }
        },

        // theirs: server/src/__tests__/question-response-delivery.test.ts › delivers after wake suppression outlasts the bounded error retry limit
        // theirs: server/src/__tests__/question-response-delivery.test.ts › preserves the actual-error retry budget after prolonged wake suppression
        TestCase("five real errors and no more; a conversation that is not running spends none of them (:628, :674)") { t in
            with(t) { h in
                AnswerCourierSuite.ask(h)
                for i in 0..<40 { courier(h, t0 + 100 + Double(i) * 120) }
                t.expectEqual(said(h), [], "nobody to write to: nothing is spent")
                guard let dead = AnswerCourierSuite.FakeBox(path: h.socket) else { return t.fail("no box") }
                dead.stop()
                AnswerCourierSuite.startSession(h)
                for i in 0..<3 { courier(h, t0 + 6000 + Double(i) * 120) }
                t.expectEqual(said(h), ["shop-q1 pending - g3 e3"])
                AnswerCourierSuite.endSession(h)
                for i in 0..<40 { courier(h, t0 + 7000 + Double(i) * 120) }
                t.expectEqual(said(h), ["shop-q1 pending - g3 e3"])
                AnswerCourierSuite.startSession(h)
                for i in 0..<6 { courier(h, t0 + 20_000 + Double(i) * 120) }
                t.expectEqual(said(h), ["shop-q1 failed - g5 e5"]); t.expectEqual(rows(h)[0].errorCode, "box")
                // Sent again by the person, it is another trip.
                try h.store.append(RegistroEvent(at: t0 + 30_000, .retried(item: "shop-q1", to: nil, by: "phone")))
                guard let box = AnswerCourierSuite.FakeBox(path: h.socket) else { return t.fail("no box") }
                defer { box.stop() }
                courier(h, t0 + 30_001)
                t.expectEqual(box.settle(1).count, 1); t.expectEqual(said(h).last, "shop-q1 delivering steered g1 e0")
            }
        },

        TestCase("killed at any point between the claim and the result, twenty times: every answer arrives once, whatever the conversation is doing") { t in
            with(t) { h in
                guard let c = Conversation(h) else { return t.fail("no box") }
                defer { c.end() }
                let points = ["courierClaimed", "courierSaid", "courierWritten", "courierNoted", "committed"]
                var now = t0 + 100, killed = 0
                for i in 0..<20 {
                    let id = "shop-k\(i)"
                    AnswerCourierSuite.ask(h, id: id)
                    c.busy = i % 2 == 1
                    let child = WorkChild.spawn(["courier", h.root, "\(now.timeIntervalSince1970)", points[i % points.count]])
                    child.waitUntilExit()
                    if child.terminationReason == .uncaughtSignal { killed += 1 }
                    let sent = c.box.settle(c.box.received.count).count
                    // At once, and while it works: nothing is sent on a guess.
                    courier(h, now + 5)
                    if c.busy { for s in [40.0, 300] { courier(h, now + s) } }
                    t.expectEqual(c.box.received.count, sent, "\(points[i % points.count]): not sent again before it is sure")
                    // It comes to rest, and takes what it has.
                    c.busy = false
                    if sent > c.box.received.filter({ _ in true }).count - 1 { usleep(20_000) }
                    if c.got(id) > 0 { c.take(now + 310) }
                    for s in [400.0, 520, 640] { courier(h, now + s); if c.got(id) > 0 { c.take(now + s + 1) } }
                    courier(h, now + 700)
                    t.expectEqual(c.got(id), 1, "\(id) killed at \(points[i % points.count]), busy \(i % 2 == 1)")
                    t.expectEqual(rows(h).first { $0.item == id }?.state, .delivered, "\(id)")
                    t.expect(h.store.state()[id]?.delivery.delivered == true, "\(id) is said delivered")
                    now += 1000
                }
                t.expectEqual(killed, 20)
            }
        },

        TestCase("claimed and never written: given back by a conversation at rest for a minute, and by nothing sooner, nor by one at work") { t in
            for busy in [false, true] {
                with(t) { h in
                    guard let c = Conversation(h) else { return t.fail("no box") }
                    defer { c.end() }
                    AnswerCourierSuite.ask(h)
                    let desk = DeliveryDesk(paths: h.paths, owner: "dead")
                    guard let word = DeliveryDesk.answer(h.store.state()["shop-q1"]!), desk.claim(word, session: session, now: t0 + 61) != nil else { return t.fail("not claimed") }
                    c.busy = busy
                    let boxes = SessionBoxes(directory: h.sessions)
                    for s in [62.0, 95, 120] { DeliveryDesk(paths: h.paths, owner: "two").prove(boxes: boxes, now: t0 + s) }
                    t.expectEqual(rows(h)[0].state, .delivering, "busy \(busy): the lease over, the minute not")
                    DeliveryDesk(paths: h.paths, owner: "two").prove(boxes: boxes, now: t0 + 122)
                    t.expectEqual(rows(h)[0].state, busy ? .delivering : .pending, "busy \(busy)")
                }
            }
        },

        TestCase("one road for one answer: a run that reads it keeps the courier out, and a courier that has it keeps a run out") { t in
            with(t) { h in
                AnswerCourierSuite.ask(h)
                let store = try Store.open(h.paths)
                let entry = h.store.state()["shop-q1"]!
                guard let word = DeliveryDesk.answer(entry) else { return t.fail("no word") }
                var wake = Engine.Wake(id: "w", project: "-", role: "task:x", source: .automation, reason: "person_answered", item: "shop-q1", actorKind: "person", actor: "you", at: t0)
                wake.state = .claimed
                try store.write { try $0.insert(wake) }
                let desk = DeliveryDesk(paths: h.paths)
                t.expectNil(desk.claim(word, session: session, now: t0 + 61), "a run is reading it")
                try store.write { try $0.query("UPDATE wakes SET state = 'cancelled'") }
                t.expect(desk.claim(word, session: session, now: t0 + 62) != nil, "and with it over, it goes")
                try store.write { tx in
                    let run = Engine.Run(execution: "x", n: 1, project: nil, role: nil, state: .running, unit: "u", account: "a", at: t0)
                    t.expect(try !DeliveryDesk.handOver(tx, wake, run: run, entry: entry), "the courier has it")
                }
                t.expectEqual(rows(h)[0].state, .delivering)
            }
        },

        TestCase("eight couriers at once: one message") { t in
            with(t) { h in
                guard let c = Conversation(h) else { return t.fail("no box") }
                defer { c.end() }
                for i in 0..<4 { AnswerCourierSuite.ask(h, id: "shop-c\(i)") }
                let children = (0..<8).map { _ in WorkChild.spawn(["courier", h.root, "\((t0 + 61).timeIntervalSince1970)", "-"]) }
                children.forEach { $0.waitUntilExit() }
                _ = c.box.settle(4)
                for i in 0..<4 { t.expectEqual(c.got("shop-c\(i)"), 1, "shop-c\(i)") }
            }
        },

        TestCase("a wake carries it: handed to the run that reads it, given back when that fails, delivered when one ends well") { t in
            WorkF.with(t) { p in
                let m = WorkF.Machine(p)
                guard let item = ExecutorSuite.deferred(p, m.executor, answered: true) else { return t.fail("not deferred") }
                m.control.states["lampboard-task-t1"] = .inactive
                func row() -> Engine.AnswerDelivery? { (try? Store.open(p).read { try $0.all(Engine.AnswerDelivery.self) })?.first }
                m.look(t0 + 100)
                t.expectNil(row(), "a launch carries nothing yet")
                _ = m.run(t0 + 110, failure: WorkF.busy) { t.expectEqual(row()?.state, .fallbackQueued); t.expectEqual(row()?.mode, .wakeFallback); t.expectEqual(row()?.targetRun, "t1#2") }
                t.expectEqual(row()?.state, .pending, "the run that read it did not end well"); t.expectEqual(row()?.errors, 0)
                t.expect(m.registro()[item]?.delivery.delivered == false, "and it is not said delivered")
                m.look(t0 + 300); m.look(t0 + 4000)
                t.expectEqual(m.launcher.units.count, 2, "nothing is tried again by itself")
                t.expectEqual(m.executor.resume(id: "t1", now: t0 + 4100), .launched(run: 3, unit: "lampboard-task-t1"))
                t.expect(m.run(t0 + 4110)?.contains("the person answered: Pay it") == true, "read again")
                t.expectEqual(row()?.state, .delivered); t.expectEqual(row()?.acknowledgedAt, t0 + 4110); t.expectEqual(row()?.generation, 2)
                t.expect(m.registro()[item]?.delivery.delivered == true, "delivered"); t.expectEqual(m.registro()[item]?.delivery.session, "ses_1")
            }
        },

        TestCase("one answer, two roads: the conversation that started has it, and no run is given it; a run reading it, and no conversation is") { t in
            WorkF.with(t) { p in
                let m = WorkF.Machine(p)
                guard let item = ExecutorSuite.deferred(p, m.executor, answered: true) else { return t.fail("not deferred") }
                m.control.states["lampboard-task-t1"] = .inactive
                m.look(t0 + 100)
                t.expectEqual(m.launcher.units.count, 2, "its run is asked of systemd")
                // Before that run starts, its conversation is opened by hand and the courier writes to it.
                let word = DeliveryDesk.answer(m.registro()[item]!)!
                let desk = DeliveryDesk(paths: p)
                t.expect(desk.claim(word, session: session, now: t0 + 101) != nil, "nobody has read it")
                t.expectNil(m.run(t0 + 102), "no agent is started")
                t.expectEqual(m.said(), ["person_answered:\(item) cancelled"])
                t.expectEqual(ExecutorSuite.task(p, "t1")?.status, .deferred); t.expectEqual(ExecutorSuite.task(p, "t1")?.waitingOn, [item], "it goes on where its answer went")
            }
            WorkF.with(t) { p in
                let m = WorkF.Machine(p)
                guard let item = ExecutorSuite.deferred(p, m.executor, answered: true) else { return t.fail("not deferred") }
                m.control.states["lampboard-task-t1"] = .inactive
                m.look(t0 + 100)
                _ = m.run(t0 + 110) {
                    let word = DeliveryDesk.answer(m.registro()[item]!)!
                    t.expect(DeliveryDesk(paths: p).claim(word, session: session, now: t0 + 111) == nil, "a run is reading it")
                }
                t.expectEqual(m.said().last, "person_answered:\(item) delivered")
            }
            // Given back by a run that failed: a conversation opened meanwhile takes it, and the wake lets it go.
            WorkF.with(t) { p in
                let m = WorkF.Machine(p)
                guard let item = ExecutorSuite.deferred(p, m.executor, answered: true) else { return t.fail("not deferred") }
                m.control.states["lampboard-task-t1"] = .inactive
                m.look(t0 + 100)
                _ = m.run(t0 + 110, failure: WorkF.busy)
                m.look(t0 + 120)
                t.expectEqual(m.said(), ["person_answered:\(item) returned"])
                t.expect(DeliveryDesk(paths: p).claim(DeliveryDesk.answer(m.registro()[item]!)!, session: session, now: t0 + 130) != nil, "taken")
                t.expectEqual(m.said(), ["person_answered:\(item) cancelled"])
            }
        },

        TestCase("an answer a director's own conversation has is not said to it again by its digest") { t in
            WorkF.with(t) { p in
                WorkF.shop(p)
                let m = WorkF.Machine(p)
                TeamSuite.write(p, ["new", "--kind", "only_you", "--project", "shop", "--role", "ceo", "--title", "Pick one?", "--id", "q1", "--if-nothing", "waits"], at: t0 - 100)
                TeamSuite.write(p, ["new", "--kind", "only_you", "--project", "shop", "--role", "qa", "--title", "Not yours?", "--id", "q2", "--if-nothing", "waits"], at: t0 - 100)
                WorkF.answer(p, "q1", "blue", at: t0); WorkF.answer(p, "q2", "red", at: t0)
                for q in ["q1", "q2"] { try RegistroStore(paths: p).append([RegistroEvent(at: t0 + 1, .delivery(item: q, session: session, outcome: .delivered, detail: nil))]) }
                m.look(t0 + 2); m.look(t0 + 62)
                let read = m.run(t0 + 70) ?? ""
                t.expect(!read.contains("Pick one?"), "it has it: \(read)")
            }
        },
    ])
}
