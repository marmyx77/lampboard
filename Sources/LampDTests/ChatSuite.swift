import Foundation
import LampBoardCore
@testable import LampDKit
import TestKit

/// A project's standing chat with its primary agent (T-O08), its welcome (T-O09) and who
/// the primary is (T-O12): Paperclip's onboarding-chat-route and primary-agent cases,
/// adapted to one chat item, one welcome wake and teams.json.
enum ChatSuite {

    static let t0 = Date(timeIntervalSince1970: 1_800_000_000)

    static func home(_ json: String = #"{"shop": {"mode": "org", "director": "ceo", "roles": ["ceo", "coder"], "account": "work"}}"#) -> LampDPaths {
        let p = TeamSuite.home()
        TeamSuite.teams(p, json)
        return p
    }

    static func chat(_ p: LampDPaths, _ more: [String] = [], as asker: RoutineAsker = .person, at: Date = t0) -> TeamCommand.Output {
        TeamFolderCommand.run(["team", "chat", "--project", "shop"] + more, paths: p, input: { Data() }, asker: asker, now: at) ?? .init(text: "nil", code: -1)
    }

    static func welcomes(_ p: LampDPaths) -> [Engine.Wake] {
        (try? Store.open(p).read { try $0.all(Engine.Wake.self, where: "idempotencyKey = 'chat-welcome:shop'", order: "requestedAt, rowid") }) ?? []
    }

