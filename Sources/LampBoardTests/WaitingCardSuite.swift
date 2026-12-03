import Foundation
import LampBoardCore
import TestKit

/// A card in Waiting as the Mac's collaudo found it (A-A26, A-U13): dev's question with its
/// manager first carries the same words and pictures as a card in To do, says who it waits
/// on, and its page does not call it closed.
enum WaitingCardSuite {
    typealias R = RegistroSuite

    static func file(_ n: Int) -> ItemFile { InboxRoutingSuite.file(n) }

    /// dev of cafe stopped on a question; the question goes to its manager first.
    static func waiting(ladder: [String] = ["director"], minutes now: Double = 5) -> RegistroInboxJSON.RowPayload? {
        var item = RegistroItem(id: "q1", kind: .blocked, title: "Which flavour first?", owner: ItemOwner(project: "cafe", role: "dev"), account: "default",
                                author: "dev", source: ItemSource(text: "q1", via: "lampd item"), createdAt: R.at(0), waiting: .question)
        item.detail = "## Flavours\n**two** of them: snake_case_name and #42, see [the list](https://example.com)"
        let state = RegistroState(events: [R.ev(0, .created(item))])
        var context = RegistroInbox.Context(now: R.at(now), heartbeat: R.at(now))
        context.files = { _ in [file(1), file(2), file(3), file(4)] }
        context.escalation = { _ in EscalationLine.place(ladder, openedAt: R.at(0), now: R.at(now)) }
        return state["q1"].flatMap { RegistroInbox.blocked($0, context: context) }.map(RegistroInboxJSON.row)
    }

    static let suite = TestSuite("A card in Waiting", [
        TestCase("A-A26 a card in Waiting carries its excerpt and its pictures, as one in To do") { t in
            guard let row = waiting() else { return t.fail("no Waiting row") }
            t.expectEqual(row.facts?.excerpt, "Flavours two of them: snake_case_name and #42, see the list")
            t.expectEqual(row.facts?.pictures?.count, 3)
            t.expectEqual(row.facts?.pictureCount, 4)
            let line = InboxList(rows: [], pages: [row], looking: .init(), now: R.at(5)).line(row)
            t.expect(line.under.contains("4 pictures"), line.under)
            t.expectEqual(line.excerpt, "Flavours two of them: snake_case_name and #42, see the list")
        },
        TestCase("A-A26 an open card in Waiting is not «Closed» on its page") { t in
            guard let row = waiting() else { return t.fail("no Waiting row") }
            let page = ItemPage(row, now: R.at(5))
            t.expectNil(page.closed)
            t.expect(!InboxItem(row, here: .init(now: R.at(5))).details.contains { $0.name == "Closed" }, "no «Closed» in Details")
        },
        TestCase("A-U13 a question with its manager first waits on that manager, not on the person; at the top of the ladder, on the person") { t in
            guard let row = waiting() else { return t.fail("no Waiting row") }
            let list = InboxList(rows: [], pages: [row], looking: .init(), now: R.at(5))
            t.expectEqual(list.line(row).strong, "Waits for director: an answer")
            t.expectEqual(list.line(row).alarm, false, "not the person's")
            guard let yours = waiting(minutes: 45) else { return t.fail("no Waiting row") }
            t.expectEqual(InboxList(rows: [], pages: [yours], looking: .init(), now: R.at(45)).line(yours).strong, "Waits for you: an answer")
        },
    ])
}
