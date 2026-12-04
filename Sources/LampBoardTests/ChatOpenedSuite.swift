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
        TestCase("J4: the project's button names whom the chat is with: the machine's primary; «the chief» only when that is its name") { t in
            func team(_ mode: RegistroRouting.Mode, director: String? = nil, roles: [String], primary: String? = nil) -> TeamLive {
                var live = TeamLive(project: "p", folder: "/p", name: "p", mode: mode, director: director, account: "default",
                                    roles: roles.map { TeamLive.Role(slug: $0, name: $0, agent: "claude", how: "") }, at: R.at(0))
                live.primary = primary
                return live
            }
            t.expectEqual(ChatOpened.talkLabel(team(.flat, roles: ["front-desk"], primary: "front-desk")), "Talk to front-desk", "Front Desk: no chief")
            t.expectEqual(ChatOpened.talkLabel(team(.flat, roles: ["chief", "baker"], primary: "chief")), "Talk to the chief")
            t.expectEqual(ChatOpened.talkLabel(team(.org, director: "cto", roles: ["cto", "qa"], primary: "cto")), "Talk to cto")
            t.expectEqual(ChatOpened.talkLabel(team(.flat, roles: ["writer", "editor"], primary: "editor")), "Talk to editor", "the person's choice")
            // A machine that does not say: its director, or its one role.
            t.expectEqual(ChatOpened.talkLabel(team(.flat, roles: ["front-desk"])), "Talk to front-desk")
            t.expectEqual(ChatOpened.talkLabel(team(.org, director: "ceo", roles: ["ceo", "coder"])), "Talk to ceo")
            t.expectEqual(ChatOpened.talkLabel(nil), "Talk to the chief")
            // From the wire: a machine's word kept, an older machine's absent.
            let wire = try? JSONDecoder().decode(TeamLive.self, from: JSONEncoder().encode(team(.flat, roles: ["front-desk"], primary: "front-desk")))
            t.expectEqual(wire?.primary, "front-desk")
        },
        TestCase("A team added paused: «Talk» knows its top role is paused, from the machine's word, and says so before any welcome is let go") { t in
            func team(primary: String?, lives: [String: String?]) -> TeamLive {
                var live = TeamLive(project: "p", folder: "/p", name: "p", mode: .flat, director: nil, account: "default",
                                    roles: lives.keys.sorted().map { TeamLive.Role(slug: $0, name: $0, agent: "claude", how: "") }, at: R.at(0))
                for index in live.roles.indices { live.roles[index].life = lives[live.roles[index].slug] ?? nil }
                live.primary = primary
                return live
            }
            t.expectEqual(ChatOpened.pausedPrimary(team(primary: "content-lead", lives: ["content-lead": "paused", "writer": "paused"])), "content-lead")
            t.expectEqual(ChatOpened.pausedPrimary(team(primary: "content-lead", lives: ["content-lead": "pausing"])), "content-lead", "on its way to paused")
            t.expectNil(ChatOpened.pausedPrimary(team(primary: "content-lead", lives: ["content-lead": "ready", "writer": "paused"])), "another role paused: the chat is read")
            t.expectNil(ChatOpened.pausedPrimary(team(primary: "content-lead", lives: ["content-lead": nil])), "a machine that does not say")
            t.expectNil(ChatOpened.pausedPrimary(nil))
            t.expectEqual(ChatOpened.pausedPrimary(team(primary: nil, lives: ["front-desk": "paused"])), "front-desk", "a team of one role")
            t.expect(ChatOpened.pausedWords("content-lead").hasPrefix("content-lead is paused"), ChatOpened.pausedWords("content-lead"))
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
