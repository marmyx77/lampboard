import Foundation
import LampBoardCore
import TestKit

/// The Hub column's foot as it was decided on 5 December 2026: Routines, Made and
/// Usage as icons named on hover, and «I'm away» apart on the right as a pill.
enum ColumnFootSuite {

    static let suite = TestSuite("Hub column foot: Routines, Made, Usage, the away pill", [

        TestCase("«Recurring» is called Routines, in the foot and on its page") { t in
            t.expectEqual(ColumnFootWords.routines.name, "Routines")
            t.expectEqual(RecurringList.heading, "Routines")
            t.expectEqual(ColumnFootWords.all.map(\.name), ["Routines", "Made", "Usage"])
            t.expect(!ColumnFootWords.all.contains { $0.name.lowercased().contains("recurring") }, "no «Recurring» left in the foot")
        },

        TestCase("each icon has a symbol of its own and keeps the identifier the UI tests find") { t in
            t.expectEqual(ColumnFootWords.all.map(\.id), ["hub.column.recurring", "hub.column.made", "hub.column.usage"])
            t.expectEqual(ColumnFootWords.all.map(\.symbol), ["arrow.triangle.2.circlepath", "tray.full", "chart.bar"])
            t.expectEqual(Set(ColumnFootWords.all.map(\.symbol)).count, 3)
        },

        TestCase("the away pill: a moon, «I'm away», and once away «Away · I'm back», filled") { t in
            let here = ColumnFootWords.away(false)
            t.expectEqual([here.text, here.symbol], ["I'm away", "moon"])
            t.expectEqual(here.filled, false)
            let away = ColumnFootWords.away(true)
            t.expectEqual([away.text, away.symbol], ["Away · I'm back", "moon.fill"])
            t.expectEqual(away.filled, true)
            t.expectEqual(ColumnFootWords.awayID, "hub.column.away")
        },

    ])
}
