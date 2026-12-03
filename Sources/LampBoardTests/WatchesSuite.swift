import Foundation
import LampBoardCore
import TestKit

/// A role's watches on its page (A-M15): those whose work is closed fold apart.
enum WatchesSuite {
    static let suite = TestSuite("A role's watches", [
        // theirs: ui/src/components/SourceResolvedFoldBadge.tsx#SourceResolvedFoldBadge at dadbc495
        TestCase("A-M15 a watch whose work is closed folds apart; one from a lampd before stays") { t in
            let watches = [CrewWatch(item: "a", title: "Release", resolved: false), CrewWatch(item: "b", title: "Menu", resolved: true),
                           CrewWatch(item: "c", title: "Kiosk"), CrewWatch(item: "d", title: "Signs", resolved: true)]
            let fold = CrewWatch.fold(watches)
            t.expectEqual(fold.watching.map(\.item), ["a", "c"])
            t.expectEqual(fold.resolved.map(\.item), ["b", "d"])
        },
        // theirs: ui/src/pages/IssueDetail.tsx#IssueDetail at dadbc495
        TestCase("A-M15 watched work carries its watchdog as a chip and in Details; a watchdog's bug says «Watchdog»") { t in
            var row = WaitingCardSuite.waiting()!
            row.facts?.watchedBy = "ceo"
            row.facts?.watchWords = "Mind the prices."
            let item = InboxItem(row, here: .init(now: RegistroSuite.at(5)))
            t.expect(item.chips.contains("watched by ceo"), "\(item.chips)")
            t.expectEqual(item.details.first { $0.name == "Watchdog" }?.text, "ceo · Mind the prices.")
            t.expectNil(item.origin)
            row.facts?.byWatchdog = true
            t.expectEqual(InboxItem(row, here: .init(now: RegistroSuite.at(5))).origin, "Watchdog")
        },
        TestCase("A-M15 a row's facts carry who watches it, from the machine's word; none watched, none said") { t in
            let item = RegistroSuite.item("q1", .question)
            let state = RegistroState(events: [RegistroSuite.ev(0, .created(item))])
            var context = RegistroInbox.Context(now: RegistroSuite.at(5), heartbeat: RegistroSuite.at(5))
            t.expectNil(state["q1"].flatMap { RegistroInbox.row($0, context: context) }?.facts?.watchedBy)
            context.watch = { $0.item.id == "q1" ? (role: "ceo", words: "Mind the prices.") : nil }
            let facts = state["q1"].flatMap { RegistroInbox.row($0, context: context) }?.facts
            t.expectEqual(facts?.watchedBy, "ceo")
            t.expectEqual(facts?.watchWords, "Mind the prices.")
        },
        TestCase("A-M15 a give's watchdog is a role's slug, its words a length; only a give has one") { t in
            t.expectNil(CrewAsk(.give, project: "shop", role: "qa", text: "Go", watch: CrewGiveWatch(role: "ceo", words: "Mind it")).problem)
            t.expectEqual(CrewAsk(.give, project: "shop", role: "qa", text: "Go", watch: CrewGiveWatch(role: "../x")).problem, "a watchdog is a role, by its slug")
            t.expectEqual(CrewAsk(.model, project: "shop", role: "qa", text: "default", watch: CrewGiveWatch(role: "ceo")).problem, "only a give has a watchdog")
        },
    ])
}
