import Foundation
import LampBoardCore
@testable import LampDKit
import TestKit

/// A session's `AskUserQuestion` in the Inbox (A-I40, D403), over the real hooks' port: heard,
/// filed once, and out of the queue as soon as it is answered, in the session or in the Inbox.
/// Cases of Paperclip's `native-interaction-bridge` (bridge) and `native-interaction-bridge-closed`.
enum RuntimeQuestionTeeSuite {

    typealias E = TeeSuite

    static let question = #"{"v":1,"session":"\#(F.a)","id":"toolu_0123456789abcdef","question":"Which one?","options":["Blue","Green"]}"#
    static var id: String { RuntimeQuestion.id(QuestionGate.decode(Data(question.utf8), at: Date())!) }

    /// A rig that keeps the questions, with the session heard in its folder.
    static func rig() -> (paths: LampDPaths, tee: HookTee, port: UInt16, mac: E.StubMac) {
        let rig = E.rig()
        rig.tee.keepQuestions(in: rig.paths, log: { _ in })
        _ = E.send(rig.port, "POST", AppConfig.signalPath, headers: E.tokenHeader, body: E.hook("SessionStart"))
        return (rig.paths, rig.tee, rig.port, rig.mac)
    }

    static func ask(_ port: UInt16, _ body: String = question) { _ = E.send(port, "POST", AppConfig.questionPath, body: body) }
    static func signal(_ port: UInt16, _ event: String, _ session: String = F.a, extra: String = "") {
        _ = E.send(port, "POST", AppConfig.signalPath, headers: E.tokenHeader, body: E.hook(event, session, extra: extra))
    }
    static func entry(_ paths: LampDPaths) -> RegistroState.Entry? { RegistroStore(paths: paths).state()[id] }
    static func row(_ paths: LampDPaths) -> Engine.Request? { try? Store.open(paths).read { try $0.get(Engine.Request.self, id) } }
    static func inbox(_ paths: LampDPaths) -> RegistroInbox { ItemReach.inbox(paths: paths, state: RegistroStore(paths: paths).state(), now: Date(), heartbeat: Date()) }
    static func waits(_ paths: LampDPaths) -> Bool {
        let inbox = inbox(paths)
        return inbox.section(.needsYou).contains { $0.id == id } || inbox.rows.contains { $0.id == id && $0.place?.view == ItemPlace.View.waiting.rawValue }
    }

