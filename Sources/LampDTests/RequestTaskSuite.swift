import Foundation
import LampBoardCore
@testable import LampDKit
import TestKit

/// A request and its task (A-I14), and one overtaken by a newer word (A-I18). Cases of
/// Paperclip's `issue-thread-interactions-service` (svc), `attention-current-cards` (cards),
/// `issue-thread-interactions` (unit) and `historical-task-questions` (hist), by line.
enum RequestTaskSuite {

    typealias Q = RequestCircuitSuite

    /// A task carrying an item, one run of it, and where its work stands.
    static func task(_ lampd: RealLampD, _ id: String, work: WorkState? = .inProgress, status: String = "ready") {
        let now = Date()
        try? Q.store(lampd)?.write { tx in
            let spec = TaskSpec(id: id, adapter: .claude, folder: "/w/shop", instructions: "x")
            try tx.insert(Engine.Execution(id: id, item: work == nil ? nil : "work-\(id)", origin: "auto", status: status, spec: spec, createdAt: now, updatedAt: now))
            try tx.insert(Engine.Run(execution: id, n: 1, state: .running, unit: "u", account: "a", at: now))
            if let work { try tx.insert(Engine.Work(item: "work-\(id)", project: "shop", state: work, at: now)) }
        }
    }

    static func end(_ lampd: RealLampD, _ id: String, _ event: WorkState.Event) {
        try? Q.store(lampd)?.write { tx in
            guard let work = try tx.get(Engine.Work.self, "work-\(id)") else { return }
            _ = try tx.move(Engine.Work.self, "work-\(id)", seen: work.state, event: event, by: "test")
        }
    }

