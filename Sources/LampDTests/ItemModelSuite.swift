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

/// The new Inbox on the machine that keeps it (docs/10): the pictures, the trip
/// of a message and what proves it was taken up, the reminder, the format, the
/// links' roads, the language.
enum ItemModelSuite {

    typealias A = AnswerCourierSuite
    typealias D = ItemDeskSuite
    static let t0 = A.t0
    static let png = Data([0x89, 0x50, 0x4E, 0x47, 0x0D, 0x0A, 0x1A, 0x0A]) + Data(repeating: 7, count: 2000)
    static let room: @Sendable (String) -> Int64? = { _ in 100 << 30 }

    static func ask(_ home: A.Home, _ more: [String] = []) -> String? {
        D.new(home, ["--kind", "question", "--project", "shop", "--title", "Which host?", "--session", A.session] + more)
    }

    static func texts(_ box: A.FakeBox, _ count: Int) -> [String] { box.settle(count).compactMap(A.content).map { A.text($0.user) } }

    static func mode(_ path: String) -> Int {
        var info = stat()
        return lstat(path, &info) == 0 ? Int(info.st_mode & 0o777) : -1
    }

    static func transcript(_ home: A.Home, _ lines: [String]) {
        let dir = home.paths.claudeDirectory + "/projects/-work-shop"
        try? FileManager.default.createDirectory(atPath: dir, withIntermediateDirectories: true)
        _ = FileManager.default.createFile(atPath: "\(dir)/\(A.session).jsonl", contents: Data((lines.joined(separator: "\n") + "\n").utf8))
    }

    static func peer(_ text: String, _ seconds: Double, from: String = AnswerCourier.sender) -> String {
        #"{"type":"user","uuid":"p\#(Int(seconds))","isMeta":true,"timestamp":"\#(RowPreferences.time(t0 + seconds))","origin":{"kind":"peer","from":"\#(from)"},"message":{"role":"user","content":"Another Claude session sent a message:\n\#(text)"}}"#
    }
    static func assistant(_ text: String, _ seconds: Double, stop: String = "end_turn", side: Bool = false) -> String {
        #"{"type":"assistant","uuid":"a\#(Int(seconds))","isSidechain":\#(side),"timestamp":"\#(RowPreferences.time(t0 + seconds))","message":{"role":"assistant","stop_reason":"\#(stop)","content":[{"type":"text","text":"\#(text)"}]}}"#
    }

