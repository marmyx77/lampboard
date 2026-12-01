import Foundation
import LampBoardCore
@testable import LampDKit
import TestKit

/// One question, one answer, one signal, on a machine (D206, D207): the circuits
/// of the loops bench (29 November 2026) — the executor and the net over the same
/// turn, two devices, a key used twice, a question put off, five hundred blocks.
enum OneAnswerSuite {

    typealias X = ExecutorSuite
    typealias A = AnswerCourierSuite

    static let sid = "5b1f2c3d-0000-4000-8000-000000000001"

    /// A Claude run's output: one message, as `claude -p` streams it.
    static func stream(_ text: String, message: String, session: String = sid) -> [String] {
        let said = text.replacingOccurrences(of: "\n", with: "\\n")
        return [#"{"type":"system","subtype":"init","session_id":"\#(session)"}"#,
                #"{"type":"assistant","session_id":"\#(session)","parent_tool_use_id":null,"message":{"id":"\#(message)","role":"assistant","content":[{"type":"text","text":"\#(said)"}],"usage":{"input_tokens":1,"output_tokens":1}}}"#,
                #"{"type":"assistant","session_id":"\#(session)","parent_tool_use_id":"toolu_1","message":{"id":"msg_sub","role":"assistant","content":[{"type":"text","text":"sub"}]}}"#,
                #"{"type":"result","subtype":"success","is_error":false,"session_id":"\#(session)","result":"\#(said)","total_cost_usd":0.01}"#]
    }

    /// The same message as the conversation's file keeps it, the file quiet since.
    static func transcript(_ p: LampDPaths, _ text: String, message: String, cwd: String, at: Date, session: String = sid) {
        let dir = p.claudeDirectory + "/projects/-work"
        try? FileManager.default.createDirectory(atPath: dir, withIntermediateDirectories: true)
        let record: [String: Any] = ["type": "assistant", "uuid": UUID().uuidString, "timestamp": ISO8601DateFormatter().string(from: at), "cwd": cwd,
                                     "sessionId": session, "message": ["id": message, "role": "assistant", "content": [["type": "text", "text": text]]]]
        let line = String(decoding: (try? JSONSerialization.data(withJSONObject: record)) ?? Data(), as: UTF8.self) + "\n"
        _ = FileManager.default.createFile(atPath: "\(dir)/\(session).jsonl", contents: Data(line.utf8))
        try? FileManager.default.setAttributes([.modificationDate: at], ofItemAtPath: "\(dir)/\(session).jsonl")
    }

    static let ask = "QUESTION FOR YOU: Which colour?\nPROPOSAL: Use blue\nDEADLINE: 2027-06-01 10:00"

    /// lampd itself, in a home of its own.
    struct Lampd {
        let home = NSTemporaryDirectory() + "one-\(UUID().uuidString)"
        let binary = ProcessInfo.processInfo.environment["LAMPD_BIN"]
            ?? URL(fileURLWithPath: CommandLine.arguments[0]).deletingLastPathComponent().appendingPathComponent("LampD").path

        func start(_ args: [String]) -> (Process, Pipe, Pipe)? {
            let process = Process(), out = Pipe(), err = Pipe()
            process.executableURL = URL(fileURLWithPath: binary)
            process.arguments = args
            process.environment = ["HOME": home, ClaudeEngine.machineVariable: "cli", "LAMPBOARD_HOME": home, "PATH": "/nowhere"]
            process.standardInput = FileHandle.nullDevice
            process.standardOutput = out
            process.standardError = err
            return (try? process.run()) != nil ? (process, out, err) : nil
        }

        func end(_ run: (Process, Pipe, Pipe)?) -> (code: Int32, out: String, err: String) {
            guard let (process, out, err) = run else { return (-1, "", "not started") }
            process.waitUntilExit()
            func text(_ pipe: Pipe) -> String { String(decoding: pipe.fileHandleForReading.readDataToEndOfFile(), as: UTF8.self).trimmingCharacters(in: .whitespacesAndNewlines) }
            return (process.terminationStatus, text(out), text(err))
        }

        func callAsFunction(_ args: String...) -> (code: Int32, out: String, err: String) { end(start(args)) }
        func clean() { try? FileManager.default.removeItem(atPath: home) }
    }

    static let suite = TestSuite("lampd: one question, one answer", [

        TestCase("Q1: a run asks, the person answers within a minute, the net reads the run's transcript: the answer stands and starts the task again") { t in
            for message in ["msg_1", "msg_2"] {
                let p = X.home()
                X.config(p, #"{"executor":true}"#)
                let fake = X.FakeLauncher(paths: p)
                let ex = X.executor(p, fake)
                let spec = TaskSpec(id: "t1", adapter: .claude, folder: X.folder(p), instructions: "Paint it.")
                t.expectEqual(ex.start(spec, origin: .person, now: X.t0), .launched(run: 1, unit: "lampboard-task-t1"))
                ex.exec(id: "t1", run: 1, process: TaskRunnerSuite.FakeProcess(lines: stream(ask, message: "msg_1")),
                        claude: X.adapter(p), home: p.home, now: { X.t0 + 30 })
                guard let item = X.task(p, "t1")?.waitingOn.first else { return t.fail("nothing asked: \(String(describing: X.task(p, "t1")))") }
                // The same message, or (as 2.6.1 wrote) one whose id says nothing of it.
                transcript(p, ask, message: message, cwd: X.folder(p), at: X.t0 + 29)
                t.expectNil(ItemDeskSuite.press(A.Home(root: p.home, paths: p), RegistroAction(item: item, verb: .answer, text: "blue"), at: X.t0 + 90))
                let round = RegistroRound(paths: p, waker: TeamWaker(paths: p, executor: ex))
                _ = try? round.run(now: X.t0 + 150)
                let state = RegistroStore(paths: p).state()
                t.expectEqual(state.all.map { [$0.item.id, $0.closed?.reason.rawValue ?? "open", "×\($0.count)"] }, [[item, "answered", "×1"]], message)
                t.expectEqual(fake.units.count, 2, "\(message): the task is started again with it")
                let again = TaskRunnerSuite.FakeProcess(lines: stream("Done.", message: "msg_2"))
                ex.exec(id: "t1", run: 2, process: again, claude: X.adapter(p), home: p.home, now: { X.t0 + 160 })
                let told = again.invocations.last.map { String(decoding: $0.input, as: UTF8.self) } ?? ""
                t.expect(told.contains("the person answered: blue"), "\(message): and is told it: \(told)")
            }
        },

        TestCase("Q1: the net reads the turn before its run ends, and the person has answered: one question, and the task is told") { t in
            let p = X.home()
            X.config(p, #"{"executor":true}"#)
            let fake = X.FakeLauncher(paths: p)
            let ex = X.executor(p, fake)
            let round = RegistroRound(paths: p, waker: TeamWaker(paths: p, executor: ex))
            _ = ex.start(TaskSpec(id: "t1", adapter: .claude, folder: X.folder(p), instructions: "Paint it."), origin: .person, now: X.t0 + 60)
            transcript(p, ask, message: "msg_1", cwd: X.folder(p), at: X.t0 + 20)
            // Within a start's own time: a run not begun past it is lost and runs nothing (E-E14).
            _ = try? round.run(now: X.t0 + 120)
            guard let item = RegistroStore(paths: p).state().all.first?.item.id else { return t.fail("the net caught nothing") }
            t.expectNil(ItemDeskSuite.press(A.Home(root: p.home, paths: p), RegistroAction(item: item, verb: .answer, text: "blue"), at: X.t0 + 125))
            ex.exec(id: "t1", run: 1, process: TaskRunnerSuite.FakeProcess(lines: stream(ask, message: "msg_1")),
                    claude: X.adapter(p), home: p.home, now: { X.t0 + 130 })
            t.expectEqual(X.task(p, "t1")?.waitingOn, [item], "\(String(describing: X.task(p, "t1")?.reason))")
            _ = try? round.run(now: X.t0 + 240)
            t.expectEqual(RegistroStore(paths: p).state().all.map { [$0.item.id, $0.closed?.reason.rawValue ?? "open", "×\($0.count)"] }, [[item, "answered", "×1"]])
            t.expectEqual(fake.units.count, 2, "started again with it")
        },

        TestCase("Q1: a live session asks with lampd item and says it again at the end of its turn: one question, answered before its words are read or not") { t in
            for (words, answeredFirst) in [("Do you want the blue one?", true), ("Do you want the blue one?", false),
                                           ("QUESTION FOR YOU: Do you want the blue one?", true), ("QUESTION FOR YOU: Do you want the blue one?", false)] {
                let h = A.home()
                let title = "Do you want the blue one?"
                guard let id = ItemDeskSuite.new(h, ["--kind", "question", "--project", "shop", "--title", title, "--session", A.session], at: A.t0) else { return t.fail("not written") }
                transcript(h.paths, "I looked at it.\n\n\(words)", message: "msg_1", cwd: "/work/shop", at: A.t0 + 10, session: A.session)
                if answeredFirst { t.expectNil(ItemDeskSuite.press(h, RegistroAction(item: id, verb: .answer, text: "yes"), at: A.t0 + 60)) }
                _ = try? RegistroRound(paths: h.paths).run(now: A.t0 + 120)
                t.expectEqual(h.store.state().all.map(\.item.id), [id], "\(words), answered first: \(answeredFirst)")
                // Asked after the answer, it is another question.
                guard answeredFirst else { continue }
                transcript(h.paths, "Painted.\n\n\(words)", message: "msg_2", cwd: "/work/shop", at: A.t0 + 300, session: A.session)
                try? FileManager.default.removeItem(atPath: h.paths.stateDirectory + "/collect.json")
                _ = try? RegistroRound(paths: h.paths).run(now: A.t0 + 420)
                t.expectEqual(h.store.state().all.count, 2, "\(words): said after it was answered")
            }
        },

        TestCase("Q3: two devices answer at once, with lampd itself: one wins, the other is told which, the winner's retry is taken as done") { t in
            for _ in 0..<5 {
                let lampd = Lampd()
                defer { lampd.clean() }
                let id = lampd("item", "new", "--kind", "question", "--project", "shop", "--title", "Which?", "--option", "a=Blue", "--option", "b=Red").out
                t.expect(id.hasPrefix("shop-"), id)
                let both = [("a", "d1"), ("b", "d2")].map { lampd.start(["item", "answer", "--item", id, "--option", $0.0, "--device", $0.1]) }
                let ends = both.map { lampd.end($0) }
                t.expectEqual(ends.map(\.code).sorted(), [0, 1], "\(ends)")
                let won = ends[0].code == 0 ? 0 : 1
                let (option, device, label) = won == 0 ? ("a", "d1", "Blue") : ("b", "d2", "Red")
                t.expect(ends[1 - won].err.contains("already answered \"\(label)\" from \(device): that answer stands"), ends[1 - won].err)
                t.expect(lampd("item", "show", "--item", id).out.contains("\"answer\":\"\(option)\""), "the first stands")
                t.expectEqual(lampd("item", "answer", "--item", id, "--option", option, "--device", device).code, 0, "its retry")
                t.expectEqual(lampd("item", "answer", "--item", id, "--option", option, "--device", "d9").code, 1, "another device's")
                // What the iPhone runs over its action key, and all it reads of it.
                let phone = lampd("item", "answer", "--item", id, "--device", "phone", "--option", option)
                t.expectEqual([phone.code == 1 ? "refused" : "taken", phone.out], ["refused", "already answered \"\(label)\" from \(device): that answer stands; your words are kept here, not sent"])
                let lines = (try? String(contentsOfFile: lampd.home + "/.local/state/lampd/registro.jsonl", encoding: .utf8)) ?? ""
                t.expectEqual(lines.components(separatedBy: "\"answered\"").count - 1, 1, "one answer written")
            }
        },

        TestCase("A yes to a proposed role is the same from any device: taken, carried by the node, and the person's again with why when it cannot be made; never an agent's (D234)") { t in
            let lampd = Lampd()
            defer { lampd.clean() }
            func propose(_ role: String) -> String {
                lampd("item", "new", "--kind", "role_proposal", "--project", "shop", "--title", "Add a role: \(role)", "--proposal",
                      #"{"role":"\#(role)","name":"\#(role)","why":"Nobody follows up.","instructions":"You follow up.","tokens":300000}"#).out
            }
            let why = "shop has no team here: make one first, then add it again"
            for (role, device) in [("growth", "phone"), ("writer", "d1"), ("editor", "mac")] {
                let id = propose(role)
                t.expect(id.hasPrefix("shop-"), id)
                let yes = lampd("item", "answer", "--item", id, "--device", device, "--option", "add")
                t.expectEqual(yes.code, 0, "\(device): \(yes)")
                let shown = lampd("item", "show", "--item", id).out
                t.expect(shown.contains("\"open\":true") && shown.contains(why), "\(device): tried, and said why: \(shown)")
            }
            t.expectEqual(lampd("item", "answer", "--item", propose("seller"), "--device", "phone", "--option", "not_now").code, 0)
            // The same on every road: the desk's own step asks who it is.
            let h = A.home()
            let growth = RoleProposal(role: "growth", name: "Growth", why: "Nobody follows up.", instructions: "Follow up.", tokens: 300_000)
            try? h.store.append(RegistroEvent(at: A.t0, .created(growth.item(id: "p1", project: "shop", by: nil, account: "default", now: A.t0))))
            var desk = ItemDesk(paths: h.paths)
            desk.hire = { _ in }
            desk.caller = { .agent("run by claude") }
            for verb in [RegistroAction.Verb.answer, .close, .did] {
                let press = RegistroAction(item: "p1", verb: verb, option: verb == .answer ? RoleProposal.add : nil)
                t.expect(desk.refuse(press, device: "mac", now: A.t0 + 1)?.why.contains("only the person may answer a role proposal") == true, "\(verb)")
            }
            desk.caller = { .person }
            t.expectNil(desk.refuse(RegistroAction(item: "p1", verb: .answer, option: RoleProposal.add), device: "iphone-1", now: A.t0 + 1))
        },

        TestCase("Q3: the Mac's link and the phone's v1 say the same, and the push has no answer to give") { t in
            let h = A.home()
            guard let id = ItemDeskSuite.new(h, ["--kind", "question", "--project", "shop", "--title", "Which?", "--option", "a=Blue", "--option", "b=Red"]) else { return t.fail("not written") }
            let source = NodeSource(identity: F.node, mode: .files, paths: h.paths, version: "test", startedAt: A.t0)
            let phone = V1Peer(device: "iphone-1", role: .action)
            t.expectNil(source.act(RegistroAction(item: id, verb: .answer, option: "a"), by: phone, at: A.t0 + 1))
            t.expectNil(source.act(RegistroAction(item: id, verb: .answer, option: "a"), by: phone, at: A.t0 + 2), "its retry")
            t.expect(source.act(RegistroAction(item: id, verb: .answer, option: "b"), by: phone, at: A.t0 + 3)?.message.contains("already answered \"Blue\"") == true, "another answer")
            let said = ItemDeskSuite.Lines()
            let link = MacLinkClient(paths: h.paths, write: { said.add($0); return true })
            link.follow = { $0() }
            link.take(MacNodeLink.encode(MacToNode(item: RegistroAction(item: id, verb: .answer, option: "b"), at: A.t0 + 4)) ?? "")
            t.expectEqual(said.all.compactMap { MacNodeLink.decode(NodeToMac.self, $0)?.refused },
                          [ItemRefusal(item: id, why: "already answered \"Blue\" from iphone-1: that answer stands; your words are kept here, not sent", code: .alreadyAnswered,
                                       by: "iphone-1", at: A.t0 + 1, answer: "Blue")])
            t.expectEqual(h.store.state()[id]?.answer, "a")
            t.expect(!NodeAction.itemArguments(RegistroAction(item: id, verb: .answer, option: "b")).isEmpty, "the iPhone's key runs `lampd item answer`, the case above")
            // Between the question and the write: the one that comes second is refused there too.
            var refused: String?
            do { _ = try ItemDesk(paths: h.paths).write(RegistroAction(item: id, verb: .answer, option: "b"), device: "mac", now: A.t0 + 5) } catch { refused = "\(error)" }
            t.expect(refused?.contains("that answer stands") == true, refused ?? "written")
        },

        TestCase("Q3: an answer that did not arrive is given again, and one on its way is not") { t in
            let h = A.home()
            guard let id = ItemDeskSuite.new(h, ["--kind", "question", "--project", "shop", "--title", "Which?", "--session", A.session]) else { return t.fail("not written") }
            t.expectNil(ItemDeskSuite.press(h, RegistroAction(item: id, verb: .answer, text: "blue"), at: A.t0 + 1))
            t.expect(ItemDeskSuite.press(h, RegistroAction(item: id, verb: .answer, text: "red"), at: A.t0 + 1200)?.contains("already answered") == true, "at rest: it goes when it starts")
            t.expectNil(ItemDeskSuite.press(h, RegistroAction(item: id, verb: .answer, text: "red"), at: A.t0 + 2 * 3600), "past its hour the page offers it")
            t.expectEqual(h.store.state()[id]?.answer, "red")
        },

        TestCase("Asked anew between the look and the write: the answer to the first question is refused there too, and its words are kept (D200, D206)") { t in
            let h = A.home()
            func ask(_ option: String, _ at: Date) -> String? {
                ItemDeskSuite.new(h, ["--kind", "question", "--project", "shop", "--title", "Which?", "--identity", "w", "--option", option], at: at)
            }
            guard let id = ask("a=Blue", A.t0) else { return t.fail("not written") }
            let press = RegistroAction(item: id, verb: .answer, option: "a", version: 1)
            let desk = ItemDesk(paths: h.paths)
            t.expectNil(desk.refusal(press, device: "mac", now: A.t0 + 1), "it was the question")
            _ = ask("a=Red", A.t0 + 2)
            var refused: String?
            do { _ = try desk.write(press, device: "mac", now: A.t0 + 3) } catch { refused = "\(error)" }
            t.expectEqual(refused, RegistroState.Entry.staleWhy)
            let entry = h.store.state()[id]
            t.expectEqual(entry?.isOpen, true)
            t.expectEqual(entry?.thread.filter { $0.message.what == "stale" }.map(\.message.text), ["Blue"], "kept, once")
        },

        TestCase("An answer that did not arrive is not given again to what the item asked before: refused, and its words kept (D200, D206)") { t in
            let h = A.home()
            func ask(_ option: String, _ at: Date) -> String? {
                ItemDeskSuite.new(h, ["--kind", "question", "--project", "shop", "--title", "Which?", "--identity", "w", "--option", option, "--session", A.session], at: at)
            }
            guard let id = ask("a=Blue", A.t0), ask("a=Red", A.t0 + 1) != nil else { return t.fail("not written") }
            t.expectNil(ItemDeskSuite.press(h, RegistroAction(item: id, verb: .answer, option: "a@2"), at: A.t0 + 2))
            let late = A.t0 + 2 * 3600
            let old = RegistroAction(item: id, verb: .answer, option: "a", version: 1)
            t.expectEqual(ItemDeskSuite.press(h, old, at: late), RegistroState.Entry.staleWhy)
            ItemDesk(paths: h.paths).keep(old, device: "phone", now: late)
            let entry = h.store.state()[id]
            t.expectEqual(entry?.thread.filter { $0.message.what == "stale" }.map(\.message.text), ["Blue"], "kept")
            t.expectEqual(entry?.answer, "a", "the answer it has is the one to version 2")
            t.expectNil(ItemDeskSuite.press(h, RegistroAction(item: id, verb: .answer, option: "a@2"), at: late + 1), "that one goes again")
        },

        TestCase("An answer with a picture: its retry is taken as done, and another picture is another answer, refused (D197, D206)") { t in
            let h = A.home()
            guard let id = ItemDeskSuite.new(h, ["--kind", "question", "--project", "shop", "--title", "Which?"]) else { return t.fail("not written") }
            let files = ItemFiles(paths: h.paths, free: ItemModelSuite.room)
            func picture(_ byte: UInt8) -> String? {
                let kept: ItemFile? = try? files.store(ItemModelSuite.png + Data([byte]), item: id, name: "p.png")
                return kept?.id
            }
            guard let one = picture(1), let two = picture(2) else { return t.fail("no pictures") }
            func answer(_ ids: [String], _ text: String?, _ s: Double) -> String? {
                ItemDeskSuite.press(h, RegistroAction(item: id, verb: .answer, text: text, files: ids), at: A.t0 + s)
            }
            t.expectNil(answer([one], nil, 1))
            let lines = (try? String(contentsOfFile: h.store.path, encoding: .utf8))?.components(separatedBy: "\n").count
            t.expectNil(answer([one], nil, 2), "its retry")
            t.expectEqual((try? String(contentsOfFile: h.store.path, encoding: .utf8))?.components(separatedBy: "\n").count, lines, "written once")
            t.expectEqual(answer([two], nil, 3), "already answered with a picture from iPhone: that answer stands")
        },

        TestCase("Q2k: another question under a key already used is refused and said; the same write again is the same item") { t in
            let lampd = Lampd()
            defer { lampd.clean() }
            func ask(_ title: String, _ option: String, deadline: String) -> (code: Int32, out: String, err: String) {
                lampd("item", "new", "--kind", "question", "--project", "shop", "--title", title, "--option", option, "--idempotency", "k1", "--deadline", deadline)
            }
            let first = ask("Which?", "a=Blue", deadline: "+30m")
            t.expectEqual(first.code, 0)
            let retry = ask("Which?", "a=Blue", deadline: "+31m")
            t.expectEqual([retry.code == 0 ? "ok" : retry.err, retry.out], ["ok", first.out], "its retry, a minute later")
            for (title, option) in [("Which?", "a=Red"), ("Which size?", "a=Blue")] {
                let other = ask(title, option, deadline: "+30m")
                t.expectEqual(other.code, 1, "\(title) \(option)")
                t.expect(other.err.contains("--idempotency k1 already wrote \(first.out) «Which?»"), other.err)
            }
        },

        TestCase("Q6: a question put off and asked with other options comes back, with lampd itself; asked the same, it stays put off") { t in
            let lampd = Lampd()
            defer { lampd.clean() }
            func ask(_ options: String...) -> (code: Int32, out: String, err: String) {
                lampd.end(lampd.start(["item", "new", "--kind", "question", "--project", "shop", "--title", "Which?", "--identity", "which"] + options.flatMap { ["--option", $0] }))
            }
            func shown() -> Bool { lampd("inbox").out.contains("Which?") }
            let id = ask("a=Sixty", "b=No").out
            t.expect(shown(), "in front of the person")
            _ = lampd("item", "snooze", "--item", id, "--until", "+600m")
            t.expect(!shown(), "put off")
            t.expectEqual(ask("b=No", "a=Sixty").out, id)
            t.expect(!shown(), "the same question stays put off")
            t.expectEqual(ask("a=Eighty", "b=No").out, id, "the same item")
            t.expect(shown(), "back")
            let json = lampd("inbox", "--json").out
            t.expect(json.contains("Eighty") && !json.contains("Sixty\""), json)
            let stale = lampd("item", "answer", "--item", id, "--option", "a", "--device", "phone")
            t.expectEqual(stale.code, 1, "a press on the page as it was")
            t.expect(stale.err.contains("the question changed after you read it"), stale.err)
            let option = "a@2"
            t.expectEqual(lampd("item", "answer", "--item", id, "--option", option, "--device", "phone").code, 0)
            t.expect(lampd("item", "show", "--item", id).out.contains("\"answer\":\"a\""), "the agent reads its own id")
        },

        TestCase("Z1: five hundred blocks with no reason are one signal, gone when they are; the ones of 2.6.1 go too") { t in
            let p = X.home()
            X.config(p, #"{"executor":true,"teams":["shop"]}"#)
            // A team with no director that is started: nobody will pick these up.
            TeamSuite.teams(p, #"{"shop":{"mode":"flat","account":"default","folder":"\#(X.folder(p))"}}"#)
            let store = RegistroStore(paths: p)
            let blocks = (1...500).map { n in
                RegistroEvent(at: X.t0 - 600, .created(RegistroItem(
                    id: "b\(n)", kind: .blocked, title: "Block \(n)", owner: ItemOwner(project: "shop", role: "qa"), account: "default", author: "qa",
                    source: ItemSource(text: "x", via: "lampd item"), createdAt: X.t0 - 600)))
            }
            let old = RegistroItem(id: "absence-b1", kind: .problem, title: "Nobody will pick this up: b1", owner: ItemOwner(project: "shop", role: "qa"),
                                   account: "default", author: "lampd", source: ItemSource(text: "x", via: "invariant"), createdAt: X.t0 - 3600,
                                   identityKey: "shop:absence:b1", probeEvery: 600)
            try? store.append(blocks + [RegistroEvent(at: X.t0 - 3600, .created(old)), RegistroEvent(at: X.t0 - 60, .probe(identityKey: "shop:absence:b1", ok: false))])
            let round = RegistroRound(paths: p, waker: TeamWaker(paths: p, executor: X.executor(p, X.FakeLauncher(paths: p))))
            func signals() -> [RegistroState.Entry] { store.state().all.filter { $0.item.source.via == "invariant" && $0.isOpen } }
            for i in 0..<3 { _ = try? round.run(now: X.t0 + Double(i) * 120) }
            t.expectEqual(signals().map(\.item.identityKey), ["shop:absence"], "one, and the old one's check passed")
            t.expect(signals().first?.item.detail?.contains("and 497 more") == true, signals().first?.item.detail ?? "-")
            try? store.append((1...500).map { RegistroEvent(at: X.t0 + 400, .resolved(item: "b\($0)", by: "qa")) })
            for i in 0..<3 { _ = try? round.run(now: X.t0 + 480 + Double(i) * 120) }
            t.expectEqual(signals().count, 0, "gone with its cause")
        },

        TestCase("Z1: with a director that is started for them they are its work, and no signal; its failed run is one; its word takes it away") { t in
            let p = X.home()
            X.config(p, #"{"executor":true,"teams":["shop"]}"#)
            X.shop(p, adapter: X.adapter(p))
            TeamSuite.write(p, ["new", "--kind", "blocked", "--project", "shop", "--role", "qa", "--title", "Which staging?", "--id", "b1"], at: X.t0 - 600)
            let fake = X.FakeLauncher(paths: p)
            let ex = X.executor(p, fake)
            let round = RegistroRound(paths: p, waker: TeamWaker(paths: p, executor: ex))
            func signal() -> Bool { RegistroStore(paths: p).state().current(identity: "shop:absence")?.isOpen == true }
            var now = X.t0
            while fake.units.isEmpty, now < X.t0 + 600 {
                _ = try? round.run(now: now)
                t.expect(!signal(), "waits for its director")
                now += 120
            }
            guard let unit = fake.units.last else { return t.fail("the director was not started") }
            let id = String(unit.name.dropFirst(TaskExecutor.unitPrefix.count))
            let failing = X.answer(id, text: "no", outcome: "fail")
            ex.exec(id: id, run: 1, process: TaskRunnerSuite.FakeProcess(lines: [failing]), claude: nil, home: p.home, now: { now })
            _ = try? round.run(now: now + 120)
            t.expect(signal(), "its run failed, and nothing starts it again")
            try? RegistroStore(paths: p).append(RegistroEvent(at: now + 150, .directorNote(item: "b1", text: "Use the second one.")))
            for i in 2..<5 { _ = try? round.run(now: now + Double(i) * 120) }
            t.expect(!signal(), "it said what to do")
        },
    ])
}
