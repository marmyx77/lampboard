import Foundation
import LampBoardCore
import TestKit

/// The item's page (§4.2): the words, the buttons, and the rule the person
/// asked for on 28 November 2026 — an open item never offers only to put it off.
enum ItemPageSuite {

    typealias R = RegistroSuite

    static let team = [GiveTarget(id: "exit/director", name: "director", live: true), GiveTarget(id: "exit/builder", name: "builder", live: false)]

    static func page(_ events: [RegistroEvent], now: Double, live: Bool? = nil, targets: [GiveTarget] = [], runs: Set<String> = [],
                     device: ItemPage.Device = .mac) -> (page: ItemPage, row: RegistroInboxJSON.RowPayload)? {
        let inbox = RegistroInbox(state: RegistroState(events: events), context: .init(
            now: R.at(now), heartbeat: R.at(now), runs: runs,
            route: { entry in live.flatMap { live in entry.item.owner.liveSession.map { ItemRoute(live ? .live : .rest, name: "exit", session: $0, folder: live ? nil : "/work/exit") } } },
            targets: { _ in targets }))
        guard let row = RegistroInboxJSON.payload(inbox).rows.first else { return nil }
        return (ItemPage(row, now: R.at(now), device: device, calendar: utc), row)
    }

    static var utc: Calendar {
        var c = Calendar(identifier: .gregorian)
        c.timeZone = TimeZone(identifier: "UTC")!
        return c
    }

    static func act(_ id: String, _ verb: RegistroAction.Verb, _ minutes: Double, to: String? = nil, until: Date? = nil) -> RegistroEvent {
        RegistroAction(item: id, verb: verb, until: until, to: to).event(at: R.at(minutes), device: "mac")!
    }

    static func broken(_ change: (inout RegistroItem) -> Void = { _ in }) -> [RegistroEvent] {
        var item = R.item("feed", .problem, identity: "feed", every: 300)
        change(&item)
        return [R.ev(0, .created(item))] + stride(from: 5.0, through: 20, by: 5).map { R.ev($0, .probe(identityKey: "feed", ok: false)) }
    }

    static func texts(_ page: ItemPage) -> [String] {
        page.blocks.map { block in
            switch block.body {
            case .live(let last, let next, let note, _): return "\(block.heading ?? "")|\(last)|\(next)|\(note)"
            case .boxed(let text, let strong): return "\(block.heading ?? "")|\(strong ?? "")\(text)"
            case .words(let text), .command(let text): return "\(block.heading ?? "")|\(text)"
            case .act(let act, _): return "\(block.heading ?? "")|act \(act.kind)"
            case .proposal(let p, _): return "\(block.heading ?? "")|\(p.name)"
            }
        }
    }

