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
            // Before Waiting asked for its page, the count is the machine's.
            let before = InboxList(rows: InboxList.rows(payload), blocked: InboxList.blocked(["box": payload]), looking: .init(), now: R.at(5))
            t.expectEqual(before.tabs.first { $0.view == .waiting }?.count, 1)
        },
    ])
}