    static let suite = TestSuite("lampd: a session's question in the Inbox", [

        // theirs: server/src/__tests__/native-interaction-bridge.test.ts › P6-19 native interaction bridge › projects supported typed responses through the authorized interaction service
        TestCase("bridge :213: heard on the hooks' port, it is a card of the session's project with the session's choices, before the person, and still the Mac's to hold") { t in
            let rig = rig()
            defer { rig.tee.stop(); rig.mac.stop(); F.remove(rig.paths) }
            ask(rig.port)
            let entry = entry(rig.paths)
            t.expectEqual(entry?.item.owner.project, ProjectName.of("/home/dev/project"))
            t.expect(entry?.item.owner.chain.contains(F.a) == true, "the session's")
            t.expectEqual(entry?.item.source.via, RuntimeQuestionDesk.via)
            t.expectEqual(row(rig.paths)?.kind, .askUserQuestions)
            t.expectEqual(row(rig.paths)?.resolver, "person")
            t.expectEqual(entry?.item.options.map(\.label), ["Blue", "Green"])
            t.expect(inbox(rig.paths).section(.needsYou).contains { $0.id == id }, "in front of the person")
            t.expect(rig.mac.taken().contains { $0.path == AppConfig.questionPath }, "and passed on to the Mac as before")
        },

        // theirs: server/src/__tests__/native-interaction-bridge.test.ts › P6-19 native interaction bridge › commits duplicate and stale attention as replay-stable zero-decision audit outcomes
        TestCase("bridge :528, changed: the same question again is the same card; once answered, heard again it asks nothing new") { t in
            // Theirs keeps an audit row of zero decisions; ours has no attention audit: the same id is the record.
            let rig = rig()
            defer { rig.tee.stop(); rig.mac.stop(); F.remove(rig.paths) }
            ask(rig.port)
            ask(rig.port)
            t.expectEqual(RegistroStore(paths: rig.paths).state().all.filter { $0.item.id == id }.count, 1)
            signal(rig.port, "PostToolUse")
            ask(rig.port)
            t.expectEqual(entry(rig.paths)?.isOpen, false, "not asked again")
            t.expect(!waits(rig.paths))
        },

        // theirs: server/src/__tests__/native-interaction-bridge-closed.test.ts › native interaction bridge with closed interactions › projects withdrawn and cancelled interactions as closed without granting approval
        TestCase("closed :57: answered in the session — its panel or its dialog — it leaves the Inbox, closed with no answer of the person's, and waits nowhere") { t in
            let rig = rig()
            defer { rig.tee.stop(); rig.mac.stop(); F.remove(rig.paths) }
            ask(rig.port)
            t.expect(waits(rig.paths))
            signal(rig.port, "PostToolUse")
            t.expectEqual(entry(rig.paths)?.closed?.reason, .seenInConversation)
            t.expectEqual(row(rig.paths)?.state, .cancelled)
            t.expect(RequestDesk.outcome(row(rig.paths)?.result) == "answered_in_session")
            t.expectNil(entry(rig.paths)?.answer, "no answer of the person's is made up")
            t.expect(!waits(rig.paths), "not in front of the person, not waiting")
        },

        // theirs: server/src/__tests__/native-interaction-bridge.test.ts › P6-19 native interaction bridge › projects answered questions for legacy adapter wake prompts
        TestCase("bridge :283: answered in the Inbox, the answer is the session's to read; when the session goes on, it waits on nothing") { t in
            let rig = rig()
            defer { rig.tee.stop(); rig.mac.stop(); F.remove(rig.paths) }
            ask(rig.port)
            let said = try? RequestDesk(paths: rig.paths) { _ in nil }.respond(id, .object(["answers": .array([.object(["questionId": .string("q"), "optionIds": .array([.string("o2")])])])]), device: "iphone", now: Date())
            guard case .taken? = said else { return t.fail("not taken: \(String(describing: said))") }
            t.expectEqual(entry(rig.paths)?.closed?.reason, .answered)
            t.expect(RuntimeQuestion.summary(RequestDesk.request(row(rig.paths)!)!, row(rig.paths)!)?.contains("Which one?: Green") == true, "the words the session is given")
            t.expect(!inbox(rig.paths).section(.needsYou).contains { $0.id == id }, "answered: not in front of the person")
            signal(rig.port, "PostToolUse")
            t.expect(entry(rig.paths)?.settledAt != nil, "settled by the session's going on")
            t.expect(!waits(rig.paths), "and not left waiting")
        },

        TestCase("another session's going on, a subagent's, or a Notification leaves it; a question the hooks cannot place files nothing") { t in
            let rig = rig()
            defer { rig.tee.stop(); rig.mac.stop(); F.remove(rig.paths) }
            ask(rig.port)
            signal(rig.port, "PostToolUse", F.b)
            signal(rig.port, "PostToolUse", extra: #","agent_id":"sub-1""#)
            signal(rig.port, "Notification", extra: #","notification_type":"idle_prompt","message":"waiting""#)
            t.expectEqual(entry(rig.paths)?.isOpen, true)
            let unheard = #"{"v":1,"session":"\#(F.c)","id":"toolu_0fedcba987654321","question":"Which?","options":["A","B"]}"#
            ask(rig.port, unheard)
            t.expect(!RegistroStore(paths: rig.paths).state().all.contains { $0.item.owner.chain.contains(F.c) }, "a session not heard: no project to put it in")
        },
    ])
}
