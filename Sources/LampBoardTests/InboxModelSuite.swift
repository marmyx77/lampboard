import Foundation
import LampBoardCore
import TestKit

/// The new Inbox (docs/10): where every item stands, how far the person's words
/// got and what proves it, and that time alone moves nothing to done.
enum InboxModelSuite {

    typealias R = RegistroSuite
    static let live = ItemRoute(.live, name: "director", session: "s1", folder: "/work/exit")

    static func inbox(_ events: [RegistroEvent], _ now: Double, route: ItemRoute? = live) -> RegistroInbox {
        RegistroInbox(state: RegistroState(events: events), context: .init(now: R.at(now), heartbeat: R.at(now), route: { _ in route }))
    }

    /// The row wherever it is, as an app reads it.
    static func row(_ events: [RegistroEvent], _ now: Double, _ id: String = "q", route: ItemRoute? = live) -> RegistroInboxJSON.RowPayload? {
        let payload = RegistroInboxJSON.payload(inbox(events, now, route: route))
        return (payload.rows + (payload.more ?? [])).first { $0.id == id }
    }

    static func place(_ events: [RegistroEvent], _ now: Double, _ id: String = "q", route: ItemRoute? = live) -> String {
        row(events, now, id, route: route)?.place.map { "\($0.view)/\($0.group)\($0.folded == true ? " folded" : "")" } ?? "nowhere"
    }

    static func answered(_ at: Double = 1) -> RegistroEvent { R.ev(at, .answered(item: "q", option: "a", text: nil, seq: nil, device: "mac")) }
    static func delivered(_ at: Double) -> [RegistroEvent] {
        [.sending, .delivered].map { R.ev(at, .delivery(item: "q", session: "s1", outcome: $0, detail: nil)) }
    }
    static func you(_ id: String, _ at: Double, _ text: String = "And when?") -> RegistroEvent {
        R.ev(at, .said(item: "q", message: ItemMessage(id: id, by: "you", text: text, at: R.at(at), device: "mac"), back: nil))
    }
    static func agent(_ id: String, _ at: Double, back: Bool? = nil, read: Bool? = nil) -> RegistroEvent {
        R.ev(at, .said(item: "q", message: ItemMessage(id: id, by: "agent", name: "director", text: "On it.", at: R.at(at), read: read), back: back))
    }
    static let question = R.ev(0, .created(R.item("q", .question, options: [ItemOption(id: "a", label: "Keep it")])))
    static let day = 24.0 * 60

