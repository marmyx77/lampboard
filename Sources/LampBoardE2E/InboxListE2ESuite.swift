import Foundation
import LampBoardCore
import TestKit

/// The Inbox's list in the real app (D350–D354): put away, taken back, filtered, grouped,
/// by the presses and the keys, against a machine played by the test run.
enum InboxListE2ESuite {

    static func suite(binaryURL: URL, port: UInt16) -> TestSuite {
        var app = AppUnderTest(binaryURL: binaryURL, port: port)
        let machine = InboxMachine(app)
        let domain = "com.lampboard.app.test.\(app.home.lastPathComponent)"

        func open() -> Bool { app.raw(method: "POST", path: AppConfig.hubOpenPath, body: #"{"session":"inbox"}"#).status == 204 }

        func launch(_ a: Assertions, keeping home: URL? = nil, offline: Bool = false) -> Bool {
            // What this Mac remembers, read before the old home goes with its instance.
            let view = home.flatMap { try? Data(contentsOf: $0.appendingPathComponent(".lampboard/inbox-drafts/view.json")) }
            app.stop()
            UserDefaults(suiteName: domain)?.removePersistentDomain(forName: domain)
            app = AppUnderTest(binaryURL: binaryURL, port: port)
            app.headless = false
            app.beforeLaunch = { new in
                if let view {
                    let folder = new.appendingPathComponent(".lampboard/inbox-drafts")
                    try? FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
                    try? view.write(to: folder.appendingPathComponent("view.json"))
                }
                let data = try? JSONSerialization.data(withJSONObject: machine.payload)
                try? data?.write(to: new.appendingPathComponent(".lampboard/test-inbox.json"))
                // Its machine not reached yet when the app starts.
                if offline { try? Data().write(to: new.appendingPathComponent(".lampboard/test-inbox-offline")) }
            }
            machine.app = app
            guard (try? app.start()) != nil, wait(10, until: open), wait(8, until: { machine.report()["centre"] as? String == "inbox" }) else { a.fail("no instance"); return false }
            return true
        }

        func fresh(_ a: Assertions, offline: Bool = false) -> Bool {
            machine.reset()
            InboxFixture.fill(machine)
            guard launch(a, offline: offline) else { return false }
            return wait(8, until: { !machine.list("list").isEmpty })
        }

        func tabs() -> String { machine.list("tabs").first ?? "" }
        func badge() -> String? { (machine.report()["app"] as? [String: Any])?["badge"] as? String }
        func key(_ key: String) { machine.press(["key": key]) }

        return TestSuite("The Inbox's list", [

            // theirs: tests/e2e/coordinator-inbox-views.spec.ts › Mine retains Inbox behavior inside Tasks (${mobile ? "mobile" : "desktop"})
            TestCase("A-U08 a link opens its view, Done's place, or its item; one it does not know opens To do; another app's link changes nothing") { a in
                guard fresh(a) else { return }
                func link(_ text: String) { machine.press(["link": text]) }
                let third = machine.list("list")[2]
                link("lampboard://inbox/waiting")
                a.expect(wait(4) { machine.text("view") == "waiting" }, "\(machine.text("view"))")
                link("lampboard://inbox/done/archived")
                a.expect(wait(4) { machine.text("view") == "done" && machine.text("place") == "archived" }, "\(machine.text("view")) \(machine.text("place"))")
                link("lampboard://inbox/bogus")
                a.expect(wait(4) { machine.text("view") == "todo" }, "the default: \(machine.text("view"))")
                link("lampboard://inbox/item/" + third)
                a.expect(wait(4) { machine.text("chosen") == third && machine.text("view") == "todo" }, "\(machine.text("chosen"))")
                link("https://example.com/inbox/waiting")
                a.expectEqual(machine.text("view"), "todo", "not ours: nothing moves")
                a.expectEqual(machine.report()["centre"] as? String, "inbox")
            },

            TestCase("archived with a key: gone at once, Undo in its place, sent after five seconds, in Done's Archived, back when it changes") { a in
                guard fresh(a) else { return }
                let first = machine.text("chosen"), after = machine.list("list")[1]
                key("a")
                a.expectEqual(machine.list("tombs"), ["\(first) Archived"])
                a.expectEqual(tabs(), "To do 14")
                a.expectEqual(badge(), "14", "the Dock with it")
                a.expectEqual(machine.text("chosen"), after, "the next one is shown")
                a.expectEqual(machine.take().count, 0, "nothing has left")
                machine.press(["undoHide": first])
                a.expectEqual(tabs(), "To do 15")
                a.expectEqual(machine.text("chosen"), first)
                key("e")
                Thread.sleep(forTimeInterval: 5.6)
                a.expectEqual(machine.receive().map(\.verb), [.archive])
                a.expectEqual(machine.list("tombs"), [])
                a.expectEqual(tabs(), "To do 14")
                machine.press(["view": "done", "place": "archived"])
                a.expect(wait(4) { machine.list("list") == [first] }, "\(machine.list("list"))")
                a.expect(machine.list("rows").first?.contains("Put away by you, comes back if it changes") == true, "\(machine.list("rows"))")
                machine.press(["choose": first])
                a.expectEqual(machine.text("kind"), "Archived")
                let id = String(first.dropFirst(5))
                machine.happen(.said(item: id, message: ItemMessage(id: "r", by: "agent", name: "director", text: "It moved.", at: Date()), back: nil))
                a.expect(wait(4 + InboxHides.grace) { tabs() == "To do 15" }, "back by itself, within the grace of a hide: \(tabs()) \(machine.list("list")) hides \(machine.list("hides")) machine \(machine.state[id].map { "archive \($0.archive != nil) back \($0.cameBackAt.map { "\($0)" } ?? "-") agent words \($0.thread.filter { $0.message.by == "agent" }.count)" } ?? "-")")
                machine.press(["view": "todo", "choose": first])
                a.expectEqual(machine.text("why"), "It changed, so it is back.")
            },

            // As Paperclip draws an archived row's Undo in its place while it can be undone.
            TestCase("A-U19 archived: its place is drawn as «Archived» with Undo for its seconds, not as its row") { a in
                guard fresh(a) else { return }
                let first = machine.text("chosen")
                func drawn() -> [String] { machine.report()["pageTooltips"] as? [String] ?? [] }
                key("a")
                a.expectEqual(machine.list("tombs"), ["\(first) Archived"], "the model has it")
                a.expect(wait(3) { drawn().contains("tomb:\(first) Archived") && drawn().contains("tomb.undo:\(first)") },
                         "drawn in its place, with Undo, within 3 s: \(drawn().filter { $0.hasPrefix("tomb") })")
                if AccessReader.allowed {
                    let pid = pid_t(app.processIdentifier)
                    a.expect(AccessReader.element("hub.inbox.tomb.undo", pid: pid) != nil, "Undo is there for a reader too")
                    a.expect(AccessReader.element("hub.inbox.row.\(first)", pid: pid) == nil, "and its row is not")
                }
                machine.press(["undoHide": first])
                a.expect(wait(3) { !drawn().contains("tomb.undo:\(first)") }, "Undo puts its row back: \(drawn().filter { $0.hasPrefix("tomb") })")
            },

            // As Paperclip's issue page sends a read receipt when the issue is shown (IssueDetail.tsx, markIssueRead).
            TestCase("A-U19 the item shown when the Inbox opens is seen, as one chosen is: its new mark goes") { a in
                guard fresh(a) else { return }
                let first = machine.text("chosen")
                a.expect(!first.isEmpty, "one is shown")
                a.expect(wait(4) { machine.list("seen").contains(String(first.dropFirst(5))) }, "told seen: \(machine.list("seen"))")
            },

            TestCase("A-U19 the item shown when the Inbox opens, its machine not reached yet, is told seen once it is") { a in
                guard fresh(a, offline: true) else { return }
                let first = machine.text("chosen")
                a.expect(!first.isEmpty, "one is shown")
                Thread.sleep(forTimeInterval: 1)
                a.expectEqual(machine.list("seen"), [], "nothing reaches a machine not reached")
                machine.press(["offline": false])
                a.expect(wait(6) { machine.list("seen").contains(String(first.dropFirst(5))) }, "told seen once it is reached: \(machine.list("seen"))")
            },

            TestCase("brought back by a press; kept, never by itself") { a in
                guard fresh(a) else { return }
                let first = machine.text("chosen"), id = String(first.dropFirst(5))
                machine.happen(.archived(item: id, by: "mac"))
                machine.press(["view": "done", "place": "archived"])
                a.expect(wait(4) { machine.list("list") == [first] }, "\(machine.list("list"))")
                machine.press(["choose": first])
                a.expectEqual(machine.press(["act": "keep"]), 204)
                a.expectEqual(machine.receive().map(\.verb), [.keep])
                a.expectEqual(machine.press(["act": "restore"]), 204)
                a.expectEqual(machine.receive().map(\.verb), [.restore])
                a.expect(wait(4) { tabs() == "To do 15" }, tabs())
            },

            TestCase("refused, or with no link: that one is back in its place, alone, and says why") { a in
                guard fresh(a) else { return }
                let ids = machine.list("list")
                machine.press(["archive": ids[0]])
                machine.press(["archive": ids[2]])
                a.expectEqual(tabs(), "To do 13")
                machine.press(["offline": true])
                Thread.sleep(forTimeInterval: 5.6)
                a.expectEqual(machine.list("refusedHide").count, 2)
                a.expectEqual(tabs(), "To do 15")
                a.expectEqual(machine.list("list"), ids, "each in its place")
                a.expect(machine.list("refusedHide").first?.contains("did not answer. It is back in its place.") == true, "\(machine.list("refusedHide"))")
                machine.press(["offline": false])
                machine.press(["archive": ids[1]])
                Thread.sleep(forTimeInterval: 5.6)
                a.expectEqual(machine.take().map(\.verb), [.archive])
                machine.press(["refuse": ["item": String(ids[1].dropFirst(5)), "why": "its agent has it"]])
                a.expect(wait(3) { tabs() == "To do 15" }, tabs())
                machine.press(["choose": ids[1]])
                a.expect(machine.list("refusedHide").contains { $0.contains("Its agent has it.") }, "\(machine.list("refusedHide"))")
            },

            TestCase("withdrawn with why: its agent's machine is told after five seconds, and it opens again from Done") { a in
                guard fresh(a) else { return }
                let first = machine.text("chosen")
                a.expect(machine.list("close").contains("Withdraw…"), "\(machine.list("close"))")
                machine.press(["withdraw": first, "why": "No longer needed"])
                a.expectEqual(machine.list("tombs"), ["\(first) Withdrawn"])
                Thread.sleep(forTimeInterval: 5.6)
                a.expectEqual(machine.receive().map { "\($0.verb.rawValue) \($0.text ?? "")" }, ["withdraw No longer needed"])
                machine.press(["view": "done"])
                a.expect(wait(4) { machine.list("list").contains(first) }, "\(machine.list("list"))")
                machine.press(["choose": first])
                a.expect(machine.list("rows").contains { $0.contains("withdrawn") }, "\(machine.list("rows"))")
                a.expectEqual(machine.press(["press": "reopen"]), 204)
                a.expectEqual(machine.receive().map(\.verb), [.reopen])
            },

            TestCase("the menu to close has what the page had, and says what cannot be withdrawn and what to do instead") { a in
                guard fresh(a) else { return }
                var seen = 0
                for id in machine.list("list") {
                    machine.press(["choose": id])
                    let close = machine.list("close")
                    a.expect(close.first == "Archive until it changes", "\(id): \(close)")
                    for title in machine.list("more") where title != "Give it to an agent…" && title != "Not mine" { a.expect(close.contains(title), "\(id): \(title) lost, \(close)") }
                    a.expect(!machine.list("actions").contains("Not now…") && !machine.list("actions").contains("More"), "\(id): twice")
                    a.expect(!machine.text("why").isEmpty, "\(id) says why it is here")
                    seen += close.contains { $0.hasPrefix("Withdraw (off): ") } ? 1 : 0
                }
                a.expect(seen > 0, "none says what to do instead")
                machine.can = ["say", "files", "trip", "done", "spoke", "language", "version"]
                machine.say()
                a.expectEqual(machine.list("close"), [], "an older lampd has no menu")
                a.expect(machine.list("actions").contains("More"), "and its page is as it was: \(machine.list("actions"))")
            },

            TestCase("groups, order, filters and words, each a chip, remembered at the next start; the badge is not what is looked for") { a in
                guard fresh(a) else { return }
                machine.press(["look": ["project": "blog"]])
                a.expect(machine.list("rows").allSatisfy { $0.contains("| blog") }, "\(machine.list("rows"))")
                a.expectEqual(machine.list("filterChips"), ["Project: blog"])
                a.expectEqual(tabs(), "To do 15")
                machine.press(["search": "zebra"])
                a.expectEqual(machine.text("empty"), "Nothing matches.")
                machine.press(["everything": true])
                a.expectEqual(machine.list("list").count, 15)
                machine.press(["look": ["group": "project", "order": "oldest", "urgent": "urgent"]])
                a.expect(machine.list("filterChips") == ["Urgent only"], "\(machine.list("filterChips"))")
                let sections = machine.list("sections")
                guard launch(a, keeping: app.home) else { return }
                a.expect(wait(6) { machine.list("filterChips") == ["Urgent only"] }, "remembered: \(machine.list("filterChips"))")
                a.expectEqual(machine.list("sections"), sections)
                machine.press(["look": ["without": "urgent", "group": "source"]])
                a.expect(machine.list("sections").contains { $0.hasPrefix("Question") }, "\(machine.list("sections"))")
            },

            TestCase("the keys: the arrows move and fold, a y e archive, u marks unread, 1 chooses, and none while something is written") { a in
                guard fresh(a) else { return }
                let ids = machine.list("list")
                key("\u{F701}")
                a.expectEqual(machine.text("chosen"), ids[1])
                key("\u{F700}")
                a.expectEqual(machine.text("chosen"), ids[0])
                key("\u{F702}")
                a.expect(machine.list("sections").first?.hasSuffix("folded") == true, "\(machine.list("sections"))")
                key("\u{F703}")
                key("u")
                a.expectEqual(machine.take().map(\.verb), [.unread])
                let held = machine.text("chosen")
                key("y")
                a.expectEqual(machine.list("tombs"), ["\(held) Archived"])
                machine.press(["undoHide": held])
                a.expectEqual(machine.text("chosen"), held)
                machine.press(["choose": "test/spend"])
                key("1")
                a.expect(!machine.list("boxes").isEmpty, "1 chooses: \(machine.list("options"))")
            },

            TestCase("by when: what its agent said, what the person says instead, and Decide now") { a in
                guard fresh(a) else { return }
                let first = machine.text("chosen"), id = String(first.dropFirst(5))
                machine.happen(.triaged(item: id, decideBy: "this_week", by: "agent:director"))
                a.expect(wait(3) { machine.text("when") == "this_week" }, machine.text("when"))
                a.expect(machine.list("sections").contains { $0.hasPrefix("Decide now · with a deadline") }, "\(machine.list("sections"))")
                a.expectEqual(machine.text("whenSaid"), "director set it: this week")
                machine.press(["choose": first, "when": "today"])
                a.expectEqual(machine.receive().map { "\($0.verb.rawValue) \($0.to ?? "")" }, ["decide_by today"])
                a.expect(wait(3) { machine.text("whenSaid") == "director said this week, you changed it" }, machine.text("whenSaid"))
            },

            TestCase("nothing new in these: folded, out of the badge, withdrawn together with the list of who goes, and undone") { a in
                guard fresh(a) else { return }
                for n in 0..<3 {
                    machine.add(InboxFixture.item("old\(n)", .question, "shop", "Old question \(n)?", "Long ago.") {
                        $0.options = InboxFixture.options([("a", "Yes", ""), ("b", "No", "")])
                        if n == 2 { $0.options[0].onlyYou = true }
                    }, at: Date().addingTimeInterval(-40 * 86400))
                }
                machine.say()
                a.expect(wait(4) { machine.list("sections").contains("Nothing new in these · 3 · 3 folded") }, "\(machine.list("sections"))")
                a.expectEqual(tabs(), "To do 15")
                a.expectEqual(badge(), "15")
                machine.press(["staleFold": true])
                a.expectEqual(machine.text("stale"), "Withdraw 2 of 3")
                machine.press(["withdrawStale": true])
                a.expectEqual(machine.text("bulk"), "2 withdrawn, 1 left: it needs your answer")
                machine.press(["undoStale": true])
                a.expectEqual(machine.take().count, 0, "undone in its seconds, nothing left")
                a.expectEqual(machine.text("stale"), "Withdraw 2 of 3")
                machine.press(["withdrawStale": true])
                Thread.sleep(forTimeInterval: 5.6)
                a.expectEqual(machine.receive().map(\.verb), [.withdraw, .withdraw])
                machine.press(["refuse": ["item": "old0", "why": "closed by coder first"]])
            },

            TestCase("thirty payloads in a minute in any order: the row under the hand is the same row") { a in
                guard fresh(a) else { return }
                let ids = machine.list("list")
                machine.press(["choose": ids[4]])
                for n in 0..<30 {
                    machine.happen(.triaged(item: String(ids[n % ids.count].dropFirst(5)), decideBy: "whenever", by: "agent:x"))
                    if n % 10 == 3 { machine.add(InboxFixture.item("new\(n)", .question, "shop", "New \(n)?", "Just now.") { $0.options = InboxFixture.options([("a", "Yes", "")]) }) }
                }
                machine.say()
                let now = machine.list("list").filter { ids.contains($0) }
                a.expectEqual(now, ids, "none moved")
                a.expectEqual(machine.text("chosen"), ids[4])
            },

            TestCase("lampd's own cards: a failed run leads the blocked work it holds, counted once; a card of what holds work is on its work's row") { a in
                guard fresh(a) else { return }
                func card(_ id: String, _ title: String, _ identity: String) -> RegistroItem {
                    var item = RegistroItem(id: id, kind: .problem, title: title, owner: ItemOwner(project: "node", role: "builder"), account: "-", author: "lampd",
                                            source: ItemSource(text: title, via: ItemSource.executor), createdAt: Date(), identityKey: identity)
                    item.why = "Its tries are used up."
                    return item
                }
                machine.add(card("run", "Search index failed 3 times", "executor:failed:node/builder"), at: Date().addingTimeInterval(-3600))
                machine.add(card("rel", "Release of the docs holds 1 piece of work", "attention:blocker:rel-task"), at: Date().addingTimeInterval(-3600))
                machine.add(card("idx", "Search page of the guides holds 1 piece of work", "attention:blocker:idx-task"), at: Date().addingTimeInterval(-3600))
                machine.add(card("vcard", "Replace the hosting token holds 3 pieces of work", "attention:blocker:vtok"), at: Date().addingTimeInterval(-3600))
                machine.say()
                a.expect(wait(4) { machine.list("list").contains("test/run") }, "\(machine.list("list"))")
                let listed = machine.list("list")
                a.expect(!listed.contains("test/rel") && !listed.contains("test/idx"), "what comes with the run is under it: \(listed)")
                a.expect(!listed.contains("test/vcard") && listed.contains("test/vtok"), "the card is on its work's row: \(listed)")
                a.expectEqual(tabs(), "To do 16", "fifteen, and the run once")
                machine.press(["choose": "test/run"])
                a.expectEqual(machine.list("comesWith").count, 3, "lane 8 joins all of the role's blocked work: \(machine.list("comesWith"))")
                a.expect(machine.list("comesWith").contains { $0.hasSuffix(" waits for it | Blocker, goes on when it passes") }, "the mock's words: \(machine.list("comesWith"))")
                machine.press(["choose": "test/vtok"])
                a.expectEqual(machine.list("holding").first, "3")
            },

            TestCase("closing the instance leaves nothing behind") { a in
                app.stop()
                UserDefaults(suiteName: domain)?.removePersistentDomain(forName: domain)
                a.expect(true, "stopped")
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
