import Foundation
@testable import LampBoardCore
@testable import LampDKit
import TestKit

/// A watch whose work is closed (A-M15): the role's page says so, for the Mac to fold it.
enum WatchFoldSuite {
    static let t0 = RecoverLaneSuite.t0

    static let suite = TestSuite("lampd: a watch whose work is closed", [
        // theirs: ui/src/components/SourceResolvedFoldBadge.tsx#SourceResolvedFoldBadge at dadbc495
        TestCase("A-M15 a role's page marks a watch resolved once its work is closed, and not before") { t in
            WorkF.with(t) { p in
                try RecoverLaneSuite.watched(p)
                let before = CrewRead(paths: p, now: t0 + 10).page("shop", "ceo")?.watches
                t.expectEqual(before?.map(\.item), ["a"])
                t.expectEqual(before?.first?.resolved, false, "its work is open")
                try RegistroStore(paths: p).append([RegistroEvent(at: t0 + 20, .closed(item: "a", reason: .done, by: "mac"))])
                let after = CrewRead(paths: p, now: t0 + 30).page("shop", "ceo")?.watches
                t.expectEqual(after?.first?.resolved, true, "its work is done")
            }
        },
        // theirs: ui/src/components/issue-properties/IssueProperties.tsx#IssueProperties at dadbc495
        TestCase("A-M15 the Inbox is told who watches a piece of work and with what words; a watchdog's bug says where it comes from") { t in
            WorkF.with(t) { p in
                try RecoverLaneSuite.watched(p)
                let filed = WatchdogCommand.bug(paths: p, from: "b", title: "The menu is blank", detail: nil, evidence: ["https://example.com/menu"],
                                                role: .init(project: "shop", role: "ceo"), watching: "a", now: t0 + 5)
                t.expectEqual(filed.code, 0, filed.text)
                let state = RegistroStore(paths: p).state()
                let context = ItemReach.context(paths: p, state: state, now: t0 + 10, heartbeat: nil)
                // lampd tells the Inbox who watches what; the row's facts are the Core's (WatchesSuite).
                let watch = state["a"].flatMap { context.watch($0) }
                t.expectEqual(watch?.role, "ceo")
                t.expectEqual(watch?.words, "Mind the release date.")
                t.expectNil(state["b"].flatMap { context.watch($0) }, "a part is watched with its whole, and says nothing of its own")
                let bug = state.all.first { $0.item.source.via == "watchdog" }.flatMap { RegistroInbox.row($0, context: context) }
                t.expectEqual(bug?.facts?.byWatchdog, true)
            }
        },
        // theirs: ui/src/components/NewIssueDialog.tsx#NewIssueDialog at dadbc495
        TestCase("A-M15 a task given with a watchdog is an item of the role's, assigned to it and watched, in one ask; a watchdog not of the team makes nothing; without one, a wake as before") { t in
            WorkF.with(t) { p in
                CheckoutSuite.team(p, items: [])
                let desk = CrewDesk(paths: p, environment: ["HOME": p.home], caller: .person)
                let before = RegistroStore(paths: p).state().all.count
                let refused = desk.answer(CrewAsk(.give, project: "shop", role: "qa", text: "Check the menu", watch: CrewGiveWatch(role: "nobody")))
                t.expectEqual(refused.ok, false)
                t.expectEqual(RegistroStore(paths: p).state().all.count, before, "nothing made")
                let given = desk.answer(CrewAsk(.give, project: "shop", role: "qa", text: "Check the menu\nEvery page of it", watch: CrewGiveWatch(role: "ceo", words: "Mind the prices.")))
                t.expectEqual(given.ok, true, given.words ?? "")
                let made = RegistroStore(paths: p).state().all.filter { $0.item.owner.project == "shop" && $0.item.owner.role == "qa" && $0.item.author == "you" }
                t.expectEqual(made.map(\.item.title), ["Check the menu"])
                guard let id = made.first?.item.id else { return }
                t.expect(given.words?.contains(id) == true, given.words ?? "")
                let (work, watches) = try Store.open(p).read { tx in (try tx.get(Engine.Work.self, id), try WatchdogDesk.all(tx)) }
                t.expectEqual(work?.role, "qa", "assigned to it")
                t.expectEqual(watches.map { "\($0.item) \($0.role) \($0.instructions ?? "-")" }, ["\(id) ceo Mind the prices."])
                let plain = desk.answer(CrewAsk(.give, project: "shop", role: "qa", text: "Tidy up"))
                t.expectEqual(RegistroStore(paths: p).state().all.filter { $0.item.title == "Tidy up" }.count, 0, "a plain give is a wake: \(plain.words ?? "")")
            }
        },
    ])
}
