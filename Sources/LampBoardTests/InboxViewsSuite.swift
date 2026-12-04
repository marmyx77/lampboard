import Foundation
import LampBoardCore
import TestKit

/// The Inbox's views as the Mac's collaudo found them (A-U08): each view keeps its own place,
/// and Waiting counts what it lists.
enum InboxViewsSuite {
    typealias R = RegistroSuite

    static let suite = TestSuite("The Inbox's views keep their place and count what they list", [
        // theirs: ui/src/lib/attention-views.ts (each view a place of its own in the URL)
        TestCase("A-U08 each view keeps the item chosen in it; one gone from it gives way to its first") { t in
            var looking = InboxList.Looking()
            looking.chosen = "t2"
            looking.leave()
            looking.view = .waiting
            t.expectEqual(looking.back(["w1", "w2"]), "w1", "never chosen here: its first")
            looking.chosen = "w2"
            looking.leave()
            looking.view = .todo
            t.expectEqual(looking.back(["t1", "t2"]), "t2", "To do's own, not its first")
            looking.chosen = "t2"
            looking.leave()
            looking.view = .waiting
            t.expectEqual(looking.back(["w1", "w2"]), "w2", "Waiting's own")
            t.expectEqual(looking.back(["w1"]), "w1", "gone from it: its first")
            t.expectNil(looking.back([]))
        },
        TestCase("A-U08 the Waiting tab counts the stopped work it lists under «Blocked, somebody is on it»") { t in
            let item = RegistroItem(id: "b1", kind: .blocked, title: "Which flavour first?", owner: ItemOwner(project: "cafe", role: "dev"), account: "default",
                                    author: "dev", source: ItemSource(text: "b1", via: "lampd item"), createdAt: R.at(0), waiting: .question)
            let state = RegistroState(events: [R.ev(0, .created(item))])
            var context = RegistroInbox.Context(now: R.at(5), heartbeat: R.at(5))
            context.escalation = { _ in EscalationLine.place(["director"], openedAt: R.at(0), now: R.at(5)) }
            let payload = RegistroInboxJSON.payload(RegistroInbox(state: state, context: context))
            t.expectEqual(payload.counts?.blocked, 1, "the machine counts it")
            let pages = state.all.compactMap { RegistroInbox.blocked($0, context: context) }.map(RegistroInboxJSON.row)
            var looking = InboxList.Looking()
            looking.view = .waiting
            let list = InboxList(rows: InboxList.rows(payload), pages: pages, blocked: InboxList.blocked(["box": payload]), looking: looking, now: R.at(5))
            let listed = list.sections.flatMap(\.rows).count
            t.expectEqual(listed, 1)
            t.expectEqual(list.tabs.first { $0.view == .waiting }?.count, listed, "the tab says what it lists")
            // Before Waiting asked for its page, nothing of it is listed, and nothing is counted (real use, 4 December 2026).
            let before = InboxList(rows: InboxList.rows(payload), blocked: InboxList.blocked(["box": payload]), looking: .init(), now: R.at(5))
            t.expectEqual(before.tabs.first { $0.view == .waiting }?.count, 0)
        },
        TestCase("a broken thing whose writer says the person acts is in To do, though a conversation of its project runs («Who acts: <the person>» sat in Waiting)") { t in
            func broken(_ id: String, _ acts: String) -> RegistroItem {
                var item = R.item(id, .problem, via: "ombra:cruscotto", identity: id, every: 300)
                item.acts = acts
                return item
            }
            func events(_ item: RegistroItem) -> [RegistroEvent] {
                [R.ev(0, .created(item))] + [20.0, 25].map { R.ev($0, .probe(identityKey: item.identityKey ?? "", ok: false)) }
            }
            func row(_ item: RegistroItem) -> RegistroInboxJSON.RowPayload? { InboxModelSuite.row(events(item), 26, item.id) }
            func place(_ item: RegistroItem) -> ItemPlace? { row(item)?.place }
            let item = broken("pr", "you")
            t.expectEqual(place(item).map { "\($0.view) \($0.group)" }, "todo do", "the person's to do, not «somebody is on it»")
            let theirs = broken("pr2", "agent")
            t.expectEqual(place(theirs).map { "\($0.view) \($0.group)" }, "waiting agent", "an agent's stays with its conversation")
            t.expect(row(item).map { ItemPage($0, now: R.at(26)).nothingToDo } == false, "its page never says «Nothing for you to do»")
        },
        TestCase("the Waiting tab says how many it lists, never what the machines count past it («Waiting 579» over 19 rows)") { t in
            // Real use, 4 December 2026: 559 stopped tasks and 1 uncarried counted, 19 rows listed.
            let item = RegistroItem(id: "w1", kind: .question, title: "Which flavour first?", owner: ItemOwner(project: "cafe", role: "dev"), account: "default",
                                    author: "dev", source: ItemSource(text: "w1", via: "lampd item"), createdAt: R.at(0))
            let state = RegistroState(events: [R.ev(0, .created(item)), R.ev(1, .given(item: "w1", to: "dev"))])
            let payload = RegistroInboxJSON.payload(RegistroInbox(state: state, context: RegistroInbox.Context(now: R.at(5), heartbeat: R.at(5))))
            var looking = InboxList.Looking()
            looking.view = .waiting
            let list = InboxList(rows: InboxList.rows(payload), uncarried: 1, blocked: 559, looking: looking, now: R.at(5))
            let listed = list.sections.flatMap(\.rows).count
            t.expectEqual(list.tabs.first { $0.view == .waiting }?.count, listed, "the tab says what it lists: \(list.sections.map { "\($0.title) \($0.rows.count)" })")
        },
        TestCase("a first task whose start was refused is in To do, though the person's words on it wait on its role («prova-cartella-sparita» sat in Waiting)") { t in
            // Mac round, 04/12 (item 55): the folder gone, the person asked «Did you write NOTE.md?», and the item
            // went to «With its agent», where nobody would ever read it; lampd listed it under NEEDS YOU.
            let item = RegistroItem(id: "first-cafe-1", kind: .question, title: "First task of cafe", owner: ItemOwner(project: "cafe", role: "chief"),
                                    account: "default", author: "you", source: ItemSource(text: "Write NOTE.md", via: "lampd interview start"), createdAt: R.at(0))
            let word = ItemMessage(id: "m-1", by: "you", text: "Did you write NOTE.md?", at: R.at(2))
            let state = RegistroState(events: [R.ev(0, .created(item)), R.ev(2, .said(item: "first-cafe-1", message: word, back: nil))])
            func row(held: String?) -> RegistroInboxJSON.RowPayload? {
                var context = RegistroInbox.Context(now: R.at(5), heartbeat: R.at(5),
                                                    route: { _ in ItemRoute(.rest, name: "chief", session: "s-chief", folder: "/srv/cafe") })
                context.held = { $0.item.id == "first-cafe-1" ? held : nil }
                return RegistroInboxJSON.payload(RegistroInbox(state: state, context: context)).rows.first { $0.id == "first-cafe-1" }
            }
            t.expectEqual(row(held: nil)?.place.map { "\($0.view) \($0.group)" }, "waiting agent", "its role can start: the words wait on it")
            let held = row(held: "/srv/cafe is not a folder here")
            t.expectEqual(held?.place.map { "\($0.view) \($0.group)" }, "todo do", "its start refused: nobody reads the words, the person acts")
            t.expectEqual(held?.section, "needsYou", "where lampd lists it, the Mac's To do too")
            var looking = InboxList.Looking()
            looking.view = .todo
            let list = InboxList(rows: [held].compactMap { $0 }, looking: looking, now: R.at(5))
            t.expectEqual(list.sections.flatMap(\.rows).map(\.id), ["first-cafe-1"], "listed in To do")
        },
    ])
}
