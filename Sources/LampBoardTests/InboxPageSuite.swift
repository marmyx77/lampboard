import Foundation
import LampBoardCore
import TestKit

/// The new Inbox as every screen draws it (docs/10, D201): the list, an item's page,
/// what a press sends and when, what is kept and what is given back.
enum InboxPageSuite {

    typealias R = RegistroSuite
    typealias M = InboxModelSuite
    typealias Row = RegistroInboxJSON.RowPayload
    static let day = M.day
    static let can = Set(RegistroInboxJSON.can)
    static let options = [ItemOption(id: "a", label: "Drop it", recommended: true, detail: "Scores stay on the backup"), ItemOption(id: "b", label: "Pay 20 $")]
    static let team = [GiveTarget(id: "exit/director", name: "director", live: true), GiveTarget(id: "exit/builder", name: "builder", live: false)]
    static let resting = ItemRoute(.rest, name: "director", session: "s1", folder: "/work/exit")
    static let nobody = ItemRoute(.none, name: "exit", why: "exit has no conversation")

    /// The team with nobody running: what a project with no conversation offers.
    static let asleep = team.map { GiveTarget(id: $0.id, name: $0.name, live: false) }

    static func rows(_ events: [RegistroEvent], _ now: Double, route: ItemRoute? = M.live, targets: [GiveTarget] = team) -> [Row] {
        let inbox = RegistroInbox(state: RegistroState(events: events), context: .init(now: R.at(now), heartbeat: R.at(now), route: { _ in route }, targets: { _ in targets }))
        return InboxList.rows(RegistroInboxJSON.payload(inbox))
    }

    static func item(_ events: [RegistroEvent], _ now: Double, _ id: String = "q", route: ItemRoute? = M.live, can: Set<String> = can,
                     local: InboxLocal? = nil, offline: String? = nil, targets: [GiveTarget] = team) -> InboxItem? {
        let rows = rows(events, now, route: route, targets: targets)
        guard let row = rows.first(where: { $0.id == id }) else { return nil }
        let titles = Dictionary(uniqueKeysWithValues: rows.map { ($0.id, $0.title) })
        return InboxItem(row, here: .init(now: R.at(now), calendar: ItemPageSuite.utc, can: can, local: local, offline: offline, titles: titles))
    }

    static func list(_ rows: [Row], _ now: Double, local: [String: InboxLocal] = [:], _ change: (inout InboxList.Looking) -> Void = { _ in }) -> InboxList {
        var looking = InboxList.Looking()
        change(&looking)
        return InboxList(rows: rows, local: local, looking: looking, now: R.at(now), calendar: ItemPageSuite.utc)
    }

    static func titles(_ list: InboxList) -> [String] { list.sections.map { "\($0.title): " + $0.rows.map(\.id).joined(separator: " ") } }
    static func ids(_ buttons: [ItemButton]) -> [String] { buttons.map(\.id) }

    static func question(_ id: String = "q", _ change: (inout RegistroItem) -> Void = { _ in }) -> RegistroEvent {
        var item = R.item(id, .question, role: "director", options: options)
        item.detail = "It expired."
        change(&item)
        return R.ev(0, .created(item))
    }

    static func task(_ id: String = "t", _ change: (inout RegistroItem) -> Void = { _ in }) -> RegistroEvent {
        var item = R.item(id, .onlyYou, role: "director")
        item.steps = [ItemStep(text: "Create a token", link: ItemLink("https://example.com/tokens", title: "the tokens")),
                      ItemStep(text: "Save it", note: "Hidden", command: "gh secret set TOKEN", who: "agent")]
        item.check = "test -f ok"
        item.closesWhen = "a deploy goes through"
        item.estimate = 5
        change(&item)
        return R.ev(0, .created(item))
    }

    static func problem(_ id: String = "p", suggested: String? = nil) -> [RegistroEvent] {
        var item = R.item(id, .problem, role: "director", identity: id, every: 300)
        item.suggested = suggested
        return [R.ev(0, .created(item))] + stride(from: 5.0, through: 20, by: 5).map { R.ev($0, .probe(identityKey: id, ok: false)) }
    }