    static let suite = TestSuite("The Inbox's model", [

        TestCase("Every kind asks something, and every item that was reachable is in a view, in each of its states") { t in
            var asked: [String: Set<String>] = [:]
            var seen = 0
            for kind in ItemKind.allCases {
                for shape in 0..<8 {
                    var item = R.item("q", kind, identity: "q", every: kind == .problem ? 300 : nil, gesture: kind == .blocked)
                    if shape & 1 != 0 { item.options = [ItemOption(id: "a", label: "A")] }
                    if shape & 2 != 0 { item.steps = [ItemStep(text: "Open it")] }
                    if shape & 4 != 0 { item.why = "Yours." }
                    asked[kind.rawValue, default: []].insert(ItemAsk.of(item).rawValue)
                    var base = [R.ev(0, .created(item))]
                    if kind == .problem { base += [20.0, 25].map { R.ev($0, .probe(identityKey: "q", ok: false)) } }
                    let states: [[RegistroEvent]] = [[], [R.ev(30, .snoozed(item: "q", until: R.at(900)))], [answered(30)], [R.ev(30, .resolved(item: "q", by: "x"))],
                                                     [R.ev(30, .closed(item: "q", reason: .archived, by: "mac"))], [R.ev(30, .given(item: "q", to: "exit/director"))]]
                    for more in states {
                        guard kind != .blocked || more.isEmpty || RegistroState(events: base + more)["q"]!.isOpen else { continue }
                        let at = place(base + more, 35)
                        seen += 1
                        t.expect(at != "nowhere", "\(kind.rawValue) shape \(shape): \(more)")
                        let view = at.split(separator: "/").first.map(String.init) ?? ""
                        t.expect(["todo", "waiting", "done"].contains(view), at)
                    }
                }
            }
            t.expect(seen > 300, "\(seen) states looked at")
            t.expectEqual(asked, ["question": ["decide", "do"], "only_you": ["do", "decide"], "problem": ["know", "do"], "decided": ["know"],
                                  "delivered": ["know"], "ready_to_try": ["know"], "role_proposal": ["decide"], "blocked": ["do", "decide"],
                                  "quota_exhausted": ["know", "do"]])
        },

        TestCase("The table, both ways: an ask from a kind, and the view from what happened to it") { t in
            t.expectEqual(place([question], 1), "todo/decide")
            t.expectEqual(place([R.ev(0, .created(R.item("q", .onlyYou)))], 1), "todo/do")
            let feed = [R.ev(0, .created(R.item("q", .problem, identity: "q", every: 300)))] + [20.0, 25].map { R.ev($0, .probe(identityKey: "q", ok: false)) }
            t.expectEqual(place(feed, 26, route: ItemRoute(.rest, name: "director", session: "s1")), "todo/know", "nobody is on it")
            t.expectEqual(place(feed, 26), "waiting/agent", "its conversation runs")
            t.expectEqual(place([question, R.ev(1, .snoozed(item: "q", until: R.at(60)))], 2), "waiting/later")
            t.expectEqual(place([question, R.ev(1, .snoozed(item: "q", until: R.at(60))), R.ev(2, .woken(item: "q", by: "mac"))], 3), "todo/decide")
            t.expectEqual(place([R.ev(0, .created(R.item("q", .delivered)))], 1), "waiting/check", "not verified is not done")
            t.expectEqual(place([R.ev(0, .created(R.item("q", .delivered, verified: true)))], 1), "done/told")
            t.expectEqual(place([R.ev(0, .created(R.item("q", .delivered))), R.ev(1, .closed(item: "q", reason: .acceptedUnverified, by: "mac"))], 2), "done/told")
            t.expectEqual(place([R.ev(0, .created(R.item("q", .decided)))], 1), "done/told")
            let counts = RegistroInboxJSON.payload(inbox([question, R.ev(0, .created(R.item("d", .decided))), R.ev(0, .created(R.item("o", .onlyYou)))], 1)).counts
            t.expectEqual(counts?.todo, 2, "the badge is all of To do")
            t.expectEqual(counts?.decide, 1)
        },

        TestCase("Time moves nothing to done: an answer waits with its agent for as long as nothing settles it") { t in
            let base = [question, answered()] + delivered(2)
            for minutes: Double in [3, 180, 2 * day, 13 * day, 60 * day] {
                t.expect(place(base, minutes).hasPrefix("waiting/agent"), "after \(minutes) min: \(place(base, minutes))")
            }
            t.expectEqual(place(base + [R.ev(5, .resolved(item: "q", by: "director"))], 6), "done/answered")
            let word = base + [R.ev(5, .settled(item: "q", by: "mac"))]
            t.expectEqual(place(word, 6), "done/answered")
            t.expectEqual(RegistroState(events: word)["q"]?.settledOnWord, true, "drawn as on your word")
            t.expectEqual(place(word + [R.ev(7, .reopened(item: "q", by: "mac"))], 8), "todo/decide", "and taken back")
            t.expect(row(base, 3 * 60)?.facts?.verbs.contains("close") == true, "the person can close it")
        },

        TestCase("The trip says only what is proved, each stage with its date") { t in
            func trip(_ events: [RegistroEvent], _ now: Double, route: ItemRoute? = live) -> ItemTrip? { row(events, now, route: route)?.facts?.trip }
            t.expectNil(trip([question], 1), "nothing said")
            t.expectEqual(trip([question, answered()], 2)?.stage, "sent")
            let there = [question, answered()] + delivered(2)
            t.expectEqual(trip(there, 3)?.stage, "delivered")
            t.expectNil(trip(there, 3)?.at["picked"])
            let picked = there + [R.ev(4, .picked(item: "q", session: "s1"))]
            t.expectEqual(trip(picked, 5)?.stage, "picked")
            t.expectEqual(trip(picked, 5)?.at["delivered"], R.at(2))
            t.expectNil(trip(picked, 60)?.at["done"])
            t.expectEqual(trip(picked + [R.ev(6, .resolved(item: "q", by: "director"))], 7)?.stage, "done")
            let nobody = ItemRoute(.none, name: "director", why: "no conversation is known")
            t.expectEqual(trip([question, answered()], 12, route: nobody)?.stage, "stuck")
            t.expectEqual(trip([question, answered()], 12, route: nobody)?.why, "Nobody to send it to: no conversation is known.")
            t.expectEqual(place([question, answered()], 12, route: nobody), "waiting/stuck")
            t.expectEqual(place([question, answered()], 20 * day, route: nobody), "waiting/stuck", "past its window it is still not done")
        },

        TestCase("No word back: a day after the reminder, folded, never moved; the agent's word ends it, its closing words do not") { t in
            let picked = [question, answered()] + delivered(2) + [R.ev(4, .picked(item: "q", session: "s1"))]
            t.expectNil(row(picked, 4 + 2 * 60)?.facts?.trip?.state)
            let nudged = picked + [R.ev(130, .nudged(item: "q", session: "s1"))]
            t.expectNil(row(nudged, 130 + day - 1)?.facts?.trip?.state)
            let late = row(nudged, 130 + day)
            t.expectEqual(late?.facts?.trip?.state, "noWord")
            t.expectEqual(late?.facts?.trip?.at["noWord"], R.at(130 + day))
            t.expectEqual(place(nudged, 130 + day), "waiting/agent folded")
            t.expect(["retry", "say", "close"].allSatisfy { late?.facts?.verbs.contains($0) == true }, "\(late?.facts?.verbs ?? [])")
            t.expectEqual(place(nudged + [agent("r", 140, read: true)], 130 + day), "waiting/agent folded", "read from its conversation closes nothing")
            t.expectEqual(place(nudged + [agent("a", 140)], 130 + day), "waiting/agent", "it wrote back: not silent, and not settled")
            // Nobody to remind: a day after the two hours.
            t.expectEqual(row(picked, 4 + 120 + day)?.facts?.trip?.state, "noWord")
            let again = nudged + [R.ev(130 + day + 1, .retried(item: "q", to: nil, by: "mac"))]
            t.expectEqual(row(again, 130 + day + 2)?.facts?.trip?.stage, "sent", "asked again: the trip starts over, with its patience")
        },

        TestCase("The conversation: each message has its own stage; the trip is the last words'") { t in
            let first = [question, you("m1", 1), R.ev(2, .carried(item: "q", message: "m1", session: "s1", outcome: .delivered, detail: nil))]
            t.expectEqual(place(first, 3), "waiting/agent")
            let replied = first + [agent("a1", 4)]
            t.expectEqual(place(replied, 5), "todo/decide", "it answered: the person's turn")
            let second = replied + [you("m2", 6)]
            guard let facts = row(second, 7)?.facts else { return t.fail("gone") }
            t.expectEqual(facts.thread?.map { $0.stage ?? "-" }, ["delivered", "-", "sent"])
            t.expectEqual(facts.trip?.message, "m2")
            t.expectEqual(facts.trip?.stage, "sent")
            let nobody = ItemRoute(.none, name: "x", why: "gone")
            t.expectEqual(row(second, 20, route: nobody)?.facts?.thread?.last?.stage, "stuck")
            t.expectEqual(place(second, 20, route: nobody), "waiting/stuck")
            // Their words on a done item open it again; an agent's only when it says so.
            let closed = [question, answered()] + delivered(2) + [R.ev(3, .resolved(item: "q", by: "director"))]
            t.expectEqual(place(closed + [agent("a", 4)], 5), "done/answered")
            t.expectEqual(place(closed + [agent("a", 4, back: true)], 5), "todo/decide")
            t.expectEqual(place(closed + [you("m", 4)], 5), "waiting/agent")
        },

        TestCase("Change takes the answer back, and the answer stays in the conversation; tick, join and its signals") { t in
            let changed = [question, answered()] + delivered(2) + [R.ev(3, .changed(item: "q", by: "mac"))]
            t.expectEqual(place(changed, 4), "todo/decide")
            t.expectEqual(row(changed, 4)?.facts?.thread?.map(\.message.text), ["Keep it"])
            var doing = R.item("q", .onlyYou)
            doing.steps = [ItemStep(text: "Create it"), ItemStep(text: "Save it", who: "agent")]
            let ticked = [R.ev(0, .created(doing)), R.ev(1, .ticked(item: "q", step: 1, on: true, by: "mac")), R.ev(1, .ticked(item: "q", step: 9, on: true, by: "mac"))]
            t.expectEqual(row(ticked, 2)?.facts?.steps?.map(\.done), [nil, "mac"])
            let cause = [R.ev(0, .created(R.item("q", .problem, identity: "night", every: 300))), R.ev(0, .created(R.item("b", .problem, identity: "copy", every: 300))),
                         R.ev(1, .joined(item: "b", into: "q", by: "mac"))]
            var state = RegistroState(events: cause)
            t.expectEqual(state["b"]?.isOpen, false)
            t.expectEqual(state["q"]?.signals.map(\.identity), ["copy"])
            for event in [R.ev(5, .probe(identityKey: "copy", ok: false)), R.ev(6, .probe(identityKey: "copy", ok: true))] { state.apply(event) }
            t.expectEqual(state["b"]?.isOpen, false, "a sign does not open its own item while the cause's is open")
            t.expectEqual(state["q"]?.signals.first?.count, 2)
            t.expectEqual(state["q"]?.isOpen, true, "and its passing says nothing of the cause")
            state.apply(R.ev(7, .probe(identityKey: "night", ok: true)))
            state.apply(R.ev(8, .probe(identityKey: "copy", ok: false)))
            t.expectEqual(state["b"]?.isOpen, true, "the cause over, it is a problem of its own again")
        },

        TestCase("An agent settles only after the person's words: counted against the last time it was asked, not against a reply") { t in
            func may(_ events: [RegistroEvent]) -> String? { RegistroState(events: [question] + events)["q"]?.settleRefusal }
            let no = "the person has said nothing since it was asked: take your own question back with item withdraw"
            t.expectEqual(may([]), no)
            t.expectEqual(may([agent("a", 1)]), no, "its own words are not the person's")
            t.expectEqual(may([R.ev(1, .freeMessage(session: "s1"))]), no, "nor is a message that says nobody's name")
            t.expectNil(may([answered()]), "answered")
            t.expectNil(may([you("m", 1)]), "written to")
            t.expectNil(may([R.ev(1, .given(item: "q", to: "exit/director"))]), "given")
            t.expectNil(may([answered(), agent("a", 2)]), "it replied first, and may settle it after")
            t.expectNil(may([you("m", 1), agent("a", 2), agent("b", 3)]))
            t.expectEqual(may([answered(), agent("a", 2, back: true)]), no, "it asked again: the answer was to the question before")
            t.expectNil(may([answered(), agent("a", 2, back: true), you("m", 3)]), "and answered again")
            let asked = R.item("q2", .question, identity: "cap")
            let first = R.ev(0, .created(R.item("q", .question, identity: "cap")))
            func again(_ more: [RegistroEvent]) -> String? { RegistroState(events: [first] + more)["q"]?.settleRefusal }
            t.expectEqual(again([you("m", 1), R.ev(2, .created(asked))]), no, "asked again with its identity")
            t.expectNil(again([answered(), R.ev(2, .created(asked))]), "an answer that stands is not asked again")
            t.expectEqual(may([answered(), R.ev(2, .resolved(item: "q", by: "director"))]), "it is closed already")
            t.expectEqual(may([answered(), R.ev(2, .resolved(item: "q", by: "director")), R.ev(3, .reopened(item: "q", by: "mac"))]), no, "opened again by the person: it waits for their words")
            t.expectEqual(may([answered(), R.ev(2, .changed(item: "q", by: "mac"))]), no)
            t.expectEqual(RegistroState(events: [R.ev(0, .created(R.item("q", .problem))), R.ev(1, .given(item: "q", to: "exit/director"))])["q"]?.settleRefusal, "its check closes it, not a word")
            let undone = [R.ev(0, .created(R.item("q", .decided))), R.ev(1, .closed(item: "q", reason: .undone, by: "mac"))]
            t.expectNil(RegistroState(events: undone)["q"]?.settleRefusal, "undone")
        },

        TestCase("Done says which it was: a check's answer, an agent's word, the person's; and each opens again") { t in
            func settled(_ events: [RegistroEvent], _ now: Double = 9) -> (String, String, String)? {
                guard let row = row(events, now), let s = row.facts?.settled else { return nil }
                return (s.by, s.name ?? "-", ItemWords(now: R.at(now), calendar: ItemPageSuite.utc).closed(row))
            }
            var checked = R.item("q", .onlyYou)
            checked.check = "true"
            let check = [R.ev(0, .created(checked)), R.ev(1, .did(item: "q", by: "mac")), R.ev(2, .checked(item: "q", ok: true))]
            let word = [question, answered()] + delivered(2) + [R.ev(5, .resolved(item: "q", by: "TS-Director", result: "Merged both."))]
            let person = [question, answered()] + delivered(2) + [R.ev(5, .settled(item: "q", by: "mac"))]
            t.expectEqual(settled(check)?.0, "check")
            t.expectEqual(settled(check)?.2, "done, verified at 08:02 by the check")
            t.expectEqual(settled(word)?.0, "agent")
            t.expectEqual(settled(word)?.1, "TS-Director")
            t.expect(settled(word)?.2.hasSuffix("· done, says TS-Director") == true, settled(word)?.2 ?? "-")
            t.expect(settled(person)?.2.hasSuffix("· done, on your word") == true, settled(person)?.2 ?? "-")
            t.expectEqual(row(word, 9)?.facts?.result, "Merged both.")
            let bare = [question, answered()] + delivered(2) + [agent("r", 4, read: true), R.ev(5, .resolved(item: "q", by: "agent"))]
            t.expectEqual(row(bare, 9)?.facts?.result, "On it.", "no result: what its turn ended on")
            t.expect(settled(bare)?.2.contains("verified") == false && settled(bare)?.2.contains("check") == false, "never alike")
            for events in [check, word, person] { t.expectEqual(place(events + [R.ev(10, .reopened(item: "q", by: "mac"))], 11).hasPrefix("todo/"), true) }
            let cleared = [question, R.ev(1, .closed(item: "q", reason: .archived, by: "mac")), R.ev(2, .resolved(item: "q", by: "director"))]
            t.expectEqual(settled(cleared)?.0, "person", "a late word does not take what the person closed")
        },

        TestCase("They wrote in the conversation: their word for resolve, drawn once, with no trip, closing and opening nothing") { t in
            func spoke(_ at: Double) -> RegistroEvent { R.ev(at, .spoke(item: "q", device: "mac")) }
            func entry(_ events: [RegistroEvent]) -> RegistroState.Entry? { RegistroState(events: [question] + events)["q"] }
            let one = [spoke(1)]
            t.expectNil(entry(one)?.settleRefusal)
            t.expectEqual(place([question] + one, 2), "todo/decide", "nothing moves")
            t.expectNil(row([question] + one, 2)?.facts?.trip, "no trip")
            t.expectEqual(row([question] + one, 2)?.facts?.thread?.map { "\($0.message.by) \($0.message.text) \($0.stage ?? "-")" }, ["you you wrote in the conversation -"])
            t.expectEqual(entry(one + [spoke(2), spoke(3)])?.thread.count, 1, "a line after a line is one word")
            t.expectEqual(entry(one + [agent("a", 2), spoke(3)])?.thread.count, 3)
            t.expectNotNil(entry(one + [agent("a", 2, back: true)])?.settleRefusal, "asked again after it")
            t.expectEqual(row([question, you("m", 1), spoke(2)], 3)?.facts?.trip?.message, "m", "the trip stays the message's")
            let closed = [answered()] + delivered(2) + [R.ev(3, .resolved(item: "q", by: "x"))]
            t.expectEqual(entry(closed + [spoke(4)]), entry(closed), "a done item is not touched")
            let due = R.item("q", .question, deadline: R.at(10), act: FrozenAct(parts: R.reversible.parts, preconditions: [ActPrecondition(id: "c", summary: "c", check: "true")]),
                             options: [ItemOption(id: "a", label: "A", recommended: true)])
            let spoken = RegistroState(events: [R.ev(0, .created(due)), R.ev(0, .seen(item: "q", device: "mac")), spoke(1)])["q"]!
            t.expectEqual(RegistroDeadline.decide(spoken, R.situation(now: 20)), .held, "and no act runs by itself after it")
        },

        TestCase("Written again is asked again only when what it asks changed, in its question, options, steps or pictures") { t in
            var base = R.item("q", .question, identity: "cap", options: [ItemOption(id: "a", label: "Keep 60 $"), ItemOption(id: "b", label: "Raise it")])
            base.title = "Cap at 60 $ or accept 115 $?"
            base.steps = [ItemStep(text: "Open the page", command: "make open")]
            base.slots = ["The bill"]
            func again(_ change: (inout RegistroItem) -> Void) -> Bool {
                var item = base
                item.id = "q2"
                change(&item)
                let state = RegistroState(events: [R.ev(0, .created(base)), you2, R.ev(2, .created(item))])
                return state["q"]?.settleRefusal != nil
            }
            let you2 = R.ev(1, .said(item: "q", message: ItemMessage(id: "m", by: "you", text: "Keep it", at: R.at(1)), back: nil))
            t.expect(!again { _ in }, "the same words")
            t.expect(!again { $0.title = "  cap at 60 $, or accept 115 $ " }, "case, spaces, punctuation")
            t.expect(!again { $0.options = $0.options.reversed(); $0.detail = "Seen again at 14:10" }, "the order of the options, the detail")
            t.expect(!again { $0.options = []; $0.steps = nil; $0.slots = nil }, "what is not said is as it was")
            t.expect(!again { $0.options[0].detail = "Nothing changes" }, "a line under an option")
            t.expect(again { $0.title = "Cap at 80 $ or accept 115 $?" }, "a number in the question")
            t.expect(again { $0.options[1].label = "Raise it to 150 $" }, "an option's words")
            t.expect(again { $0.options.append(ItemOption(id: "c", label: "Stop")) }, "an option more")
            t.expect(again { $0.steps = [ItemStep(text: "Open the page", command: "make open-all")] }, "a step's command")
            t.expect(again { $0.slots = ["The bill", "The forecast"] }, "a picture more")
            // A check every hour, then a real change, then the same again.
            var changed = base
            changed.title = "Cap at 80 $ or accept 115 $?"
            func events(_ items: [RegistroItem]) -> [RegistroEvent] {
                [R.ev(0, .created(base)), you2] + items.enumerated().map { i, item in var i2 = item; i2.id = "r\(i)"; return R.ev(Double(2 + i), .created(i2)) }
            }
            t.expectNil(RegistroState(events: events([base, base, base]))["q"]?.settleRefusal)
            t.expectNotNil(RegistroState(events: events([base, changed, changed]))["q"]?.settleRefusal)
            var ticked = [R.ev(0, .created(base)), R.ev(1, .ticked(item: "q", step: 0, on: true, by: "mac")), R.ev(2, .created(base))]
            t.expectEqual(RegistroState(events: ticked)["q"]?.ticks, [0: "mac"], "a tick outlives the same steps")
            var other = base
            other.steps = [ItemStep(text: "Something else")]
            ticked.append(R.ev(3, .created(other)))
            t.expectEqual(RegistroState(events: ticked)["q"]?.ticks, [:], "and not other ones")
        },

        TestCase("Asked anew: the row and the page carry the latest, the earlier stays readable with its time, and an answer to it is refused and kept") { t in
            func q(_ id: String, _ title: String, _ options: [ItemOption], edition: Int? = 1, deadline: Double? = nil) -> RegistroItem {
                var item = R.item(id, .question, identity: "cap", deadline: deadline.map(R.at), options: options)
                item.title = title
                item.edition = edition
                return item
            }
            let old = [ItemOption(id: "a", label: "Cap at 60 $"), ItemOption(id: "b", label: "Accept 115 $")]
            let new = [ItemOption(id: "a", label: "Cap at 80 $"), ItemOption(id: "c", label: "Turn it off")]
            let one = R.ev(0, .created(q("q", "Cap at 60 $?", old)))
            let two = R.ev(5, .created(q("q2", "Cap at 80 $?", new)))
            func press(_ at: Double, _ option: String?, _ version: Int?, text: String? = nil) -> RegistroEvent {
                R.ev(at, .answered(item: "q", option: option, text: text, seq: nil, device: "mac", version: version))
            }
            guard let was = row([one], 1), let now = row([one, two], 6) else { return t.fail("gone") }
            t.expectEqual(was.options?.map(\.id), ["a", "b"], "the first version's ids are the plain ones")
            t.expectEqual(was.facts?.version, 1)
            t.expectEqual(now.title, "Cap at 80 $?")
            t.expectEqual(now.options?.map(\.label), ["Cap at 80 $", "Turn it off"])
            t.expectEqual(now.options?.map(\.id), ["a@2", "c@2"])
            t.expectEqual(now.facts?.version, 2)
            t.expectEqual(now.facts?.askedAt, R.at(5))
            t.expectEqual(now.facts?.thread?.map { "\($0.message.what ?? "-") \($0.message.text) \($0.message.at == R.at(0)) \($0.stage ?? "-")" },
                          ["asked Cap at 60 $?\nOptions: Cap at 60 $ / Accept 115 $ true -"])
            // Refused, by what the app says, and by what an app of 2.6 presses: the old row's plain id.
            for stale in [press(6, "a", 1), press(6, "a@1", nil), press(6, "a", nil), press(6, "b", nil)] {
                let state = RegistroState(events: [one, two, stale])
                t.expectEqual(state["q"]?.isOpen, true, "\(stale)")
                let label = { if case .answered(_, "b"?, _, _, _, _) = stale.change { return "Accept 115 $" } else { return "Cap at 60 $" } }()
                let kept = state["q"]?.thread.last?.message
                t.expectEqual("\(kept?.what ?? "-") \(kept?.text ?? "-") \(kept?.version ?? 0)", "stale \(label) 1", "the words as they were read")
                t.expectNil(row([one, two, stale], 7)?.facts?.trip, "sent nowhere")
                t.expectNotNil(state["q"]?.settleRefusal, "and not a word to settle on")
                t.expectEqual(place([one, two, stale], 7), "todo/decide")
            }
            t.expectEqual(RegistroState(events: [one, two, press(6, nil, 1, text: "Sixty"), press(7, nil, 1, text: "Sixty")])["q"]?.thread.filter { $0.message.what == "stale" }.count, 1, "pressed twice, kept once")
            // Taken: the version it asks now, in both apps' words; and in the first version, as always.
            for good in [press(6, "a", 2), press(6, "a@2", nil), press(6, "c@2", 2)] {
                let entry = RegistroState(events: [one, two, good])["q"]
                t.expectEqual(entry?.closed?.reason, .answered, "\(good)")
                t.expect(["a", "c"].contains(entry?.answer ?? ""), "the agent's own id: \(entry?.answer ?? "-")")
            }
            t.expectEqual(RegistroState(events: [one, press(6, "a", nil)])["q"]?.answer, "a")
            t.expectEqual(RegistroState(events: [one, two, press(6, nil, nil, text: "Eighty then")])["q"]?.closed?.reason, .answered, "words with no version say nothing of which")
            // Not asked anew: the same words, and a line of an older lampd.
            t.expectEqual(row([one, R.ev(5, .created(q("q2", "cap at 60 $", old)))], 6)?.facts?.version, 1)
            let legacy = row([R.ev(0, .created(q("q", "Cap at 60 $?", old, edition: nil))), R.ev(5, .created(q("q2", "Cap at 80 $?", new, edition: nil)))], 6)
            t.expectEqual(legacy?.title, "Cap at 60 $?", "old lines read as they did")
            t.expectEqual(legacy?.facts?.version, 1)
            t.expectEqual(legacy?.options?.map(\.id), ["a", "b"])
        },

        TestCase("An answer already given keeps its stage when it is asked anew; its deadline, its act and its step ticks are the new question's") { t in
            func q(_ id: String, _ title: String, act: FrozenAct? = nil, deadline: Double? = nil) -> RegistroItem {
                var item = R.item(id, .question, identity: "cap", deadline: deadline.map(R.at), act: act, options: [ItemOption(id: "a", label: "A", recommended: true)])
                item.title = title
                item.edition = 1
                return item
            }
            let given = [R.ev(0, .created(q("q", "First?"))), answered()] + delivered(2) + [R.ev(3, .picked(item: "q", session: "s1"))]
            let back = given + [agent("a", 4, back: true), R.ev(5, .created(q("q2", "Second?")))]
            guard let facts = row(back, 6)?.facts else { return t.fail("gone") }
            t.expectEqual(facts.thread?.map { "\($0.message.what ?? "-"):\($0.stage ?? "-")" }, ["answer:picked", "-:-", "asked:-"])
            t.expectEqual(facts.version, 2)
            // Still on its way when it was asked anew: its arrival is its own, and does not touch the new one.
            let flying = [R.ev(0, .created(q("q", "First?"))), answered(), R.ev(2, .delivery(item: "q", session: "s1", outcome: .sending, detail: nil)), agent("a", 4, back: true),
                          R.ev(5, .created(q("q2", "Second?")))]
            t.expectEqual(row(flying, 6)?.facts?.thread?.first?.why, "It stands no more, and had not arrived.")
            let landed = flying + [R.ev(6, .delivery(item: "q", session: "s1", outcome: .delivered, detail: nil))]
            t.expectEqual(row(landed, 7)?.facts?.thread?.first?.stage, "delivered")
            t.expectEqual(RegistroState(events: landed)["q"]?.delivery.delivered, false)
            // With the person's message at its agent, asked anew is the person's turn.
            let said = [R.ev(0, .created(q("q", "First?"))), you("m", 1), R.ev(2, .created(q("q2", "Second?")))]
            t.expectEqual(place(said, 3), "todo/decide")
            // What would run, and by when, is the new one's, and waits to be seen again.
            let act = FrozenAct(parts: R.reversible.parts, preconditions: [ActPrecondition(id: "c", summary: "c", check: "true")])
            let timed = [R.ev(0, .created(q("q", "First?", act: act, deadline: 10))), R.ev(1, .seen(item: "q", device: "mac")), R.ev(2, .created(q("q2", "Second?")))]
            let entry = RegistroState(events: timed)["q"]!
            t.expectNil(entry.item.act)
            t.expectNil(entry.item.deadline)
            t.expectNil(entry.seenAt)
            t.expectNil(RegistroDeadline.decide(entry, R.situation(now: 20)), "the old question's act does not run for the new one")
            // Closed and asked again within the week: the conversation stays, the old message is not its trip.
            let week = given + [R.ev(4, .resolved(item: "q", by: "x")), R.ev(5, .reopened(item: "q", by: "mac")), you("m", 6), R.ev(7, .withdrawn(item: "q", by: "x")), R.ev(100, .created(q("q3", "Third?")))]
            t.expectEqual(row(week, 101)?.title, "Third?")
            t.expectNil(row(week, 101)?.facts?.trip)
            t.expect(row(week, 101)?.facts?.thread?.contains { $0.message.text == "And when?" } == true, "kept for good")
            // Many changes with nothing said between them leave the last few.
            let many = [R.ev(0, .created(q("q", "Number 0?")))] + (1...12).map { R.ev(Double($0), .created(q("n\($0)", "Number \($0)?"))) }
            t.expectEqual(row(many, 20)?.facts?.version, 13)
            t.expectEqual(row(many, 20)?.facts?.thread?.count, 5)
            // The app that holds words while this happens.
            let held = RegistroAction(item: "q", verb: .answer, option: "a", version: 1)
            guard let after = row(back, 6), let before = row([R.ev(0, .created(q("q", "First?")))], 1) else { return t.fail("gone") }
            t.expect(RegistroInboxJSON.changed(held, after) && !RegistroInboxJSON.changed(held, before), "it stops and says so")
        },

        TestCase("Written again after it was answered: other options, steps or pictures ask anew, other words leave the answer, which says what it answered") { t in
            let old = [ItemOption(id: "a", label: "Cap at 60 $"), ItemOption(id: "b", label: "Accept 115 $")]
            func q(_ id: String, _ change: (inout RegistroItem) -> Void = { _ in }, edition: Int? = 1) -> RegistroItem {
                var item = R.item(id, .question, via: "lampd item", identity: "cap", options: old)
                item.title = "Cap at 60 $?"
                item.steps = [ItemStep(text: "Open the bill")]
                item.slots = ["The bill"]
                item.edition = edition
                change(&item)
                return item
            }
            let given = [R.ev(0, .created(q("q"))), answered()] + delivered(2)
            func again(_ minutes: Double = 10, _ change: @escaping (inout RegistroItem) -> Void) -> RegistroState.Entry? {
                RegistroState(events: given + [R.ev(minutes, .created(q("q2", change)))])["q"]
            }
            // The answer stands, and says which question it was.
            for (name, change) in [("the same", { _ in }), ("its words", { $0.title = "Cap at 80 $ this month?" }), ("its detail", { $0.detail = "9 $ so far" }),
                                   ("not said", { $0.options = []; $0.steps = nil; $0.slots = nil })] as [(String, (inout RegistroItem) -> Void)] {
                let entry = again(10, change)
                t.expectEqual(entry?.closed?.reason, .answered, name)
                t.expectEqual(entry?.version, 1, name)
                t.expectEqual(entry?.answeredTo(R.at(20), calendar: ItemPageSuite.utc), "Answered on 15 Jan to: «Cap at 60 $?»", name)
            }
            t.expectEqual(again { _ in }?.answeredTo(R.at(400 * day), calendar: ItemPageSuite.utc), "Answered on 15 Jan 2027 to: «Cap at 60 $?»")
            // Asked anew, and the earlier answer stays in the conversation with its stage.
            for (name, change) in [("an option's words", { $0.options[0].label = "Cap at 80 $" }), ("an option less", { $0.options.removeLast() }),
                                   ("a step", { $0.steps = [ItemStep(text: "Open the forecast")] }), ("a picture", { $0.slots = ["The bill", "The forecast"] })]
                as [(String, (inout RegistroItem) -> Void)] {
                let events = given + [R.ev(10, .created(q("q2", change)))]
                let entry = RegistroState(events: events)["q"]
                t.expectEqual(entry?.isOpen, true, name)
                t.expectEqual(entry?.version, 2, name)
                t.expectNil(entry?.answer, name)
                t.expectNil(entry?.answeredTo(R.at(20)), name)
                t.expectEqual(row(events, 11)?.facts?.thread?.map { "\($0.message.what ?? "-"):\($0.stage ?? "-")" }, ["answer:delivered", "asked:-"], name)
                t.expectEqual(place(events, 11), "todo/decide", name)
                t.expectNotNil(entry?.settleRefusal, name)
            }
            t.expectEqual(again { $0.slots = ["The forecast"]; $0.options = [] }?.item.options.map(\.id), ["a", "b"], "what it does not say is as it was")
            t.expectEqual(again(10 * day) { $0.slots = ["The forecast"] }?.version, 2, "for as long as the answer would stand")
            let past = RegistroState(events: given + [R.ev(15 * day, .created(q("q2", { $0.slots = ["The forecast"] })))])
            t.expectEqual(past["q"]?.closed?.reason, .answered, "past two weeks it is an item of its own")
            t.expectEqual(past["q2"]?.isOpen, true)
            let legacy = RegistroState(events: given + [R.ev(10, .created(q("q2", { $0.slots = ["The forecast"] }, edition: nil)))])
            t.expectEqual(legacy["q"]?.closed?.reason, .answered, "a line of an older lampd reads as it did")
        },

        TestCase("The same visit: told by either, at most three, only what is in a view and not done") { t in
            func item(_ id: String, with: [String] = []) -> RegistroEvent {
                var item = R.item(id, .onlyYou)
                item.related = with.isEmpty ? nil : with
                return R.ev(0, .created(item))
            }
            func related(_ events: [RegistroEvent], _ id: String) -> [String]? { row(events, 2, id)?.facts?.related }
            let two = [item("a"), item("b", with: ["a", "b", "gone"])]
            t.expectEqual(related(two, "a"), ["b"])
            t.expectEqual(related(two, "b"), ["a"], "not itself, not one that is not there")
            t.expectNil(related(two + [R.ev(1, .closed(item: "a", reason: .done, by: "mac"))], "b"), "dropped when the other is done")
            t.expectEqual(related(two + [R.ev(1, .snoozed(item: "a", until: R.at(60)))], "b"), ["a"], "put off is still in a view")
            let hub = [item("a"), item("b", with: ["a"]), item("c", with: ["a"]), item("d", with: ["a"]), item("e", with: ["a"])]
            t.expectEqual(related(hub, "a")?.count, 3)
            t.expectEqual(related(hub, "e"), ["a"])
            let merged = RegistroInboxJSON.merge(["node": RegistroInboxJSON.payload(inbox(two, 2))])
            t.expectEqual(merged?.rows.first { $0.id == "node/b" }?.facts?.related, ["node/a"], "named as the merged page names it")
            var named = R.item("b", .onlyYou)
            (named.related, named.visit) = (["a"], ["a": "to Vercel"])
            let visit = [item("a"), R.ev(0, .created(named))]
            t.expectEqual(row(visit, 2, "b")?.facts?.visit, ["a": "to Vercel"])
            t.expectEqual(row(visit, 2, "a")?.facts?.visit, ["b": "to Vercel"], "the same visit from either")
            t.expectNil(row(two, 2, "a")?.facts?.visit, "unnamed")
            let there = RegistroInboxJSON.merge(["node": RegistroInboxJSON.payload(inbox(visit, 2))])
            t.expectEqual(there?.rows.first { $0.id == "node/b" }?.facts?.visit, ["node/a": "to Vercel"])
        },

        TestCase("An item joined to another is shown under it and nowhere else, and found by its words") { t in
            let two = [R.ev(0, .created(R.item("a", .onlyYou))), R.ev(0, .created(R.item("b", .onlyYou) ))]
            let joined = two + [R.ev(1, .joined(item: "a", into: "b", by: "mac"))]
            let page = inbox(joined, 2)
            t.expectEqual((page.rows + page.more).map(\.id), ["b"])
            t.expectEqual(row(joined, 2, "b")?.facts?.signals?.count, 1)
            let done = RegistroState(events: joined + [R.ev(3, .closed(item: "b", reason: .done, by: "mac"))])
            func found(_ words: String) -> [String] {
                DonePage.of(DoneQuery(query: words), state: done, context: RegistroInbox.Context(now: R.at(4), heartbeat: R.at(4))).rows.map(\.id)
            }
            t.expectEqual(found(""), ["b"])
            t.expectEqual(found(done["a"]!.item.title), ["b"], "by the sign's own title")
            let shown = row(joined + [R.ev(3, .closed(item: "b", reason: .done, by: "mac"))], 4, "b")
            t.expectEqual(shown.map { InboxList.matches($0, query: done["a"]!.item.title, by: "all") }, true, "and on what is already here")
        },

        TestCase("What the person said as they gave it is in the conversation, with the gift's own stage, and stands no more when it is given to another") { t in
            func word(_ id: String, _ m: Double) -> RegistroEvent {
                R.ev(m, .said(item: "q", message: ItemMessage(id: id, by: "you", text: "Please take this one.", at: R.at(m), device: "mac", what: ItemMessage.gift), back: nil))
            }
            let given = [question, word("g", 1), R.ev(1, .given(item: "q", to: "exit/director"))]
            func stage(_ events: [RegistroEvent], _ id: String = "g") -> String? { row(events, 3)?.facts?.thread?.first { $0.message.id == id }?.stage }
            t.expectEqual(stage(given), "sent")
            t.expectNil(RegistroState(events: given)["q"]?.lastWord, "they travel with the gift, not beside it")
            t.expectEqual(row(given, 3)?.facts?.trip?.stage, "sent")
            let there = given + [R.ev(2, .handed(item: "q", session: "s2", outcome: .delivered, detail: nil))]
            t.expectEqual(stage(there), "delivered")
            t.expectEqual(row(there, 3)?.facts?.trip?.stage, "delivered")
            let other = given + [word("h", 2), R.ev(2, .given(item: "q", to: "exit/builder"))]
            t.expectEqual(row(other, 3)?.facts?.thread?.first { $0.message.id == "g" }?.why, ItemFacts.standsNoMore)
            t.expectEqual(stage(other, "h"), "sent")
            let back = there + [R.ev(3, .reopened(item: "q", by: "mac"))]
            t.expectEqual(stage(back), "delivered", "the stage it had, when it opens again")
        },

        TestCase("After the window: its next end, across midnight and the clocks' changes, in the person's own zone") { t in
            func calendar(_ zone: String) -> Calendar {
                var c = Calendar(identifier: .gregorian)
                c.timeZone = TimeZone(identifier: zone)!
                return c
            }
            func at(_ text: String) -> Date { ISO8601DateFormatter().date(from: text)! }
            func say(_ date: Date?) -> String { date.map { ISO8601DateFormatter().string(from: $0) } ?? "nil" }
            let rome = calendar("Europe/Rome")
            func end(_ window: String, _ now: String, zone: String? = "Europe/Rome", _ c: Calendar? = nil) -> String {
                say(ItemWindow(window, zone: zone)?.nextEnd(after: at(now), calendar: c ?? rome))
            }
            t.expectEqual(end("15:00-22:00", "2026-11-29T08:27:00Z"), "2026-11-29T21:00:00Z")
            t.expectEqual(end("15:00-22:00", "2026-11-29T21:00:00Z"), "2026-11-30T21:00:00Z", "at its end, the next one")
            t.expectEqual(end("22:00-02:00", "2026-11-29T22:30:00Z"), "2026-11-30T01:00:00Z", "across midnight")
            t.expectEqual(end("22:00-02:00", "2026-11-29T23:30:00Z"), "2026-11-30T01:00:00Z", "past midnight, inside it")
            // Clocks forward, 29 March 2026: 02:30 is skipped, 22:00 is one hour earlier in UTC.
            t.expectEqual(end("15:00-22:00", "2026-03-28T22:00:00Z"), "2026-03-29T20:00:00Z")
            t.expectEqual(end("23:00-02:30", "2026-03-28T23:30:00Z"), "2026-03-29T01:00:00Z", "an hour that is not there")
            // Back, 25 October 2026: 02:30 comes twice; the second is when it is over.
            t.expectEqual(end("23:00-02:30", "2026-10-24T22:30:00Z"), "2026-10-25T01:30:00Z", "an hour that comes twice")
            t.expectEqual(end("23:00-02:30", "2026-10-25T00:45:00Z"), "2026-10-25T01:30:00Z", "between the two")
            t.expectEqual(end("15:00-22:00", "2026-11-29T08:27:00Z", zone: nil, calendar("America/New_York")), "2026-11-30T03:00:00Z", "with no zone, the person's")
            t.expectEqual(end("15:00-22:00", "2026-11-29T08:27:00Z", zone: "Europe/Rome", calendar("America/New_York")), "2026-11-29T21:00:00Z", "with one, its own")
            let window = ItemWindow("15:00-22:00 after the final", zone: "Europe/Rome")
            t.expectEqual(window?.label, "after the final")
            func first(_ c: Calendar, _ now: String) -> String {
                let choice = ItemPage.snoozes(now: at(now), window: window, calendar: c).first
                return "\(choice?.title ?? "-") | \(choice?.small ?? "-")"
            }
            t.expectEqual(first(rome, "2026-11-29T08:27:00Z"), "Tonight 22:00 | after the final")
            t.expectEqual(first(rome, "2026-11-29T21:30:00Z"), "Tomorrow 22:00 | after the final")
            t.expectEqual(first(calendar("America/New_York"), "2026-11-29T08:27:00Z"), "Today 16:00 | after the final", "said in the person's zone")
            t.expectEqual(ItemPage.snoozes(now: at("2026-11-29T08:27:00Z"), window: nil, calendar: rome).count, 3, "no window, the usual three")
            let nine = ItemWindow("20:00-09:00")
            t.expectEqual(ItemPage.snoozes(now: at("2026-11-29T18:00:00Z"), window: nine, calendar: rome).map(\.title), ["Tomorrow 09:00", "In 3 hours"], "the same moment once")
            for bad in ["15:00", "22:00-22:00", "15:00-24:00", "15:00-22:00 " + String(repeating: "x", count: 41)] { t.expectNil(ItemWindow(bad), bad) }
        },

        TestCase("However much waits, the payload fits a line: counted whole, carried to a bound, the rest by the page") { t in
            var events: [RegistroEvent] = []
            for i in 0..<600 {
                events.append(R.ev(0, .created(R.item("w\(i)", .question))))
                events.append(R.ev(1, .answered(item: "w\(i)", option: nil, text: String(repeating: "long words ", count: 300), seq: nil, device: "mac")))
                events.append(R.ev(2, .delivery(item: "w\(i)", session: "s1", outcome: .delivered, detail: nil)))
            }
            let box = inbox(events, 60 * day)
            let payload = RegistroInboxJSON.payload(box)
            t.expectEqual(payload.counts?.agent, 600)
            t.expectEqual(payload.more?.count, RegistroInboxJSON.waitingCarried)
            t.expectNotNil(MacNodeLink.encode(NodeToMac(inbox: payload, at: R.at(0))), "it fits a line of the Mac's link")
            let page = DonePage.of(DoneQuery(view: "waiting"), state: RegistroState(events: events), context: box.context)
            t.expectEqual(page.total, 600, "none unreachable")
        },

        TestCase("The format: what each kind lacks, said as what to write; nothing is said of what the net or a rule wrote") { t in
            func lacks(_ kind: ItemKind, via: String = "lampd item", _ change: (inout RegistroItem) -> Void = { _ in }) -> [String] {
                var item = R.item("q", kind, via: via)
                item.title = "Pay for the live feed?"
                item.ifNothing = "The alarm stays red."
                change(&item)
                return ItemFormat.lacks(item)
            }
            t.expectEqual(lacks(.question) { $0.options = [ItemOption(id: "a", label: "Drop it")] }, [])
            t.expectEqual(lacks(.question).count, 1, "no options")
            t.expectEqual(lacks(.onlyYou).count, 1, "no steps")
            t.expectEqual(lacks(.onlyYou) { $0.slots = ["The reasons"] }, [])
            t.expectEqual(lacks(.problem) { $0.ifNothing = nil }.count, 1, "if left")
            t.expectEqual(lacks(.decided) { $0.ifNothing = nil }, [])
            for bad in ["red since 2026-11-28T12:40Z", "at 12:40Z", "proposal 67d22c20", "session 2f6153b6-0bd2-4458-a22c-ab24d7aca8cd"] {
                t.expectEqual(lacks(.problem) { $0.detail = bad }.count, 1, bad)
            }
            t.expectEqual(lacks(.problem) { $0.detail = "Since yesterday at 13:40, 25 GB are left on 2 disks." }, [])
            t.expectEqual(lacks(.problem) { $0.title = "one two three four five six seven eight nine ten eleven" }.count, 1)
            t.expectEqual(lacks(.question, via: "net") { $0.ifNothing = nil }, [])
        },

        TestCase("Done: kept for good, a page at a time, found by its words, by who closed it") { t in
            var events: [RegistroEvent] = []
            for i in 0..<12 {
                var item = R.item("i\(i)", .onlyYou)
                item.title = i == 3 ? "Paid live feed" : "Item \(i)"
                events.append(R.ev(Double(i), .created(item)))
                events.append(R.ev(Double(i) + 0.5, .closed(item: "i\(i)", reason: .done, by: i % 2 == 0 ? "mac" : "agent:director")))
            }
            let state = RegistroState(events: events)
            func page(_ query: DoneQuery) -> DonePage { DonePage.of(query, state: state, context: .init(now: R.at(400 * day), heartbeat: nil)) }
            let first = page(DoneQuery(limit: 5))
            t.expectEqual(first.total, 12)
            t.expectEqual(first.rows.map(\.id), ["i11", "i10", "i9", "i8", "i7"])
            let second = page(DoneQuery(before: first.next, limit: 5)), third = page(DoneQuery(before: second.next, limit: 5))
            t.expectEqual((first.rows + second.rows + third.rows).map(\.id), (0..<12).reversed().map { "i\($0)" }, "each once, none lost")
            t.expectNil(third.next)
            t.expectEqual(page(DoneQuery(query: "FEED paid")).rows.map(\.id), ["i3"])
            t.expectEqual(page(DoneQuery(by: "you")).total, 6)
            t.expectEqual(page(DoneQuery(by: "others", project: "exit")).total, 6)
            t.expectNotNil(DoneQuery(before: "x").problem)
        },

        TestCase("A decision already taken is found by its words, and shown beside a question only when it is strong") { t in
            let state = RegistroState(events: [R.ev(0, .created({ var i = R.item("d", .decided); i.title = "Trials stay on Slack, not in LampBoard"; return i }()))])
            t.expectEqual(ItemPriors.find("Who follows the trials on Slack in LampBoard?", project: "exit", in: state).first?.strong, true)
            t.expectEqual(ItemPriors.find("trials", project: "exit", in: state).first?.strong, false)
            t.expect(ItemPriors.find("trials slack lampboard", project: "other", in: state).isEmpty, "another project's")
            t.expect(ItemPriors.find("invoice", project: "exit", in: state).isEmpty, "nothing")
        },

        TestCase("The six seconds are the app's: nothing leaves before them") { t in
            let held = HeldWords(RegistroAction(item: "q", verb: .say, text: "Yes"), pressed: R.at(0))
            t.expectEqual(held.left(R.at(0)), 6)
            t.expectNil(held.due(R.at(0).addingTimeInterval(5.9)))
            t.expectEqual(held.due(R.at(0).addingTimeInterval(6))?.text, "Yes")
        },

        TestCase("The language: the person's tag, or what the Mac says system is; with neither, none is asked for") { t in
            t.expectNil(ItemLanguage.tag(chosen: nil, mac: nil), "never English by default")
            t.expectNil(ItemLanguage.tag(chosen: "system", mac: nil))
            t.expectNil(ItemLanguage.sentence(nil))
            t.expectEqual(ItemLanguage.tag(chosen: "system", mac: "it-IT"), "it-IT")
            t.expectEqual(ItemLanguage.tag(chosen: "de", mac: "it-IT"), "de")
            t.expectEqual(ItemLanguage.sentence("it"), "Write new items in Italian; reply to the person in the language of their message.", "100: a reply follows the message it answers")
            var mine = RowPreferences(), theirs = RowPreferences()
            t.expect(mine.setLanguage("it", at: R.at(1)), "a tag")
            t.expect(!mine.setLanguage("it; rm", at: R.at(9)), "not a tag")
            theirs.setLanguage("system", at: R.at(2))
            t.expectEqual(mine.merged(with: theirs).language?.value, "system", "the last written wins")
            t.expectEqual((try? mine.encoded()).map(RowPreferences.decode)?.language, mine.language)
        },

        TestCase("The wire: an app of 2.6 reads the new payload, and a row of 2.6 has no place") { t in
            struct OldRow: Decodable { var id: String; var section: String }
            struct Old: Decodable { var needsYou: Int; var rows: [OldRow] }
            let payload = RegistroInboxJSON.payload(inbox([question, R.ev(1, .snoozed(item: "q", until: R.at(60)))], 2))
            guard let data = try? V1Codec.encoder().encode(payload), let old = try? V1Codec.decoder().decode(Old.self, from: data) else { return t.fail("not read") }
            t.expect(old.rows.isEmpty, "what is put off is in no section of theirs")
            t.expectEqual(payload.more?.map(\.id), ["q"])
            let json = #"{"id":"b","section":"broken","mark":"red","title":"Down","project":"p","account":"a","count":1,"time":"2027-01-15T08:00:00Z","maybeAnswered":false,"directorUnseen":false}"#
            t.expectNil((try? V1Codec.decoder().decode(RegistroInboxJSON.RowPayload.self, from: Data(json.utf8)))?.place)
            let merged = RegistroInboxJSON.merge(["node": payload, "older": { var p = payload; p.can = nil; p.counts = nil; return p }()])
            t.expectEqual(merged?.can, [], "a button only where every machine takes it")
            t.expectEqual(merged?.more?.map(\.id), ["node/q", "older/q"])
        },

        TestCase("A picture is told by its first bytes, and its id names nothing but what it holds") { t in
            t.expectEqual(ItemFile.kind(Data([0x89, 0x50, 0x4E, 0x47, 0x0D, 0x0A, 0x1A, 0x0A]))?.ext, "png")
            t.expectNil(ItemFile.kind(Data("<svg onload=x>".utf8)))
            t.expectNil(ItemFile.kind(Data("#!/bin/sh\n".utf8)))
            for bad in ["../../etc/passwd", "a.png", String(repeating: "a", count: 32) + ".sh", String(repeating: "a", count: 32) + ".png/.."] {
                t.expect(!ItemFile.isId(bad), bad)
                t.expectNotNil(RegistroAction(item: "q", verb: .say, files: [bad]).problem)
            }
        },
    ])
}
