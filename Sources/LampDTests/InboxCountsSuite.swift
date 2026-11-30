import Foundation
import LampBoardCore
@testable import LampDKit
import TestKit

/// The badge and the history (A-A34, A-A30), as the verbs say them.
enum InboxCountsSuite {
    static let t0 = WorkF.t0

    static let suite = TestSuite("lampd: the badge's counts and the runs' history", [
        // theirs: server/src/__tests__/inbox-dismissals.test.ts › inbox dismissals › counts only unread Mine tasks without returning their bodies
        // theirs: server/src/services/inbox-mine-read.test.ts › Mine read composition › keeps tasks and captions when the optional run read fails
        // theirs: server/src/services/inbox-mine-read.test.ts › Mine read composition › keeps parent captions when rich context fails without claiming verified failure state
        TestCase("A-A34: counts without an item's words; what could not be read is said, and the counts are then at least") { t in
            WorkF.with(t) { p in
                WorkF.shop(p)
                WorkF.item(p, "b1", at: t0, title: "Pay the secret invoice 4411?")
                let out = InboxCountsCommand.run(paths: p, json: true, now: t0 + 600)
                t.expect(!out.text.contains("4411") && !out.text.contains("invoice"), out.text)
                let counts = try JSONDecoder().decode(InboxCounts.self, from: Data(out.text.utf8))
                t.expectEqual(counts.unread, counts.needsYou + counts.broken + counts.fyi)
                t.expectEqual(counts.notRead, ["the sessions"], "no beat of the sessions: not claimed")
                t.expect(InboxCountsCommand.run(paths: p, json: false, now: t0 + 600).text.contains("at least"))
                try Data("[]".utf8).write(to: URL(fileURLWithPath: p.rowsFile))
                t.expectEqual(try JSONDecoder().decode(InboxCounts.self, from: Data(InboxCountsCommand.run(paths: p, json: true, now: t0 + 600).text.utf8)).notRead, [])
            }
        },
        // theirs: server/src/__tests__/inbox-mine-routes.test.ts › Mine inbox snapshot routes › owns the 100-task and 200-run bounds and rejects caller filters or unauthorized identities
        TestCase("A-A34: a list is never past its bound, and says there is more") { t in
            let (items, more) = InboxCounts.bounded(Array(0..<250), most: InboxCounts.runsMost, newest: >)
            t.expectEqual(items.count, 200); t.expect(more); t.expectEqual(items.first, 249)
            t.expect(!InboxCounts.bounded(Array(0..<10), most: InboxCounts.tasksMost, newest: >).more)
        },
        TestCase("A-A30: the history of what went wrong, as the verb says it, page after page") { t in
            WorkF.with(t) { p in
                let m = WorkF.Machine(p)
                for n in 1...3 { RetrySuite.taskFailed(p, m, "t\(n)", at: t0 + Double(n) * 10) }
                let json = TaskHistoryCommand.run(paths: p, before: nil, json: true)
                t.expect(json.text.contains("\"t1#1\"") && json.text.contains("Failed run"), json.text)
                t.expectEqual(TaskHistoryCommand.run(paths: p, before: "nonsense", json: false).code, 64)
                t.expect(TaskHistoryCommand.run(paths: p, before: nil, json: false).text.hasPrefix(EngineRowCodec.stamp(t0 + 35)), "the newest first")
            }
        },
        // The integrator's two lines: the verbs answer from the real lampd, as a screen or the person types them.
        TestCase("A-A34, A-A30: lampd inbox --counts and lampd task history answer from the real lampd, with no item's words") { t in
            guard let lampd = RealLampD(t) else { return }
            // Laid out as the real lampd reads its home, not as the fixtures' own.
            let p = LampDPaths.current(environment: [AppConfig.homeOverrideVariable: lampd.home])
            for folder in [p.configDirectory, p.stateDirectory, p.home + "/work/shop"] { try? FileManager.default.createDirectory(atPath: folder, withIntermediateDirectories: true) }
            do {
                WorkF.shop(p)
                WorkF.item(p, "b1", at: t0, title: "Pay the secret invoice 4411?")
                RetrySuite.taskFailed(p, WorkF.Machine(p), "t1", at: t0 + 10)
                let counts = RealLampD.run(lampd.binary, ["inbox", "--counts", "--json"], home: p.home)
                t.expectEqual(counts.code, 0, counts.err)
                let read = try? JSONDecoder().decode(InboxCounts.self, from: Data(counts.out.utf8))
                // The fixtures' clock is not lampd's: what is counted is the desk's case above; here, that the verb answers its figures and no words.
                t.expect(!counts.out.contains("4411") && read != nil, counts.out)
                let history = RealLampD.run(lampd.binary, ["task", "history", "--json"], home: p.home)
                t.expectEqual(history.code, 0, history.err)
                t.expect(history.out.contains("\"t1#1\""), history.out)
            }
        },
    ])
}