    static let suite = TestSuite("lampd: the chat with a project's primary agent", [
        TestCase("T-O12 the real binary: lampd team primary is a verb of lampd's, says the primary, and is the person's") { t in
            guard let lampd = RealLampD(t) else { return }
            try? FileManager.default.createDirectory(atPath: lampd.home + "/.config/lampd", withIntermediateDirectories: true)
            _ = FileManager.default.createFile(atPath: lampd.home + "/.config/lampd/teams.json",
                                               contents: Data(#"{"shop": {"mode": "flat", "roles": ["writer", "editor"], "primary": "writer", "primaryInitialized": true}}"#.utf8))
            let shown = lampd.run(["team", "primary", "--project", "shop"])
            t.expectEqual(shown.code, 0, shown.err)
            t.expectEqual(shown.out.trimmingCharacters(in: .whitespacesAndNewlines), "shop: writer")
            // Choosing is the person's: an agent's is refused, and so is this check's, which has no person's door (the box proves the person's).
            let agent = lampd.run(["team", "primary", "--project", "shop", "--role", "editor"], session: "s-1")
            t.expectEqual(agent.code, 1)
            t.expect((agent.out + agent.err).contains("the primary is the person's to choose"), agent.out + agent.err)
            t.expectEqual(lampd.run(["team", "primary", "--project", "shop"]).out.trimmingCharacters(in: .whitespacesAndNewlines), "shop: writer", "nothing changed")
        },
        // theirs (adapted): server/src/__tests__/onboarding-chat-route.test.ts › keeps chats out of the task sequence, including repeated and concurrent onboarding opens
        // theirs (adapted): server/src/__tests__/onboarding-chat-route.test.ts › opens one owner-bound chat with signup context, zero execution tasks, zero projects, and no early wake
        TestCase("T-O08 onboarding-chat-route :35 :55 one chat, opened again the same; its item is talk, no work and no wake; its background is lampd's goal") { t in
            let p = home()
            _ = GoalCommand.set(paths: p, project: "shop", edit: .init(text: "Ten shops"), caller: .person, now: t0)
            let first = chat(p), again = chat(p)
            t.expectEqual(first.code, 0, first.text)
            t.expectEqual(first.text.split(separator: "\n").first, again.text.split(separator: "\n").first, "the same chat")
            let item = RegistroStore(paths: p).state()[ChatDesk.item("shop")]?.item
            t.expectEqual(item.map { "\($0.title) \($0.owner.key)" }, "Chat with ceo shop/ceo")
            t.expect(item?.detail?.contains("- Goal: Ten shops") == true, item?.detail ?? "")
            t.expectNil(try? Store.open(p).read { try $0.get(Engine.Work.self, ChatDesk.item("shop")) } ?? nil, "never work")
            t.expectEqual(welcomes(p).count, 0, "no early wake")
        },
        // theirs (adapted): server/src/__tests__/onboarding-chat-route.test.ts › respects company access, keeps another person's chat private, and skips a welcome after a user reply
        TestCase("T-O09 onboarding-chat-route :77 the welcome: asked once by the person, its key the project's; asked again only after one failed; none after the person wrote; one not begun is let go at its claim") { t in
            let p = home()
            t.expectEqual(chat(p, ["--welcome"], as: .agent).code, 1, "an agent asks no welcome")
            let asked = chat(p, ["--welcome"])
            t.expect(asked.text.contains("welcome asked of ceo"), asked.text)
            t.expect(chat(p, ["--welcome"]).text.contains("welcome asked already"), "once")
            t.expectEqual(welcomes(p).count, 1)
            t.expectEqual(welcomes(p).first?.item, ChatDesk.item("shop"))
            _ = try? Store.open(p).write { try $0.query("UPDATE wakes SET state = 'cancelled' WHERE idempotencyKey = 'chat-welcome:shop'") }
            t.expect(chat(p, ["--welcome"]).text.contains("welcome asked of ceo"), "asked again after it went")
            t.expectEqual(welcomes(p).count, 2)
            // The person writes first: a welcome not begun is let go, and none is asked again.
            let said = ItemMessage(id: "m-1", by: "you", text: "Hello?", at: t0 + 5, what: nil)
            try? RegistroStore(paths: p).append(RegistroEvent(at: t0 + 5, .said(item: ChatDesk.item("shop"), message: said, back: nil)))
            let state = RegistroStore(paths: p).state()
            t.expect(welcomes(p).last.map { ChatDesk.supersedes($0, state) } == true, "read at its claim, it goes")
            _ = try? Store.open(p).write { try $0.query("UPDATE wakes SET state = 'cancelled' WHERE idempotencyKey = 'chat-welcome:shop'") }
            t.expectEqual(chat(p, ["--welcome"]).text.split(separator: "\n").last.map(String.init), "no welcome: the person wrote first")
            t.expectEqual(welcomes(p).count, 2)
        },
        // theirs (adapted): server/src/__tests__/onboarding-chat-route.test.ts › keeps a suggestion as chat context until acceptance creates its standalone task once
        TestCase("T-O08 onboarding-chat-route :169 a suggestion stays talk until the person accepts it: then one task, given to the primary, once") { t in
            let p = home()
            _ = chat(p)
            let suggested = RegistroItem(id: "s1", kind: .question, title: "Build the order page", detail: "Three bakeries, one page.", owner: ItemOwner(project: "shop", role: "ceo"),
                                         account: "work", author: "ceo", source: ItemSource(text: "suggested in the chat", via: "chat"), createdAt: t0)
            try? RegistroStore(paths: p).append(RegistroEvent(at: t0, .created(suggested)))
            t.expectNil(try? Store.open(p).read { try $0.get(Engine.Work.self, "task-s1") } ?? nil, "a suggestion is no work")
            t.expectEqual(chat(p, ["--task", "s1"], as: .agent).code, 1, "the person's alone")
            let accepted = chat(p, ["--task", "s1"])
            t.expect(accepted.text.contains("s1 accepted: task-s1 is ceo's"), accepted.text)
            t.expect(chat(p, ["--task", "s1"]).text.contains("is ceo's already"), "once")
            t.expectEqual(RegistroStore(paths: p).state()["s1"]?.isOpen, false, "settled by the person's word: it waits on them no more")
            t.expectEqual(RegistroStore(paths: p).state().all.filter { $0.item.id == "task-s1" }.map { "\($0.item.title) \($0.item.detail ?? "")" }, ["Build the order page Three bakeries, one page."])
            t.expectEqual(chat(p, ["--task", "nothing"]).code, 1)
            // A question that did not come from the chat is not a suggestion to accept.
            let other = RegistroItem(id: "q2", kind: .question, title: "Which colour?", owner: ItemOwner(project: "shop", role: "ceo"), account: "work", author: "ceo",
                                     source: ItemSource(text: "a question", via: "lampd item new"), createdAt: t0)
            try? RegistroStore(paths: p).append(RegistroEvent(at: t0, .created(other)))
            t.expectEqual(chat(p, ["--task", "q2"]).code, 1, "not the chat's")
        },
        // theirs (adapted): server/src/__tests__/primary-agent.test.ts › primary agent preferences › automatically crowns the first human creation, ignoring provisioned and agent-authored creations
        // theirs (adapted): server/src/__tests__/primary-agent.test.ts › primary agent preferences › arbitrates simultaneous human creations and cannot overwrite an explicit choice
        TestCase("T-O12 primary-agent :52 :61 the first role made is crowned once, the director first; later ones never take it; the person's choice wins") { t in
            var entry = TeamsConfig.Team(mode: .flat, director: nil, roles: ["writer", "editor"])
            entry = TeamsConfig.crowned(entry, joining: ["writer", "editor"])
            t.expectEqual(entry.primary, "writer")
            t.expectEqual(entry.primaryInitialized, true)
            var org = TeamsConfig.Team(mode: .org, director: "ceo", roles: ["coder", "ceo"])
            org = TeamsConfig.crowned(org, joining: ["coder", "ceo"])
            t.expectEqual(org.primary, "ceo", "the director among those made")
            let grown = TeamsConfig.Team(mode: .flat, director: nil, roles: ["writer", "editor", "designer"])
            entry = TeamsConfig.choosing(grown, primary: "writer") ?? grown
            t.expectEqual(TeamsConfig.crowned(entry, joining: ["designer"]).primary, "writer", "a later one never takes it")
            guard let chosen = TeamsConfig.choosing(entry, primary: "editor") else { return t.fail("refused") }
            t.expectEqual(TeamsConfig.crowned(chosen, joining: ["designer"]).primary, "editor", "the person's choice stands")
            t.expectNil(TeamsConfig.choosing(entry, primary: "nobody"))
        },
        // theirs (adapted): server/src/__tests__/primary-agent.test.ts › primary agent preferences › retains paused/error primaries, clears on leave, rejoins when chosen, and preserves stars
        // theirs (adapted): server/src/__tests__/primary-agent.test.ts › primary agent preferences › clears terminated/deleted primaries and rejects terminated targets and explicit removal
        TestCase("T-O12 primary-agent :125 :155 by the verbs: a paused primary stays, an ended one is cleared and nothing crowns another; chosen again, it is; the person's alone") { t in
            let p = home(#"{"shop": {"mode": "flat", "roles": ["writer", "editor"], "account": "work", "primary": "writer", "primaryInitialized": true}}"#)
            func primary(_ more: [String] = [], as asker: RoutineAsker = .person) -> TeamCommand.Output {
                TeamFolderCommand.run(["team", "primary", "--project", "shop"] + more, paths: p, input: { Data() }, asker: asker, now: t0) ?? .init(text: "nil", code: -1)
            }
            t.expectEqual(primary().text, "shop: writer")
            t.expectEqual(primary(["--role", "editor"], as: .agent).code, 1, "the person's to choose")
            t.expectEqual(primary(["--role", "ghost"]).code, 1)
            let keeper = RoleKeeper(paths: p, runs: NoRoleRuns(), now: { t0 })
            _ = RoleCommand.ask(.pause, project: "shop", role: "writer", caller: .person, keeper: keeper)
            t.expectEqual(TeamsConfig.load(p.teamsFile).projects["shop"]?.primary, "writer", "a paused primary stays")
            _ = RoleCommand.ask(.terminate, project: "shop", role: "writer", caller: .person, keeper: keeper)
            let after = TeamsConfig.load(p.teamsFile).projects["shop"]
            t.expectNil(after?.primary, "an ended primary is cleared")
            t.expectEqual(after?.primaryInitialized, true, "and nothing crowns another by itself")
            t.expectEqual(primary(["--role", "writer"]).code, 1, "an ended role cannot be chosen")
            t.expectEqual(primary(["--role", "editor"]).text, "shop: editor, your choice")
            t.expect(chat(p).text.hasPrefix("chat ") && chat(p).text.contains("with editor"), chat(p).text)
        },
    ])
}
