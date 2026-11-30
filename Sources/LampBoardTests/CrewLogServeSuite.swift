import Foundation
import LampBoardCore
import TestKit

/// The machine «test» answers the Log tab as lampd's pages do: a filter, a try, what came before.
enum CrewLogServeSuite {
    static let t0 = CrewWordsSuite.t0

    static func entry(_ seq: Int, _ kind: RunLogEntry.Kind, _ text: String, tool: String? = nil) -> RunLogEntry {
        RunLogEntry(seq: seq, at: t0.addingTimeInterval(Double(seq)), kind: kind, text: text, tool: tool)
    }

    /// Twelve entries of the second try, three of the first: the mock's.
    static let pages: [RunLogPage] = [
        RunLogPage(run: "coder-1#2", attempt: 1, state: .live, entries: (1...12).map { n -> RunLogEntry in
            n % 4 == 0 ? entry(n, .tool, "src/\(n).ts", tool: "Read") : n == 7 ? entry(n, .error, "1 failed") : entry(n, .say, "line \(n)")
        }, asOf: t0, keptDays: 30),
        RunLogPage(run: "coder-1#1", attempt: 1, state: .complete, entries: [entry(1, .note, "First try"), entry(2, .tool, "retry.ts", tool: "Read"), entry(3, .error, "lab restarted")], asOf: t0, keptDays: 30),
    ]

    static let suite = TestSuite("Team pages: a log held whole, paged as lampd pages it", [

        TestCase("its end first, with what came before a click away; that click brings it (E-E19)") { t in
            let first = CrewLogServe.page(pages, RunLogQuery(run: "coder-1#2"), size: 10)
            t.expectEqual(first?.entries.map(\.seq), Array(3...12))
            t.expectEqual(first?.earlier, true)
            t.expectEqual(first?.start, 3)
            let before = CrewLogServe.page(pages, RunLogQuery(run: "coder-1#2", before: 3), size: 10)
            t.expectEqual(before?.entries.map(\.seq), [1, 2])
            t.expectEqual(before?.earlier, false)
            t.expectEqual(CrewLogServe.page(pages, RunLogQuery(run: "coder-1#2", from: 13), size: 10)?.entries.count, 0, "nothing new")
        },

        TestCase("Tools, Errors and words found each leave out the rest; another try is its own log (E-Q18)") { t in
            t.expectEqual(CrewLogServe.page(pages, RunLogQuery(run: "coder-1#2", show: .tools), size: 10)?.entries.map(\.seq), [4, 8, 12])
            t.expectEqual(CrewLogServe.page(pages, RunLogQuery(run: "coder-1#2", show: .errors), size: 10)?.entries.map(\.seq), [7])
            t.expectEqual(CrewLogServe.page(pages, RunLogQuery(run: "coder-1#2", find: "LINE 1"), size: 10)?.entries.map(\.seq), [1, 10, 11])
            t.expectEqual(CrewLogServe.page(pages, RunLogQuery(run: "coder-1#2", find: "read"), size: 10)?.entries.map(\.seq), [4, 8, 12], "a tool's name is found too")
            let first = CrewLogServe.page(pages, RunLogQuery(run: "coder-1#1", attempt: 1), size: 10)
            t.expectEqual(first?.entries.map(\.text), ["First try", "retry.ts", "lab restarted"])
            t.expectEqual(first?.state, .complete)
            t.expectNil(CrewLogServe.page(pages, RunLogQuery(run: "nobody#1"), size: 10))
        },
    ])
}
