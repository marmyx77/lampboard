import Foundation
import LampBoardCore
import TestKit

/// The requests' cards in the Hub (D345, approved mock 1 and 3): the real app, a machine that
/// judges what it is sent by the engine's own rule.
enum InboxCardE2ESuite {

    static func json(_ text: String) -> Engine.JSON { (try? JSONDecoder().decode(Engine.JSON.self, from: Data(text.utf8))) ?? .null }

    static func facts(_ kind: String, _ payload: String) -> RequestFacts { RequestFacts(kind: kind, state: "pending", payload: json(payload)) }

    static let forms: [(id: String, title: String, facts: RequestFacts)] = [
        ("form", "Checkout retries", facts("ask_user_questions", #"{"version":1,"questionSet":{"schema":"lampboard.question_set.v1","questions":[{"id":"a","prompt":"After a failed payment?","required":true,"answerMode":"single_select","options":[{"id":"r","label":"Retry once","recommended":true},{"id":"s","label":"Ask"}],"customAnswer":{"enabled":true}},{"id":"c","prompt":"Seconds?","required":true,"answerMode":"text","textValidation":{"inputType":"integer","minimum":5,"maximum":120}}]}}"#)),
        ("rename", "Rename a field?", facts("request_confirmation", #"{"version":1,"prompt":"Rename a field?","acceptLabel":"Rename it","rejectLabel":"Keep it","rejectRequiresReason":true}"#)),
        ("pages", "Which pages?", facts("request_checkbox_confirmation", #"{"version":1,"prompt":"Which pages?","acceptLabel":"Redirect them","options":[{"id":"a","label":"A"},{"id":"b","label":"B"},{"id":"c","label":"C"}],"defaultSelectedOptionIds":["a"],"minSelected":1,"maxSelected":2}"#)),
        ("photos", "Keep or drop", facts("request_item_verdicts", #"{"version":1,"prompt":"Keep or drop","items":[{"id":"x","label":"Mug"},{"id":"y","label":"Bag"},{"id":"z","label":"Cap"}]}"#)),
        ("sale", "Two tasks", facts("suggest_tasks", #"{"version":1,"tasks":[{"clientKey":"land","title":"Page"},{"clientKey":"copy","parentClientKey":"land","title":"Texts"}]}"#)),
        ("importer", "The old importer?", facts("decision", #"{"version":1,"title":"The old importer?","inputs":[{"id":"why","label":"Why","required":true}],"options":[{"id":"keep","label":"Keep it","style":"primary","effects":[]},{"id":"drop","label":"Stop it","style":"destructive","effects":[{"type":"stop_tree","item":"rename","staleness":"strict","reason":"{{input.why}}"}]}]}"#)),
        ("bad", "Unreadable", facts("request_confirmation", #"{"version":1,"promptt":"?"}"#)),
    ]

    static func suite(binaryURL: URL, port: UInt16) -> TestSuite {
        var app = AppUnderTest(binaryURL: binaryURL, port: port)
        let machine = InboxMachine(app)
        let domain = "com.lampboard.app.test.\(app.home.lastPathComponent)"

        func fresh(_ a: Assertions) -> Bool {
            app.stop()
            UserDefaults(suiteName: domain)?.removePersistentDomain(forName: domain)
            machine.reset()
            let live = ItemRoute(.live, name: "director", session: "s1", folder: "/work/shop")
            machine.routes = ["shop": live]
            for (index, form) in forms.enumerated() {
                machine.add(InboxFixture.item(form.id, .question, "shop", form.title, "") { _ in }, at: Date().addingTimeInterval(Double(index) - 600))
                machine.requests[form.id] = form.facts
            }
            app = AppUnderTest(binaryURL: binaryURL, port: port)
            app.headless = false
            app.beforeLaunch = { home in
                try? (try? JSONSerialization.data(withJSONObject: machine.payload))?.write(to: home.appendingPathComponent(".lampboard/test-inbox.json"))
            }
            machine.app = app
            guard (try? app.start()) != nil,
                  wait(10, until: { app.raw(method: "POST", path: AppConfig.hubOpenPath, body: #"{"session":"inbox"}"#).status == 204 }),
                  wait(8, until: { !machine.list("list").isEmpty }) else { a.fail("no instance"); return false }
            return true
        }

        func choose(_ id: String) { machine.press(["choose": "test/" + id]) }
        func card(_ key: String) -> Any? { (machine.page["card"] as? [String: Any])?[key] }
        func lines(_ key: String) -> [String] { card(key) as? [String] ?? [] }
        func word(_ key: String) -> String { card(key) as? String ?? "" }
        func press(_ act: String, _ a: Assertions, _ line: UInt = #line) { a.expectEqual(machine.press(["card": act]), 204, "\(act), line \(line)") }
        func write(_ field: String, _ text: String) { machine.press(["cardField": ["id": field, "text": text]]) }
        /// It left, after its six seconds cut short, and the machine took it.
        func leaves(_ a: Assertions, _ line: UInt = #line) -> RegistroAction? {
            a.expectEqual(machine.press(["press": "sendNow"]), 204, "held, line \(line)")
            return machine.receive().last
        }

        return TestSuite("The Inbox's cards", [

            // theirs: ui/src/lib/interaction-audience.test.ts › describeAttentionResolverAudience › stays silent rather than guessing a policy client-side
            TestCase("A-U05 the card's «who may answer» is the machine's, for each kind, the same as its row; nothing when the machine says nothing") { a in
                guard fresh(a) else { return }
                let kinds: [(name: String, said: AudienceWords.Said?, shown: String?)] = [
                    ("none", nil, nil),
                    ("only-you", AudienceWords.said(.init(requested: .humanOnly, effective: .humanOnly)), "Only you can answer"),
                    ("anyone", AudienceWords.said(.init(requested: .anyone, effective: .anyone)), "Anyone can answer"),
                    ("not-creator", AudienceWords.said(.init(requested: .notCreator, effective: .notCreator), creator: "ada"), "Anyone but ada can answer"),
                    ("a-role", AudienceWords.said(.init(requested: .anyone, effective: .anyone), addressee: "shop/release"), "Only shop/release or you can answer"),
                ]
                for kind in kinds {
                    machine.requests["rename"]?.mayAnswer = kind.said
                    machine.say()
                    choose("rename")
                    a.expect(wait(4) { (card("audience") as? String) == kind.shown }, "\(kind.name): \(String(describing: card("audience")))")
                    if let shown = kind.shown {
                        a.expect(machine.list("rows").contains { $0.hasPrefix("Rename a field?") && $0.contains(shown) }, "\(kind.name), its row: \(machine.list("rows"))")
                        let line = machine.text("mayAnswer")
                        a.expect(!line.isEmpty && (kind.name == "only-you") == line.hasPrefix("Only you"), "\(kind.name): the page's line says the same: \(line)")
                    }
                    if let folder = ProcessInfo.processInfo.environment["LAMPBOARD_E2E_SHOTS"] {
                        _ = machine.wish(["inbox": ["picture": "u05-\(kind.name).png"]])
                        try? FileManager.default.copyItem(at: app.home.appendingPathComponent(".lampboard/u05-\(kind.name).png"),
                                                          to: URL(fileURLWithPath: folder).appendingPathComponent("u05-\(kind.name).png"))
                    }
                }
            },

            TestCase("a form: what is missing is said where it is, the proposals fill it, it leaves once and the card goes") { a in
                guard fresh(a) else { return }
                choose("form")
                a.expectEqual(machine.list("options"), [], "no plain choice beside the form")
                a.expectEqual(word("summary"), "0 of 2 answered")
                press("send", a)
                a.expectEqual(lines("asks"), ["After a failed payment? | -Retry once *, -Ask, -Something else | ! Choose one.", "Seconds? |  | ! Write a number."])
                a.expectEqual(machine.take().count, 0, "nothing left")
                press("propose", a)
                write("word.c", "20")
                a.expectEqual(word("summary"), "2 of 2 answered")
                a.expect(wait(3) { machine.list("rows").contains { $0.hasPrefix("Checkout retries") && $0.contains("· 2 of 2 answered") } }, "the row says it: \(machine.list("rows"))")
                press("send", a)
                a.expectEqual(card("drawn") as? Bool, false, "held: its card is put away")
                guard let sent = leaves(a) else { return a.fail("nothing left") }
                a.expectEqual(sent.verb, .respond)
                a.expectEqual(machine.wishes, [], "the engine takes it")
                a.expectEqual(machine.requests["form"]?.state, "answered")
                a.expect(wait(4) { machine.list("tabs").first == "To do 6" }, "out of To do: \(machine.list("tabs"))")
            },

            TestCase("a no with its reason; Undo within the six seconds leaves everything as it was marked") { a in
                guard fresh(a) else { return }
                choose("rename")
                a.expectEqual([word("yes"), word("no")], ["Rename it", "Keep it"])
                press("no", a)
                press("sendNo", a)
                a.expectEqual(word("refusal"), "Why not? | needed, director reads it | Write why. director needs it to choose another way.")
                write("why", "Two clients read it")
                press("sendNo", a)
                a.expectEqual(machine.press(["press": "cancel"]), 204, "undone")
                a.expectEqual(machine.take().count, 0)
                a.expect(word("refusal").hasPrefix("Why not?"), "still open, its words kept: \(word("refusal"))")
                press("sendNo", a)
                a.expectEqual(leaves(a)?.verb, .respond)
                a.expectEqual(machine.requests["rename"]?.state, "rejected")
            },

            TestCase("a list within its limits, work with its parents, verdicts in two sittings") { a in
                guard fresh(a) else { return }
                choose("pages")
                press("mark:b", a); press("mark:c", a)
                a.expectEqual(lines("list").prefix(2).map { $0 }, ["3 of 3 chosen", "1 too many"])
                a.expect(machine.press(["card": "yes"]) != 204, "past its limit nothing is pressed")
                press("mark:a", a); press("yes", a)
                _ = leaves(a)
                a.expectEqual(machine.requests["pages"]?.state, "accepted")
                choose("sale")
                press("markNone", a); press("mark:copy", a)
                a.expectEqual(lines("tree").dropFirst(2).map { $0 }, ["+Page", " +Texts"])
                press("yes", a)
                _ = leaves(a)
                a.expectEqual(machine.requests["sale"]?.state, "accepted")
                choose("photos")
                press("verdict:x:approve", a); press("verdict:y:reject", a); press("sendVerdicts", a)
                a.expectEqual(machine.take().count, 0, "a drop needs its reason")
                write("reason.y", "Creased")
                press("sendVerdicts", a)
                a.expectEqual(machine.receive().count, 1, "some now, at once")
                a.expect(wait(4) { lines("things").contains("Bag: Dropped, sent") }, "\(lines("things"))")
                press("verdictRest", a); press("sendVerdicts", a)
                _ = leaves(a)
                a.expectEqual(machine.requests["photos"]?.state, "answered")
                a.expectEqual(machine.wishes, [])
            },

            TestCase("a destructive choice: opened, its word and the typed one needed, then it leaves; none of these is a skip") { a in
                guard fresh(a) else { return }
                choose("importer")
                a.expectEqual(lines("options").first?.hasPrefix("1 Keep it *"), true)
                press("option:drop", a)
                a.expect(lines("options").last?.contains("open: Why (needed), type stop (off)") == true, "\(lines("options"))")
                a.expect(machine.press(["card": "go:drop"]) == 204 && machine.take().isEmpty, "its words first")
                write("word.why", "Nobody uses it"); write("typed", "stop")
                press("go:drop", a)
                let sent = leaves(a)
                a.expectEqual(sent?.response, json(#"{"optionId":"drop","inputs":{"why":"Nobody uses it"}}"#))
                a.expectEqual(machine.wishes, [])
            },

            TestCase("the keys 1 and 2 are the card's buttons, and no key is taken while something is written") { a in
                guard fresh(a) else { return }
                choose("rename")
                a.expectEqual(machine.press(["key": "2"]), 204)
                a.expect(word("refusal").hasPrefix("Why not?"), "2 opens the no")
                a.expectEqual(machine.press(["key": "1"]), 204)
                a.expectEqual(leaves(a)?.verb, .respond)
                a.expectEqual(machine.requests["rename"]?.state, "accepted")
            },

            TestCase("refused: why, over the card, with what was marked kept; no link: kept, sent again by one press") { a in
                guard fresh(a) else { return }
                choose("rename")
                press("no", a); write("why", "Late"); press("sendNo", a)
                a.expectEqual(machine.press(["press": "sendNow"]), 204)
                a.expect(wait(4) { machine.press(["refuseCard": ["item": "rename", "why": "rename is accepted already", "code": "already_answered", "by": "iPhone", "answer": "Rename it"]]) == 204
                    && word("refused").hasPrefix("Already answered from your iPhone") }, word("refused"))
                a.expect(word("refusal").hasPrefix("Why not?"), "kept as it was marked")
                _ = machine.take()
                machine.press(["offline": true])
                press("sendNo", a)
                a.expectEqual(machine.list("thread").last?.contains("kept here, not sent"), true)
                a.expectEqual(machine.take().count, 0)
                machine.press(["offline": false])
                a.expectEqual(machine.press(["press": "resend"]), 204)
                a.expectEqual(leaves(a)?.verb, .respond)
            },

            TestCase("what is marked is there after the app is opened again, and nothing has left") { a in
                guard fresh(a) else { return }
                choose("form")
                press("pick:a:custom", a); write("word.a", "Hold it")
                Thread.sleep(forTimeInterval: 1)
                app.crash()
                guard app.startAgain(), wait(10, until: { app.raw(method: "POST", path: AppConfig.hubOpenPath, body: #"{"session":"inbox"}"#).status == 204 }),
                      wait(8, until: { !machine.list("list").isEmpty }) else { return a.fail("not again") }
                choose("form")
                a.expect(lines("asks").first?.contains("+Something else") == true, "\(lines("asks"))")
                a.expectEqual(machine.take().count, 0)
            },

            TestCase("A-A16: a failed run's card of lampd's own: «Try once more» sends its step, once, and nothing to copy") { a in
                guard fresh(a) else { return }
                machine.add(InboxFixture.item("failed-t1", .problem, "shop", "Search index failed 3 times", "Out of memory each time.") { item in
                    item.author = "lampd"
                    item.source = ItemSource(text: "out of memory", via: ItemSource.executor)
                    item.step = "lampd task retry --id t1"
                }, at: Date().addingTimeInterval(-3600))
                machine.say()
                choose("failed-t1")
                a.expectEqual(machine.list("options"), ["1 Try once more *", "2 Drop it"])
                a.expectEqual(machine.list("steps"), [], "not a command to copy")
                a.expectEqual(machine.press(["key": "1"]), 204, "its key")
                a.expectEqual(machine.receive().map(\.verb), [.step])
                a.expectEqual(machine.text("sent"), "Asked of test. The card goes when a newer run starts.")
            },

            TestCase("«Drop it» on a failed run's card: key 2 sends drop, once, and says nothing starts it again") { a in
                guard fresh(a) else { return }
                machine.add(InboxFixture.item("failed-d", .problem, "shop", "Search index failed 3 times", "Out of memory each time.") { item in
                    item.author = "lampd"
                    item.source = ItemSource(text: "out of memory", via: ItemSource.executor)
                    item.step = "lampd task retry --id t1"
                }, at: Date().addingTimeInterval(-3600))
                machine.say()
                choose("failed-d")
                a.expectEqual(machine.press(["key": "2"]), 204, "its key")
                a.expectEqual(machine.receive().map(\.verb), [.drop])
                a.expectEqual(machine.text("sent"), "Asked of test. Dropped: nothing starts it again.")
            },

            TestCase("A-A22: the failed run leads the blocked work of its role: on its page «Comes with it», counted once, and the other in its words") { a in
                guard fresh(a) else { return }
                machine.add(InboxFixture.item("failed-q", .problem, "shop", "qa's run failed 3 times", "It stopped at the same test.") { item in
                    item.author = "lampd"
                    item.source = ItemSource(text: "x", via: ItemSource.executor)
                    item.owner = ItemOwner(project: "shop", role: "qa")
                    item.identityKey = "executor:failed:shop/qa"
                }, at: Date().addingTimeInterval(-3600))
                machine.add(InboxFixture.item("held-q", .problem, "shop", "Refund test holds 1 piece of work", "It goes on when qa runs.") { item in
                    item.author = "lampd"
                    item.source = ItemSource(text: "x", via: ItemSource.executor)
                    item.owner = ItemOwner(project: "shop", role: "qa")
                    item.identityKey = "attention:blocker:refund"
                }, at: Date().addingTimeInterval(-3600))
                machine.say()
                choose("failed-q")
                let comes = machine.list("comes")
                a.expectEqual(comes.first, "Comes with it · counted once")
                a.expect(comes.dropFirst().first?.hasPrefix("Refund test waits for it | Blocker, goes on when it passes") == true, "\(comes)")
                choose("held-q")
                a.expectEqual(machine.list("comes"), [], "the one that comes with it says nothing of its own")
            },

            TestCase("one that cannot be read: alone, its agent asked again in words; skipped and set aside from the dots; an older lampd draws the plain page") { a in
                guard fresh(a) else { return }
                choose("bad")
                a.expectEqual(word("summary"), "cannot be read")
                press("askAgain", a)
                let said = leaves(a)
                a.expectEqual([said?.verb.rawValue, said?.text], ["say", "Your question cannot be read here. Ask me again."])
                choose("rename")
                press("skip", a)
                a.expectEqual(leaves(a)?.verb, .skip)
                choose("pages")
                press("setAside", a)
                a.expectEqual(leaves(a)?.verb, .dismiss)
                machine.can = machine.can.filter { $0 != "request" }
                machine.say()
                choose("form")
                a.expect(card("drawn") == nil, "no card")
                a.expect(machine.press(["card": "send"]) != 204, "nothing is sent to a machine that does not take it")
            },
        ])
    }

    private static func wait(_ seconds: TimeInterval, until condition: () -> Bool) -> Bool {
        let deadline = Date().addingTimeInterval(seconds)
        repeat {
            if condition() { return true }
            Thread.sleep(forTimeInterval: 0.1)
        } while Date() < deadline
        return false
    }
}
