import AppKit
import Foundation
import LampBoardCore
import TestKit

/// The new Inbox in the Hub (D201), every path of the approved mock's own test: the
/// real app, a machine played by the test run, the mock's items under names of nobody.
enum InboxE2ESuite {

    static func suite(binaryURL: URL, port: UInt16) -> TestSuite {
        var app = AppUnderTest(binaryURL: binaryURL, port: port)
        let machine = InboxMachine(app)
        let domain = "com.lampboard.app.test.\(app.home.lastPathComponent)"

        func open() -> Bool { app.raw(method: "POST", path: AppConfig.hubOpenPath, body: #"{"session":"inbox"}"#).status == 204 }

        /// The app with the fixture as it starts: each case from the same items.
        func fresh(_ a: Assertions) -> Bool {
            app.stop()
            UserDefaults(suiteName: domain)?.removePersistentDomain(forName: domain)
            machine.reset()
            InboxFixture.fill(machine)
            // A process runs once: each case its own, on the same home emptied.
            app = AppUnderTest(binaryURL: binaryURL, port: port)
            app.headless = false
            app.beforeLaunch = { home in
                let data = try? JSONSerialization.data(withJSONObject: machine.payload)
                try? data?.write(to: home.appendingPathComponent(".lampboard/test-inbox.json"))
            }
            machine.app = app
            guard (try? app.start()) != nil, wait(10, until: open), wait(8, until: { machine.report()["centre"] as? String == "inbox" }),
                  wait(8, until: { !machine.list("list").isEmpty }) else { a.fail("no instance"); return false }
            return true
        }

        func press(_ id: String, _ a: Assertions, _ line: UInt = #line) { a.expectEqual(machine.press(["press": id]), 204, "press \(id), line \(line)") }
        func choose(_ id: String) { machine.press(["choose": "test/" + id]) }
        func box() -> String { machine.list("boxes").first ?? "" }
        func title() -> String { box().components(separatedBy: " | ").first ?? "" }
        func sections() -> [String] { machine.list("sections") }
        func tabs() -> [String] { machine.list("tabs") }

        /// A picture on the disk, as a hand would choose it.
        func picture(_ name: String) -> String {
            let url = app.home.appendingPathComponent(name)
            let png = "iVBORw0KGgoAAAANSUhEUgAAAAEAAAABCAYAAAAfFcSJAAAADUlEQVR42mNk+M9QDwADhgGAWjR9awAAAABJRU5ErkJggg=="
            try? Data(base64Encoded: png)?.write(to: url)
            return url.path
        }

        return TestSuite("The Inbox", [

            TestCase("three views, their sections, the badge all of To do, red only what did not arrive") { a in
                guard fresh(a) else { return }
                a.expectEqual(sections(), ["Decide · 3 · 3", "Do · 8 · 8", "Nobody is on it · 4 · 4"])
                a.expectEqual(machine.text("lead"), "3 to decide, 8 to do, about 37 min")
                a.expectEqual(tabs(), ["To do 15", "Waiting 1 red", "Done 0"])
                a.expectEqual((machine.report()["app"] as? [String: Any])?["badge"] as? String, "15", "the Dock says all of To do")
                a.expectEqual(machine.text("column"), "1 answer did not arrive")
                a.expectEqual(machine.text("chosen"), "test/spend", "the first is shown")
                Thread.sleep(forTimeInterval: 1.5)
                a.expectEqual((machine.report()["app"] as? [String: Any])?["fieldHasKeys"] as? Bool, false, "no field takes the keys as the Hub opens")
                a.expectEqual(machine.list("options"), ["1 Cap at 60 $ *", "2 Accept 115 $"])
                a.expectEqual(machine.text("leave"), "It goes on at 3.82 $ a day.")
                a.expectEqual(machine.text("goes"), "Goes into director, running now.")
                a.expectEqual(machine.text("hint"), "Write to director…")
                a.expect(machine.list("rows").contains { $0.hasPrefix("The night run stopped | node · 3 signals, one cause") }, "\(machine.list("rows"))")
                machine.press(["view": "waiting"])
                a.expectEqual(sections(), ["Did not arrive · 1", "Waiting for a check · shipped, not seen working · 1", "No word back · 1 · 1 folded"])
                a.expectEqual(machine.text("lead"), "1 did not arrive")
                a.expectEqual(machine.text("chosen"), "test/feed")
                machine.press(["view": "done"])
                a.expectEqual(sections(), ["Today · 2", "Told, nothing to do · decided or shipped without you · 1"])
            },

            TestCase("an option: held six seconds, Undo, Send now, delivered, picked up, done, Next") { a in
                guard fresh(a) else { return }
                press("option.cap", a)
                a.expect(title().hasPrefix("Sending to director in "), title())
                a.expectEqual(machine.take().count, 0, "nothing has left")
                a.expectEqual(tabs().first, "To do 14")
                a.expectEqual((machine.report()["app"] as? [String: Any])?["badge"] as? String, "14", "and the Dock with it")
                a.expectEqual(sections().first, "Just moved · 1")
                // One thing at a time: words sent now would put the choice aside.
                machine.press(["write": "And a word", "send": true])
                a.expectEqual(machine.text("sent"), "Your last one is still leaving: undo it, or send it now.")
                a.expectEqual(machine.text("draft"), "And a word")
                machine.press(["write": ""])
                press("cancel", a)
                a.expectEqual(sections().first, "Decide · 3 · 3")
                a.expectEqual(machine.take().count, 0)
                press("option.cap", a)
                press("sendNow", a)
                let sent = machine.receive()
                a.expectEqual(sent.first?.option, "cap")
                a.expectEqual(sent.first?.version, 1, "the version it read")
                a.expect(wait(4) { title() == "On its way to director" }, box())
                machine.deliver("spend")
                a.expect(wait(4) { title() == "In director's conversation" }, box())
                machine.deliver("spend", picked: true)
                a.expect(wait(4) { title() == "director is working on it" }, box())
                a.expectEqual(machine.text("chosen"), "test/spend", "it stays in front of the person")
                machine.resolve("spend", "Extra logs off.")
                a.expect(wait(4) { title().hasPrefix("Done at") }, box())
                a.expect(box().contains("says director | Extra logs off."), box())
                press("next", a)
                a.expectEqual(machine.text("chosen"), "test/prs")
                a.expectEqual(machine.text("view"), "todo")
            },

            TestCase("the six seconds pass by themselves, once, and the words that left are said once") { a in
                guard fresh(a) else { return }
                press("option.ok", a)
                Thread.sleep(forTimeInterval: 4.5)
                a.expectEqual(machine.take().count, 0, "not before its time")
                let sent = machine.receive(6)
                a.expectEqual(sent.map(\.option), ["ok"])
                Thread.sleep(forTimeInterval: 2)
                a.expectEqual(machine.take().count, 0, "once")
                a.expectEqual(machine.list("thread").count, 1, "\(machine.list("thread"))")
            },

            TestCase("what did not arrive: in red, why, sent again, done") { a in
                guard fresh(a) else { return }
                machine.press(["view": "waiting"])
                a.expect(box().hasPrefix("Your answer did not arrive"), box())
                a.expect(box().contains("Send to director, Say it there, Put it away"), box())
                a.expect(machine.list("thread").first?.contains("not delivered") == true, "\(machine.list("thread"))")
                // «Say it there»: what did not arrive goes with the person, copied, and the page says so.
                press("open", a)
                a.expect((machine.page["went"] as? [String])?.contains("copy We dropped it long ago, why is it still here?") == true, "\(machine.page["went"] ?? "-")")
                a.expect((machine.page["sent"] as? String)?.contains("Copied what did not arrive: paste it in the conversation") == true, "\(machine.page["sent"] ?? "-")")
                press("retry", a)
                a.expectEqual(machine.receive().first?.verb, .retry)
                machine.deliver("feed", picked: true)
                machine.resolve("feed", "It was decided: the alarm is gone.")
                a.expect(wait(4) { title().hasPrefix("Done at") }, box())
                a.expectEqual(tabs()[1], "Waiting 2", "no red any more")
            },

            TestCase("item 54: with the pointer on the list a new item moves no row, «1 new» says it, and it comes when the pointer leaves") { a in
                guard fresh(a) else { return }
                let before = machine.list("list")
                machine.press(["pointer": true])
                machine.add(InboxFixture.item("late", .question, "shop", "A new question, as the person clicks", "It came in Decide.") {
                    $0.options = InboxFixture.options([("y", "Yes", "")])
                })
                machine.say()
                a.expect(wait(4) { (machine.page["arrived"] as? [String]) == ["test/late"] }, "\(machine.page["arrived"] ?? "-")")
                a.expectEqual(machine.list("list"), before, "every row where it was drawn")
                machine.press(["pointer": false])
                a.expect(wait(4) { machine.list("list").contains("test/late") }, "\(machine.list("list"))")
                a.expectEqual(machine.page["arrived"] as? [String], [])
                a.expectEqual(machine.list("list").filter { $0 != "test/late" }, before, "the others keep their order")
                // Pressed, «N new» lets it in with the pointer still there.
                machine.press(["pointer": true])
                machine.add(InboxFixture.item("later", .question, "shop", "Another one", "Also in Decide."))
                machine.say()
                a.expect(wait(4) { (machine.page["arrived"] as? [String]) == ["test/later"] }, "\(machine.page["arrived"] ?? "-")")
                machine.press(["letIn": true])
                a.expect(machine.list("list").contains("test/later"), "\(machine.list("list"))")
                machine.press(["pointer": false])
            },

            TestCase("item 45: a link connecting says so, grey, never «has not answered»; the column keeps its count") { a in
                guard fresh(a) else { return }
                a.expect(machine.page["beat"] is NSNull, "\(machine.page["beat"] ?? "-")")
                machine.press(["connecting": true])
                a.expect(wait(4) { machine.text("beat") == "Connecting to lampd…" }, "\(machine.page["beat"] ?? "-")")
                a.expectEqual(machine.page["connecting"] as? Bool, true)
                a.expect(!machine.text("columnLine").hasPrefix("Can't check"), machine.text("columnLine"))
                a.expectEqual(machine.text("columnLine"), machine.text("column"), "the column says what is there, not that it can't check")
                // Not reached while it connects: not said «does not answer» either.
                machine.press(["offline": true])
                a.expectEqual(machine.list("silent"), [], "connecting is not silent")
                machine.press(["connecting": false])
                a.expect(wait(4) { machine.page["beat"] is NSNull }, "\(machine.page["beat"] ?? "-")")
                a.expectEqual(machine.list("silent"), ["test"], "past it, a machine not reached does not answer")
                machine.press(["offline": false])
            },

            TestCase("row 27: words to a question that found nobody to take them did not arrive; «Say it there» copies them, and says to paste them there") { a in
                guard fresh(a) else { return }
                choose("spend")
                let words = "Cap it at 50 $, and tell me before the next cycle."
                machine.press(["write": words, "send": true])
                press("sendNow", a)
                let sent = machine.receive()
                a.expectEqual(sent.map(\.verb), [.say])
                a.expectEqual(sent.first?.text, words)
                // Its courier tries, and the conversation takes none of it: refused each time.
                guard let message = machine.state["spend"]?.lastWord?.message.id else { return a.fail("the machine kept no word") }
                for _ in 0..<RegistroState.AnswerDelivery.maxFailures {
                    machine.append(RegistroEvent(at: Date(), .carried(item: "spend", message: message, session: "s", outcome: .failed, detail: "the conversation did not take it")))
                }
                machine.say()
                Thread.sleep(forTimeInterval: 1)
                choose("spend")
                a.expect(title() != "Your message did not arrive", "within its patience it is still on its way: \(box())")
                // Its patience passes with nobody to take it: it did not arrive.
                machine.clock = ItemDelivery.patience + 60
                machine.say()
                machine.press(["view": "waiting"])
                choose("spend")
                a.expect(wait(4) { title() == "Your message did not arrive" }, box())
                a.expect(machine.list("sections").first?.hasPrefix("Did not arrive · 2") == true, "with the one the fixture has: \(machine.list("sections"))")
                a.expect(box().contains("Say it there"), box())
                press("open", a)
                a.expect((machine.page["went"] as? [String])?.contains("copy " + words) == true, "\(machine.page["went"] ?? "-")")
                a.expect((machine.page["sent"] as? String)?.contains("Copied what did not arrive: paste it in the conversation (⌘V) and send it there.") == true,
                         "\(machine.page["sent"] ?? "-")")
                // Under the fake home the copy is recorded, not written: the person's own pasteboard is never touched by a test.
            },

            TestCase("steps: a tick, Copy, a check that says not yet, an agent that does one, a check that agrees") { a in
                guard fresh(a) else { return }
                choose("vtok")
                a.expectEqual(machine.list("steps").count, 4)
                a.expectEqual(machine.list("related"), ["Same visit to the host: Replace the checks' secret"], "the same visit, by its name")
                press("copy.1", a)
                a.expectEqual(machine.page["copied"] as? Int, 1)
                press("tick.0", a)
                a.expectEqual(machine.receive().first?.step, 0)
                a.expect(wait(4) { machine.list("steps").first?.hasPrefix("you ") == true }, "\(machine.list("steps"))")
                press("did", a)
                a.expectEqual(machine.receive().first?.verb, .did)
                a.expect(wait(4) { machine.text("check") == "Checking: the old token no longer answers" }, machine.text("check"))
                a.expectEqual(machine.list("actions").first, "Checking… (off)")
                machine.happen(.checked(item: "vtok", ok: false))
                a.expect(wait(4) { machine.text("check").hasPrefix("Not yet | ") }, machine.text("check"))
                a.expectEqual(machine.text("view"), "todo")
                press("give", a)
                a.expectEqual(machine.text("opened"), "give")
                press("give.director", a)
                a.expect(title().hasPrefix("Sending to director in"), box())
                press("sendNow", a)
                a.expectEqual(machine.receive().first?.to, "shop/director")
                a.expect(wait(4) { title() == "On its way to director" }, box())
                a.expect(machine.list("thread").contains { $0.hasPrefix("you | Please take this one. | ") && $0.hasSuffix(", sent") }, "\(machine.list("thread"))")
                // It takes it back with one step done: the rest is the person's.
                machine.happen(.ticked(item: "vtok", step: 1, on: true, by: "agent:director"), quietly: true)
                machine.reply("vtok", "Step 2 is done. The others need your login.", back: true)
                a.expect(wait(4) { machine.list("steps").dropFirst().first?.hasPrefix("agent ") == true }, "\(machine.list("steps"))")
                press("did", a)
                machine.receive()
                machine.happen(.checked(item: "vtok", ok: true))
                a.expect(wait(4) { box().contains("Checked, not on anyone's word.") }, box())
            },

            TestCase("named pictures: both chosen before they can be sent, up in pieces, then the answer names them") { a in
                guard fresh(a) else { return }
                choose("gsc")
                a.expectEqual(machine.list("slots"), ["- Indexing, Pages: the reasons", "- Settings, Crawl stats"])
                a.expectEqual(machine.list("actions").first, "Send 2 screenshots (off)")
                a.expect(machine.press(["press": "pictures"]) != 204, "not while one is missing")
                machine.press(["attach": [picture("one.png")], "slot": 0])
                machine.press(["attach": [picture("two.png")], "slot": 1])
                a.expectEqual(machine.list("actions").first, "Send 2 screenshots")
                press("pictures", a)
                press("sendNow", a)
                let sent = machine.receive(8)
                a.expectEqual(sent.first?.files?.count, 2, "\(sent)")
                a.expectEqual(machine.page["uploads"] as? Int, 2)
                machine.deliver("gsc", picked: true)
                machine.resolve("gsc", "Got both.")
                a.expect(wait(4) { title().hasPrefix("Done at") }, box())
                // A picture beside words, not a picture, and one the machine does not take.
                choose("spend")
                let text = app.home.appendingPathComponent("no.png")
                try? Data("words".utf8).write(to: text)
                machine.press(["attach": [text.path]])
                a.expect(machine.text("sent").hasPrefix("Not a picture"), machine.text("sent"))
                a.expectEqual(machine.wish(["inboxDrop": [picture("dropped.png")]]), 204, "let go on the field")
                a.expect(wait(4) { machine.page["attached"] as? Int == 1 }, "the picture is the item's")
                machine.press(["attach": [picture("three.png")], "write": "Look at this"])
                a.expectEqual(machine.page["attached"] as? Int, 2)
                machine.press(["refusePictures": "this machine's disk is nearly full"])
                machine.press(["send": true])
                press("sendNow", a)
                a.expect(wait(5) { machine.text("sent").contains("its disk") || machine.text("sent").contains("disk is nearly full") }, machine.text("sent"))
                a.expect(machine.list("thread").last?.contains("kept here, not sent") == true, "\(machine.list("thread"))")
                a.expectEqual(machine.take().count, 0)
            },

            TestCase("nobody to write to: kept, said, one started, sent, and the agent's question comes back") { a in
                guard fresh(a) else { return }
                choose("gmail")
                a.expectEqual(machine.text("goes"), "Nobody to write to yet: mail has no conversation. [Start one]")
                machine.press(["write": "come faccio?", "send": true])
                a.expectEqual(machine.list("thread").last?.contains("come faccio? | "), true)
                a.expect(machine.list("thread").last?.contains("kept here, not sent") == true, "\(machine.list("thread"))")
                a.expectEqual(machine.text("view"), "todo")
                a.expect(machine.press(["press": "resend"]) != 204, "not while there is nobody")
                press("start", a)
                a.expectEqual((machine.page["went"] as? [String])?.last, "start mail")
                // Pressed again while it starts: no second one.
                press("start", a)
                func starts() -> [String]? { (machine.page["went"] as? [String])?.filter { $0 == "start mail" || $0 == "already starting mail" } }
                a.expect(wait(4) { starts() == ["start mail", "already starting mail"] }, "\(String(describing: starts()))")
                machine.routes["mail"] = ItemRoute(.live, name: "mail", session: "m", folder: "/work/mail")
                machine.say()
                a.expect(wait(4) { machine.text("goes") == "Goes into mail, running now." }, machine.text("goes"))
                // What was kept goes by itself once the conversation is up, as anything said does.
                a.expect(wait(4) { (machine.page["went"] as? [String])?.contains("deliver mail") == true }, "\(String(describing: machine.page["went"]))")
                a.expect(machine.list("thread").last?.contains("kept here") == false, "\(machine.list("thread"))")
                press("sendNow", a)
                a.expectEqual(machine.receive().first?.text, "come faccio?")
                machine.deliver("gmail", picked: true)
                machine.reply("gmail", "Open the link and authorise.", from: "mail", back: true)
                a.expect(wait(4) { machine.list("thread").count == 2 && machine.text("view") == "todo" }, "\(machine.list("thread"))")
                a.expect(machine.list("rows").contains { $0.hasPrefix("Connect the mail again") && $0.hasSuffix("new reply") } || machine.text("chosen") == "test/gmail", "")
            },

            TestCase("nobody is on it: one click gives it to the agent it names, which comes back with a choice") { a in
                guard fresh(a) else { return }
                choose("disk")
                a.expectEqual(machine.list("actions"), ["Give to keeper", "Another agent…"])
                press("give.keeper", a)
                press("sendNow", a)
                a.expectEqual(machine.receive().first?.to, "node/keeper")
                a.expect(wait(4) { title().hasPrefix("On its way to keeper") || title().hasPrefix("keeper") }, box())
                // What it asks the person is a question of its own.
                machine.add(InboxFixture.item("disk2", .question, "shop", "Free 53 GB of caches?", "They rebuild themselves.") {
                    $0.options = InboxFixture.options([("y", "Yes, free them", "")])
                })
                machine.say()
                a.expect(wait(4) { machine.list("list").contains("test/disk2") }, "\(machine.list("list"))")
                choose("disk2")
                a.expectEqual(machine.text("kind"), "Decide")
            },

            TestCase("not now: the window's end first, put off, and back by a press") { a in
                guard fresh(a) else { return }
                choose("mig")
                press("snooze", a)
                a.expect(machine.list("snoozes").first?.hasSuffix(" · after the final") == true, "\(machine.list("snoozes"))")
                let first = machine.list("snoozes")[0].components(separatedBy: " · ")[0]
                press("snooze." + first, a)
                a.expectEqual(machine.receive().first?.verb, .snooze)
                a.expect(wait(4) { title().hasPrefix("Back ") }, box())
                machine.press(["view": "waiting"])
                a.expect(sections().contains { $0.hasPrefix("Later · back ") && $0.hasSuffix(" · 1") }, "\(sections())")
                choose("mig")
                press("wake", a)
                a.expectEqual(machine.receive().first?.verb, .wake)
                a.expect(wait(4) { machine.text("kind") == "Do" && machine.list("boxes").isEmpty }, "\(machine.list("boxes"))")
            },

            TestCase("an agent at rest: said before it is sent, it waits for it, one press starts it, done") { a in
                guard fresh(a) else { return }
                choose("prs")
                a.expectEqual(machine.text("goes"), "blog is not running: it gets this when it starts. [Start it now]")
                press("option.m", a)
                press("sendNow", a)
                machine.receive()
                a.expect(wait(4) { title() == "blog is not running: it waits for it" }, box())
                a.expect(box().contains("Start blog"), box())
                press("resume", a)
                a.expect((machine.page["went"] as? [String])?.last?.hasPrefix("resume ") == true, "\(machine.page["went"] ?? "-")")
                machine.routes["blog"] = ItemRoute(.live, name: "blog", session: "b", folder: "/work/blog")
                machine.deliver("prs", picked: true)
                machine.resolve("prs", "Merged both.", by: "blog")
                a.expect(wait(4) { title().hasPrefix("Done at") }, box())
            },

            TestCase("row 41: a start Claude Code will hold on its trust question is made in sight; one held is said, with no second start") { a in
                guard fresh(a) else { return }
                var asks = ItemRoute(.rest, name: "blog", session: "d1e2f3a4-2222-4aaa-8bbb-000000000008", folder: "/work/blog")
                asks.asksTrust = true
                machine.routes["blog"] = asks
                machine.say()
                choose("prs")
                a.expect(wait(4) { machine.text("goes").contains("Claude Code will first ask whether to trust /work/blog") }, machine.text("goes"))
                a.expect(machine.text("goes").hasSuffix("[Start it now]"), machine.text("goes"))
                press("resume", a)
                a.expect((machine.page["went"] as? [String])?.last?.hasSuffix(" as blog, in sight") == true,
                         "named after the role it starts (row 69): \(machine.page["went"] ?? "-")")
                a.expect((machine.page["sent"] as? String)?.hasPrefix("Starting blog: answer Claude Code's question") == true, "\(machine.page["sent"] ?? "-")")
                var held = asks
                held.heldIn = "blog"
                machine.routes["blog"] = held
                machine.say()
                a.expect(wait(4) { machine.text("goes").contains("in tmux session «blog»") }, machine.text("goes"))
                a.expect(!machine.text("goes").contains("[Start it now]"), "no second start: \(machine.text("goes"))")
                a.expect((machine.page["sent"] as? String)?.hasPrefix("Starting blog") == true, "held on the question, the note stays")
                // Answered, it runs: the note that told of the start goes (item 81).
                machine.routes["blog"] = ItemRoute(.live, name: "blog", session: "d1e2f3a4-2222-4aaa-8bbb-000000000008", folder: "/work/blog")
                machine.say()
                a.expect(wait(4) { machine.page["sent"] is NSNull }, "the start came, the note went: \(machine.page["sent"] ?? "-")")
            },

            TestCase("Done: searched by its words, by whom, opened again; told, undone") { a in
                guard fresh(a) else { return }
                machine.press(["view": "done", "search": "kept BORDERS"])
                a.expect(wait(4) { machine.list("list") == ["test/d3"] }, "\(machine.list("list"))")
                a.expect(wait(4) { machine.list("asked").contains("done all kept BORDERS") }, "its machine is asked: \(machine.list("asked"))")
                machine.press(["search": "nowhere"])
                a.expectEqual(machine.text("empty"), "Nothing matches.")
                machine.press(["search": "", "by": "you"])
                a.expect(wait(4) { machine.list("list") == ["test/d3"] }, "\(machine.list("list"))")
                machine.press(["by": "all"])
                choose("d3")
                a.expectEqual(machine.text("hint"), "Write again: it reopens…")
                press("reopen", a)
                a.expectEqual(machine.receive().first?.verb, .reopen)
                a.expect(wait(4) { machine.text("kind") == "Decide" && machine.text("view") == "todo" }, machine.text("kind"))
                machine.press(["view": "done"])
                choose("told")
                a.expect(title().hasPrefix("Decided for you at"), box())
                press("undo", a)
                a.expectEqual(machine.receive().first?.verb, .undo)
            },

            TestCase("no word back: folded, asked again, closed on the person's word; a delivery accepted unverified") { a in
                guard fresh(a) else { return }
                machine.press(["view": "waiting", "fold": true])
                a.expectEqual(machine.text("chosen"), "test/d1")
                a.expect(box().hasPrefix("No word back from director | Picked up"), box())
                a.expect(box().contains("Nobody said it is done, so it is not called done."), box())
                press("retry", a)
                a.expectEqual(machine.receive().first?.verb, .retry)
                a.expect(wait(4) { title() == "On its way to director" }, box())
                guard fresh(a) else { return }
                machine.press(["view": "waiting", "fold": true])
                press("close", a)
                a.expectEqual(machine.receive().first?.verb, .close)
                a.expect(wait(4) { box().contains("on your word") }, box())
                machine.press(["view": "waiting"])
                choose("yt")
                a.expect(box().hasPrefix("Waiting for a check | It moves to Done when a check sees it work. | Open #1095, Accept unverified"), box())
                press("acceptUnverified", a)
                a.expectEqual(machine.receive().first?.verb, .acceptUnverified)
                a.expect(wait(4) { title().hasPrefix("Accepted unverified at") }, box())
            },

            TestCase("a decision already taken closes with a press; the ⋯ sends what it says, joins, or closes") { a in
                guard fresh(a) else { return }
                choose("trial")
                a.expect(machine.text("prior").contains("trials do not come here"), machine.text("prior"))
                press("prior", a)
                press("sendNow", a)
                a.expect(machine.receive().first?.text?.contains("decision stands: trials do not come here") == true, "the words that go")
                choose("spend")
                press("more", a)
                a.expectEqual(machine.list("more").prefix(3).map { $0 }, ["I already decided this", "Not mine", "Same as another item"])
                press("join", a)
                a.expectEqual(machine.text("opened"), "join")
                press("join.test/prs", a)
                a.expectEqual(machine.receive().first?.to, "prs")
                choose("vtok")
                press("more", a)
                press("already", a)
                press("sendNow", a)
                a.expectEqual(machine.receive().first?.text, "I already decided this. Find it and stop asking.")
                // Nobody to tell: it closes on the person's word, and says so.
                choose("gmail")
                press("more", a)
                press("close", a)
                a.expectEqual(machine.receive().first?.verb, .close)
            },

            TestCase("no link to its machine: said before it is sent, the words kept, sent when it answers") { a in
                guard fresh(a) else { return }
                machine.press(["offline": true])
                choose("trial")
                a.expectEqual(machine.text("goes"), "test does not answer. What you write is kept here and not sent.")
                a.expectEqual(machine.text("goesTone"), "no")
                press("prior", a)
                a.expectEqual(tabs().first, "To do 15", "it never left To do")
                a.expect(machine.list("thread").last?.contains("kept here, not sent") == true, "\(machine.list("thread"))")
                a.expect(machine.press(["press": "resend"]) != 204, "no button that does nothing")
                machine.press(["offline": false])
                press("resend", a)
                press("sendNow", a)
                a.expectEqual(machine.receive().first?.verb, .answer)
            },

            TestCase("a crash in the six seconds: nothing left, the words back in their field, a choice kept") { a in
                guard fresh(a) else { return }
                machine.press(["choose": "test/mig", "write": "half a sent"])
                choose("names")
                machine.press(["write": "non lo so, come si fa?", "send": true])
                a.expect(title().hasPrefix("Sending to"), box())
                choose("spend")
                Thread.sleep(forTimeInterval: 1)
                // Pressed, and gone at once: written down as it was pressed, not a moment later.
                press("option.cap", a)
                app.crash()
                a.expect(app.startAgain(), "started again")
                a.expect(wait(10, until: open), "the Hub")
                a.expect(wait(8) { !machine.list("list").isEmpty }, "its Inbox")
                choose("names")
                a.expectEqual(machine.text("draft"), "non lo so, come si fa?")
                a.expectEqual(machine.list("boxes"), [], "nothing is on its way")
                choose("mig")
                a.expectEqual(machine.text("draft"), "half a sent")
                choose("spend")
                a.expect(machine.list("thread").last?.contains("Cap at 60 $") == true && machine.list("thread").last?.contains("kept here, not sent") == true, "\(machine.list("thread"))")
                Thread.sleep(forTimeInterval: 7)
                a.expectEqual((machine.page["machine"] as? [Any])?.count ?? 0, 0, "and nothing leaves by itself")
            },

            TestCase("the question changed under the person's hands: the held answer stops and says so; a refused one gives the words back") { a in
                guard fresh(a) else { return }
                machine.add(InboxFixture.item("cap", .question, "shop", "Cap at 60 $?", "Again.") {
                    $0.identityKey = "cap"
                    $0.options = InboxFixture.options([("y", "Yes, cap it", ""), ("n", "No", "")])
                })
                machine.say()
                a.expect(wait(4) { machine.list("list").contains("test/cap") }, "\(machine.list("list"))")
                choose("cap")
                press("option.y", a)
                a.expect(title().hasPrefix("Sending to"), box())
                machine.add(InboxFixture.item("cap-again", .question, "shop", "Cap at 80 $?", "It changed.") {
                    $0.identityKey = "cap"
                    $0.options = InboxFixture.options([("e", "Yes, 80 $", ""), ("n", "No", "")])
                })
                machine.say()
                a.expect(wait(4) { machine.text("sent").hasPrefix("The question changed after you read it") }, machine.text("sent"))
                a.expectEqual(machine.text("draft"), "Yes, cap it", "the words are back in the field")
                a.expectEqual(machine.text("title"), "Cap at 80 $?")
                a.expect(machine.list("options").first?.contains("Yes, 80 $") == true, "\(machine.list("options"))")
                a.expect(machine.list("thread").contains { $0.contains("Cap at 60 $?") }, "what it asked before: \(machine.list("thread"))")
                Thread.sleep(forTimeInterval: 7)
                a.expectEqual(machine.take().count, 0, "nothing left")
                machine.press(["write": ""])
                machine.press(["write": "Wait for Friday", "send": true])
                press("sendNow", a)
                a.expect(wait(4) { !(machine.page["machine"] as? [Any] ?? []).isEmpty }, "sent")
                machine.press(["refuse": ["item": "cap", "why": "the question changed after you read it: your words are kept here, not sent"]])
                a.expect(wait(4) { machine.text("draft") == "Wait for Friday" }, machine.text("draft"))
                a.expect(machine.text("sent").hasPrefix("Not sent: the question changed"), machine.text("sent"))
            },

            TestCase("the keys: j k 1–9 r d o n Esc, and none while something is written") { a in
                guard fresh(a) else { return }
                func key(_ k: String) -> Int { machine.press(["key": k]) }
                a.expectEqual(key("j"), 204)
                a.expectEqual(machine.text("chosen"), "test/prs")
                a.expectEqual(key("k"), 204)
                a.expectEqual(machine.text("chosen"), "test/spend")
                a.expectEqual(key("2"), 204)
                a.expect(title().hasPrefix("Sending to director"), box())
                a.expectEqual(machine.list("thread").last?.contains("Accept 115 $"), true)
                a.expect(key("1") != 204, "not answered twice")
                press("cancel", a)
                a.expectEqual(key("n"), 204)
                a.expectEqual(machine.text("chosen"), "test/prs")
                let before = machine.page["writing"] as? Int ?? 0
                a.expectEqual(key("r"), 204)
                a.expectEqual(machine.page["writing"] as? Int, before + 1, "the field takes the keys when asked")
                choose("vtok")
                a.expectEqual(key("d"), 204)
                a.expectEqual(machine.receive().first?.verb, .did)
                machine.press(["press": "more"])
                a.expectEqual(machine.text("opened"), "more")
                a.expectEqual(key("\u{1b}"), 204)
                a.expect(machine.page["opened"] is NSNull, "Esc closes what is open")
                choose("gmail")
                a.expectEqual(key("o"), 204)
                a.expectEqual((machine.page["went"] as? [String])?.last, "start mail")
                a.expect(key("9") != 204, "no such choice")
            },

            TestCase("a project's items only, from its page and from the picker; an item of another, opened, is not hidden by it") { a in
                guard fresh(a) else { return }
                machine.press(["only": "blog"])
                a.expectEqual(machine.list("list"), ["test/prs", "test/trial", "test/login", "test/ads"])
                a.expectEqual(machine.text("lead"), "2 to decide, 2 to do, about 16 min")
                a.expectEqual(tabs().first, "To do 15", "the tabs count everything")
                choose("spend")
                a.expect(machine.page["only"] is NSNull, "not hidden")
                machine.press(["only": "nowhere"])
                a.expectEqual(machine.text("empty"), "Nothing matches.")
                machine.press(["only": ""])
                a.expectEqual(machine.list("list").count, 15)
            },

            TestCase("an older lampd, and none: every item is there, what it does not take is said, nothing is dead") { a in
                guard fresh(a) else { return }
                machine.can = []
                var payload = machine.payload
                payload.removeValue(forKey: "can")
                payload.removeValue(forKey: "counts")
                payload["rows"] = (payload["rows"] as? [[String: Any]])?.map { row in
                    var row = row
                    row.removeValue(forKey: "place")
                    return row
                }
                machine.press(["payload": payload])
                a.expect(wait(4) { machine.list("list").count == 15 }, "\(machine.list("list"))")
                choose("spend")
                a.expectEqual(machine.list("options").count, 2)
                choose("disk")
                a.expectEqual(machine.text("goes"), "The lampd on this machine takes no messages about this item: open its conversation.")
                choose("gsc")
                a.expect(!machine.list("actions").contains { $0.hasPrefix("Send 2") }, "\(machine.list("actions"))")
                machine.press(["view": "done"])
                a.expect(machine.list("list").contains("test/d3"), "\(machine.list("list"))")
                machine.press(["search": "kept"])
                a.expect(wait(4) { machine.list("list") == ["test/d3"] }, "searched here: \(machine.list("list"))")
                a.expectEqual(machine.list("asked").count, 0, "its machine is not asked what it does not take")
            },

            TestCase("the language agents write in: the same as this Mac, or one, kept with its date; the Mac says its own") { a in
                guard fresh(a) else { return }
                func app() -> [String: Any] { machine.report()["app"] as? [String: Any] ?? [:] }
                a.expect(app()["language"] is NSNull, "nothing chosen")
                a.expectEqual(app()["languages"] as? [String], ["Same as this Mac (Italian)", "Italiano", "English"])
                a.expect(app()["nodeLanguage"] as? String != nil, "what system means here goes to the machines")
                a.expectEqual(machine.wish(["app": ["language": "en"]]), 204)
                a.expectEqual(app()["language"] as? String, "en")
            },

            TestCase("two hundred items: the list answers at once") { a in
                guard fresh(a) else { return }
                // Without their options: two hundred rows with them are more than the test door takes in one
                // body (256 KiB), and a payload refused there left the list at fifteen without a word.
                for n in 0..<185 {
                    machine.add(InboxFixture.item("more\(n)", .question, "shop", "Question \(n): keep it or drop it?", "One of many.") { $0.estimate = 1 })
                }
                a.expectEqual(machine.press(["payload": machine.payload, "pages": machine.pages]), 204, "the two hundred are taken")
                // Fifty drawn, and fifty more at a press (D354).
                a.expect(wait(8) { machine.list("list").count == 50 && machine.page["hasMore"] as? Bool == true }, "\(machine.list("list").count)")
                for _ in 0..<3 { machine.press(["showMore": true]) }
                a.expect(wait(4) { machine.list("list").count == 200 }, "\(machine.list("list").count)")
                machine.wish(["resetWatch": true])
                for _ in 0..<20 { machine.press(["key": "j"]) }
                Thread.sleep(forTimeInterval: 1)
                let longest = machine.report()["mainLongestMs"] as? Int ?? 9999
                a.expect(longest < 400, "the main thread's longest: \(longest) ms")
            },

            TestCase("closing the instance leaves nothing behind") { a in
                app.stop()
                UserDefaults(suiteName: domain)?.removePersistentDomain(forName: domain)
                a.expect(!app.isRunning, "stopped")
            },
        ])
    }

    private static func wait(_ seconds: TimeInterval, until condition: () -> Bool) -> Bool {
        let deadline = Date().addingTimeInterval(seconds)
        while Date() < deadline {
            if condition() { return true }
            Thread.sleep(forTimeInterval: 0.15)
        }
        return condition()
    }
}
