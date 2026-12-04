import Foundation
import LampBoardCore
import TestKit

/// What comes of the person's own word (J4): the work made under the first task they gave, or a
/// proposal they said yes to, comes back to them to look at; and their cards say their words,
/// never what their agent was told.
enum FromYourYesSuite {

    typealias R = RegistroSuite
    typealias C = ReviewCardSuite

    /// The price list of the journey: made by the chief under the first task, and what it made.
    static func rows(origin: String? = "first-bakery-1", review: ItemReview? = ItemReview(work: "done", role: "chief", products: [C.product("p1", .active, title: "price-list.pdf")]),
                     resolvedBy: String? = "chief", seen: Bool = false, approvedOn: String? = nil) -> [RegistroInboxJSON.RowPayload] {
        var item = R.item("price-list", .decided, project: "bakery", role: "chief", author: "chief")
        item.title = "Make the printable price list PDF"
        item.origin = origin
        var events = [RegistroEvent(at: R.at(0), .created(item))]
        if let resolvedBy { events.append(RegistroEvent(at: R.at(5), .resolved(item: "price-list", by: resolvedBy, result: "price-list.pdf is in the folder"))) }
        if seen { events.append(RegistroEvent(at: R.at(10), .seen(item: "price-list", device: "mac"))) }
        if let approvedOn { events.append(RegistroEvent(at: R.at(12), .settled(item: "price-list", by: approvedOn))) }
        let inbox = RegistroInbox(state: RegistroState(events: events),
                                  context: { var c = RegistroInbox.Context(now: R.at(30), heartbeat: R.at(30), route: { _ in InboxModelSuite.live }); c.review = { _ in review }; return c }())
        return InboxList.rows(RegistroInboxJSON.payload(inbox))
    }

    static func row(_ rows: [RegistroInboxJSON.RowPayload]) -> RegistroInboxJSON.RowPayload? { rows.first { $0.id == "price-list" } }

    static func titles(_ row: RegistroInboxJSON.RowPayload?) -> [String] { C.item(row)?.boxes.map(\.title) ?? [] }

    /// An item `lampd` makes for the person, with its agent's brief in it, as it makes them.
    static func card(_ id: String, title: String, brief: String, said: String, via: String) -> RegistroInboxJSON.RowPayload? {
        let item = RegistroItem(id: id, kind: .question, title: title, detail: brief, owner: ItemOwner(project: "bakery", role: "chief"),
                                account: "default", author: "you", source: ItemSource(text: said, via: via), createdAt: R.at(0))
        let inbox = RegistroInbox(state: RegistroState(events: [RegistroEvent(at: R.at(0), .created(item))]),
                                  context: RegistroInbox.Context(now: R.at(1), heartbeat: R.at(1), route: { _ in InboxModelSuite.live }))
        return InboxList.rows(RegistroInboxJSON.payload(inbox)).first { $0.id == id }
    }

