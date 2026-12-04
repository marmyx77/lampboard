import Foundation
@testable import LampBoardCore
import TestKit

/// Row 53 of the second Mac round of 4 December 2026: «Chat with front-desk», a role's greeting in
/// its project's chat, sat under DECIDE with nothing to decide. A chat asks a reply: it is To do's Do.
enum ChatAskSuite {

    static func chat(options: [ItemOption] = []) -> RegistroItem {
        RegistroItem(id: PersonsWords.chatItem + "desk", kind: .question, title: "Chat with front-desk", owner: ItemOwner(project: "desk", role: "front-desk"),
                     account: "default", author: "front-desk", source: ItemSource(text: "Hello", via: PersonsWords.chat), createdAt: RegistroSuite.t0,
                     options: options)
    }

    static let suite = TestSuite("A team's chat in To do", [
        TestCase("Row 53: a chat with a role is a reply to write, under Do, never Decide") { t in
            t.expectEqual(ItemAsk.of(chat()), .do)
            let entry = RegistroState(events: [RegistroEvent(at: RegistroSuite.t0, .created(chat()))])[chat().id]!
            t.expectEqual(ItemPlace.of(entry, trip: nil, inHand: false, now: RegistroSuite.t0).group, ItemPlace.Group.do.rawValue)
            // A question with choices, even in the chat, is one to decide.
            t.expectEqual(ItemAsk.of(chat(options: [ItemOption(id: "a", label: "A")])), .decide)
            var other = chat()
            other.id = "desk-1"
            t.expectEqual(ItemAsk.of(other), .decide, "any other question is still one to decide")
        },
    ])
}
