import Foundation
import LampBoardCore
import TestKit

/// A-U08: a link opens a view of the Inbox, or one item; what it does not know opens the default.
enum InboxLinkSuite {

    static func link(_ text: String) -> InboxLink? { URL(string: text).flatMap(InboxLink.of) }

    static let suite = TestSuite("A link to the Inbox", [
        // theirs: ui/src/lib/attention-views.test.ts › attention views (PAP-749 task 1b) › defaults to For you and keeps only the three known views
        TestCase("A-U08 defaults to To do and keeps only the views there are: none, nonsense, a view of theirs that is not ours") { t in
            t.expectEqual(link("lampboard://inbox"), InboxLink())
            t.expectEqual(link("lampboard://inbox/"), InboxLink())
            t.expectEqual(link("lampboard://inbox/bogus"), InboxLink(), "nonsense: the default, no failure")
            t.expectEqual(link("lampboard://inbox/mine"), InboxLink(), "theirs, not ours")
            t.expectEqual(link("lampboard://inbox/blocked"), InboxLink(), "a view no tab shows")
            t.expectEqual(link("lampboard://inbox/waiting"), InboxLink(view: .waiting))
            t.expectEqual(link("lampboard://inbox/todo"), InboxLink(view: .todo))
            t.expectEqual(link("lampboard://inbox/WAITING"), InboxLink(view: .waiting), "a link typed by hand")
        },
        TestCase("A-U08 Done and its places, long and short; a place it does not know is what was kept") { t in
            t.expectEqual(link("lampboard://inbox/done"), InboxLink(view: .done, place: .kept))
            t.expectEqual(link("lampboard://inbox/done/archived"), InboxLink(view: .done, place: .archived))
            t.expectEqual(link("lampboard://inbox/done/runs"), InboxLink(view: .done, place: .runs))
            t.expectEqual(link("lampboard://inbox/expired"), InboxLink(view: .done, place: .expired))
            t.expectEqual(link("lampboard://inbox/archived"), InboxLink(view: .done, place: .archived))
            t.expectEqual(link("lampboard://inbox/done/nowhere"), InboxLink(view: .done, place: .kept))
            t.expectEqual(link("lampboard://inbox/kept"), InboxLink(), "kept is Done's own: said as done")
        },
        TestCase("A-U08 one item by its merged id, its own view chosen by the Inbox; less than host/id is the default") { t in
            t.expectEqual(link("lampboard://inbox/item/shop/q-123"), InboxLink(item: "shop/q-123"))
            t.expectEqual(link("lampboard://inbox/item/test/team-files%2Fx"), InboxLink(item: "test/team-files/x"), "an id with a slash in it")
            t.expectEqual(link("lampboard://inbox/item/q-123"), InboxLink(), "no machine")
            t.expectEqual(link("lampboard://inbox/item"), InboxLink())
        },
        TestCase("A-U08 another scheme or another page is no Inbox link; a link made here opens what it was made of") { t in
            t.expectNil(link("https://inbox/waiting"))
            t.expectNil(link("lampboard://hub/waiting"))
            t.expectNil(link("lampboard:inbox"))
            for one in [InboxLink(), InboxLink(view: .waiting), InboxLink(view: .done, place: .kept), InboxLink(view: .done, place: .runs), InboxLink(item: "shop/q-1")] {
                t.expectEqual(InboxLink.of(one.url), one, one.url.absoluteString)
            }
            t.expectEqual(InboxLink(view: .done, place: .archived).url.absoluteString, "lampboard://inbox/done/archived")
        },
    ])
}