    static let suite = TestSuite("The Inbox's pages", [

        TestCase("The list: three views, their sections and notes, the badge all of To do, red only what did not arrive") { t in
            let events = [question("q1") { $0.estimate = 1 }, question("q2") { $0.estimate = 3 }, task()] + problem()
                + [R.ev(30, .answered(item: "q2", option: "a", text: nil, seq: nil, device: "mac"))]
            var list = InboxPageSuite.list(rows(events, 35, route: resting), 35)
            t.expectEqual(titles(list), ["Decide: q1", "Do: t", "Nobody is on it: p"])
            t.expectEqual(list.sections.map(\.note), ["1", "1", "1"])
            t.expectEqual(list.sections.map(\.hint), ["about 1 min", "about 5 min", "one click gives it away"])
            t.expectEqual(list.lead, "1 to decide, 1 to do, about 6 min")
            t.expectEqual(list.tabs.map(\.count), [3, 1, 0], "what nobody is on counts; the answered one waits")
            t.expectEqual(list.tabs[1].tone, .plain, "waiting is not red")
            t.expectEqual(list.column.text, "1 to decide, 1 to do")
            // An hour on, nobody started it: it did not arrive.
            list = InboxPageSuite.list(rows(events, 30 + 61, route: resting), 91) { $0.view = .waiting }
            t.expectEqual(titles(list), ["Did not arrive: q2"])
            t.expectEqual(list.tabs[1].count, 1)
            t.expectEqual(list.tabs[1].tone, .bad)
            t.expectEqual(list.lead, "1 did not arrive")
            t.expectEqual(list.column.text, "1 answer did not arrive")
            t.expectEqual(list.column.bad, true)
            t.expectEqual(list.line(list.rows.first { $0.id == "q2" }!).right, "not delivered")
        },

        TestCase("Somebody on it: a problem whose conversation runs waits with its agent, and is not in the badge") { t in
            let list = list(rows(problem(), 35), 35) { $0.view = .waiting }
            t.expectEqual(titles(list), ["With an agent: p"])
            t.expectEqual(list.todoCount, 0)
            let page = item(problem(), 35, "p")!
            t.expectEqual(page.boxes.first?.title, "director is on it")
            t.expect(page.boxes.first?.text?.contains("Nothing for you to do") == true, "\(page.boxes)")
        },

        TestCase("Held, an item waits already, where it was shown: «Just moved»; kept, it never left To do") { t in
            let all = rows([question(), question("q2")], 5)
            let say = InboxSay(.option, text: "Drop it", choice: "a", pressed: R.at(5), to: "director")
            let held = list(all, 5, local: ["q": InboxLocal(say, .held)]) { $0.chosen = "q"; $0.sticky = "q" }
            t.expectEqual(titles(held), ["Just moved: q", "Decide: q2"])
            t.expectEqual(held.line(held.rows.first { $0.id == "q" }!).right, "sending")
            t.expectEqual(held.line(held.rows.first { $0.id == "q" }!).said, "Drop it")
            t.expectEqual(held.todoCount, 1)
            t.expectEqual(titles(list(all, 5, local: ["q": InboxLocal(say, .held)]) { $0.chosen = "q2"; $0.sticky = "q" }), ["Decide: q2"], "another chosen, it is in Waiting")
            t.expectEqual(list(all, 5, local: ["q": InboxLocal(say, .kept)]).todoCount, 2)
            t.expectEqual(held.next(after: "q")?.id, "q2")
        },

        TestCase("The six seconds: the sentence counts, nothing is due before, and Undo, Send now and Next are there") { t in
            let say = InboxSay(.option, text: "Drop it", choice: "a", pressed: R.at(5), to: "director")
            let local = InboxLocal(say, .held)
            t.expectEqual(local.left(R.at(5)), 6)
            t.expectEqual(local.isDue(R.at(5).addingTimeInterval(5.9)), false)
            t.expectEqual(local.isDue(R.at(5).addingTimeInterval(6)), true)
            t.expectEqual(InboxLocal(say, .kept).isDue(R.at(9)), false, "what is kept never leaves by itself")
            let box = item([question()], 5, local: local)!.boxes[0]
            t.expectEqual(box.title, "Sending to director in 6 s")
            t.expectEqual(ids(box.buttons), ["cancel", "sendNow", "next"])
            t.expectEqual(box.rail.map(\.tone), [.none, .none, .none, .none], "nothing is reached")
            t.expectEqual(item([question()], 5, local: local)!.options.count, 0, "not answered twice")
        },

        TestCase("What a press sends: an option answers with the version read, words are a message, and an act is never left to run under them") { t in
            let row = rows([question()], 5)[0]
            func action(_ say: InboxSay, _ row: Row = row, can: Set<String> = can) -> RegistroAction? { say.action(item: "q", on: row, can: can, files: []) }
            let option = action(InboxSay(.option, text: "Drop it", choice: "a", pressed: R.t0, to: "", version: 3))
            t.expectEqual(option?.verb, .answer)
            t.expectEqual(option?.option, "a")
            t.expectEqual(option?.version, 3)
            t.expectEqual(action(InboxSay(.words, text: "Why?", pressed: R.t0, to: ""))?.verb, .say)
            t.expectEqual(action(InboxSay(.prior, text: "It stands", pressed: R.t0, to: ""))?.verb, .answer)
            t.expectEqual(action(InboxSay(.give, text: "", choice: "exit/builder", pressed: R.t0, to: ""))?.to, "exit/builder")
            t.expectEqual(action(InboxSay(.words, text: "Why?", pressed: R.t0, to: ""), can: [])?.verb, .answer, "a lampd that takes no messages takes an answer")
            let gift = InboxSay(.give, text: "Please take this one.", choice: "exit/builder", pressed: R.t0, to: "")
            t.expectEqual(action(gift)?.text, "Please take this one.", "its words go with it")
            t.expectNil(action(gift, can: [])?.text, "an older lampd keeps none")
            let frozen = rows([question { $0.act = R.reversible }], 5)[0]
            t.expectEqual(action(InboxSay(.words, text: "Wait", pressed: R.t0, to: ""), frozen)?.verb, .say, "a message holds the act, as an answer does")
            let broken = rows(problem(), 35, route: nobody).first { $0.id == "p" }!
            t.expectNil(InboxSay.verb(.words, on: broken, can: []), "an older lampd takes no words on a problem")
            t.expectEqual(item(problem(), 35, "p", route: nobody, can: [])!.goes.writes, false, "said, and no dead field")
        },

        TestCase("The question changed while the words were held: they stop, and say so (D200)") { t in
            var again = R.item("q2", .question, role: "director", identity: "same", options: options)
            again.edition = 1
            var first = again
            first.id = "q"
            let before = rows([R.ev(0, .created(first))], 5).first { $0.id == "q" }!
            let say = InboxSay(.option, text: "Drop it", choice: "a", pressed: R.at(5), to: "director", version: before.facts?.version)
            t.expectEqual(say.changed(before), false)
            again.options = [ItemOption(id: "c", label: "Sell it")]
            let after = rows([R.ev(0, .created(first)), R.ev(6, .created(again))], 7).first { $0.id == "q" }!
            t.expectEqual(after.facts?.version, 2)
            t.expectEqual(say.changed(after), true)
            t.expectEqual(InboxSay(.words, text: "x", pressed: R.t0, to: "", version: nil).changed(after), false, "a lampd that counts no versions")
        },

        TestCase("The trip: each stage with its date and no other, the next one waited for, one with no proof not drawn") { t in
            let base = [question(), M.answered(1)]
            var box = item(base, 2)!.boxes[0]
            t.expectEqual(box.title, "On its way to director")
            t.expectEqual(box.rail.map(\.text), ["Sent 08:01", "Delivered", "Picked up", "Done"])
            t.expectEqual(box.rail.map(\.now), [false, true, false, false])
            t.expectEqual(ids(box.buttons), ["change", "next"])
            box = item(base + M.delivered(2), 3)!.boxes[0]
            t.expectEqual(box.title, "In director's conversation")
            box = item(base + M.delivered(2) + [R.ev(3, .picked(item: "q", session: "s1"))], 4)!.boxes[0]
            t.expectEqual(box.title, "director is working on it")
            t.expectEqual(box.rail.map(\.text), ["Sent 08:01", "Delivered 08:02", "Picked up 08:03", "Done"])
            // At rest: it waits for it, and one press starts it.
            box = item(base, 2, route: resting)!.boxes[0]
            t.expectEqual(box.title, "director is not running: it waits for it")
            t.expectEqual(box.buttons.map(\.title), ["Start director", "Change my answer", "Next"])
            // Delivered and never seen picked up, a day and more on: no word back, and no stage invented.
            let quiet = item(base + M.delivered(2), 2 * day)!
            t.expectEqual(quiet.boxes[0].title, "No word back from director")
            t.expectEqual(quiet.boxes[0].rail.map(\.text).filter { $0.hasPrefix("Picked") }, ["Picked up"], "a name, with no date")
            t.expectEqual(ids(quiet.boxes[0].buttons), ["retry", "close"])
            t.expect(quiet.boxes[0].text?.hasSuffix("Nobody said it is done, so it is not called done.") == true, "\(quiet.boxes[0])")
            let waiting = list(rows(base + M.delivered(2), 2 * day), 2 * day) { $0.view = .waiting }
            t.expectEqual(titles(waiting), ["No word back · 1: q"])
            t.expectEqual(waiting.listed.count, 0, "folded")
            t.expectEqual(waiting.todoCount, 0)
        },

        TestCase("Did not arrive: why, the way to send it, to say it there, and to put it away; with nobody, an agent of its project") { t in
            let events = [question(), M.answered(1)]
            var page = item(events, 20)!
            t.expectEqual(page.boxes[0].title, "Your answer did not arrive")
            t.expectEqual(page.boxes[0].buttons.map(\.title), ["Send to director", "Say it there", "Put it away"])
            t.expectEqual(page.boxes[0].rail.map(\.text), ["Answered 08:01", "Not delivered", "Picked up", "Done"])
            t.expectEqual(page.sayThere, "Drop it", "what did not arrive goes with «Say it there»")
            let words = item([question(), M.you("w", 1, "Ship it on Monday")], 20)!
            t.expectEqual(words.boxes.first?.buttons.map(\.title).contains("Say it there"), true, "\(words.boxes)")
            t.expectEqual(words.sayThere, "Ship it on Monday", "words that did not arrive, as written")
            t.expectNil(item([question(), M.answered(1)] + M.delivered(2), 3)!.sayThere, "arrived: nothing to say again")
            page = item(events, 70, route: resting)!
            t.expectEqual(page.boxes[0].buttons.first?.title, "Start director")
            page = item(events, 20, route: nobody)!
            t.expect(ids(page.boxes[0].buttons).first != "retry", "nobody to send it to: \(page.boxes[0].buttons)")
            // Nobody to send it to: kept for its asker, as Paperclip keeps an answer, never «did not arrive» (Mac round, 01/12).
            t.expectEqual(page.boxes[0].title, "Your answer is kept: nobody to send it to yet")
            t.expectEqual(page.boxes[0].tone, .plain)
            t.expectEqual(page.boxes[0].rail.map(\.text), ["Answered 08:01", "Kept here", "Picked up", "Done"])
            let kept = InboxPageSuite.list(rows(events, 20, route: nobody), 20) { $0.view = .waiting }
            t.expectEqual(titles(kept), ["Kept, nobody to send it to: q"])
            t.expectEqual(kept.stuckCount, 0)
            t.expectEqual(kept.tabs[1].tone, .plain, "not red")
            t.expect(!kept.column.text.contains("did not arrive") && !kept.column.bad, kept.column.text)
            t.expectEqual(kept.line(kept.rows.first { $0.id == "q" }!).right, "kept")
            t.expectEqual(kept.line(kept.rows.first { $0.id == "q" }!).tone, .plain)
        },

        TestCase("Done: by a check, an agent's word, the person's, a rule, never drawn alike; opened again, searched") { t in
            let answered = [question(), M.answered(1)] + M.delivered(2)
            let agent = item(answered + [R.ev(5, .resolved(item: "q", by: "director", result: "Dropped."))], 6)!
            t.expectEqual(agent.boxes[0].title, "Done at 08:05")
            t.expectEqual(agent.boxes[0].aside, "says director")
            t.expectEqual(agent.boxes[0].text, "Dropped.")
            t.expectEqual(ids(agent.boxes[0].buttons), ["reopen", "next"])
            t.expectEqual(agent.kind.text, "Done")
            t.expectEqual(agent.hint, "Write again: it reopens…")
            t.expectEqual(agent.leave, nil)
            let word = item(answered + [R.ev(5, .settled(item: "q", by: "mac"))], 6)!
            t.expectEqual(word.boxes[0].aside, "on your word")
            let check = item([task(), R.ev(3, .did(item: "t", by: "mac")), R.ev(4, .checked(item: "t", ok: true))], 6, "t")!
            t.expectEqual(check.boxes[0].aside, nil)
            t.expect(check.boxes[0].text?.hasSuffix("Checked, not on anyone's word.") == true, "\(check.boxes[0])")
            let done = rows(answered + [R.ev(5, .resolved(item: "q", by: "director", result: "Dropped."))], 6)
            t.expectEqual(titles(list(done, 6) { $0.view = .done }), ["Today: q"])
            t.expectEqual(titles(list(done, 6) { $0.view = .done; $0.query = "dropped Q" }), ["Today: q"], "any order, any case")
            t.expectEqual(list(done, 6) { $0.view = .done; $0.query = "nowhere" }.empty, "Nothing matches.")
            t.expectEqual(titles(list(done, 6) { $0.view = .done; $0.by = "others" }), [])
            t.expectEqual(titles(list(done, 6) { $0.view = .done; $0.by = "you" }), ["Today: q"])
            t.expectEqual(list(done, 6) { $0.view = .done }.line(done[0]).said, "You: Drop it")
        },

        TestCase("Told, and waiting for a check: their own boxes, their own verbs, out of the badge") { t in
            let told = R.ev(0, .created(R.item("d", .decided, role: "director")))
            let shipped = R.ev(0, .created(R.item("s", .delivered, role: "director")))
            let all = rows([told, shipped], 5)
            t.expectEqual(list(all, 5).todoCount, 0)
            t.expectEqual(titles(list(all, 5) { $0.view = .done }), ["Told, nothing to do: d"])
            t.expectEqual(titles(list(all, 5) { $0.view = .waiting }), ["Waiting for a check: s"])
            let d = item([told], 5, "d")!, s = item([shipped], 5, "s")!
            t.expectEqual(d.boxes[0].title, "Decided for you at 08:00")
            t.expectEqual(ids(d.boxes[0].buttons), ["undo", "clear", "next"])
            t.expectEqual(s.boxes[0].title, "Waiting for a check")
            t.expectEqual(ids(s.boxes[0].buttons), ["acceptUnverified"])
        },

        TestCase("Steps: the agent's are the agent's, a tick is the person's, the check says what closes it, and not yet when it fails") { t in
            let page = item([task()], 5, "t")!
            t.expectEqual(page.steps.map(\.done), [nil, "agent"])
            t.expectEqual(page.steps[1].note, "director does this one")
            t.expectEqual(page.steps[0].link?.title, "Open the tokens")
            t.expectEqual(page.actions.map(\.title), ["Done, check it", "Let an agent do it…"])
            t.expect(["Archive until it changes", "Not now…", "Not mine", "Close it"].allSatisfy(InboxClose(page).entries.map(\.title).contains), "the rest is in its menu")
            t.expectEqual(page.check, .line("It closes when: a deploy goes through"))
            let ticked = item([task(), R.ev(2, .ticked(item: "t", step: 0, on: true, by: "mac"))], 5, "t")!
            t.expectEqual(ticked.steps[0].done, "you")
            let failed = item([task(), R.ev(2, .did(item: "t", by: "mac")), R.ev(3, .checked(item: "t", ok: false))], 5, "t")!
            if case .notYet? = failed.check {} else { t.fail("\(String(describing: failed.check))") }
            let asked = item([task(), R.ev(2, .did(item: "t", by: "mac"))], 5, "t")!
            t.expectEqual(asked.check, .line("Checking: a deploy goes through"))
            t.expectEqual(asked.actions.first?.enabled, false)
            let word = item([task { $0.check = nil; $0.closesWhen = nil }], 5, "t")!
            t.expectEqual(word.actions.first?.title, "Done", "nothing checks it, and the button does not say it does")
            t.expectEqual(word.check, .line("Nothing checks it: it closes on your word, and you can reopen it."))
            // The one step of an older item is a step.
            let old = item([R.ev(0, .created({ var i = R.item("o", .onlyYou); i.step = "studio login"; return i }()))], 5, "o")!
            t.expectEqual(old.steps.map(\.command), ["studio login"])
            t.expectEqual(old.steps.map(\.tickable), [false])
        },

        TestCase("Pictures: named slots until every one is chosen; a machine that takes none says so") { t in
            let ask = task("s") { $0.steps = nil; $0.slots = ["Pages", "Crawl"]; $0.check = nil }
            var page = item([ask], 5, "s")!
            t.expectEqual(page.slots.map(\.text), ["Pages", "Crawl"])
            t.expectEqual(page.actions.first?.title, "Send 2 screenshots")
            t.expectEqual(page.actions.first?.enabled, false)
            let row = page.row
            page = InboxItem(row, here: .init(now: R.at(5), can: can, slots: [0: "x.png", 1: "y.png"]))
            t.expectEqual(page.actions.first?.enabled, true)
            page = item([ask], 5, "s", can: ["say"])!
            t.expectEqual(page.slots.count, 0)
            t.expect(page.slotsNote?.contains("Pages; Crawl") == true, "\(String(describing: page.slotsNote))")
        },

        TestCase("Nobody is on it: the agent it names first, another one after; with no agent, no button that gives to nobody") { t in
            let page = item(problem(suggested: "exit/builder"), 35, "p", route: nobody, targets: asleep)!
            t.expectEqual(page.actions.map(\.title), ["Give to builder", "Another agent…"])
            t.expectEqual(page.goes.text, "Nobody to write to yet: exit has no conversation.")
            t.expectEqual(page.goes.button?.title, "Start one")
            t.expectEqual(page.conversation?.title, "Start one")
            t.expectEqual(page.who.sub, "no conversation")
            let named = item(problem(), 35, "p", route: nobody, targets: asleep)!
            t.expectEqual(named.actions.first?.title, "Give to…")
        },

        TestCase("The header names the project where it says it, and that word is the one that opens the project") { t in
            let nobody = item(problem(suggested: "exit/builder"), 35, "p", route: nobody)!
            t.expectEqual(nobody.who.name, nobody.row.project)
            t.expectEqual(nobody.projectInHeader, .name, "no conversation: the name is the project's")
            let asked = item([question()], 5)!
            t.expectEqual(asked.who.sub, asked.row.project, "\(asked.who)")
            t.expectEqual(asked.projectInHeader, .sub, "a conversation's name, and its project beside it")
        },

        TestCase("A project taken away: its card says its folder is gone, offers no start into it, and takes no words") { t in
            var gone = ItemRoute(.none, name: "exit", why: "its folder /work/exit is no longer there")
            gone.gone = true
            let page = item(problem(), 35, "p", route: gone, targets: asleep)!
            t.expectEqual(page.goes.text, "exit is gone: its folder /work/exit is no longer there. Nothing can start there: close this card.")
            t.expectNil(page.goes.button, "no «Start one» into a folder that is not there")
            t.expectNil(page.conversation, "nor in the header")
            t.expectEqual(page.goes.writes, false, "words would go nowhere")
            t.expectEqual(page.goes.sends, false)
            // From the wire: an older machine's route says nothing of it.
            let wire = try? JSONDecoder().decode(ItemRoute.self, from: JSONEncoder().encode(gone))
            t.expectEqual(wire?.gone, true)
            t.expectNil(try? JSONDecoder().decode(ItemRoute.self, from: Data(#"{"state":"none","name":"exit"}"#.utf8)).gone)
        },

        TestCase("Nobody to write to, and a conversation of the project open: given to it, not another one started") { t in
            let open = [GiveTarget(id: "exit#s7", name: "conversation s7", live: true)]
            let page = item(problem(), 35, "p", route: nobody, targets: open)!
            t.expectEqual(page.goes.button?.act, .popGive)
            t.expectEqual(page.goes.button?.title, "Give to…")
            t.expectEqual(page.conversation?.act, .popGive)
            t.expect(!InboxPageSuite.ids([page.conversation, page.goes.button].compactMap { $0 }).contains("start"), "no Start one")
            let none = item(problem(), 35, "p", route: nobody, targets: asleep)!
            t.expectEqual(none.goes.button?.act, .start, "with nothing open, one is started")
        },

        TestCase("Where the words go is said before they are sent: running, at rest, nobody, no link") { t in
            t.expectEqual(item([question()], 5)!.goes.text, "Goes into director, running now.")
            let rest = item([question()], 5, route: resting)!.goes
            t.expectEqual(rest.text, "director is not running: it gets this when it starts.")
            t.expectEqual(rest.tone, .wait)
            t.expectEqual(rest.button?.title, "Start it now")
            t.expectEqual(rest.sends, true)
            let off = item([question()], 5, offline: "node")!.goes
            t.expectEqual(off.text, "node does not answer. What you write is kept here and not sent.")
            t.expectEqual(off.sends, false)
            t.expectEqual(item([question()], 5, route: nobody)!.goes.sends, false)
            // Kept: said, and sent by a press once there is somebody.
            let kept = InboxLocal(InboxSay(.words, text: "Why?", pressed: R.at(5), to: "director"), .kept)
            t.expectEqual(item([question()], 6, local: kept)!.thread.last?.state, "08:05, kept here, not sent")
            t.expectEqual(ids(item([question()], 6, local: kept)!.thread.last!.buttons), ["resend", "discard"])
            t.expectEqual(ids(item([question()], 6, route: nobody, local: kept)!.thread.last!.buttons), ["discard"])
        },

        TestCase("A start Claude Code holds on «Do you trust this folder?» is said, with the way on; one it will hold is said before") { t in
            // Real use, 4 December 2026 (row 41): «Start it now» left «Starting content-lead…» for ever, the question unseen.
            var asks = resting
            asks.asksTrust = true
            let before = item([question()], 5, route: asks)!.goes
            t.expectEqual(before.text, "director is not running: it gets this when it starts. Claude Code will first ask whether to trust /work/exit: «Start it now» shows its terminal, to answer it.")
            t.expectEqual(before.button?.act, .resume, "it can still be started, in sight")
            var held = asks
            held.heldIn = "exit"
            let stuck = item([question()], 5, route: held)!.goes
            t.expectEqual(stuck.text, "director has not started: Claude Code is asking whether to trust /work/exit, in tmux session «exit» on its machine. Open it there (tmux attach -t exit) and choose «Yes, I trust this folder»: what you write goes once it is up.")
            t.expectEqual(stuck.tone, .no)
            t.expectNil(stuck.button, "no second start beside the one that waits")
            t.expect(stuck.sends && stuck.writes, "the words are kept for it")
            // From the wire: an older machine's route says nothing of either.
            let wire = try? JSONDecoder().decode(ItemRoute.self, from: JSONEncoder().encode(held))
            t.expectEqual(wire?.asksTrust, true)
            t.expectEqual(wire?.heldIn, "exit")
            let old = try? JSONDecoder().decode(ItemRoute.self, from: Data(#"{"state":"rest","name":"d"}"#.utf8))
            t.expectNil(old?.asksTrust)
            t.expectNil(old?.heldIn)
        },

        TestCase("98: «Starting chief: answer Claude Code's question…» has its day once chief runs, never before") { t in
            // The 3.0.99 retest: the note stayed while chief was already running and replying.
            var asks = resting
            asks.asksTrust = true
            t.expect(!ItemRoute.startIsOver(asks), "still to be answered")
            t.expect(!ItemRoute.startIsOver(nil), "nothing heard of it yet")
            var held = asks
            held.heldIn = "exit"
            t.expect(!ItemRoute.startIsOver(held), "held on the question")
            var running = resting
            running.running = true
            t.expect(ItemRoute.startIsOver(running), "a run of it goes")
            t.expect(ItemRoute.startIsOver(ItemRoute(.live, name: "chief", session: "s")), "its conversation runs")
        },

        TestCase("After its answer, the words under the field say it answered and where the next ones go, never «not running» alone") { t in
            // The person wrote, the role answered at 08:03 and ended its run: at rest, or woken for the next words.
            let events = [question(), M.you("w", 2), M.agent("r", 3)]
            let rest = item(events, 5, route: resting)!.goes
            t.expectEqual(rest.text, "director answered at 08:03 and is not running now: it gets your next message when it starts again.")
            t.expectEqual(rest.button?.title, "Start it now", "it can still be started")
            let woken = item(events, 5, route: ItemRoute(.wake, name: "director", session: "s1", folder: "/work/exit"))!.goes
            t.expectEqual(woken.text, "director answered at 08:03: your next message goes to it when it is next started.")
            // The person wrote after the answer: what was said before stands.
            let after = item(events + [M.you("w2", 4)], 5, route: resting)!.goes
            t.expectEqual(after.text, "director is not running: it gets this when it starts.")
            // A run going now: as before.
            var busy = resting
            busy.running = true
            t.expectEqual(item(events, 5, route: busy)!.goes.text, "director is running a task now: it gets this when it next starts.")
        },

        TestCase("A crash: what was held never left; words are back in the field, a choice is kept, what was sent is its machine's") { t in
            var drafts = InboxDrafts()
            drafts.text["m/a"] = "and more"
            drafts.local["m/a"] = InboxLocal(InboxSay(.words, text: "Why?", files: ["p.png"], pressed: R.t0, to: "d"), .held)
            drafts.local["m/b"] = InboxLocal(InboxSay(.option, text: "Drop it", choice: "a", pressed: R.t0, to: "d"), .held)
            drafts.local["m/c"] = InboxLocal(InboxSay(.words, text: "Sent", pressed: R.t0, to: "d"), .sent, at: R.t0)
            drafts.local["m/e"] = InboxLocal(InboxSay(.words, text: "Leaving", pressed: R.t0, to: "d"), .sent, known: ["m1"])
            drafts.local["m/d"] = InboxLocal(InboxSay(.give, text: "Take it", choice: "x", pressed: R.t0, to: "d"), .uploading)
            let back = drafts.recovered()
            t.expectEqual(back.text["m/a"], "Why?\nand more")
            t.expectEqual(back.files["m/a"], ["p.png"])
            t.expectEqual(back.local["m/a"], nil)
            t.expectEqual(back.local["m/b"]?.stage, .kept)
            t.expectEqual(back.local["m/c"], nil)
            t.expectEqual(back.local["m/d"]?.stage, .kept)
            t.expectEqual(back.local["m/e"], InboxLocal(InboxSay(.words, text: "Leaving", pressed: R.t0, to: "d"), .kept, known: ["m1"], maybe: true),
                          "leaving when the app died: it may have gone, and is not put back in the field as if it had not")
            t.expectEqual(back.recovered().local["m/e"]?.maybe, true, "and still so at the next start")
            t.expect(back.local.values.allSatisfy { $0.stage == .kept }, "nothing leaves by itself")
            t.expectEqual(back.kept, ["p.png"])
        },

        TestCase("The conversation: whose words, how far each got, what was read from a terminal, what an older answer is now") { t in
            let events = [question(), M.answered(1), M.you("w", 2), M.agent("r", 3, read: true)]
            let thread = item(events, 4)!.thread
            t.expectEqual(thread.map(\.by), [.you, .you, .agent])
            t.expect(thread[2].at.contains("read from its conversation"), thread[2].at)
            let spoke = item([question(), R.ev(2, .spoke(item: "q", device: "mac"))], 4)!.thread
            t.expectEqual(spoke.map(\.text), [ItemMessage.spokeText])
            t.expectEqual(spoke.first?.by, .rule, "it has no way of its own")
            var again = R.item("q", .question, role: "director", identity: "same", options: options)
            again.edition = 1
            var anew = again
            anew.id = "q9"
            anew.options = [ItemOption(id: "c", label: "Sell it")]
            let replaced = item([R.ev(0, .created(again)), R.ev(1, .answered(item: "q", option: "a", text: nil, seq: nil, device: "mac")),
                                 R.ev(5, .created(anew))], 6)!
            t.expectEqual(replaced.view, .todo, "asked anew")
            t.expect(replaced.thread.contains { $0.state.contains("stands no more, and had not arrived") && $0.tone == .no }, "\(replaced.thread.map(\.state))")
            t.expect(replaced.thread.contains { $0.at.contains("what it asked before") }, "\(replaced.thread.map(\.at))")
            let stale = item([R.ev(0, .created(again)), R.ev(5, .created(anew)),
                              R.ev(6, .answered(item: "q", option: "a", text: nil, seq: nil, device: "mac", version: 1))], 7)!
            t.expect(stale.thread.contains { $0.state.contains("kept, not sent") && ids($0.buttons) == ["again"] }, "\(stale.thread.map(\.state))")
        },

        TestCase("What was said here and what its machine shows: heard by what is new in the conversation, never by a clock") { t in
            let before = rows([question(), M.you("w", 2, "Why?")], 3)[0]
            let known = InboxLocal.messages(of: before)
            t.expectEqual(known, ["w"])
            let words = InboxLocal(InboxSay(.words, text: "Why?", pressed: R.at(3), to: "director"), .sent, known: known)
            t.expectEqual(words.heard(in: before), false, "the same words said before are not these")
            t.expectEqual(words.heard(in: rows([question(), M.you("w", 2, "Why?"), M.you("w2", 4, "Why?")], 5)[0]), true)
            let option = InboxLocal(InboxSay(.option, text: "Drop it", choice: "a", pressed: R.at(3), to: "director"), .held, known: [])
            let dropped = rows([question(), R.ev(4, .answered(item: "q", option: "a", text: nil, seq: nil, device: "phone"))], 5)[0]
            t.expectEqual(option.heard(in: dropped), true)
            t.expectEqual(option.answeredElsewhere(in: dropped), false)
            let paid = rows([question(), R.ev(4, .answered(item: "q", option: "b", text: nil, seq: nil, device: "mac"))], 5)[0]
            t.expectEqual(option.heard(in: paid), false)
            t.expectEqual(option.answeredElsewhere(in: paid), true, "another device answered first")
            let give = InboxLocal(InboxSay(.give, text: "Please take this one.", choice: "exit/builder", pressed: R.at(3), to: "builder"), .sent)
            t.expectEqual(give.heard(in: rows([task()] + [R.ev(4, .given(item: "t", to: "exit/builder"))], 5)[0]), true)
            t.expectEqual(give.heard(in: rows([task()], 5)[0]), false)
            // Kept where it may have arrived: said as that, with a way to send it again.
            let maybe = InboxLocal(words.say, .kept, known: known, maybe: true)
            t.expectEqual(item([question(), M.you("w", 2, "Why?")], 3, local: maybe)!.thread.last!.state, "08:03, kept here: it may have arrived")
            // Leaving: no stage is drawn as reached.
            let leaving = item([question()], 3, local: words)!.boxes[0]
            t.expectEqual(leaving.title, "Sending to director")
            t.expect(leaving.rail.allSatisfy { $0.tone == .none }, "\(leaving.rail)")
        },

        TestCase("On a phone: what starts, opens and is said there, and nothing that cannot be") { t in
            func on(_ route: ItemRoute?, opens: Bool = true, starts: Bool = true, local: InboxLocal? = nil) -> InboxItem {
                let row = rows([question()], 5, route: route, targets: asleep)[0]
                return InboxItem(row, here: .init(now: R.at(5), calendar: ItemPageSuite.utc, can: can, local: local, startable: starts, opens: opens, device: .phone))
            }
            t.expectEqual(on(M.live).conversation?.title, "Conversation")
            t.expectNil(on(M.live, opens: false).conversation, "a conversation this phone has no row for")
            t.expectEqual(on(resting).goes.button?.title, "Start it now")
            t.expectNil(on(resting, starts: false).goes.button)
            t.expectEqual(on(nobody).goes.button?.title, "Start one")
            t.expectEqual(on(nobody).conversation?.act, .start)
            t.expectNil(on(nobody, starts: false).goes.button)
            let said = on(M.live, local: InboxLocal(InboxSay(.words, text: "ok", pressed: R.at(5), to: "director"), .held))
            t.expectEqual(said.thread.last?.state, "08:05 from iPhone, sending")
        },

        TestCase("A reply that has not been looked at is new; looked at, it is not; what the net read is no reply") { t in
            let wrote = rows([question(), M.you("w", 2), M.agent("r", 3)], 4)
            t.expectEqual(wrote.first?.replyId, "r")
            t.expectEqual(list(wrote, 4).line(wrote[0], fresh: true).right, "new reply")
            t.expectNil(rows([question(), M.agent("r", 3)], 4).first?.replyId, "the person said nothing: it is not a reply")
        },

        TestCase("Not now: the window's end first with its label, and the hour it comes back; «Back tonight» on its page") { t in
            let window = ItemWindow("15:00-22:00 after the final")
            let page = item([task { $0.notBetween = window }], 5, "t")!
            t.expectEqual(page.snoozes().first?.small, "after the final")
            t.expect(page.chips.contains("Not 15:00–22:00"), "\(page.chips)")
            let parked = item([task(), R.ev(2, .snoozed(item: "t", until: R.at(2 + 14 * 60)))], 5, "t")!
            t.expectEqual(parked.boxes.first?.title, "Back tonight 22:02")
            t.expectEqual(ids(parked.boxes.first?.buttons ?? []), ["wake"])
            t.expect(!parked.steps.isEmpty, "put off, it is read all the same")
            t.expectEqual(titles(list(rows([task(), R.ev(2, .snoozed(item: "t", until: R.at(900)))], 5), 5) { $0.view = .waiting }), ["Later: t"])
        },

        TestCase("An older lampd: every item has a view, and every button its verb") { t in
            func row(_ section: String, _ kind: String?, _ more: (inout Row) -> Void = { _ in }) -> Row {
                let kind = kind.map { #","kind":"\#($0)""# } ?? ""
                let json = #"{"id":"m/x","section":"\#(section)","mark":"red","title":"x","project":"p","account":"work","count":1,"time":"2030-01-01T00:00:00Z","maybeAnswered":false,"directorUnseen":false\#(kind)}"#
                let decoder = JSONDecoder()
                decoder.dateDecodingStrategy = .iso8601
                var row = try! decoder.decode(Row.self, from: Data(json.utf8))
                more(&row)
                return row
            }
            func place(_ row: Row) -> String { "\(row.stand.view)/\(row.stand.group)" }
            t.expectEqual(place(row("needsYou", "question")), "todo/decide")
            t.expectEqual(place(row("needsYou", "only_you")), "todo/do")
            t.expectEqual(place(row("broken", "problem")), "todo/know")
            t.expectEqual(place(row("fyi", "decided")), "done/told")
            t.expectEqual(place(row("fyi", "delivered")), "waiting/check")
            t.expectEqual(place(row("history", "question") { $0.closeReason = "answered" }), "done/answered")
            t.expectEqual(place(row("history", "question") { $0.closeReason = "archived" }), "done/closed")
            t.expectEqual(place(row("needsYou", "question") { $0.place = ItemPlace(.decide, .todo, .decide); $0.place?.view = "someday" }), "todo/decide", "a word it does not know is none")
            let page = InboxItem(row("needsYou", "question") { $0.options = options }, here: .init(now: R.t0, can: []))
            t.expectEqual(page.options.count, 2)
            t.expectEqual(page.goes.writes, true)
            t.expectEqual(ids(page.more), ["already", "notmine"], "as answers, which it takes")
            t.expectEqual(page.takesFiles, false)
            t.expectEqual(InboxItem(row("fyi", "decided"), here: .init(now: R.t0, can: [])).goes.writes, false)
        },

        TestCase("Shipped and waiting for its check says Check, not Problem; a pull request is a button, another address is drawn as one") { t in
            var shipped = R.item("s", .delivered)
            shipped.verified = false
            let page = item([R.ev(0, .created(shipped))], 5, "s")
            t.expectEqual(page?.kind.text, "Check")
            t.expectEqual(item(problem(), 35, "p")?.kind.text, "Problem")
            // Its chip by its real kind: a delivery that is not waiting for a check is no problem (Mac round, 02/12).
            // Put off by the person, it waits in Later: still a delivery, and still not a problem.
            func later(_ kind: ItemKind) -> InboxItem? { item([R.ev(0, .created(R.item("d", kind))), R.ev(1, .snoozed(item: "d", until: R.at(600)))], 5, "d") }
            t.expectEqual(later(.delivered)?.view, .waiting)
            t.expectEqual(later(.delivered)?.kind.text, "Delivered")
            t.expectEqual(later(.readyToTry)?.kind.text, "Ready to try")
            for (url, yes) in [("https://example.com/shop/site/pull/442", true), ("https://example.com/shop/-/merge_requests/7/diffs", true),
                               ("https://example.com/account/tokens", false), ("https://example.com/pull/request", false)] {
                t.expectEqual(ItemLink.isPullRequest(URL(string: url)!), yes, url)
            }
        },

        TestCase("Every address has its button; the answer that left can be changed before its machine has said so; projects as the views meet them") { t in
            let two = item([question { $0.link = ItemLink("https://example.com/pull/1", title: "#1"); $0.links = [ItemLink("https://example.com/pull/2", title: "#2")!] }], 5)
            t.expectEqual(two?.links.map(\.title), ["Open #1", "Open #2"])
            func box(_ kind: InboxSay.Kind) -> [String]? {
                let local = InboxLocal(InboxSay(kind, text: "x", choice: "a", pressed: R.at(5), to: "director"), .sent, at: R.at(5))
                return item([question()], 5, local: local)?.boxes.first.map { ids($0.buttons) }
            }
            t.expectEqual(box(.option), ["change", "next"])
            t.expectEqual(box(.words), ["next"], "a message is not taken back")
            func made(_ id: String, _ kind: ItemKind, _ project: String) -> RegistroEvent {
                var item = R.item(id, kind)
                item.owner = ItemOwner(project: project, role: nil, chain: [])
                return R.ev(0, .created(item))
            }
            let all = InboxList(rows: rows([made("p", .onlyYou, "blog"), made("q", .question, "shop"), made("r", .onlyYou, "shop"), made("d", .decided, "node")], 5),
                                looking: .init(), now: R.at(5))
            t.expectEqual(all.projects, ["shop", "blog", "node"])
        },

        TestCase("No button does nothing: in every state, each verb offered is one its machine takes") { t in
            let states: [[RegistroEvent]] = [
                [question()], [question { $0.prior = ItemPrior(item: "x", text: "No.", at: R.t0) }], [task()], problem(), problem(suggested: "exit/builder"),
                [question(), M.answered(1)], [question(), M.answered(1)] + M.delivered(2), [question(), M.you("w", 1)],
                [question(), R.ev(1, .snoozed(item: "q", until: R.at(900)))], [question(), R.ev(1, .resolved(item: "q", by: "x"))],
                [R.ev(0, .created(R.item("d", .decided)))], [R.ev(0, .created(R.item("s", .delivered)))],
                [question(), R.ev(1, .given(item: "q", to: "exit/builder"))],
            ]
            var seen = 0
            for events in states {
                for route in [M.live, resting, nobody] {
                    for now in [5, 35, 200, 3 * day] as [Double] {
                        for row in rows(events, now, route: route) {
                            let page = InboxItem(row, here: .init(now: R.at(now), can: can))
                            let takes = Set(row.facts?.verbs ?? [])
                            for button in page.boxes.flatMap(\.buttons) + page.actions + page.more + page.options.map(\.button) {
                                seen += 1
                                let verb: String? = switch button.act {
                                case .option: "answer"
                                case .give: "give"
                                case .did: "did"
                                case .wake: "wake"
                                case .reopen: "reopen"
                                case .undo: "undo"
                                case .change: "change"
                                case .retry: "retry"
                                case .clear, .putAway: "clear"
                                case .accept: "accept_unverified"
                                case .close: takes.contains("close") ? "close" : "done"
                                case .popSnooze: "snooze"
                                case .popGive: "give"
                                case .popJoin: "join"
                                default: nil
                                }
                                if let verb { t.expect(takes.contains(verb), "\(button.id) on \(row.id) at \(now): \(takes.sorted())") }
                            }
                        }
                    }
                }
            }
            t.expect(seen > 100, "\(seen)")
        },

        TestCase("The line typed in the conversation opened from an item: theirs only with their keys, none of it pasted") { t in
            var line = SpokeWatch()
            t.expectEqual(line.press(.enter), false, "an empty line is not words")
            _ = line.press(.writes)
            t.expectEqual(line.press(.enter), true)
            t.expectEqual(line.press(.enter), false, "one line, once")
            line.wrote()
            t.expectEqual(line.press(.enter), false, "pasted alone")
            _ = line.press(.writes)
            line.wrote()
            t.expectEqual(line.press(.enter), false, "with a paste in it, it cannot tell")
            _ = line.press(.writes)
            t.expectEqual(line.press(.enter), true, "the next line is theirs")
            _ = line.press(.writes)
            _ = line.press(.backspace)
            t.expectEqual(line.press(.enter), false, "written and taken back")
            _ = line.press(.writes)
            _ = line.press(.drops)
            t.expectEqual(line.press(.enter), false)
            _ = line.press(.other)
            t.expectEqual(line.press(.enter), false, "an arrow writes nothing")
        },

        TestCase("The language: the same as this Mac, then what the person reads; the last choice wins between machines") { t in
            let choices = AgentLanguage.choices(preferred: ["it-IT", "en-US"], chosen: "system")
            t.expectEqual(choices.map(\.value), ["system", "it", "en"])
            t.expectEqual(choices.first?.label, "Same as this Mac (Italian)")
            t.expectEqual(AgentLanguage.choices(preferred: ["en-GB"], chosen: "de").map(\.value), ["system", "en", "de"], "what was chosen elsewhere is there")
            let mine = RowPreferences.Stamped("it", at: R.at(5)), theirs = RowPreferences.Stamped("en", at: R.at(6))
            t.expectEqual(AgentLanguage.newer(mine, theirs), theirs)
            t.expectEqual(AgentLanguage.newer(theirs, mine), theirs)
            t.expectEqual(AgentLanguage.newer(mine, nil), mine)
            t.expectEqual(AgentLanguage.tells(mine, machine: nil), true)
            t.expectEqual(AgentLanguage.tells(mine, machine: theirs), false, "the machine's is newer")
            t.expectEqual(AgentLanguage.tells(theirs, machine: mine), true)
            t.expectEqual(AgentLanguage.tells(nil, machine: mine), false)
            t.expectEqual(AgentLanguage.tells(theirs, machine: RowPreferences.Stamped("en", at: R.at(1))), false, "the same already")
        },

        TestCase("As filed: the source's own words, cut, and only when they say something else") { t in
            var item = R.item("q", .question, options: options)
            item.title = "Pay the feed?"
            item.source.text = String(repeating: "x", count: 900)
            t.expectEqual(rows([R.ev(0, .created(item))], 5)[0].facts?.filed?.count, ItemFacts.filedKept + 1)
            item.source.text = "Pay the feed?"
            t.expectNil(rows([R.ev(0, .created(item))], 5)[0].facts?.filed)
        },
    ])
}
