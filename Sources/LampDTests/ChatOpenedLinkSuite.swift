import Foundation
import LampBoardCore
import LampDKit
import TestKit

/// «Talk to the chief» while the first conversation is open (J2): lampd says where talking goes
/// as one object naming its task, for the Mac to open; its Inbox row in To do opens it too.
enum ChatOpenedLinkSuite {

    typealias L = InterviewLinkSuite

    static func chat(_ p: LampDPaths, _ more: [String] = []) -> (code: Int32, text: String) {
        let args = ["team", "chat", "--project", "bakery", "--json"] + more
        if case .refused(let why, let code) = LampDArguments.check(args) { return (code, why) }
        let out = TeamFolderCommand.run(args, paths: p, input: { Data() }, asker: .person, now: L.t0) ?? .init(text: "nil", code: -1)
        return (out.code, out.text)
    }

    static let suite = TestSuite("lampd: talking to the chief leads to the open first conversation", [

        TestCase("J2: team chat --json names the open first conversation by its task; with none, the standing chat and no conversation") { t in
            let p = L.home()
            let none = chat(p, ["--welcome"])
            t.expectEqual(none.code, 0, none.text)
            let standing = ChatOpened.read(none.text)
            t.expect(standing != nil, "one object: \(none.text)")
            t.expectNil(standing?.interview)
            guard let task = L.act(p, InterviewAction(verb: .start, project: "bakery", way: .ask)).wire?.task else { return t.fail("not started") }
            let open = chat(p, ["--welcome"])
            t.expectEqual(open.code, 0, open.text)
            t.expectEqual(ChatOpened.read(open.text)?.interview, task)
            t.expectEqual(ChatOpened.read(open.text)?.role, "chief")
        },
        TestCase("J2: the open first conversation with questions waiting is a To do row that opens it; before it asks, it opens nothing") { t in
            let p = L.home()
            guard let task = L.act(p, InterviewAction(verb: .start, project: "bakery", way: .ask)).wire?.task, let desk = try? InterviewDesk(paths: p, now: { L.t0 }) else { return t.fail("not started") }
            func row() -> RegistroInboxJSON.RowPayload? {
                let payload = ItemReach.payload(paths: p, state: RegistroStore(paths: p).state(), now: L.t0, heartbeat: L.t0)
                return (payload.rows + (payload.more ?? [])).first { $0.id == task }
            }
            t.expectNil(row()?.opensInterview, "nothing asked of the person yet")
            t.expectNil(RoutineSuite.why { try desk.ask(task, [InterviewWire.Question(id: "q1", text: "Who sells today?", options: ["The shops", "Nobody yet"])], asker: L.chief) })
            let waits = row()
            t.expectEqual(waits?.opensInterview, task)
            t.expectEqual(waits?.place?.view, "todo")
            t.expectEqual(waits?.section, "needsYou")
        },
    ])
}