    static func ask(_ lampd: RealLampD, _ id: String, _ request: String, of task: String) -> RealLampD.Out {
        Q.file(lampd, id, request.replacingOccurrences(of: #"{"kind""#, with: #"{"sourceRun":"\#(task)#1","parallel":true,"kind""#))
    }

    static func say(_ lampd: RealLampD, _ id: String) { lampd.run(["item", "say", "--item", id, "--text", "Figure it out yourself", "--device", "iphone"]) }

    static func sweep(_ lampd: RealLampD) -> (closed: [String], failed: Int)? { try? Q.desk(lampd).closeWithTask(Q.state(lampd), now: Date()) }

    static func word(_ what: String? = nil, by: String = "you", at: Date = Date(timeIntervalSince1970: 1_800_000_100)) -> ItemMessage {
        ItemMessage(id: UUID().uuidString, by: by, text: "x", at: at, what: what)
    }

    static func entry(_ messages: [ItemMessage]) -> RegistroState.Entry {
        let item = RegistroItem(id: "q", kind: .question, title: "q", owner: ItemOwner(project: "shop"), account: "a", author: "x",
                                source: ItemSource(text: "q", via: "lampd item"), createdAt: Date(timeIntervalSince1970: 1_800_000_000))
        let events = [RegistroEvent(at: item.createdAt, .created(item))] + messages.map { RegistroEvent(at: $0.at, .said(item: "q", message: $0, back: nil)) }
        return RegistroState(events: events)["q"]!
    }

    static let suite = TestSuite("lampd: a request and its task", [

        // theirs: server/src/__tests__/issue-thread-interactions-service.test.ts › issueThreadInteractionService › refuses to create an interaction on a closed issue
        TestCase("svc :2305: nothing is asked for a closed task; what is not a run's is asked as ever") { t in
            guard let lampd = RealLampD(t) else { return }
            task(lampd, "done", work: .done)
            task(lampd, "gone", work: .cancelled)
            task(lampd, "free", work: nil, status: "done")
            for id in ["done", "gone", "free"] {
                let out = ask(lampd, "q-\(id)", Q.confirm, of: id)
                t.expectEqual(out.code, 1, id)
                t.expect(out.err.contains("its task is closed"), out.err)
                t.expectNil(Q.state(lampd)["q-\(id)"])
            }
            task(lampd, "failed", work: nil, status: "failed")
            t.expectEqual(ask(lampd, "q-failed", Q.confirm, of: "failed").code, 0, "it may go on")
            t.expectEqual(Q.file(lampd, "person", Q.boxes).code, 0)
        },

        // theirs: server/src/__tests__/attention-current-cards.test.ts › attention current cards (PAP-749 task 2a) › expires pending cards on closed tasks once, and a second sweep changes nothing
        // theirs: server/src/services/issue-thread-interactions.test.ts › issueThreadInteractionService › expires pending interactions when the issue is terminal
        TestCase("cards :635 and unit :375: closed once with their task, a second sweep nothing; history on a done one and what is open stay") { t in
            guard let lampd = RealLampD(t) else { return }
            for id in ["cancelled", "done", "answered", "open"] { task(lampd, id) }
            for (item, request, of) in [("c1", Q.confirm, "cancelled"), ("c2", Q.question("q", "Why?"), "cancelled"), ("d1", Q.confirm, "done"),
                                        ("h1", Q.question("q", "Which?"), "answered"), ("o1", Q.confirm, "open")] {
                t.expectEqual(ask(lampd, item, request, of: of).code, 0, item)
            }
            say(lampd, "h1")
            say(lampd, "c2")
            end(lampd, "cancelled", .cancel)
            end(lampd, "done", .finish)
            end(lampd, "answered", .finish)
            t.expectEqual(sweep(lampd)?.closed.sorted(), ["c1", "c2", "d1"])
            for id in ["c1", "c2", "d1"] {
                t.expectEqual(Q.row(lampd, id)?.state, .expired, id)
                t.expectEqual(Q.result(lampd, id)["outcome"] as? String, "task_closed", id)
                let entry = Q.state(lampd)[id]
                t.expectEqual(entry?.closed?.reason, .taskClosed, id)
                t.expectEqual(entry?.closedBy, "lampd", "a rule's, never the person's")
                t.expect(entry?.log.last?.text.contains("Closed with its task") == true, "each has its line: \(String(describing: entry?.log.last?.text))")
            }
            for id in ["h1", "o1"] { t.expectEqual(Q.row(lampd, id)?.state, .pending, id) }
            let events = RegistroStore(paths: Q.desk(lampd).paths).load().events.count
            t.expectEqual(sweep(lampd)?.closed, [])
            t.expectEqual(RegistroStore(paths: Q.desk(lampd).paths).load().events.count, events, "and nothing is written")
            t.expectEqual(Q.respond(lampd, "h1", #"{"answers":[{"questionId":"q","optionIds":["a"]}]}"#).code, 0, "history is answered after the end")
        },

        // theirs: server/src/__tests__/attention-current-cards.test.ts › attention current cards (PAP-749 task 2a) › keeps sweeping and logs what closed when one card on an issue cannot expire
        TestCase("cards :685: one that cannot be closed stops no other, and is counted") { t in
            guard let lampd = RealLampD(t) else { return }
            for id in ["a", "b"] { task(lampd, id) }
            t.expectEqual(ask(lampd, "one", Q.confirm, of: "a").code, 0)
            t.expectEqual(ask(lampd, "two", Q.confirm, of: "b").code, 0)
            end(lampd, "a", .cancel)
            end(lampd, "b", .cancel)
            try? Q.store(lampd)?.write { tx in _ = try tx.query("CREATE TRIGGER no_one BEFORE UPDATE ON requests WHEN OLD.item = 'one' BEGIN SELECT RAISE(ABORT, 'broken'); END") }
            t.expectEqual(sweep(lampd)?.closed, ["two"])
            t.expectEqual(sweep(lampd)?.failed, 1)
            t.expect(Q.state(lampd)["one"]?.isOpen == true, "with its write undone, its item is as it was")
            try? Q.store(lampd)?.write { tx in _ = try tx.query("DROP TRIGGER no_one") }
            t.expectEqual(sweep(lampd)?.closed, ["one"], "the next one takes it")
        },

        // theirs: server/src/__tests__/issue-thread-interactions-service.test.ts › issueThreadInteractionService › derives legacy pending interactions as expired on closed issues without mutating the GET
        TestCase("svc :3575: read before any sweep it is said as it is, nothing is written, and no answer is taken") { t in
            guard let lampd = RealLampD(t) else { return }
            task(lampd, "t")
            t.expectEqual(ask(lampd, "c", Q.boxes, of: "t").code, 0)
            end(lampd, "t", .finish)
            let shown = Q.show(lampd, "c")["request"] as? [String: Any]
            t.expectEqual(shown?["state"] as? String, "expired")
            t.expectEqual((shown?["result"] as? [String: Any])?["outcome"] as? String, "task_closed")
            t.expectEqual(Q.row(lampd, "c")?.state, .pending)
            let out = Q.respond(lampd, "c", #"{"decision":"accept"}"#)
            t.expectEqual(out.code, 1)
            t.expect(out.err.contains("closed with its task"), out.err)
            t.expectEqual(Q.row(lampd, "c")?.state, .pending)
        },

        TestCase("closed with its task is not Done: the Expired place, out of the badge, found by its page, and it opens again") { t in
            guard let lampd = RealLampD(t) else { return }
            task(lampd, "t")
            t.expectEqual(ask(lampd, "c", Q.boxes, of: "t").code, 0)
            end(lampd, "t", .cancel)
            t.expectEqual(lampd.run(["round"]).code, 0, "the round does it")
            let inbox = ItemReach.inbox(paths: Q.desk(lampd).paths, state: Q.state(lampd), now: Date(), heartbeat: Date())
            let row = inbox.rows.first { $0.id == "c" }
            t.expectEqual(row?.place?.view, "expired")
            t.expectEqual(row?.section, .history, "an app of 2.6 finds it in its History")
            t.expectEqual(RegistroInboxJSON.payload(inbox).counts?.todo, 0)
            func page(_ view: String?) -> [String] { ItemReach.done(paths: Q.desk(lampd).paths, DoneQuery(view: view), now: Date()).rows.map(\.id) }
            t.expectEqual(page("expired"), ["c"])
            t.expectEqual(page(nil), [], "it is not among the done")
            t.expectNil(DoneQuery(view: "expired").problem)
            t.expectEqual(CloseText.word(.taskClosed), "Closed with its task")
            t.expectEqual(lampd.run(["item", "reopen", "--item", "c"]).code, 0)
            t.expect(Q.state(lampd)["c"]?.isOpen == true, "open again")
            t.expectEqual(sweep(lampd)?.closed, [], "and not closed again by the next round")
            t.expectEqual(lampd.run(["item", "answer", "--item", "c", "--text", "w2", "--device", "phone"]).code, 0, "answered in words")
        },

        TestCase("a request filed inside a run's unit carries that run, whatever it says of itself") { t in
            guard let lampd = RealLampD(t) else { return }
            let bin = lampd.home + "/bin", project = lampd.home + "/shop"
            for folder in [bin, project] { try? FileManager.default.createDirectory(atPath: folder, withIntermediateDirectories: true) }
            try? FileManager.default.createSymbolicLink(atPath: bin + "/lampd", withDestinationPath: lampd.binary)
            func script(_ name: String, _ text: String) { _ = FileManager.default.createFile(atPath: "\(bin)/\(name)", contents: Data(text.utf8), attributes: [.posixPermissions: 0o755]) }
            script("systemd-run", "#!/bin/bash\n( sleep 0.3; \"${@: -7}\" > \"$HOME/unit.log\" 2>&1 ) >/dev/null 2>&1 &\nexit 0\n")
            script("claude", """
            #!/bin/bash
            cat > /dev/null
            echo '{"type":"system","subtype":"init","session_id":"\(Q.agent)"}'
            lampd item new --project shop --id c --request '{"kind":"request_confirmation","sourceRun":"other#9","payload":{"version":1,"prompt":"Go on?"}}' > $HOME/asked 2>&1
            echo '{"type":"result","subtype":"success","is_error":false,"result":"Asked.","session_id":"\(Q.agent)","usage":{"input_tokens":1,"output_tokens":1}}'
            """)
            try? Data(#"{"id":"t1","adapter":"claude","folder":"\#(project)","instructions":"Ask."}"#.utf8).write(to: URL(fileURLWithPath: lampd.home + "/spec.json"))
            let out = RealLampD.run(lampd.binary, ["task", "start", "--spec", lampd.home + "/spec.json"], home: lampd.home, path: bin + ":/usr/bin:/bin")
            t.expectEqual(out.code, 0, out.out + out.err)
            let end = Date().addingTimeInterval(15)
            while Q.row(lampd, "c") == nil, Date() < end { Thread.sleep(forTimeInterval: 0.1) }
            t.expectEqual(Q.row(lampd, "c")?.sourceRun, "t1#1", (try? String(contentsOfFile: lampd.home + "/asked", encoding: .utf8)) ?? "nothing")
        },

        // theirs: server/src/services/native-runtime/historical-task-questions.test.ts › historical task questions › keeps old questions answerable without reminders or completion gates (chat=%s)
        // theirs: server/src/services/native-runtime/historical-task-questions.test.ts › historical task questions › keeps a real current question gated without commanding another reminder
        TestCase("hist :64 and :150: overtaken by the person's word it is history: pending, answerable, unchanged, and nothing waits for it") { t in
            guard let lampd = RealLampD(t) else { return }
            t.expectEqual(Q.file(lampd, "q", Q.question("q", "Which?")).code, 0)
            func historical() -> Bool { RequestStanding.isHistorical(Q.state(lampd)["q"]!, kind: .askUserQuestions) }
            t.expect(!historical(), "a current question")
            let before = Q.row(lampd, "q")
            say(lampd, "q")
            t.expect(historical(), "overtaken")
            t.expectEqual(Q.row(lampd, "q"), before, "nothing of it is changed")
            lampd.run(["item", "say", "--item", "q", "--text", "Doing it.", "--by", "qa"], session: Q.agent)
            let row = ItemReach.inbox(paths: Q.desk(lampd).paths, state: Q.state(lampd), now: Date(), heartbeat: Date()).rows.first { $0.id == "q" }
            t.expectEqual([row?.place?.view, row?.place?.group], ["waiting", "agent"], "not back in To do by itself")
            t.expectEqual(row?.place?.folded, true)
            lampd.run(["item", "say", "--item", "q", "--text", "Which one, then?", "--back"], session: Q.agent)
            t.expect(RequestStanding.guidance.contains("Follow the newer direction"), "the agent's words")
            t.expectEqual(Q.respond(lampd, "q", #"{"answers":[{"questionId":"q","optionIds":["a"]}]}"#).code, 0)
        },

        // theirs: server/src/services/native-runtime/historical-task-questions.test.ts › historical task questions › keeps a new input blocker active after the earlier question becomes historical
        // theirs: server/src/__tests__/confirmation-comment-resolution.test.ts › an older chat %s stays pending without gating a later reply
        TestCase("hist :286 and resolution :49: a question asked after the word still holds; a yes, a list and a verdict hold whatever is said") { t in
            let said = entry([word()])
            t.expectEqual(Engine.RequestKind.allCases.filter { RequestStanding.isHistorical(said, kind: $0) }, [.askUserQuestions], "hist :336, the four kinds")
            t.expectEqual(RequestStanding.gates([("old", .askUserQuestions, true, false), ("new", .askUserQuestions, false, false), ("yes", .requestConfirmation, false, false),
                                                 ("aside", .requestItemVerdicts, false, true)]), ["new", "yes"])
            let asked = RegistroState(events: [RegistroEvent(at: Date(timeIntervalSince1970: 1_800_000_000), .created(entry([]).item)),
                                               RegistroEvent(at: Date(timeIntervalSince1970: 1_800_000_100), .said(item: "q", message: word(), back: nil))])["q"]!
            var anew = asked
            anew.askedAt = Date(timeIntervalSince1970: 1_800_000_200)
            t.expect(!RequestStanding.isHistorical(anew, kind: .askUserQuestions), "asked anew after it")
        },

        // theirs: server/src/services/native-runtime/historical-task-questions.test.ts › historical task questions › does not mistake a %s comment for newer human direction
        TestCase("hist :299: what is not a newer direction of the person's is none: an agent's, a rule's, an answer, what is kept or taken back, earlier, another item's") { t in
            let same = Date(timeIntervalSince1970: 1_800_000_000)
            for (name, message) in [("agent", word(by: "agent")), ("rule", word(by: "rule")), ("answer", word("answer")), ("stale", word("stale")), ("takeback", word("takeback")),
                                    ("files", word("files")), ("asked", word("asked", by: "agent")), ("earlier", word(at: same.addingTimeInterval(-60))),
                                    ("late", word("late"))] {
                t.expect(!RequestStanding.isHistorical(entry([message]), kind: .askUserQuestions), name)
            }
            // Theirs compares moments, and the same one is not newer. Here the file has the order: a
            // word before the question was asked anew, in its very second, is not.
            let before = entry([word(at: same), word("asked", by: "agent", at: same)])
            t.expect(!RequestStanding.isHistorical(before, kind: .askUserQuestions), "the same moment, before it")
            t.expect(RequestStanding.isHistorical(entry([word(at: same)]), kind: .askUserQuestions), "the same moment, after it")
            t.expect(!RequestStanding.isHistorical(entry([]), kind: .askUserQuestions), "another item's word is not here")
            for what in [nil, "spoke"] as [String?] { t.expect(RequestStanding.isHistorical(entry([word(what)]), kind: .askUserQuestions), what ?? "a word") }
        },

        TestCase("a message that came into the conversation, and a transcript that grew, overtake nothing (D196)") { t in
            let item = entry([]).item
            var chain = item
            chain.owner.chain = ["s1"]
            let state = RegistroState(events: [RegistroEvent(at: item.createdAt, .created(chain)), RegistroEvent(at: item.createdAt.addingTimeInterval(60), .freeMessage(session: "s1"))])
            t.expect(!RequestStanding.isHistorical(state["q"]!, kind: .askUserQuestions), "not a word on the item")
        },

        // theirs: server/src/services/native-runtime/historical-task-questions.test.ts › historical task questions › expires questions on cancellation and rejects answers with stale task state (historical=%s)
        // theirs: server/src/services/native-runtime/historical-task-questions.test.ts › historical task questions › keeps current questions and governed confirmations closed on completion
        TestCase("hist :375 and :387: a cancelled task closes history too; a done one closes what is current and every yes") { t in
            t.expect(RequestStanding.closes(.cancelled, historical: true) && RequestStanding.closes(.cancelled, historical: false), "cancelled")
            t.expect(RequestStanding.closes(.done, historical: false) && !RequestStanding.closes(.done, historical: true), "done")
            t.expect(!RequestStanding.closes(.open, historical: false), "open")
        },

        TestCase("set aside by the person is history too, as theirs is: it holds nothing and may be answered") { t in
            guard let lampd = RealLampD(t) else { return }
            t.expectEqual(Q.file(lampd, "q", Q.question("q", "Which?")).code, 0)
            t.expectEqual(lampd.run(["item", "dismiss", "--item", "q", "--device", "iphone"]).code, 0)
            t.expect(RequestStanding.isHistorical(Q.state(lampd)["q"]!, kind: .askUserQuestions), "set aside")
            t.expectEqual(RequestStanding.gates([("q", .askUserQuestions, true, true)]), [])
        },
    ])
}
