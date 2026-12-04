import Foundation
import LampBoardCore
import TestKit

/// «Talk to the chief» and the Inbox lead to the open first conversation (J2): lampd says where
/// talking goes as one object, and the first conversation's row in To do opens its page.
enum ChatOpenedSuite {

    typealias R = RegistroSuite

    static func payload(_ waiting: Set<String>) -> RegistroInboxJSON.Payload {
        let item = R.item("first-bakery-1a2b3c4d", .question, project: "bakery", role: "chief", chain: [], via: PersonsWords.firstTask, author: "you")
        var context = RegistroInbox.Context(now: R.at(20), heartbeat: R.at(20))
        context.interview = { waiting.contains($0.item.id) ? $0.item.id : nil }
        return RegistroInboxJSON.payload(RegistroInbox(state: RegistroState(events: [R.ev(0, .created(item))]), context: context))
    }

    static let suite = TestSuite("The first conversation, reached from the project and the Inbox", [

        TestCase("J2: lampd's answer to «Talk to the chief» names the open first conversation by its task; the standing chat names none; words are no answer") { t in
            let first = ChatOpened.read(#"{"chat":"first-bakery-1a2b3c4d","interview":"first-bakery-1a2b3c4d","item":"first-bakery-1a2b3c4d","role":"chief","text":"it goes on there"}"#)
            t.expectEqual(first?.interview, "first-bakery-1a2b3c4d")
            t.expectEqual(first?.role, "chief")
            let chat = ChatOpened(chat: "c1", role: "chief", item: "chat-bakery", interview: nil, text: "Welcome")
            t.expectEqual(ChatOpened.read(chat.json), chat)
            t.expectNil(ChatOpened.read(chat.json)?.interview)
            t.expectNil(ChatOpened.read("chat first-bakery-1a2b3c4d with chief: item first-bakery-1a2b3c4d\nyour first conversation with chief is open"), "an older lampd's words")
        },
        TestCase("J2: a first conversation waiting on the person is a To do row that opens it; one that does not wait opens nothing") { t in
            let waits = payload(["first-bakery-1a2b3c4d"]).rows.first { $0.id == "first-bakery-1a2b3c4d" }
            t.expectEqual(waits?.opensInterview, "first-bakery-1a2b3c4d")
            t.expectEqual(waits?.section, "needsYou")
            t.expectEqual(waits?.place?.view, "todo")
            let quiet = (payload([]).rows + (payload([]).more ?? [])).first { $0.id == "first-bakery-1a2b3c4d" }
            t.expectNil(quiet?.opensInterview)
        },
    ])
}
