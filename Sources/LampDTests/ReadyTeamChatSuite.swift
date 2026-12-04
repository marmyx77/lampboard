import Foundation
import LampBoardCore
@testable import LampDKit
import TestKit

/// A ready-made team the person just added (J3, J4): its roles do not start by themselves and no
/// first task was given. «Talk to …» opens the project's chat with its top role; the welcome the
/// person asked, and what they write there, wake that role once each, as the first task's chat
/// does, and nothing else of the team goes. The chat's page names who the words wake.
enum ReadyTeamChatSuite {

    typealias Y = PersonsYesRunSuite
    static let t0 = InterviewRoundSuite.t0

    /// Front Desk as the Hub adds it: one role, a flat team, no chief and no primary chosen.
    static func frontDesk() -> LampDPaths {
        let p = TeamSuite.home()
        _ = InterviewRoundSuite.overSSH(p)
        try? FileManager.default.createDirectory(atPath: p.home + "/desk", withIntermediateDirectories: true)
        TeamSuite.teams(p, #"{"desk":{"mode":"flat","folder":"\#(p.home)/desk","roles":["front-desk"]}}"#)
        return p
    }

    /// An org team whose director lampd's executor does not run: the project is on nobody's list.
    static func pod() -> LampDPaths {
        let p = TeamSuite.home()
        _ = InterviewRoundSuite.overSSH(p)
        try? FileManager.default.createDirectory(atPath: p.home + "/pod", withIntermediateDirectories: true)
        TeamSuite.teams(p, #"{"pod":{"mode":"org","director":"cto","folder":"\#(p.home)/pod","roles":["cto","qa"]}}"#)
        return p
    }

    static func chat(_ p: LampDPaths, _ project: String, _ more: [String] = [], at s: Double) -> TeamCommand.Output {
        TeamFolderCommand.run(["team", "chat", "--project", project] + more, paths: p, input: { Data() }, asker: .person, now: t0.addingTimeInterval(s)) ?? .init(text: "nil", code: -1)
    }

    static func said(_ wakes: [Engine.Wake]) -> [String] { wakes.map { "\($0.role) \($0.reason) \($0.state.rawValue) \($0.holdReason ?? "-") \($0.run == nil ? "-" : "run")" } }

    static func route(_ p: LampDPaths, _ project: String) -> ItemRoute? {
        let state = RegistroStore(paths: p).state()
        return state[ChatDesk.item(project)].map { ItemReach(paths: p, state: state).route($0) }
    }

    static func say(_ p: LampDPaths, _ item: String, _ text: String, at s: Double) -> ItemRefusal? {
        (try? FirstTaskWakesSuite.desk(p).take(RegistroAction(item: item, verb: .say, text: text), device: "mac", now: t0.addingTimeInterval(s))) ?? nil
    }

    static let suite = TestSuite("lampd: a ready-made team answers its chat, roles off", [

        TestCase("J4: Front Desk added, roles off, no config.json: the chat is with front-desk, its words wake it, the welcome and each word run it once") { t in
            let p = frontDesk()
            let item = ChatDesk.item("desk")
            let opened = chat(p, "desk", ["--welcome", "--json"], at: 1)
            t.expectEqual(opened.code, 0, opened.text)
            t.expectEqual(ChatOpened.read(opened.text)?.role, "front-desk", "with the team's top role")
            // The page says who the words go to, and that they wake it: never «nobody to write to».
            t.expectEqual(route(p, "desk").map { "\($0.kind) \($0.name)" }, "wake front-desk", route(p, "desk")?.sentence ?? "no route")
            // The welcome runs it once, whatever the looks.
            for s: Double in [2.0, 60, 200] { Y.due(p, at: s) }
            let welcome = FirstTaskWakesSuite.wakes(p, item: item)
            t.expectEqual(RetryChild.launched(p).count, 1, "the welcome woke front-desk once: \(RetryChild.launched(p)) \(said(welcome))")
            t.expect(welcome.first?.run != nil, "a run took the welcome: \(said(welcome))")
            guard let first = Y.runsOf(p, item: item).first else { return t.fail("no run of the chat: \(said(welcome))") }
            Y.exec(p, first, at: 210)
            // The person writes: their words wake it once more, with them.
            t.expectNil(say(p, item, "Can you sort my recipes for the week?", at: 300), "said")
            for s: Double in [301.0, 400, 600, 900] { Y.due(p, at: s) }
            let heard = FirstTaskWakesSuite.wakes(p, item: item).filter { WakeDesk.reason($0) == .commented }
            t.expectEqual(heard.count, 1, "the words, once: \(said(FirstTaskWakesSuite.wakes(p, item: item)))")
            t.expect(heard.first.map { String(describing: $0.payload).contains("sort my recipes for the week") } == true, "with them")
            t.expect(heard.first?.run != nil, "a run took them: \(said(heard))")
            t.expectEqual(RetryChild.launched(p).count, 2, "front-desk woken once more: \(RetryChild.launched(p))")
            t.expectEqual(TeamWaker.runsRoles(p, project: "desk"), false, "its roles still do not start by themselves")
            t.expect(!FileManager.default.fileExists(atPath: p.configFile), "and nothing was switched on")
        },

        TestCase("J4: an org team's director lampd does not run: its chat's welcome and words run it, roles off") { t in
            let p = pod()
            let item = ChatDesk.item("pod")
            t.expectEqual(chat(p, "pod", ["--welcome"], at: 1).code, 0)
            t.expectEqual(route(p, "pod").map { "\($0.kind) \($0.name)" }, "wake cto")
            for s: Double in [2.0, 60, 200] { Y.due(p, at: s) }
            t.expectEqual(RetryChild.launched(p).count, 1, "the welcome woke cto once: \(said(FirstTaskWakesSuite.wakes(p, item: item)))")
            guard let first = Y.runsOf(p, item: item).first else { return t.fail("no run of the chat") }
            Y.exec(p, first, at: 210)
            t.expectNil(say(p, item, "What do you need from me?", at: 300))
            for s: Double in [301.0, 400, 600, 900] { Y.due(p, at: s) }
            t.expectEqual(RetryChild.launched(p).count, 2, "cto woken once more: \(said(FirstTaskWakesSuite.wakes(p, item: item)))")
        },

        TestCase("J4 control: the person's words on a role's own item that is not the chat start nothing, roles off") { t in
            let p = frontDesk()
            TeamSuite.write(p, ["new", "--kind", "question", "--project", "desk", "--role", "front-desk", "--title", "Which supplier?", "--id", "q-supplier"], at: t0)
            t.expectNil(say(p, "q-supplier", "The usual one.", at: 5))
            for s: Double in [6.0, 60, 200, 600] { Y.due(p, at: s) }
            t.expectEqual(RetryChild.launched(p), [], "nothing runs")
            t.expectEqual(said(FirstTaskWakesSuite.wakes(p, item: "q-supplier")).filter { $0.contains("requested") && $0.hasSuffix("run") }, [])
        },
    ])
}
