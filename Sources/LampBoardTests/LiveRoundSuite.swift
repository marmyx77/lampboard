import Foundation
@testable import LampBoardCore
import TestKit

/// The Mac round of 5 December 2026 on 3.0.95 (rows 72, 73): what the Mac offered on an item, and
/// found in the search, that the machine had already said was gone.
enum LiveRoundSuite {

    static let t0 = Date(timeIntervalSince1970: 1_796_428_800)

    /// The row lampd sent on 5 December for a chat whose project's folder went to the Trash, as it
    /// came over the link (names made nobody's).
    static func goneChat(session: String? = nil) -> RegistroInboxJSON.RowPayload? {
        let known = session.map { #","session":{"id":"\#($0)","live":false,"folder":"/home/dev/Development/squad"}"# } ?? ""
        let json = #"""
        {"account":"default","count":1,"directorUnseen":false,"id":"box/chat-squad","kind":"question","mark":"amber","maybeAnswered":false,
         "place":{"group":"stuck","kind":"do","view":"waiting"},"project":"squad","section":"needsYou","time":"2026-12-04T12:51:43Z",
         "title":"Chat with content-lead","via":"lampd team chat",
         "facts":{"openedAt":"2026-12-04T12:51:43Z","owner":"squad/content-lead","ownerName":"content-lead","hand":false,
                  "give":[{"id":"squad/content-lead","live":false,"name":"content-lead"}],
                  "route":{"gone":true,"name":"content-lead","state":"none","why":"its folder /home/dev/Development/squad is no longer there"},
                  "trip":{"at":{"sent":"2026-12-04T18:30:31Z"},"message":"m-1","stage":"stuck","to":"content-lead",
                          "why":"Nobody to send it to: its folder /home/dev/Development/squad is no longer there."},
                  "thread":[{"message":{"at":"2026-12-04T18:30:31Z","by":"you","device":"mac","id":"m-1","text":"Which animal is it?"},"stage":"stuck",
                             "why":"Nobody to send it to: its folder /home/dev/Development/squad is no longer there."}],
                  "verbs":["say","close","join","archive","keep","unread","decide_by","withdraw","retry","answer","done","snooze","did","give"]\#(known)}}
        """#
        let decoder = JSONDecoder()
        decoder.dateDecodingStrategy = .iso8601
        return try? decoder.decode(RegistroInboxJSON.RowPayload.self, from: Data(json.utf8))
    }

    static func item(_ row: RegistroInboxJSON.RowPayload) -> InboxItem {
        InboxItem(row, here: .init(now: t0, can: Set(row.facts?.verbs ?? [])))
    }

    static let suite = TestSuite("The Mac round of 05/12: what was gone", [

        TestCase("Row 72: a message kept for a project whose folder is gone offers no start, no send and no terminal there") { t in
            guard let row = goneChat() else { return t.fail("the row does not decode") }
            let stuck = item(row).boxes.first { $0.title.hasPrefix("Your message") }
            t.expectEqual(stuck?.title, "Your message is kept: its project's folder is gone")
            let acts = (stuck?.buttons ?? []).map(\.id)
            t.expect(!acts.contains { $0.hasPrefix("retry") || $0 == "resume" || $0 == "open" }, "\(acts)")
            // A conversation known there is not taken up in a folder that is not there: «There is no folder».
            guard let known = goneChat(session: "0b582466-1111-4aaa-8bbb-000000000072") else { return t.fail("the row does not decode") }
            t.expectNil(item(known).conversation, "\(item(known).conversation?.title ?? "-")")
            t.expect(!(item(known).boxes.flatMap(\.buttons).map(\.id).contains("open")), "no «Say it there»")
        },

        TestCase("Row 73: the search offers a kept project whose folder is gone no more than the column does") { t in
            let there = ProjectList.Entry(path: "/home/dev/invoices", host: "box", attached: true, sessionIds: [], lastActive: nil)
            let taken = ProjectList.Entry(path: "/home/dev/Contents/work/invoices/invoices", host: "box", attached: true, sessionIds: [], lastActive: nil)
            let found = ProjectColumn.searchable([there, taken], gone: [taken.workspaceKey]).map(\.path)
            t.expectEqual(found, ["/home/dev/invoices"])
            t.expectEqual(ProjectColumn.searchable([there, taken], gone: []).count, 2, "nothing said gone: both")
        },
    ])
}
