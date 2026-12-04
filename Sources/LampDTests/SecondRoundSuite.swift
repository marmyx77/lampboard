import Foundation
@testable import LampBoardCore
@testable import LampDKit
import TestKit

/// The second Mac round of 4 December 2026 on 3.0.93 (rows 47, 49, 50, 51): what lampd said or
/// carried that was not what happened.
enum SecondRoundSuite {

    static let t0 = RunSuite.t0
    typealias Machine = WorkF.Machine

    static let png = Data([0x89, 0x50, 0x4E, 0x47, 0x0D, 0x0A, 0x1A, 0x0A]) + Data(repeating: 1, count: 64)

    static let suite = TestSuite("lampd: the second Mac round of 04/12", [

        TestCase("Row 47: a picture sent in a team's chat reaches the role that is woken for it, by its path") { t in
            let p = ReadyTeamChatSuite.frontDesk()
            let item = ChatDesk.item("desk")
            t.expectEqual(ReadyTeamChatSuite.chat(p, "desk", ["--welcome"], at: 1).code, 0)
            guard let file = try? ItemFiles(paths: p).store(png, item: item, name: "zebra.png"),
                  let path = ItemFiles(paths: p).path(item: item, file: file.id) else { return t.fail("not stored") }
            let said = try? FirstTaskWakesSuite.desk(p).take(RegistroAction(item: item, verb: .say, text: "Which animal is it?", files: [file.id]),
                                                            device: "mac", now: t0.addingTimeInterval(300))
            t.expectNil(said ?? nil, "said, with the picture")
            for s: Double in [301.0, 400] { PersonsYesRunSuite.due(p, at: s) }
            let heard = FirstTaskWakesSuite.wakes(p, item: item).filter { WakeDesk.reason($0) == .commented }
            t.expectEqual(heard.count, 1, "the words, once")
            guard let wake = heard.first else { return }
            // What the run reads under «Said to you»: the words, and where the picture is.
            let read = WakeDesk.said(wake) ?? ""
            t.expect(read.contains("Which animal is it?"), read)
            t.expect(read.contains(path), "the picture's path: \(read)")
            // A picture with no words is still said.
            let only = WakeDesk.make(.init(project: "desk", role: "front-desk"), .commented, source: .onDemand, item: item,
                                     payload: .object(["text": .string(""), "message": .string("m"), "pictures": .array([.string(path)])]),
                                     by: .person, "you", key: "k", at: t0)
            t.expect(WakeDesk.said(only)?.contains(path) == true, "\(WakeDesk.said(only) ?? "nothing")")
        },

        TestCase("Row 50: an item whose conversation is known, of a project whose folder is gone, says gone and takes no words") { t in
            let p = TeamSuite.home()
            let folder = p.home + "/Development/squad"
            try? FileManager.default.createDirectory(atPath: folder, withIntermediateDirectories: true)
            let session = "0b582466-1111-4aaa-8bbb-000000000050"
            let transcripts = p.claudeDirectory + "/projects/-squad"
            try? FileManager.default.createDirectory(atPath: transcripts, withIntermediateDirectories: true)
            _ = FileManager.default.createFile(atPath: transcripts + "/\(session).jsonl", contents: Data(#"{"cwd":"\#(folder)"}"#.utf8 + [10]))
            let made = RegistroItem(id: "squad-1", kind: .question, title: "Did you write NOTE.md?", owner: ItemOwner(project: "squad", chain: [session]),
                                    account: "default", author: "agent", source: ItemSource(text: "q", via: "ask_person"), createdAt: t0)
            try? RegistroStore(paths: p).append(RegistroEvent(at: t0, .created(made)))
            func route() -> ItemRoute? {
                let state = RegistroStore(paths: p).state()
                return state["squad-1"].map { ItemReach(paths: p, state: state).route($0) }
            }
            t.expectEqual(route()?.kind, .rest, "its folder is there: at rest")
            try? FileManager.default.removeItem(atPath: folder)
            let gone = route()
            t.expectEqual(gone?.kind, ItemRoute.State.none, "\(gone?.sentence ?? "-")")
            t.expectEqual(gone?.gone, true)
            t.expect(gone?.why?.contains(folder) == true, gone?.why ?? "-")
        },

        TestCase("Row 51: a start refused for a missing folder is closed by the run that passes once it is back") { t in
            WorkF.with(t) { p in
                WorkF.shop(p)
                let m = Machine(p)
                try m.executor.ledger.transact(now: t0) { tx in
                    var one = RunSuite.spec(p, "a")
                    one.folder = p.home + "/gone"
                    let record = TaskRecord(id: "a", spec: one, origin: .person, status: .ready, at: t0)
                    try tx.put(record)
                    _ = try TaskExecutor.queue(tx, record, by: "t")
                }
                _ = m.executor.dispatchDue(now: t0 + 1, enabled: [])
                func open() -> Int { m.registro().all.filter { $0.item.title == "a cannot start" && $0.isOpen }.count }
                t.expectEqual(open(), 1, "said")
                try? FileManager.default.createDirectory(atPath: p.home + "/gone", withIntermediateDirectories: true)
                _ = m.executor.resume(id: "a", now: t0 + 10)
                let again = m.executor.dispatchDue(now: t0 + 11, enabled: [])
                t.expect(again.values.contains { if case .launched = $0 { return true } else { return false } }, "\(again)")
                _ = m.run(t0 + 20)
                t.expectEqual(open(), 0, "it ran: the card that said it cannot start is closed")
            }
        },

        TestCase("Row 49: a first task's run refused for its folder says the folder, not «stopped»") { t in
            let words = InterviewRun.of(status: "failed", run: "cancelled", code: "queued_run_claim_rejected", held: false,
                                        detail: "/home/dev/gone is not a folder here").words(role: "chief")
            t.expectEqual(words?.title, "chief could not start")
            t.expect(words?.text.contains("/home/dev/gone is not a folder here") == true, words?.text ?? "-")
            t.expectEqual(words?.tryAgain, true)
            let stopped = InterviewRun.of(status: "failed", run: "cancelled", code: nil, held: false).words(role: "chief")
            t.expectEqual(stopped?.title, "chief was stopped", "a run somebody stopped is still said so")
        },
    ])
}