    static let suite = TestSuite("What comes of the person's own word", [

        TestCase("J4: work made under the person's yes, said done by its own role: in To do to look at, with what it made, never «Decided for you»") { t in
            let row = row(rows())
            t.expectEqual([row?.place?.view, row?.place?.group], ["todo", "know"], "what they said yes to comes back to them")
            t.expectEqual(row?.section, "needsYou", "the text Inbox and the project page read it as theirs too")
            t.expectEqual(row?.facts?.fromYou, "first-bakery-1", "with the word it comes from")
            t.expectEqual(row?.facts?.review?.products.map(\.title), ["price-list.pdf"], "and the file it made")
            t.expect(!titles(row).contains { $0.hasPrefix("Decided for you") }, "\(titles(row))")
            t.expect(C.item(row)?.kind.text != "Decided for you", "\(String(describing: C.item(row)?.kind))")
        },

        TestCase("J4: looked at, it is done, as done and not as decided for them") { t in
            let row = row(rows(seen: true))
            t.expectEqual(row?.place?.view, "done")
            t.expect(row?.place?.group != "told", "not news: \(String(describing: row?.place))")
            t.expect(titles(row).contains { $0.hasPrefix("Done at") } && !titles(row).contains { $0.hasPrefix("Decided for you") }, "\(titles(row))")
        },

        TestCase("J4: settled by the person themselves, it is theirs already: nothing to look at again") { t in
            t.expectEqual(row(rows(resolvedBy: "you"))?.place?.view, "done")
        },

        TestCase("J4: approved by the person from a device (`item approve`, closed by «mac»), it leaves To do: no «Nobody is on it» left behind") { t in
            // Real use, 4 December 2026: after Approve the item stayed in To do as «know», the badge one over the header's count.
            let row = row(rows(resolvedBy: nil, approvedOn: "mac"))
            t.expectEqual(row?.place?.view, "done", "the person's own yes is theirs already: \(String(describing: row?.place))")
            t.expect(row?.place?.group != "know", "never «Nobody is on it»")
        },

        TestCase("J4: what its machine traces to the person's yes through the work it is part of comes back the same") { t in
            var review = ItemReview(work: "done", role: "chief", products: [C.product("p1", .active, title: "price-list.pdf")])
            review.fromYou = "first-bakery-1"
            let row = row(rows(origin: nil, review: review))
            t.expectEqual([row?.place?.view, row?.section], ["todo", "needsYou"])
            t.expectEqual(row?.facts?.fromYou, "first-bakery-1")
        },

        TestCase("J4: open and still with its role, it is with the agent; delivered there, it is the person's to look at") { t in
            t.expectEqual(row(rows(review: ItemReview(work: "in_progress", role: "chief"), resolvedBy: nil))?.place?.view, "waiting")
            let made = row(rows(review: ItemReview(products: [C.product("p1", .active, title: "price-list.pdf")]), resolvedBy: nil))
            t.expectEqual([made?.place?.view, made?.section], ["todo", "needsYou"])
        },

        TestCase("a decision of the agents' with no word of the person's behind it is told as before") { t in
            let row = row(rows(origin: nil, review: nil))
            t.expectEqual([row?.place?.view, row?.place?.group], ["done", "told"])
            t.expect(titles(row).contains { $0.hasPrefix("Decided for you") }, "\(titles(row))")
        },

        TestCase("J4: a first task's card says the person's words, never its agent's brief") { t in
            let brief = "Use the first-task skill (/first-task) for this onboarding task. Ask the person your three or four questions first."
            let typed = card("first-bakery-1", title: "First task of bakery", brief: brief, said: "Make a printable price list", via: "lampd interview start")
            t.expectEqual(typed?.title, "First task of bakery")
            t.expectEqual(typed?.detail, "Make a printable price list", "what they typed")
            t.expectEqual(typed?.facts?.excerpt, "Make a printable price list")
            let asked = card("first-bakery-2", title: "First task of bakery", brief: brief, said: "Ask me a few questions", via: "lampd interview start")
            t.expectEqual(asked?.detail, "Ask me a few questions", "or the plain line of the way they chose")
            for row in [typed, asked] {
                let page = C.item(row).map { ItemPage($0.row, now: R.at(1), calendar: ItemPageSuite.utc) }
                t.expect(!((page.map(ItemPageSuite.texts) ?? []) + [page?.what ?? ""]).contains { $0.contains("first-task skill") }, "nothing of the brief on its page")
            }
        },

        TestCase("J4: the chat's card says nothing its agent was told") { t in
            let prompt = "This conversation is the person's starting point. Help them turn an idea into a well-scoped task."
            let chat = card("chat-bakery", title: "Chat with chief", brief: prompt, said: "The person's chat with chief", via: "lampd team chat")
            t.expectEqual(chat?.title, "Chat with chief")
            t.expect(chat?.detail?.contains("starting point") != true && chat?.facts?.excerpt?.contains("starting point") != true, "\(String(describing: chat?.detail))")
            // A suggestion the person made a task keeps the words they accepted.
            let task = card("task-s1", title: "Weekly specials board", brief: "A chalkboard of the week's specials.", said: "Accepted from the chat: s1", via: "lampd team chat")
            t.expectEqual(task?.detail, "A chalkboard of the week's specials.")
        },
    ])
}