    static let suite = TestSuite("lampd: the Inbox's model", [

        TestCase("A picture is kept once, 0600 in a 0700 folder; not a picture, too large or a full disk is refused with its reason") { t in
            let h = A.home()
            let files = ItemFiles(paths: h.paths, free: room)
            guard let file = try? files.store(png, item: "shop-1", name: "../../x y.png") else { return t.fail("not kept") }
            t.expect(ItemFile.isId(file.id) && file.name == "x-y.png", "\(file)")
            t.expectEqual(try? files.store(png, item: "shop-1", name: "again").id, file.id, "once")
            let path = files.path(item: "shop-1", file: file.id) ?? ""
            t.expectEqual(mode(path), 0o600)
            t.expectEqual(mode((path as NSString).deletingLastPathComponent), 0o700)
            func why(_ files: ItemFiles, _ data: Data, _ item: String = "shop-1") -> String {
                switch Result(catching: { try files.store(data, item: item, name: "") }) {
                case .success: return "kept"
                case .failure(let error): return (error as? ItemFiles.Refusal)?.why ?? "\(error)"
                }
            }
            t.expectEqual(why(files, Data([0x7F, 0x45, 0x4C, 0x46, 0x02, 0x01, 0x01, 0x00])),
                          "not a picture (PNG, JPEG, GIF, WebP, HEIC), a PDF, a ZIP or Office document, or UTF-8 text")
            t.expectEqual(why(files, png + Data(count: ItemFile.maxBytes)), "a file is at most 4 MB")
            t.expectEqual(why(files, png, "../out"), "not an item id")
            let full = "this machine's disk is nearly full: under 5 GB would be left"
            t.expectEqual(why(ItemFiles(paths: h.paths, free: { _ in ItemFiles.floor + Int64(png.count) - 1 }), png), full)
            t.expectEqual(why(ItemFiles(paths: h.paths, free: { _ in ItemFiles.floor + Int64(png.count) }), png), "kept", "the floor itself is enough")
            t.expectEqual(why(ItemFiles(paths: h.paths, free: { _ in nil }), png), "the free space of this machine could not be read")
            t.expectNil(files.path(item: "shop-1", file: "../shop-1/" + file.id))
        },

        TestCase("Item 83: a role attaches a document for review, a PDF, an Office file or text, kept and listed as what it is; nothing else") { t in
            let h = A.home()
            let files = ItemFiles(paths: h.paths, free: room)
            let pdf = Data("%PDF-1.7\n%\u{E2}\u{E3}\n1 0 obj\n".utf8)
            let docx = Data([0x50, 0x4B, 0x03, 0x04, 0x14, 0x00, 0x06, 0x00]) + Data("[Content_Types].xml".utf8)
            let notes = Data("# Ideas\n\nMicio, Briciola — Pepe\n".utf8)
            for (data, name, type, ext) in [(pdf, "report.pdf", "application/pdf", "pdf"), (docx, "brief.docx", "application/zip", "zip"),
                                            (notes, "IDEE.md", "text/plain", "txt")] {
                guard let kept = try? files.store(data, item: "shop-2", name: name) else { t.fail("\(name) not kept"); continue }
                t.expect(ItemFile.isId(kept.id) && kept.id.hasSuffix("." + ext), "\(kept)")
                t.expectEqual(kept.type, type, name)
                t.expectEqual(kept.name, name, "its name, as the role gave it")
                t.expectEqual(files.read(item: "shop-2", file: kept.id), data)
            }
            t.expectEqual(files.kept(item: "shop-2").map(\.type).sorted(), ["application/pdf", "application/zip", "text/plain"], "listed by what they hold")
            // A name is never believed, and a binary is no text.
            t.expectNil(ItemFile.file(Data([0x00, 0x01, 0x02, 0x03]), complete: true))
            t.expectNil(ItemFile.file(Data([0xC3, 0x28, 0x41]), complete: true), "not UTF-8")
            t.expectNil(ItemFile.file(Data(), complete: true), "nothing is no file")
            t.expectEqual(ItemFile.file(Data("caf\u{E9}".utf8).dropLast(), complete: false)?.type, "text/plain", "a head cut inside a character")
            t.expectNil(ItemFile.kind(pdf), "a product's picture is still only a picture")
        },

        TestCase("An upload comes in pieces, in their place; a fetch gives it back; what is done is kept ninety days") { t in
            let h = A.home()
            let files = ItemFiles(paths: h.paths, free: room)
            let up = UUID().uuidString
            func piece(_ i: Int, _ data: Data, last: Bool) -> ItemPiece {
                files.take(ItemUpload(id: up, item: "shop-1", name: "a.png", index: i, last: last, data: data.base64EncodedString()))
            }
            t.expectNil(piece(0, png.prefix(900), last: false).why)
            t.expectEqual(piece(2, png.suffix(10), last: true).why, "a piece out of its place")
            guard let file = piece(1, png.dropFirst(900), last: true).file else { return t.fail("not put together") }
            let got = files.give(ItemFetch(item: "shop-1", file: file.id))
            t.expectEqual(got.data.flatMap { Data(base64Encoded: $0) }, png)
            t.expectEqual(got.last, true)
            t.expectEqual(files.take(ItemUpload(id: UUID().uuidString, item: "shop-1", name: "", index: 0, last: true, data: "no!")).why, "a piece that is not base64")
            t.expectNotNil(ItemUpload(id: "../x", item: "shop-1", name: "", index: 0, last: true, data: "").problem)
            guard let id = ask(h, ["--id", "shop-1"]) else { return t.fail("not written") }
            let day: TimeInterval = 86400
            try? h.store.append(RegistroEvent(at: t0, .withdrawn(item: id, by: "agent")))
            files.sweep(h.store.state(), now: t0 + 89 * day)
            t.expectNotNil(files.path(item: id, file: file.id))
            files.sweep(h.store.state(), now: t0 + 91 * day)
            t.expectNil(files.path(item: id, file: file.id), "gone, its words kept")
            t.expectNotNil(h.store.state()[id])
        },

        TestCase("A message with a picture goes into the conversation with its path, once; a picture that is not here is refused") { t in
            let h = A.home()
            guard let box = A.FakeBox(path: h.socket) else { return t.fail("no fake box") }
            defer { box.stop() }
            A.startSession(h)
            guard let id = ask(h), let file = try? ItemFiles(paths: h.paths, free: room).store(png, item: id, name: "s.png") else { return t.fail("not written") }
            t.expectEqual(D.press(h, RegistroAction(item: id, verb: .say, text: "Look", files: [String(repeating: "0", count: 32) + ".png"]), at: t0 + 1),
                          "a picture that is not here: send it again")
            t.expectNil(D.press(h, RegistroAction(item: id, verb: .say, text: "Look at this", files: [file.id]), at: t0 + 2))
            let got = texts(box, 1)
            t.expect(got.first?.hasPrefix("Message from the person on \(id) «Which host?»: Look at this\nPictures: \(h.paths.stateDirectory)/registro-files/\(id)/\(file.id)") == true, "\(got)")
            t.expect(got.first?.hasSuffix("Reply in the language of their message.") == true, "\(got)")
            t.expectEqual(h.store.state()[id]?.isOpen, true, "a message closes nothing")
            _ = AnswerCourier(paths: h.paths).run(now: t0 + 60)
            t.expectEqual(box.settle(2).count, 1, "once")
            t.expectNil(D.press(h, RegistroAction(item: id, verb: .answer, text: "This one", files: [file.id]), at: t0 + 70))
            t.expect(texts(box, 2).last?.contains("Pictures: ") == true, "an answer's pictures too")
        },

        // theirs: server/src/services/attention.ts#issueImageMap at dadbc495: an issue's image attachments, oldest first, at most three
        TestCase("A-A26 the pictures attached to an item on this machine are on its row, oldest first, at most three; the names it asks for are not") { t in
            let h = A.home()
            guard let id = ask(h, ["--ask-file", "front.png"]) else { return t.fail("no item") }
            let files = ItemFiles(paths: h.paths, free: room)
            func row() -> RegistroInboxJSON.RowPayload? {
                RegistroInboxJSON.payload(ItemReach.inbox(paths: h.paths, state: h.store.state(), now: t0 + 9, heartbeat: t0 + 9)).rows.first { $0.id == id }
            }
            t.expectNil(row()?.facts?.pictures, "a name asked of the person is no picture")
            var kept: [String] = []
            for n in 0..<4 {
                guard let file = try? files.store(png + Data([UInt8(n)]), item: id, name: "p\(n).png") else { return t.fail("not kept") }
                kept.append(file.id)
                try? FileManager.default.setAttributes([.modificationDate: Date(timeIntervalSince1970: 1_000 + Double(n) * 10)],
                                                       ofItemAtPath: h.paths.stateDirectory + "/registro-files/\(id)/\(file.id)")
            }
            t.expectEqual(row()?.facts?.pictures?.map(\.id), Array(kept.prefix(3)))
            t.expectEqual(row()?.facts?.pictures?.first?.type, "image/png")
            t.expectEqual(row()?.facts?.pictureCount, 4)
            // What a message said of one names it there.
            t.expectNil(D.press(h, RegistroAction(item: id, verb: .say, text: "Look", files: [kept[1]]), at: t0 + 2))
            t.expectEqual(row()?.facts?.images?[0], kept[0])
        },
        TestCase("The guard lets an agent resolve and speak, and nothing else it did not; the courier names both commands everywhere") { t in
            let h = A.home()
            guard let box = A.FakeBox(path: h.socket) else { return t.fail("no fake box") }
            defer { box.stop() }
            A.startSession(h)
            guard let id = ask(h) else { return t.fail("not written") }
            let settings = #"{"hooks":{"PreToolUse":[{"matcher":"*","hooks":[{"type":"command","command":"sh -c '\"$HOME/.local/bin/lampd\" guard 2>/dev/null; exit 0'"}]}]}}"#
            _ = FileManager.default.createFile(atPath: h.paths.claudeDirectory + "/settings.json", contents: Data(settings.utf8))
            t.expectNil(D.press(h, RegistroAction(item: id, verb: .say, text: "One"), at: t0 + 1))
            let last = texts(box, 1).last ?? ""
            t.expect(last.contains("lampd item say --item \(id)") && last.contains("lampd item resolve --item \(id) --result"), last)
            for verb in ["answer", "close", "seen", "give", "snooze", "did", "undo", "run", "split", "tick", "wake", "reopen", "change", "retry", "join", "settle", "spoke"] {
                guard case .deny(let category, _) = OnlyYouGuard.check(tool: "Bash", command: "lampd item \(verb) --item x", .init(stopped: false, away: false)) else { t.fail("\(verb) goes through"); continue }
                t.expectEqual(category, .brake)
            }
            for command in ["lampd item say --item x --text hi --device mac", "lampd language it", "lampd resume", "lampd away off"] {
                guard case .deny = OnlyYouGuard.check(tool: "Bash", command: command, .init(stopped: false, away: false)) else { t.fail("\(command) goes through"); continue }
            }
            for command in ["lampd item say --item x --text hi", "lampd item resolve --item x --result ok"] {
                t.expectEqual(OnlyYouGuard.check(tool: "Bash", command: command, .init(stopped: false, away: false)), .allow, command)
                guard case .deny = OnlyYouGuard.check(tool: "Bash", command: command, .init(stopped: true, away: false)) else { t.fail("not under STOP"); continue }
            }
        },

        TestCase("Resolve is taken only where the last words are the person's, and is refused in words where they are not") { t in
            let h = A.home()
            guard let id = ask(h), let feed = D.new(h, ["--kind", "problem", "--project", "shop", "--title", "Feed", "--identity", "feed"]) else { return t.fail("not written") }
            func resolve(_ item: String, at: Double) -> String {
                let outcome = RegistroCommand.voce(["resolve", "--item", item, "--result", "Moved"], now: t0 + at, state: h.store.state())
                if case .wrote(let events, _) = outcome { try? h.store.append(events) }
                return D.refused(outcome)
            }
            t.expectEqual(resolve(id, at: 1), "\(id): the person has said nothing since it was asked: take your own question back with item withdraw")
            t.expectEqual(h.store.state()[id]?.isOpen, true, "an agent closes no question nobody answered")
            t.expectEqual(resolve(feed, at: 2), "\(feed): its check closes it, not a word")
            t.expectNil(D.press(h, RegistroAction(item: id, verb: .answer, text: "The first"), at: t0 + 60))
            guard case .wrote(let back, _) = RegistroCommand.voce(["say", "--item", id, "--text", "Which port?", "--back"], now: t0 + 61, state: h.store.state()) else { return t.fail("not said") }
            try? h.store.append(back)
            t.expect(resolve(id, at: 62).contains("since it was asked"), "it asked a new thing after the answer")
            t.expectNil(D.press(h, RegistroAction(item: id, verb: .say, text: "8080"), at: t0 + 63))
            guard case .wrote(let reply, _) = RegistroCommand.voce(["say", "--item", id, "--text", "On it"], now: t0 + 64, state: h.store.state()) else { return t.fail("not said") }
            try? h.store.append(reply)
            t.expectEqual(resolve(id, at: 65), "", "a reply first does not shut it out")
            t.expectEqual(h.store.state()[id]?.result, "Moved")
            t.expectEqual(resolve(id, at: 66), "\(id): it is closed already")
        },

        TestCase("Picked up: our message in the transcript and the agent's work after it, and nothing less; the turn's closing words are kept as read") { t in
            let ours = "Answer from the person on shop-1 «Which?»: The first."
            func read(_ lines: [String], since: Double = 10) -> ItemPickup.Seen { ItemPickup.read(lines, item: "shop-1", since: t0 + since) }
            t.expectEqual(read([peer(ours, 10)]), .init(), "taken, not worked on")
            t.expectEqual(read([assistant("Earlier", 5), peer(ours, 10)]), .init(), "work before it")
            t.expectEqual(read([peer(ours, 10, from: "lampboard"), assistant("x", 12)]), .init(), "another sender's")
            t.expectEqual(read([peer(ours.replacingOccurrences(of: "shop-1 ", with: "shop-12 "), 10), assistant("x", 12)]), .init(), "another item's")
            t.expectEqual(read([peer(ours, 2), assistant("x", 3)]), .init(), "an older message's")
            t.expectEqual(read([peer(ours, 10), assistant("x", 12, side: true)]), .init(), "a sub-agent's work")
            let working = read([peer(ours, 10), assistant("Looking.", 12, stop: "tool_use")])
            t.expectEqual(working.picked, t0 + 12)
            t.expectNil(working.words, "the turn is not over")
            let ended = read([peer(ours, 10), assistant("Looking.", 12, stop: "tool_use"), assistant("**Done**: the first it is.", 20), assistant("Later", 90)])
            t.expectEqual(ended.words?.text, "Done: the first it is.", "that turn's, plain")
            let queued = #"{"type":"attachment","uuid":"q","timestamp":"\#(RowPreferences.time(t0 + 10))","attachment":{"type":"queued_command","prompt":"\#(ours)","origin":{"kind":"peer","from":"lampboard-registro"}}}"#
            t.expectEqual(read([queued, assistant("Ok", 12)]).picked, t0 + 12, "taken into a running turn")
        },

        TestCase("The round sees it: picked, the closing words in the thread, one reminder while its conversation runs, and it all closes nothing") { t in
            let h = A.home()
            guard let box = A.FakeBox(path: h.socket) else { return t.fail("no fake box") }
            defer { box.stop() }
            A.startSession(h)
            guard let id = ask(h) else { return t.fail("not written") }
            t.expectNil(D.press(h, RegistroAction(item: id, verb: .answer, text: "The first"), at: t0 + 60))
            t.expectEqual(ItemPickup(paths: h.paths).run(now: t0 + 61).count, 0, "no transcript here: nothing said")
            transcript(h, [peer("Answer from the person on \(id) «Which host?»: The first.", 61), assistant("Moved to the first host.", 80)])
            t.expectEqual(ItemPickup(paths: h.paths).run(now: t0 + 120).count, 2)
            t.expectEqual(ItemPickup(paths: h.paths).run(now: t0 + 180).count, 0, "once")
            let entry = h.store.state()[id]
            t.expectEqual(entry?.thread.map(\.message.text), ["The first", "Moved to the first host."])
            t.expectEqual(entry?.thread.last?.message.read, true)
            t.expectEqual(entry?.isWithAgent, true, "nothing settles it but its agent, its check or the person")
            _ = AnswerCourier(paths: h.paths).run(now: t0 + 80 + 7000)
            t.expectEqual(box.settle(2).count, 1, "not before its time")
            A.endSession(h)
            _ = AnswerCourier(paths: h.paths).run(now: t0 + 80 + 7300)
            t.expectNil(h.store.state()[id]?.way?.nudged, "nobody runs: nobody is reminded")
            A.startSession(h)
            for minute in 0..<4 { _ = AnswerCourier(paths: h.paths).run(now: t0 + 80 + 7400 + Double(minute * 120)) }
            let got = texts(box, 2)
            t.expectEqual(got.count, 2, "one reminder")
            t.expect(got.last?.hasPrefix("The person is still waiting on \(id)") == true, "\(got)")
        },

        TestCase("The person's verbs: changed tells the agent that had it; retry sends to another; settle and reopen; each refused when it means nothing") { t in
            let h = A.home()
            guard let box = A.FakeBox(path: h.socket) else { return t.fail("no fake box") }
            defer { box.stop() }
            A.startSession(h)
            D.teams(h)
            guard let id = ask(h), let lost = D.new(h, ["--kind", "question", "--project", "shop", "--role", "builder", "--title", "Which?"]) else { return t.fail("not written") }
            func press(_ item: String, _ verb: RegistroAction.Verb, _ at: Double, to: String? = nil) -> String? { D.press(h, RegistroAction(item: item, verb: verb, text: verb == .answer ? "A" : nil, to: to), at: t0 + at) }
            t.expectEqual(press(id, .change, 1), "\(id) has no answer to take back")
            t.expectEqual(press(id, .retry, 1), "nothing of \(id) is on its way")
            t.expectEqual(press(id, .wake, 1), "\(id) is not put off")
            t.expectNil(press(id, .answer, 2))
            t.expectNil(press(id, .change, 3))
            t.expectEqual(h.store.state()[id]?.isOpen, true)
            t.expect(texts(box, 2).last?.hasPrefix("The person took their answer back on \(id)") == true, "the agent had it")
            t.expectNil(press(lost, .answer, 4))
            t.expectEqual(box.settle(3).count, 2, "nobody to send it to")
            t.expectEqual(press(lost, .retry, 5, to: "shop/qa"), "qa is not a role of the team", "sent again to another is giving it: who is no role is refused first (p-roles)")
            t.expectNil(press(lost, .retry, 6, to: "shop/director"))
            t.expect(texts(box, 3).last?.contains("Answer from the person on \(lost)") == true, "sent to the one they chose")
            t.expectNil(press(lost, .close, 7))
            t.expectEqual(h.store.state()[lost]?.isWithAgent, false)
            t.expectEqual(press(lost, .close, 8), "\(lost) is closed already")
            t.expectNil(press(lost, .reopen, 9))
            t.expectEqual(h.store.state()[lost]?.isOpen, true)
        },

        TestCase("A message that does not arrive rings once, beside the item's own alert") { t in
            let h = A.home()
            guard let lost = D.new(h, ["--kind", "question", "--project", "shop", "--role", "builder", "--title", "Which?"]) else { return t.fail("not written") }
            t.expectNil(D.press(h, RegistroAction(item: lost, verb: .say, text: "And now?"), at: t0 + 60))
            func box(_ at: Double) -> RegistroInbox { ItemReach.inbox(paths: h.paths, state: h.store.state(), now: t0 + at, heartbeat: t0 + at) }
            t.expectEqual(RegistroRound.news(before: box(120), after: box(700)).map(\.title), ["Your message did not arrive · shop"])
            t.expect(RegistroRound.news(before: box(700), after: box(7000)).isEmpty, "once")
        },

        TestCase("The command line: an agent's words are an agent's; the phone's are the person's only from outside a conversation") { t in
            let words = NodeAction.itemArguments(RegistroAction(item: "x", verb: .say, text: "Yes")).split(separator: " ").map { $0.trimmingCharacters(in: CharacterSet(charactersIn: "'")) }
            t.expectEqual(RegistroCommand.action(words)?.action.verb, .say)
            t.expectEqual(RegistroCommand.action(words)?.device, "phone")
            t.expectNil(RegistroCommand.action(words, inSession: true)?.device, "inside a conversation nobody speaks as the person")
            t.expectNil(RegistroCommand.action(["say", "--item", "x", "--text", "Yes"])?.device)
            t.expect(!D.refused(RegistroCommand.voce(words, now: t0, inSession: true)).isEmpty, "and it is refused, not written as something else")
            for verb in [RegistroAction.Verb.tick, .wake, .reopen, .change, .retry, .join, .close, .spoke] {
                let action = RegistroAction(item: "x", verb: verb, to: verb == .join ? "y" : nil, step: 0)
                let line = NodeAction.itemArguments(action).split(separator: " ").map { $0.trimmingCharacters(in: CharacterSet(charactersIn: "'")) }
                t.expectEqual(RegistroCommand.action(line)?.action.verb, verb, verb.rawValue)
                t.expectEqual(LampDArguments.check(["item"] + line), .run, line.joined(separator: " "))
            }
            t.expectNil(RegistroCommand.action(["close", "--item", "x", "--reason", "done", "--by", "phone"])?.device, "2.6's close is 2.6's")
        },

        TestCase("The format warns and marks, or refuses with its reasons; a shape read whole or refused") { t in
            let long = ["new", "--kind", "only_you", "--project", "shop", "--title", "one two three four five six seven eight nine ten eleven"]
            guard case .wrote(let warned, _) = RegistroCommand.voce(long, now: t0), case .created(let item)? = warned.first?.change else { return t.fail("refused while it warns") }
            t.expectEqual(item.lacks?.count, 3)
            let why = D.refused(RegistroCommand.voce(long, now: t0, format: .enforce, language: "Write in Italian."))
            t.expect(why.hasPrefix("not written. Write in Italian.\n  The title has 11 words"), why)
            guard case .wrote(let events, _) = RegistroCommand.voce(
                ["new", "--kind", "only_you", "--project", "shop", "--title", "Replace the token", "--do", #"{"text":"Create it","link":{"url":"https://example.com/t"}}"#,
                 "--do", #"{"text":"Save it","command":"make save"}"#, "--ask-file", "The page", "--estimate", "5", "--not-between", "15:00-22:00",
                 "--suggest", "shop/director", "--closes-when", "it deploys", "--if-nothing", "It stays."], now: t0, format: .enforce),
                  case .created(let full)? = events.first?.change else { return t.fail("a whole one was refused") }
            t.expectEqual(full.steps?.count, 2)
            t.expectEqual(full.notBetween?.to, "22:00")
            t.expectNil(full.lacks)
            for bad in [["--do", "Create it"], ["--do", #"{"text":""}"#], ["--estimate", "soon"], ["--not-between", "25:00-26:00"], ["--do", #"{"text":"x","link":{"url":"file:///x"}}"#]] {
                t.expect(!D.refused(RegistroCommand.voce(["new", "--kind", "only_you", "--project", "shop", "--title", "t"] + bad, now: t0)).isEmpty, "\(bad)")
            }
            let h = A.home()
            t.expectEqual(LampDConfig.load(h.paths.configFile).config.itemFormat, .warn, "until the person turns it on")
            D.config(h, #"{"itemFormat":"enforce"}"#)
            t.expectEqual(LampDConfig.load(h.paths.configFile).config.itemFormat, .enforce)
        },

        TestCase("The roads: the Mac's link and the phone's v1 ask the done items, send a picture up and take it down") { t in
            let h = A.home()
            guard let id = ask(h) else { return t.fail("not written") }
            try? h.store.append(RegistroEvent(at: t0, .withdrawn(item: id, by: "agent")))
            let said = D.Lines()
            let link = MacLinkClient(paths: h.paths, write: { said.add($0); return true })
            func send(_ line: MacToNode) -> NodeToMac? {
                link.take(MacNodeLink.encode(line) ?? "")
                return said.all.last.flatMap { MacNodeLink.decode(NodeToMac.self, $0) }
            }
            t.expectEqual(send(MacToNode(done: DoneQuery(), at: t0 + 1))?.done?.rows.map(\.id), [id])
            let up = ItemUpload(id: UUID().uuidString, item: id, name: "a.png", index: 0, last: true, data: png.base64EncodedString())
            guard ItemFiles.freeBytes(h.root).map({ $0 > ItemFiles.floor + 10_000 }) == true else { return t.fail("not verifiable: this disk is under the floor") }
            guard let file = send(MacToNode(upload: up, at: t0 + 2))?.piece?.file else { return t.fail("not kept") }
            t.expectEqual(send(MacToNode(fetch: ItemFetch(item: id, file: file.id), at: t0 + 3))?.piece?.data.flatMap { Data(base64Encoded: $0) }, png)
            let source = NodeSource(identity: F.node, mode: .files, paths: h.paths, version: "test", startedAt: t0)
            func reply(_ request: V1Request, _ role: V1Role) -> V1Reply? {
                guard let bytes = try? V1Codec.encode(V1ClientMessage(id: 1, request)) else { return nil }
                var service = V1Service(source: source, peer: V1Peer(device: "phone", role: role))
                _ = service.receive(V1Frame.encode((try? V1Codec.encode(V1ClientMessage(id: 0, .hello(protocol: V1Protocol.version, client: "test")))) ?? []), at: t0)
                let out = service.receive(V1Frame.encode(bytes), at: t0 + 4)
                var reader = V1FrameReader()
                reader.push(out)
                return (try? reader.next()).flatMap { $0 }.flatMap { try? V1Codec.decodeReply($0).reply }
            }
            if case .done(let page)? = reply(.done(DoneQuery(query: "host")), .read) { t.expectEqual(page.total, 1) } else { t.fail("the read key asks the done items") }
            if case .error(let failure)? = reply(.upload(up), .read) { t.expectEqual(failure.code, .forbidden) } else { t.fail("a picture up needs the action key") }
            if case .piece(let piece)? = reply(.fetch(ItemFetch(item: id, file: file.id)), .read) { t.expectEqual(piece.last, true) } else { t.fail("a picture down") }
        },

        TestCase("An answer to what it asked before is refused on every road, kept once, and nothing is carried; the right one is, with the agent's own id") { t in
            let h = A.home()
            guard let box = A.FakeBox(path: h.socket) else { return t.fail("no fake box") }
            defer { box.stop() }
            A.startSession(h)
            func write(_ title: String, _ label: String, _ at: Double) -> String? {
                guard case .wrote(let events, let id) = RegistroCommand.voce(["new", "--kind", "question", "--project", "shop", "--title", title, "--identity", "cap", "--session", A.session,
                                                                              "--option", "a=\(label)", "--option", "b=No"], now: t0 + at, state: h.store.state()) else { return nil }
                try? h.store.append(events)
                return RegistroCommand.storedId(events, echo: id, in: h.store.state())
            }
            guard let id = write("Cap at 60?", "Sixty", 0), write("Cap at 80?", "Eighty", 5) == id else { return t.fail("not written") }
            let why = RegistroState.Entry.staleWhy
            let said = D.Lines()
            let link = MacLinkClient(paths: h.paths, write: { said.add($0); return true })
            link.follow = { $0() }
            link.take(MacNodeLink.encode(MacToNode(item: RegistroAction(item: id, verb: .answer, option: "a", version: 1), at: t0 + 6)) ?? "")
            t.expectEqual(said.all.compactMap { MacNodeLink.decode(NodeToMac.self, $0)?.refused }, [ItemRefusal(item: id, why: why, code: .stale)])
            // A 2.6 app: its row's plain id, and no version.
            let source = NodeSource(identity: F.node, mode: .files, paths: h.paths, version: "test", startedAt: t0)
            let phone = V1Peer(device: "phone", role: .action)
            t.expectEqual(source.act(RegistroAction(item: id, verb: .answer, option: "a"), by: phone, at: t0 + 7)?.message, why)
            t.expectEqual(h.store.state()[id]?.thread.filter { $0.message.what == "stale" }.map(\.message.text), ["Sixty"], "kept, once")
            t.expectEqual(AnswerCourier(paths: h.paths).run(now: t0 + 8).count, 0)
            t.expectEqual(box.settle(1).count, 0, "nothing carried")
            let row = source.inbox(at: t0 + 9)?.rows.first { $0.id == id }
            t.expectEqual(row?.title, "Cap at 80?")
            t.expectNil(D.press(h, RegistroAction(item: id, verb: .answer, option: row?.options?.first?.id), at: t0 + 10))
            t.expect(texts(box, 1).first?.hasPrefix("Answer from the person on \(id) «Cap at 80?»: Eighty (option a).") == true, "\(texts(box, 1))")
            let phoneWords = NodeAction.itemArguments(RegistroAction(item: id, verb: .answer, option: "a@2", version: 2))
            t.expect(phoneWords.contains("--version 2"), phoneWords)
        },

        TestCase("An agent that asks again is told which question was answered and when, by new, show and the courier; with other options it is asked anew") { t in
            let h = A.home()
            guard let box = A.FakeBox(path: h.socket) else { return t.fail("no fake box") }
            defer { box.stop() }
            A.startSession(h)
            func write(_ title: String, _ options: [String], _ at: Double) -> String {
                guard case .wrote(let events, let id) = RegistroCommand.voce(["new", "--kind", "question", "--project", "shop", "--title", title, "--identity", "cap", "--session", A.session]
                                                                             + options.flatMap { ["--option", $0] }, now: t0 + at, state: h.store.state()) else { return "" }
                try? h.store.append(events)
                return RegistroCommand.storedId(events, echo: id, in: h.store.state())
            }
            let id = write("Cap at 60?", ["a=Sixty", "b=No"], 0)
            t.expectNil(D.press(h, RegistroAction(item: id, verb: .answer, option: "a", version: 1), at: t0 + 60))
            let f = DateFormatter()
            f.locale = Locale(identifier: "en_US_POSIX")
            f.dateFormat = "d MMM"
            let day = f.string(from: t0 + 60)
            t.expect(texts(box, 1).first?.contains("\nAnswered on \(day) to: «Cap at 60?»\n") == true, "\(texts(box, 1))")
            t.expectEqual(write("Cap at 80?", ["a=Sixty", "b=No"], 120), "\(id) already answered: a\nAnswered on \(day) to: «Cap at 60?»")
            let shown = A.shown(h, id, now: t0 + 130)
            t.expect(shown.contains("\"answered\":\"Answered on \(day) to: «Cap at 60?»\""), shown)
            t.expectEqual(write("Cap at 80?", ["a=Eighty", "b=No"], 180), id, "asked anew, in the same item")
            t.expectEqual(h.store.state()[id]?.isOpen, true)
            t.expect(!A.shown(h, id, now: t0 + 190).contains("Answered on"), "nothing answers it yet")
            t.expectEqual(box.settle(2).count, 1, "and nothing is carried for it")
        },

        TestCase("They wrote in the conversation: from the Mac's link, written once, for resolve; an agent cannot say it for them") { t in
            let h = A.home()
            guard let id = ask(h) else { return t.fail("not written") }
            let link = MacLinkClient(paths: h.paths, write: { _ in true })
            link.follow = { $0() }
            func resolve(_ at: Double) -> String { D.refused(RegistroCommand.voce(["resolve", "--item", id], now: t0 + at, state: h.store.state())) }
            t.expect(!resolve(1).isEmpty, "nothing said yet")
            for at in 2..<5 { link.take(MacNodeLink.encode(MacToNode(item: RegistroAction(item: id, verb: .spoke), at: t0 + Double(at))) ?? "") }
            t.expectEqual(h.store.load().events.count, 2, "a line after a line is one")
            t.expectEqual(resolve(6), "")
            t.expectEqual(AnswerCourier(paths: h.paths).run(now: t0 + 7).count, 0, "it travels nowhere")
            t.expectNil(RegistroCommand.action(["spoke", "--item", id, "--device", "mac"], inSession: true)?.device, "from inside a conversation it is nobody's")
            t.expectNil(RegistroCommand.action(["spoke", "--item", id])?.device, "nor with no device")
            t.expect(!D.refused(RegistroCommand.voce(["spoke", "--item", id, "--device", "mac"], now: t0 + 8, inSession: true)).isEmpty, "refused")
        },

        TestCase("The same visit and the window's words are read, and refused when they name nothing") { t in
            let h = A.home()
            guard let one = ask(h) else { return t.fail("not written") }
            func new(_ more: [String]) -> RegistroCommand.Outcome {
                RegistroCommand.voce(["new", "--kind", "only_you", "--project", "shop", "--title", "Sign"] + more, now: t0 + 1, state: h.store.state())
            }
            guard case .wrote(let events, _) = new(["--with", one, "--not-between", "15:00-22:00 after the final"]), case .created(let item)? = events.first?.change else { return t.fail("refused") }
            t.expectEqual(item.related, [one])
            t.expectEqual(item.notBetween?.label, "after the final")
            let two = ["--link", "https://example.com/pull/442", "--link-title", "#442", "--link", "https://example.com/pull/443", "--link-title", "#443"]
            guard case .wrote(let linked, _) = new(two), case .created(let both)? = linked.first?.change else { return t.fail("refused") }
            t.expectEqual(([both.link].compactMap { $0 } + (both.links ?? [])).map(\.label), ["Open #442", "Open #443"])
            t.expect(D.refused(new(two + ["--link", "javascript:alert(1)"])).contains("https or http"), "not an address")
            t.expect(D.refused(new(two + two)).contains("at most 3"), "too many")
            guard case .wrote(let named, _) = new(["--with", "\(one)=to Vercel"]), case .created(let same)? = named.first?.change else { return t.fail("refused") }
            t.expectEqual(same.related, [one])
            t.expectEqual(same.visit, [one: "to Vercel"])
            t.expect(D.refused(new(["--with", "\(one)="])).contains("not an item"), "no name after the sign")
            t.expect(D.refused(new(["--with", one + "=" + String(repeating: "x", count: 41)])).contains("40 characters"), "too long")
            t.expect(D.refused(new(["--with", "nope"])).contains("not an item still in the Inbox"), "one that is not there")
            t.expectEqual(D.refused(new(["--with", one, "--with", one, "--with", one, "--with", one])), "at most 3 --with")
        },

        TestCase("The phone sets the language with the op of the other preferences, with no Mac at all, and reads it back in the Inbox") { t in
            let h = A.home()
            _ = ask(h)
            let source = NodeSource(identity: F.node, mode: .files, paths: h.paths, version: "test", startedAt: t0)
            let phone = V1Peer(device: "phone", role: .read)
            t.expectNil(source.inbox(at: t0)?.language, "nothing chosen")
            let choose = V1Command(action: .language, name: "it")
            t.expectNil(choose.problem)
            t.expectNil(source.perform(choose, by: phone, at: t0 + 1)?.message)
            t.expectEqual(source.inbox(at: t0 + 2)?.language, "it")
            t.expectEqual(LanguageFile.sentence(h.paths), "Write new items in Italian; reply to the person in the language of their message.")
            for bad in [nil, "", "Italian please", "it; rm -rf x"] as [String?] { t.expectNotNil(V1Command(action: .language, name: bad).problem, bad ?? "nothing") }
            _ = source.perform(V1Command(action: .language, name: "system"), by: phone, at: t0 + 3)
            t.expectNil(LanguageFile.sentence(h.paths), "system, and no Mac heard: none is asked for")
            t.expectEqual(V1Action.language.needsSession, false)
        },

        TestCase("The language on a node: what the person chose, or what the Mac says; a node alone asks for none") { t in
            let h = A.home()
            t.expectNil(LanguageFile.sentence(h.paths))
            _ = MacLines.apply(MacToNode(settings: MacNodeSettings(language: "it-IT"), at: t0), paths: h.paths)
            t.expectEqual(LanguageFile.tag(h.paths), "it-IT")
            t.expectEqual(try? LanguageFile.set("fr", paths: h.paths, now: t0 + 1), true)
            t.expectEqual(LanguageFile.tag(h.paths), "fr")
            t.expectEqual(try? LanguageFile.set("not a tag", paths: h.paths, now: t0 + 2), false)
            t.expectEqual(LanguageFile.tag(h.paths), "fr")
        },
    ])
}
