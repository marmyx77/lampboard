import Foundation
import LampBoardCore
@testable import LampDKit
import TestKit

/// `lampd item stats`, the real binary on the real file (D235).
enum ItemStatsCommandSuite {

    static let suite = TestSuite("lampd: item stats", [

        TestCase("the real command: after a day's writes its counts are the hand count, and it writes nothing") { t in
            guard let lampd = RealLampD(t) else { return }
            func new(_ id: String, _ more: [String]) {
                let out = lampd.run(["item", "new", "--project", "shop", "--id", id, "--title", "Private title"] + more)
                t.expectEqual(out.code, 0, out.err)
            }
            let pick = ["--kind", "question", "--option", "a=A", "--option", "b=B", "--recommended", "a", "--deadline", "+60m", "--rule", "copy.tone"]
            for id in ["q1", "q2", "q3"] { new(id, pick) }
            new("o1", ["--kind", "only_you"])
            t.expectEqual(lampd.run(["item", "new", "--project", "sail", "--kind", "question", "--title", "x", "--id", "z"]).code, 0)
            t.expectEqual(lampd.run(["item", "answer", "--item", "q1", "--option", "a", "--device", "iphone"]).code, 0)
            t.expectEqual(lampd.run(["item", "answer", "--item", "q2", "--option", "b", "--device", "iphone"]).code, 0)
            t.expectEqual(lampd.run(["item", "withdraw", "--item", "q3"]).code, 0)
            let file = lampd.home + "/.local/state/lampd/registro.jsonl"
            let before = FileManager.default.contents(atPath: file)
            let out = lampd.run(["item", "stats", "--project", "shop", "--since", "-1d", "--json"])
            t.expectEqual(out.code, 0, out.err)
            let decoder = JSONDecoder()
            decoder.dateDecodingStrategy = .iso8601
            let stats = try? decoder.decode(ItemStats.self, from: Data(out.out.utf8))
            t.expectEqual(stats.map { [$0.total.asked, $0.total.answered, $0.total.withdrawn, $0.total.overruled, $0.total.left] }, [4, 2, 1, 1, 3])
            let rules = try? decoder.decode(RuleStats.self, from: Data(lampd.run(["item", "stats", "--rules", "--json"]).out.utf8))
            t.expectEqual(rules?.groups.first, .init(rule: "copy.tone", counts: .init(proposed: 3, accepted: 2, reversed: 1),
                                                     choices: [.init(option: "a", count: 1), .init(option: "b", count: 1)]))
            for args in [["item", "stats"], ["item", "stats", "--rules"], ["item", "stats", "--json"]] {
                let text = lampd.run(args).out
                t.expect(!text.isEmpty && !text.contains("Private") && !text.contains("q1"), "no content: \(text)")
            }
            t.expectEqual(FileManager.default.contents(atPath: file), before, "counting writes nothing")
        },

        TestCase("the person at a terminal: a decision put away stands, a question put away is a no; a day is a date") { t in
            guard let lampd = RealLampD(t) else { return }
            for (id, kind) in [("d1", "decided"), ("q1", "question")] {
                t.expectEqual(lampd.run(["item", "new", "--project", "shop", "--kind", kind, "--title", "x", "--id", id, "--rule", "copy.tone"]).code, 0)
                t.expectEqual(lampd.run(["item", "close", "--item", id, "--reason", "archived"]).code, 0)
            }
            let decoder = JSONDecoder()
            decoder.dateDecodingStrategy = .iso8601
            let out = lampd.run(["item", "stats", "--rules", "--json", "--since", "2026-01-01"])
            t.expectEqual(out.code, 0, out.err)
            t.expectEqual((try? decoder.decode(RuleStats.self, from: Data(out.out.utf8)))?.total, .init(proposed: 2, accepted: 1, rejected: 1))
            for date in ["2026-01-01", "2026-01-01T00:00:00Z", "-7d", "-12h", "-5m"] {
                t.expectEqual(lampd.run(["item", "stats", "--since", date]).code, 0, date)
            }
            for date in ["2026-13-01", "01/02/2026", "soon", "-d"] { t.expectEqual(lampd.run(["item", "stats", "--since", date]).code, 2, date) }
        },

        TestCase("a kind of work that is a sentence is refused, and so is a date it cannot read") { t in
            guard let lampd = RealLampD(t) else { return }
            let out = lampd.run(["item", "new", "--project", "shop", "--kind", "question", "--title", "x", "--rule", "Pay the bill?"])
            t.expectEqual(out.code, 2)
            t.expect(out.err.contains("--rule"), out.err)
            t.expectEqual(lampd.run(["item", "stats", "--since", "yesterday"]).code, 2)
        },
    ])
}