    static let suite = TestSuite("ItemPage", [

        TestCase("An open item in Needs you or Broken always has a button that moves it forward, or says there is nothing to do") { t in
            var checked = 0
            for kind in [ItemKind.problem, .question, .onlyYou, .roleProposal, .quotaExhausted, .blocked] {
                for hand in 0..<32 {
                    for reach in 0..<6 {
                        var item = R.item("x", kind, chain: reach % 3 == 0 ? [] : ["s1"], identity: "x", every: hand & 16 == 0 ? 300 : nil,
                                          gesture: kind == .blocked || hand & 1 != 0)
                        if hand & 2 != 0 { item.step = "make login" }
                        if hand & 4 != 0 { item.link = ItemLink("https://example.com/pull/1") }
                        if hand & 8 != 0 { item.why = "Keys are yours." }
                        if kind == .question, hand & 2 != 0 { item.options = [ItemOption(id: "a", label: "A", onlyYou: true)] }
                        var events = [R.ev(0, .created(item))]
                        if kind == .problem { events += [20.0, 25].map { R.ev($0, .probe(identityKey: "x", ok: false)) } }
                        for now in [31.0, 2000] {
                            for device in [ItemPage.Device.mac, .phone] {
                                guard let (page, row) = page(events, now: now, live: reach % 3 == 1, targets: reach > 2 ? team : [], device: device) else {
                                    t.fail("\(kind) is not shown")
                                    continue
                                }
                                let says = texts(page).contains { $0.contains(ItemPage.leaves) } || row.phase == "cant_tell" || row.phase == "back"
                                t.expect(page.actions.contains(where: \.forward) || says,
                                         "\(kind.rawValue) hand \(hand) reach \(reach): \(page.actions.map(\.id)) \(texts(page))")
                                if page.nothingToDo { t.expect(texts(page).contains { $0.contains(ItemPage.nothing) }, "says it: \(texts(page))") }
                                // Snooze is never the only button.
                                t.expect(page.actions.map(\.id) != ["snooze"], "\(kind.rawValue) offers only to put it off")
                                checked += 1
                            }
                        }
                    }
                }
            }
            t.expectEqual(checked, 6 * 32 * 6 * 2 * 2)
        },

        TestCase("A broken item with a gesture: why, the step, the link, I did it; never «nothing for you to do»") { t in
            let events = broken {
                $0.why = "The login is yours."
                $0.step = "studio auth login"
                $0.link = ItemLink("https://example.com/login", title: "the login page")
            }
            guard let (page, _) = page(events, now: 21, live: true, targets: team) else { return t.fail("not shown") }
            t.expectEqual(page.actions.map(\.title), ["I did it", "Open the login page", "Open session", "Give to…", "Snooze…"])
            t.expectEqual(page.actions.first?.style, .primary)
            t.expectEqual(page.nothingToDo, false)
            let text = texts(page)
            t.expect(text.contains("Why you|The login is yours."), "\(text)")
            t.expect(text.contains("Step|studio auth login"), "\(text)")
            t.expect(text.first?.contains("It leaves this list by itself when a check sees it work.") == true && text.first?.contains("Nothing for you") == false, "\(text)")
        },

        TestCase("A broken item that asks nothing says so, and offers its session and the agents") { t in
            guard let (page, _) = page(broken(), now: 21, live: true, targets: team) else { return t.fail("not shown") }
            t.expectEqual(page.kind, "Broken")
            t.expectEqual(page.place, "· exit · personal")
            t.expectEqual(page.actions.map(\.title), ["Open session", "Give to…"])
            t.expectEqual(page.give.map(\.name), ["director", "builder"])
            t.expectEqual(texts(page).first, "Live state|08:20 · failed|every 5 minutes|" + ItemPage.nothing)
            t.expectEqual(page.session?.title, "Open session", "at the end of the provenance, as the mock")
            // At rest, its conversation is taken up again; unknown, there is no button that does nothing.
            t.expectEqual(Self.page(broken(), now: 21, live: false)?.page.actions.map(\.title), ["Resume session"])
            t.expectEqual(Self.page(broken(), now: 21)?.page.actions, [])
        },

        TestCase("«Nothing for you to do» only while somebody is on it: its conversation runs, or an agent was given it") { t in
            func says(_ events: [RegistroEvent], live: Bool?) -> (Bool, String) {
                guard let (page, _) = page(events, now: 21, live: live, targets: team) else { return (false, "not shown") }
                return (page.nothingToDo, texts(page).first ?? "")
            }
            let detail = "The nightly export failed. Run: make export-retry"
            let alone = broken { $0.detail = detail }
            t.expectEqual(says(alone, live: true).0, true, "its conversation runs")
            for (live, words) in [(false, "its conversation is at rest"), (nil, "nobody is known")] as [(Bool?, String)] {
                let (nothing, text) = says(alone, live: live)
                t.expectEqual(nothing, false, words)
                t.expect(!text.contains("Nothing for you") && text.hasSuffix("|" + ItemPage.leaves), "\(words): \(text)")
            }
            t.expectEqual(page(alone, now: 21)?.page.what, detail, "what it holds is on the page: the command is often there")
            t.expectEqual(says(alone + [act("feed", .give, 20.5, to: "exit/builder")], live: false).0, true, "given to an agent")
        },

        TestCase("The kind line says what it is: chronic, can't tell, back, to check") { t in
            let long = broken() + [R.ev(4400, .probe(identityKey: "feed", ok: false))]
            t.expectEqual(page(long, now: 4401)?.page.kind, "Broken for 3 days")
            t.expectEqual(page(broken(), now: 60)?.page.kind, "Can't tell · no check since 08:20")
            let back = broken() + [R.ev(25, .probe(identityKey: "feed", ok: true))]
            guard let watched = page(back, now: 26) else { return t.fail("not shown") }
            t.expectEqual(watched.page.kind, "Back · watching")
            t.expectEqual(watched.page.tone, .back)
            t.expectEqual(ItemWords(now: R.at(26), calendar: utc).under(watched.row), "exit · watching: 1 of 2 checks ok")
            let asked: [RegistroEvent] = [R.ev(0, .created(R.item("q", .question))), R.ev(3, .freeMessage(session: "s1"))]
            t.expectEqual(page(asked, now: 4)?.page.kind, "Needs you", "a message in the conversation says nothing of the item")
            t.expectEqual(page(asked, now: 4)?.page.notes, [])
            let due = R.item("q", .question, deadline: R.at(60), act: R.reversible, options: [ItemOption(id: "k", label: "Keep", recommended: true)])
            let check: [RegistroEvent] = [R.ev(0, .created(due)), R.ev(61, .deadline(item: "q", outcome: .toCheck))]
            guard let toCheck = page(check, now: 62) else { return t.fail("not shown") }
            t.expectEqual(toCheck.page.kind, "To check")
            t.expect(toCheck.page.actions.contains { $0.kind == .run }, "run it now")
            t.expect(page(check, now: 62, device: .phone)?.page.actions.contains { $0.kind == .run } == false, "not on the phone, as the mock")
        },

        TestCase("If you do nothing: runs only where the project runs its proposals; else it says why nothing happens") { t in
            let due = R.item("q", .question, deadline: R.at(60), act: R.reversible, options: [ItemOption(id: "k", label: "Keep", recommended: true)])
            let events: [RegistroEvent] = [R.ev(0, .created(due)), R.ev(1, .seen(item: "q", device: "mac"))]
            t.expectEqual(page(events, now: 2, runs: ["exit"]).map { texts($0.page)[0] }, "If you do nothing|The act below runs at 09:01, after its checks.")
            t.expectEqual(page(events, now: 2).map { texts($0.page)[0] },
                          "If you do nothing|The act below does not run at 09:01: this project does not run its proposals by itself.")
            t.expectEqual(page(events + [R.ev(1, .freeMessage(session: "s1"))], now: 2, runs: ["exit"]).flatMap { texts($0.page).first },
                          "If you do nothing|The act below does not run at 09:01: it has been talked about since.")
            let wipe = FrozenAct(parts: [ActPart(type: .delete, summary: "Remove the worktree"), ActPart(type: .setting, summary: "Keep the cap")],
                                 preconditions: [ActPrecondition(id: "c", summary: "clean")])
            let mixed: [RegistroEvent] = [R.ev(0, .created(R.item("q", .question, deadline: R.at(60), act: wipe,
                                                                 options: [ItemOption(id: "k", label: "Keep", recommended: true)])))]
            guard let (page, _) = page(mixed, now: 2, runs: ["exit"]) else { return t.fail("not shown") }
            t.expect(texts(page)[0].hasSuffix("the act is destructive by rule."), "\(texts(page))")
            t.expect(page.actions.contains { $0.kind == .split }, "a mixed act splits")
            t.expect(!page.actions.contains { $0.kind == .snooze }, "a deadline is not put off")
            // Nobody said what happens meanwhile: nothing is said in their place.
            t.expectEqual(Self.page([R.ev(0, .created(R.item("s", .onlyYou)))], now: 1).map { texts($0.page) }, [])
            var said = R.item("s", .onlyYou)
            said.ifNothing = "The shop stays closed."
            t.expectEqual(Self.page([R.ev(0, .created(said))], now: 1).map { texts($0.page) }, ["If you do nothing|The shop stays closed."])
        },

        TestCase("The options: the default first and said in words, an only-you one last and never the default") { t in
            let item = R.item("q", .question, options: [ItemOption(id: "pay", label: "Pay", onlyYou: true), ItemOption(id: "no", label: "No"),
                                                        ItemOption(id: "keep", label: "Keep", recommended: true)])
            let events = [R.ev(0, .created(item))]
            guard let (mac, _) = page(events, now: 1) else { return t.fail("not shown") }
            t.expectEqual(mac.actions.map { $0.title + ($0.small.map { " [\($0)]" } ?? "") }, ["Keep [default]", "No", "Pay [Touch ID]", "Reply…", "Snooze…"])
            t.expectEqual(mac.actions.compactMap(\.key), ["1", "2", "3"])
            t.expectEqual(mac.actions.filter { $0.style == .primary }.map(\.title), ["Keep"])
            t.expectEqual(page(events, now: 1, device: .phone)?.page.actions[2].small, "Face ID")
        },

        // MARK: «I did it»

        TestCase("I did it, with a check of its own: Checking…, then Not yet, then done by the check") { t in
            var step = R.item("key", .onlyYou, gesture: true)
            step.check = "test -f /tmp/example-key"
            var events = [R.ev(0, .created(step)), act("key", .did, 1)]
            t.expectEqual(page([R.ev(0, .created(step))], now: 1)?.page.status, "«I did it» runs its check: test -f /tmp/example-key", "shown before it runs")
            guard let checking = page(events, now: 1) else { return t.fail("closed on a word") }
            t.expectEqual(checking.page.actions.first?.title, "Checking…")
            t.expectEqual(checking.page.status, "Checking…")
            events.append(R.ev(2, .checked(item: "key", ok: false)))
            t.expectEqual(page(events, now: 2)?.page.actions.first?.title, "I did it, check again")
            t.expectEqual(page(events, now: 2)?.page.status, "Not yet: the check still fails.")
            events += [act("key", .did, 3), R.ev(3, .checked(item: "key", ok: nil))]
            t.expectEqual(page(events, now: 3)?.page.status, "The check could not run.")
            events += [act("key", .did, 4), R.ev(4, .checked(item: "key", ok: true))]
            guard let done = page(events, now: 5) else { return t.fail("gone") }
            t.expectEqual(done.row.section, "history")
            t.expectEqual(done.row.closeReason, "verified")
            t.expectEqual(done.page.closed, "done, verified at 08:04 by the check")
            t.expectEqual(done.page.timeline.map(\.text), ["Written", "You said you did it, from Mac", "You said done; the check says not yet",
                                                           "You said you did it, from Mac", "The check could not run",
                                                           "You said you did it, from Mac", "The check sees it done"])
        },

        TestCase("I did it, with no check: the person's word closes it, and it says so") { t in
            let events = [R.ev(0, .created(R.item("sign", .onlyYou))), act("sign", .did, 5)]
            guard let done = page(events, now: 6) else { return t.fail("gone") }
            t.expectEqual(done.page.closed, "done at 08:05, on your word: nothing checks it")
            t.expectEqual(done.row.facts?.onWord, true)
            t.expectEqual(done.page.actions.map(\.title), ["Undo"], "their word, which they take back")
            let back = events + [R.ev(7, .reopened(item: "sign", by: "mac"))]
            guard let open = page(back, now: 8) else { return t.fail("gone") }
            t.expectEqual(open.row.section, "needsYou")
            t.expectEqual(open.page.timeline.last?.text, "Opened again by you")
            t.expectEqual(page(events, now: 7 * 24 * 60 + 10)?.page.actions ?? [], [], "for a week")
            // What its check or a run closed is not a word to take back.
            t.expectNil(RegistroState(events: back + [R.ev(9, .ran(item: "sign", by: "mac", ok: true, detail: nil)),
                                                      R.ev(10, .reopened(item: "sign", by: "mac"))])["sign"].flatMap { $0.isOpen ? $0 : nil })
        },

        TestCase("An answer that did not arrive: said as what it is, in front, with a way on; once put away, or delivered, in the history") { t in
            let q = R.item("q", .question, options: [ItemOption(id: "a", label: "Keep it", recommended: true)])
            let answered = [R.ev(0, .created(q)), R.ev(1, .answered(item: "q", option: "a", text: nil, seq: nil, device: "mac"))]
            func at(_ now: Double, _ route: ItemRoute?, _ events: [RegistroEvent] = []) -> (ItemPage, RegistroInboxJSON.RowPayload, RegistroInbox)? {
                let inbox = RegistroInbox(state: RegistroState(events: answered + events), context: .init(now: R.at(now), heartbeat: R.at(now), route: { _ in route }))
                guard let row = RegistroInboxJSON.payload(inbox).rows.first else { return nil }
                return (ItemPage(row, now: R.at(now), calendar: utc), row, inbox)
            }
            let nobody = ItemRoute(.none, name: "builder", why: "no conversation of builder is known here")
            let resting = ItemRoute(.rest, name: "checkout", session: "s1", folder: "/work/exit")
            t.expectEqual(at(9, nobody)?.1.section, "history", "inside its time")
            t.expectEqual(at(9, nobody)?.0.closed, "answered \"Keep it\" at 08:01 from Mac · not delivered")
            guard let (page, row, inbox) = at(12, nobody) else { return t.fail("gone") }
            t.expectEqual(row.section, "needsYou")
            t.expectEqual(inbox.needsYouCount, 1)
            t.expectEqual(page.kind, "Your answer did not arrive")
            t.expectEqual(page.what, "Your answer \"Keep it\" did not arrive. Nobody to send it to: no conversation of builder is known here.")
            t.expectEqual(page.actions.map(\.title), ["Answer again…", "Put away"])
            t.expectNil(row.options, "an option would answer a closed item")
            t.expectEqual(ItemWords(now: R.at(12), calendar: utc).right(row).text, "not delivered")
            // One that only waits for its conversation to start waits longer, and can be started.
            t.expectEqual(at(12, resting)?.1.section, "history")
            t.expectEqual(at(62, resting)?.0.actions.map(\.title), ["Answer again…", "Resume session", "Put away"])
            t.expectEqual(at(62, ItemRoute(.wake, name: "director"))?.1.section, "history", "the executor starts it")
            // Answered again: the new words, on their way; put away: the history, said as undelivered.
            let again = R.ev(13, .answered(item: "q", option: nil, text: "Drop it", seq: nil, device: "phone"))
            t.expectEqual(at(14, nobody, [again])?.0.closed, "answered \"Drop it\" at 08:13 from iPhone · not delivered")
            t.expectEqual(at(40, nobody, [act("q", .clear, 13)])?.0.closed, "answered \"Keep it\" at 08:01 from Mac · not delivered")
            let sent = [R.ev(13, .delivery(item: "q", session: "s1", outcome: .sending, detail: nil)),
                        R.ev(13, .delivery(item: "q", session: "s1", outcome: .delivered, detail: nil))]
            t.expectEqual(at(40, resting, sent)?.0.closed, "answered \"Keep it\" at 08:01 from Mac · delivered to checkout at 08:13")
            // Settled by its agent after the answer: it was read.
            t.expectEqual(at(40, nobody, [R.ev(13, .resolved(item: "q", by: "builder"))])?.1.facts?.delivery?.kind, .delivered)
            t.expectEqual(at(15 * 24 * 60, nobody)?.1.section, nil, "out of its window, out of the week's history")
        },

        TestCase("«By you» only for the person's own devices: an agent's and a command's closing say whose they are") { t in
            let item = R.item("x", .decided)
            func closed(_ by: String) -> String? { page([R.ev(0, .created(item)), R.ev(1, .closed(item: "x", reason: .archived, by: by))], now: 2)?.page.closed }
            t.expectEqual(closed("mac"), "cleared by you at 08:01")
            t.expectEqual(closed("phone-1"), "cleared by you at 08:01")
            t.expectEqual(closed("agent:marketing"), "cleared by marketing at 08:01")
            t.expectEqual(closed("you"), "cleared from the command line at 08:01", "what lampd item close wrote when nobody said who")
            t.expectEqual(closed("lampd"), "cleared at 08:01")
        },

        TestCase("Not now by the person is «declined by you»; only lampd's week without an answer says so") { t in
            let item = R.item("x", .question)
            func closed(_ by: String) -> String? { page([R.ev(0, .created(item)), R.ev(1, .closed(item: "x", reason: .notNow, by: by))], now: 2)?.page.closed }
            t.expectEqual(closed("you, from Mac"), "declined by you at 08:01", "an ask-first action declined on the Mac")
            t.expectEqual(closed("mac"), "declined by you at 08:01")
            t.expectEqual(closed("lampd"), "not now: a week without an answer")
        },

        TestCase("I did it on a broken item waits for its own probe, and never closes it on a word") { t in
            var events = broken { $0.step = "studio auth login" } + [act("feed", .did, 21)]
            guard let waiting = page(events, now: 21) else { return t.fail("gone") }
            t.expectEqual(waiting.row.section, "broken")
            t.expectEqual(waiting.page.status, "You said you did it at 08:21. Its own check says it, by 08:25.")
            events.append(R.ev(25, .probe(identityKey: "feed", ok: false)))
            t.expectEqual(page(events, now: 25)?.page.status, "Not yet: the check still fails.")
            events += [act("feed", .did, 26), R.ev(30, .probe(identityKey: "feed", ok: true)), R.ev(35, .probe(identityKey: "feed", ok: true))]
            t.expectEqual(page(events, now: 36)?.row.closeReason, "recovered")
            // A problem nothing checks leaves on the person's word, as it must leave somehow.
            let bare = [R.ev(0, .created(R.item("disk", .problem, gesture: true)))]
            t.expectEqual(page(bare, now: 20)?.page.actions.map(\.title), ["I did it", "Snooze…"])
            t.expectEqual(page(bare + [act("disk", .did, 21)], now: 22)?.page.closed, "done at 08:21, on your word: nothing checks it")
        },

        // MARK: Give to…, undo, split

        TestCase("Given: it stays until the agent's conversation has it, once; a broken item stays until its check passes") { t in
            let q = R.item("q", .question)
            var events = [R.ev(0, .created(q)), act("q", .give, 1, to: "exit/director")]
            guard let going = page(events, now: 2, targets: team) else { return t.fail("gone before it arrived") }
            t.expectEqual(going.page.status, "Given to director: waiting for its session to run")
            t.expectEqual(ItemWords(now: R.at(2)).under(going.row), "exit · given to director")
            events += [R.ev(3, .handed(item: "q", session: "s9", outcome: .sending, detail: nil)),
                       R.ev(3, .handed(item: "q", session: "s9", outcome: .delivered, detail: nil))]
            guard let given = page(events, now: 4, targets: team) else { return t.fail("gone") }
            t.expectEqual(given.row.closeReason, "given")
            t.expectEqual(given.page.closed, "given to director at 08:03")
            let state = RegistroState(events: broken() + [act("feed", .give, 21, to: "exit/director"),
                                                          R.ev(21, .handed(item: "feed", session: "s9", outcome: .delivered, detail: nil))])
            t.expectEqual(state["feed"]?.isOpen, true)
            let row = page(broken() + [act("feed", .give, 21, to: "exit/director"),
                                       R.ev(21, .handed(item: "feed", session: "s9", outcome: .delivered, detail: nil))], now: 22, targets: team)
            t.expectEqual(row?.page.status, "Given to director: its conversation has it. It stays here until its check passes.")
        },

        TestCase("Undo: a decision for a week, from FYI and from History, only when its agent can be reached") { t in
            let item = R.item("d", .decided)
            t.expectEqual(page([R.ev(0, .created(item))], now: 1, live: true)?.page.actions.map(\.title), ["Undo", "Clear"])
            t.expectEqual(page([R.ev(0, .created(item))], now: 1)?.page.actions.map(\.title), ["Clear"])
            let cleared = [R.ev(0, .created(item)), act("d", .clear, 1)]
            t.expectEqual(page(cleared, now: 2, live: true)?.page.actions.map(\.title), ["Undo"])
            t.expectEqual(page(cleared, now: 7 * 24 * 60 + 2, live: true)?.page.actions ?? [], [])
            t.expectEqual(page(cleared + [act("d", .undo, 3)], now: 4, live: true)?.page.closed, "undone by you at 08:03 · not delivered")
            t.expectEqual(page(cleared + [act("d", .undo, 3)], now: 4, live: true)?.page.actions ?? [], [])
        },

        TestCase("Split: the reversible parts keep the deadline, the rest is not in the act any more") { t in
            let bundle = FrozenAct(parts: [ActPart(type: .setting, summary: "Keep the cap"), ActPart(type: .delete, summary: "Remove the worktree")],
                                   preconditions: [ActPrecondition(id: "c", summary: "clean")])
            let state = RegistroState(events: [R.ev(0, .created(R.item("q", .question, deadline: R.at(60), act: bundle))), act("q", .split, 1)])
            t.expectEqual(state["q"]?.item.act?.actClass, .reversible)
            t.expectEqual(state["q"]?.item.deadline, R.at(60))
        },

        // MARK: The wire

        TestCase("An older lampd's row: no facts, and only what it does; a newer one's extra fields are ignored by an older reader") { t in
            let json = #"{"id":"m/b","section":"broken","mark":"red","title":"Down","project":"p","account":"a","count":1,"time":"2027-01-15T08:00:00Z","phase":"broken","maybeAnswered":false,"directorUnseen":false}"#
            let decoder = JSONDecoder()
            decoder.dateDecodingStrategy = .iso8601
            guard let row = try? decoder.decode(RegistroInboxJSON.RowPayload.self, from: Data(json.utf8)) else { return t.fail("an old row") }
            t.expectEqual(ItemPage(row, now: R.at(0)).actions.map(\.title), ["Snooze…"])
            t.expectEqual(ItemPage(row, now: R.at(0)).nothingToDo, false, "an older lampd does not say who is on it")
            guard let (_, new) = page(broken { $0.link = ItemLink("https://example.com/x") }, now: 21, live: true, targets: team) else { return t.fail("not shown") }
            struct Old: Decodable { var id: String; var section: String }
            let encoder = JSONEncoder()
            encoder.dateEncodingStrategy = .iso8601
            guard let data = try? encoder.encode(new) else { return t.fail("not encoded") }
            t.expectEqual((try? decoder.decode(Old.self, from: data))?.section, "broken")
            t.expectEqual((try? decoder.decode(RegistroInboxJSON.RowPayload.self, from: data))?.facts?.link?.address?.absoluteString, "https://example.com/x")
        },

        TestCase("A link opens only a web address, and an item's check only looks") { t in
            for bad in ["file:///etc/hosts", "javascript:alert(1)", "https://user@example.com/", "lampboard://inbox", "ssh://example.com", ""] {
                t.expectNil(ItemLink(bad), bad)
            }
            t.expectEqual(ItemLink("https://example.com/pull/4")?.label, "Open example.com")
            for bad in ["", "sudo true", "rm -rf build", "lampd resume", "git push", "true\nfalse", "stripe charges create"] {
                t.expect(ItemCheck.refusal(bad) != nil, bad)
            }
            t.expectNil(ItemCheck.refusal("studio auth status --json | grep -q signed-in"))
        },

        TestCase("The day's notes: snooze at three hours, tomorrow and Monday at nine; the headline's line counts what is not shown") { t in
            // 15 January 2027 is a Friday.
            let choices = ItemPage.snoozes(now: R.t0, calendar: utc)
            t.expectEqual(choices.map(\.title), ["In 3 hours", "Tomorrow 09:00", "Monday 09:00"])
            t.expectEqual(choices[2].until, R.t0.addingTimeInterval(3 * 86400 + 3600))
            let events = [R.ev(0, .created(R.item("p", .problem, identity: "p", every: 300))), R.ev(0, .created(R.item("n", .question, via: "net")))]
            let payload = RegistroInboxJSON.payload(R.inbox(events, now: 5))
            t.expectEqual(ItemWords(now: R.at(5), calendar: utc).beat(payload, sessions: 3),
                          "Checked 08:05 · 3 sessions · 1 being checked · 1 with its agent or manager first")
        },
    ])
}
