import Foundation
import LampBoardCore
import LampDKit
import TestKit
#if canImport(Glibc)
import Glibc
#elseif canImport(Musl)
import Musl
#elseif canImport(Darwin)
import Darwin
#endif

/// The person's answer carried into the asking agent's conversation (§7),
/// against a fake box: a Unix socket that keeps what it is sent, and a session
/// file that names it as Claude Code writes one (D81).
enum AnswerCourierSuite {

    static let t0 = Date(timeIntervalSince1970: 1_800_000_000)
    static let session = "2f6153b6-0bd2-4458-a22c-ab24d7aca8cd"
    static let token = "9f2c4e6a8b0d1f3e5a7c9e1b3d5f7a9c"

    /// A box that listens and keeps each connection's bytes.
    final class FakeBox: @unchecked Sendable {
        let path: String
        private let fd: Int32
        private let lock = NSLock()
        private var kept: [Data] = []

        init?(path: String) {
            guard let fd = UnixSocket.listen(path) else { return nil }
            self.path = path
            self.fd = fd
            Thread.detachNewThread { [self] in
                while let connection = UnixSocket.accept(fd) {
                    var data = Data()
                    while let bytes = UnixSocket.readSome(connection) { data.append(contentsOf: bytes) }
                    close(connection)
                    lock.withLock { kept.append(data) }
                }
            }
        }

        var received: [Data] { lock.withLock { kept } }

        /// Waits for the reader thread to keep what was written.
        func settle(_ count: Int) -> [Data] {
            for _ in 0..<100 where received.count < count { usleep(10_000) }
            return received
        }

        func stop() { _ = shutdown(fd, Int32(SHUT_RDWR)); close(fd) }
    }

    struct Home {
        let root: String
        let paths: LampDPaths
        var sessions: String { root + "/.claude/sessions" }
        var store: RegistroStore { RegistroStore(paths: paths) }
        var socket: String { root + "/box.sock" }
    }

    static func home() -> Home {
        let root = NSTemporaryDirectory() + "courier-\(UUID().uuidString.prefix(8))"
        try? FileManager.default.createDirectory(atPath: root + "/.claude/sessions", withIntermediateDirectories: true)
        return Home(root: root, paths: LampDPaths(home: root, stateDirectory: root + "/state",
                                                  configDirectory: root + "/config", runtimeDirectory: root + "/run"))
    }

    /// The session's file and key, for `pid` started at `procStart`.
    static func startSession(_ home: Home, pid: Int32 = getpid(), procStart: String? = nil, socket: String? = nil) {
        let start = procStart ?? SessionBoxes.startTime(pid: Int(pid)) ?? "unknown"
        let file = #"{"pid":\#(pid),"sessionId":"\#(session)","cwd":"/work/shop","procStart":"\#(start)","peerProtocol":1,"messagingSocketPath":"\#(socket ?? home.socket)","status":"idle"}"#
        _ = FileManager.default.createFile(atPath: home.sessions + "/\(pid).json", contents: Data(file.utf8), attributes: [.posixPermissions: 0o644])
        let key = #"{"peerToken":"\#(token)","procStart":"\#(start)"}"#
        _ = FileManager.default.createFile(atPath: home.sessions + "/\(pid).0a1b2c.key", contents: Data(key.utf8), attributes: [.posixPermissions: 0o600])
    }

    static func endSession(_ home: Home, pid: Int32 = getpid()) {
        try? FileManager.default.removeItem(atPath: home.sessions + "/\(pid).json")
        try? FileManager.default.removeItem(atPath: home.sessions + "/\(pid).0a1b2c.key")
    }

    /// A question from the session, answered by the person on the phone.
    static func ask(_ home: Home, id: String = "shop-q1", answer: [String] = ["--option", "keep"]) {
        let asked = RegistroCommand.voce(["new", "--kind", "question", "--project", "shop", "--title", "Keep the old checkout?",
                                          "--session", session, "--id", id, "--option", "keep=Keep it", "--option", "drop=Drop it"],
                                         now: t0)
        let answered = RegistroCommand.voce(["answer", "--item", id, "--device", "phone"] + answer, now: t0 + 60)
        for outcome in [asked, answered] { if case .wrote(let events, _) = outcome { try? home.store.append(events) } }
    }

    static func content(_ data: Data) -> (auth: [String: Any], user: [String: Any])? {
        let lines = String(decoding: data, as: UTF8.self).split(separator: "\n").map(String.init)
        guard lines.count == 2,
              let auth = (try? JSONSerialization.jsonObject(with: Data(lines[0].utf8))) as? [String: Any],
              let user = (try? JSONSerialization.jsonObject(with: Data(lines[1].utf8))) as? [String: Any] else { return nil }
        return (auth, user)
    }

    static func text(_ user: [String: Any]) -> String { ((user["message"] as? [String: Any])?["content"] as? String) ?? "" }

    static let suite = TestSuite("lampd: the answer reaches the agent that asked", [

        TestCase("The answer goes once into the session's box, and is not sent again after a restart") { t in
            let h = home()
            guard let box = FakeBox(path: h.socket) else { return t.fail("no fake box") }
            defer { box.stop() }
            startSession(h)
            ask(h)
            let first = AnswerCourier(paths: h.paths).run(now: t0 + 61)
            t.expectEqual(first.count, 2, "the claim, then delivered")
            let got = box.settle(1)
            t.expectEqual(got.count, 1)
            guard let wire = got.first.flatMap(content) else { return t.fail("not the box's two lines") }
            t.expectEqual(wire.auth["token"] as? String, token)
            t.expectEqual(wire.user["from"] as? String, AnswerCourier.sender)
            t.expectEqual(text(wire.user), "Answer from the person on shop-q1 «Keep the old checkout?»: Keep it (option keep). "
                          + "Act on it; if it no longer applies, say so with lampd item note.")
            t.expectEqual(h.store.state()["shop-q1"]?.delivery.delivered, true)
            // A new process, the file as it is: a restart, then the next rounds.
            for minute in 2...4 { _ = AnswerCourier(paths: h.paths).run(now: t0 + Double(60 * minute)) }
            _ = try? RegistroRound(paths: h.paths).run(now: t0 + 600)
            t.expectEqual(box.settle(2).count, 1, "not sent again after a restart")
            let shown = h.store.state()["shop-q1"].map(RegistroCommand.showJSON) ?? ""
            t.expect(shown.contains(#""delivery":"delivered to the conversation""#), shown)
        },

        TestCase("A session that is not running gets nothing and nothing is written; it gets the answer when it starts") { t in
            let h = home()
            guard let box = FakeBox(path: h.socket) else { return t.fail("no fake box") }
            defer { box.stop() }
            ask(h, answer: ["--text", "Drop it after Friday"])
            let lines = h.store.load().events.count
            t.expectEqual(AnswerCourier(paths: h.paths).run(now: t0 + 61).count, 0, "no session file at all")
            // The file of a session that died, its pid now another process's.
            startSession(h, procStart: "1")
            t.expectEqual(AnswerCourier(paths: h.paths).run(now: t0 + 120).count, 0, "a pid handed to another process")
            t.expectEqual(h.store.load().events.count, lines, "nothing written while it is not running")
            t.expectEqual(box.settle(1).count, 0)
            t.expect(!FileManager.default.fileExists(atPath: h.store.path + ".deliver.lock"), "not even the lock taken")
            let waiting = h.store.state()["shop-q1"].map(RegistroCommand.showJSON) ?? ""
            t.expect(waiting.contains("waiting for the session to run"), waiting)
            // It starts again: the next round carries the answer.
            endSession(h)
            startSession(h)
            _ = try? RegistroRound(paths: h.paths).run(now: t0 + 240)
            let got = box.settle(1)
            t.expectEqual(got.count, 1, "delivered on the round after it started")
            t.expect(got.first.flatMap(content).map { text($0.user).contains(": Drop it after Friday. Act on it") } == true,
                     "the person's words, as written")
        },

        TestCase("A box that refuses leaves a note on the item, and the next round tries again") { t in
            let h = home()
            // A socket file with nobody listening: the connection is refused.
            guard let dead = FakeBox(path: h.socket) else { return t.fail("no fake box") }
            dead.stop()
            startSession(h)
            ask(h)
            let failed = AnswerCourier(paths: h.paths).run(now: t0 + 61)
            t.expect(failed.contains { if case .delivery(_, _, .failed, _) = $0.change { return true }; return false }, "a failure written")
            let entry = h.store.state()["shop-q1"]
            t.expectEqual(entry?.delivery.failures, 1)
            t.expect(entry?.delivery.note?.hasPrefix("Not delivered yet") == true, entry?.delivery.note ?? "no note")
            t.expectEqual(entry?.closed?.reason, .answered, "the answer itself stands")
            guard let box = FakeBox(path: h.socket) else { return t.fail("no fake box") }
            defer { box.stop() }
            _ = AnswerCourier(paths: h.paths).run(now: t0 + 180)
            t.expectEqual(box.settle(1).count, 1, "delivered on the retry")
            t.expectEqual(h.store.state()["shop-q1"]?.delivery.delivered, true)
            t.expectNil(h.store.state()["shop-q1"]?.delivery.note)
        },

        TestCase("A box that keeps refusing is tried five times, then left, saying so") { t in
            let h = home()
            guard let dead = FakeBox(path: h.socket) else { return t.fail("no fake box") }
            dead.stop()
            startSession(h)
            ask(h)
            for round in 1...7 { _ = AnswerCourier(paths: h.paths).run(now: t0 + Double(120 * round)) }
            let entry = h.store.state()["shop-q1"]
            t.expectEqual(entry?.delivery.failures, AnswerCourier.maxFailures)
            t.expect(entry?.delivery.note?.contains("lampd item show") == true, entry?.delivery.note ?? "no note")
        },

        TestCase("A claim without its result is never sent again: the conversation is checked instead") { t in
            let h = home()
            guard let box = FakeBox(path: h.socket) else { return t.fail("no fake box") }
            defer { box.stop() }
            startSession(h)
            ask(h)
            try? h.store.append(RegistroEvent(at: t0 + 61, .delivery(item: "shop-q1", session: session, outcome: .sending, detail: nil)))
            t.expectEqual(AnswerCourier(paths: h.paths).run(now: t0 + 120).count, 0)
            t.expectEqual(box.settle(1).count, 0)
            t.expect(h.store.state()["shop-q1"]?.delivery.note?.contains("check the conversation") == true, "the note says to check")
        },

        TestCase("Only an answer is carried: not an open question, not one without a conversation, not an old one") { t in
            var state = RegistroState()
            let open = RegistroItem(id: "q-open", kind: .question, title: "Ship?", owner: ItemOwner(project: "shop", chain: [session]), account: "default", author: "agent",
                                    source: ItemSource(session: session, text: "Ship?", via: "lampd item"), createdAt: t0)
            var noSession = open
            noSession.id = "q-none"
            noSession.owner = ItemOwner(project: "shop", role: "builder")
            var relinked = open
            relinked.id = "q-relinked"
            for item in [open, noSession, relinked] { state.apply(RegistroEvent(at: t0, .created(item))) }
            state.apply(RegistroEvent(at: t0 + 5, .relinked(from: session, to: "5b1c0d9e-0000-4000-8000-000000000001")))
            for id in ["q-none", "q-relinked"] {
                state.apply(RegistroEvent(at: t0 + 10, .answered(item: id, option: nil, text: "Yes, ship it!", seq: nil, device: "mac")))
            }
            let due = AnswerCourier.due(state, now: t0 + 20)
            t.expectEqual(due.map(\.item), ["q-relinked"])
            t.expectEqual(due.first?.session, "5b1c0d9e-0000-4000-8000-000000000001", "the conversation's live id")
            t.expect(due.first?.message.contains(": Yes, ship it! Act on it") == true, "no second full stop")
            t.expect(AnswerCourier.due(state, now: t0 + AnswerCourier.window + 60).isEmpty, "two weeks on, it is not carried")
        },
    ])
}
