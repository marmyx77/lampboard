import Foundation
import LampBoardCore
import TestKit

/// A card of lampd's own on the page: its step a button, of the three verbs only (D346).
enum CardStepPageSuite {

    typealias R = RegistroSuite
    static let can = Set(RegistroInboxJSON.can)

    static func page(_ step: String?, kind: ItemKind = .problem, author: String = "lampd", via: String = ItemSource.executor, can: Set<String> = can, proven: Bool = true) -> InboxItem? {
        var item = RegistroItem(id: "c", kind: kind, title: "Search index failed 3 times", owner: ItemOwner(project: "docs-site", role: "docs"), account: "-",
                                author: author, source: ItemSource(text: "out of memory", via: via), createdAt: R.at(0))
        item.step = step
        let inbox = RegistroInbox(state: RegistroState(events: [RegistroEvent(at: R.at(0), .created(item))]), context: .init(now: R.at(20), heartbeat: R.at(20), proven: { _ in proven }))
        return InboxList.rows(RegistroInboxJSON.payload(inbox)).first.map { InboxItem($0, here: .init(now: R.at(20), calendar: ItemPageSuite.utc, can: can)) }
    }

    static let suite = TestSuite("A card's step on its page", [

        TestCase("the three steps lampd writes, read back; anything else is no step") { t in
            t.expectEqual(CardStep.of("lampd task retry --id t1"), .retry(task: "t1"))
            t.expectEqual(CardStep.of("lampd task resume --id docs/search-1"), .resume(task: "docs/search-1"))
            t.expectEqual(CardStep.of("lampd role test --project shop --role qa"), .roleTest(project: "shop", role: "qa"))
            // A role in error: its card's step is «Clear error», run by the person's press (T-L20, Paperclip's clear-error).
            let clear = CardStep.of("lampd role clear --project shop --role qa")
            t.expectEqual(clear, .roleClear(project: "shop", role: "qa"))
            t.expectEqual(clear?.label, "Clear error")
            t.expectEqual(clear?.runs, true)
            t.expectEqual(clear?.drops, false)
            t.expectNil(CardStep.of("lampd role clear --project shop"))
            for bad in ["lampd task retry --id t1; rm -rf ~", "lampd task retry --id $(id)", "lampd task retry --id", "lampd task retry --id t1 --run 3",
                        "lampd task stop --id t1", "sudo lampd task retry --id t1", "lampd role test --project shop", "lampd task retry --id -x", nil] {
                t.expectNil(CardStep.of(bad), bad ?? "nil")
            }
        },

        TestCase("A-A16, A-A19: the step a choice where its machine runs it, with the mock's words and key; no command to copy beside it; A-A21's «Try now» waits (S2)") { t in
            let retry = page("lampd task retry --id t1")
            // Mock 2: «Drop it» beside it, and the step is lampd's proposal once there are two.
            t.expectEqual(retry?.options.map { [$0.key ?? "", $0.button.title, $0.detail ?? "", $0.proposed ? "*" : ""] },
                          [["1", "Try once more", "Starts one new run", "*"], ["2", "Drop it", "", ""]])
            t.expectEqual(retry?.options.first?.button.act, .step)
            t.expectEqual(retry?.options.last?.button.act, .drop)
            t.expectEqual(page("lampd task resume --id t1")?.options.map(\.button.title), ["Go on from there", "Drop it"])
            // A task held because it could not start (E-F13): the person's card says «Try again», never a command to type.
            t.expectEqual(page("lampd task resume --id t1", kind: .onlyYou)?.options.map { [$0.button.title, $0.detail ?? ""] },
                          [["Try again", "Starts it again, as it is set up now"], ["Drop it", ""]])
            t.expectEqual(page("lampd task resume --id t1", kind: .onlyYou)?.steps.count, 0, "not a command to copy")
            t.expectEqual(page("lampd task retry --id t1", can: can.subtracting(["drop"]))?.options.map { [$0.button.title, $0.proposed ? "*" : ""] },
                          [["Try once more", ""]], "an older lampd: the step alone")
            t.expect(retry?.actions.contains { $0.act == .step } == false, "once")
            t.expectEqual(retry?.steps.count, 0, "not a command to copy")
            // S2: «Try now» spends a hello no cap counts yet: a command to copy, not a button.
            let role = page("lampd role test --project shop --role qa")
            t.expect(role?.options.contains { $0.button.act == .step } == false, "\(role?.options.map(\.button.title) ?? [])")
            t.expectEqual(role?.steps.first?.command, "lampd role test --project shop --role qa")
        },

        TestCase("no button where its machine does not run steps, lampd did not write the card, or lampd did not seal its step (S1): the step is there to copy, as ever") { t in
            for item in [page("lampd task retry --id t1", can: can.subtracting(["step"])), page("lampd task retry --id t1", author: "an agent"),
                         page("lampd task retry --id t1", via: "ask_person"), page("lampd task retry --id t1", proven: false)] {
                t.expect(item?.options.contains { $0.button.act == .step || $0.button.act == .drop } == false, "\(item?.options.map(\.button.title) ?? [])")
                t.expectEqual(item?.steps.first?.command, "lampd task retry --id t1")
            }
        },
        TestCase("A-A22: the lead's page says what comes with it, counted once, in the mock's words; a row that comes with another, or a run alone, says nothing") { t in
            func lampd(_ id: String, _ key: String, title: String) -> RegistroEvent {
                var item = R.item(id, .problem, role: "dev", via: ItemSource.executor, identity: key, author: "lampd")
                item.title = title
                return R.ev(0, .created(item))
            }
            func page(_ id: String, _ events: [RegistroEvent]) -> InboxItem? {
                let inbox = RegistroInbox(state: RegistroState(events: events), context: .init(now: R.at(20), heartbeat: R.at(20)))
                let payload = RegistroInboxJSON.payload(inbox)
                return (payload.rows + (payload.more ?? [])).first { $0.id == id }.map { InboxItem($0, here: .init(now: R.at(20), calendar: ItemPageSuite.utc, can: can)) }
            }
            let run = lampd("run", "executor:failed:exit/dev", title: "Search index failed 3 times")
            let held = lampd("held", "attention:blocker:w1", title: "Release of the docs holds 1 piece of work")
            let comes = page("run", [run, held])?.comes
            t.expectEqual(comes?.title, "Comes with it")
            t.expectEqual(comes?.hint, "counted once")
            t.expectEqual(comes?.rows.map(\.id), ["held"])
            t.expectEqual(comes?.rows.first?.text, "Release of the docs waits for it")
            t.expectEqual(comes?.rows.first?.small, "Blocker, goes on when it passes", "mock 2's words (InboxList.comesLines)")
            t.expectNil(page("held", [run, held])?.comes, "it comes with another: its list folds it")
            t.expectNil(page("run", [run])?.comes, "alone")
            // From the Mac's several machines: the ids carry the machine, the obligation's too.
            let one = RegistroInboxJSON.payload(RegistroInbox(state: RegistroState(events: [run, held]), context: .init(now: R.at(20), heartbeat: R.at(20))))
            let merged = RegistroInboxJSON.merge(["node-a": one])
            let lead = merged.flatMap { ($0.rows + ($0.more ?? [])).first { $0.id == "node-a/run" } }
            let there = lead.map { InboxItem($0, here: .init(now: R.at(20), calendar: ItemPageSuite.utc, can: can)) }?.comes
            t.expectEqual(there?.rows.map(\.id), ["node-a/held"], "merged from a machine")
        },

        TestCase("A-A06: nobody on it for a week says so, and why it came; a month with nothing says it too; the newer word of anybody counts") { t in
            func item(_ days: Double, route: ItemRoute?, said: Double? = nil) -> InboxItem? {
                let created = RegistroItem(id: "q", kind: .question, title: "Who reads the weekly report?", owner: ItemOwner(project: "infra", role: nil, chain: route == nil ? [] : ["s1"]),
                                           account: "-", author: "agent", source: ItemSource(text: "x", via: "ask_person"), createdAt: R.at(0))
                var events = [RegistroEvent(at: R.at(0), .created(created))]
                if let said { events.append(RegistroEvent(at: R.at(said * 1440), .said(item: "q", message: ItemMessage(id: "m", by: "agent", text: "still?", at: R.at(said * 1440)), back: false))) }
                let now = R.at(days * 1440)
                let inbox = RegistroInbox(state: RegistroState(events: events), context: .init(now: now, heartbeat: now, route: { _ in route }))
                return InboxList.rows(RegistroInboxJSON.payload(inbox)).first.map { InboxItem($0, here: .init(now: now, calendar: ItemPageSuite.utc, can: can)) }
            }
            let nobody = ItemRoute(.none, name: "infra", why: "infra has no conversation")
            t.expectNil(item(6, route: nobody)?.age)
            t.expectEqual(item(8, route: nobody)?.age?.chip, "Nobody on it for 8 days")
            t.expect(item(8, route: nobody)?.chips.contains("Nobody on it for 8 days") == true, "on the page")
            t.expect(item(8, route: nobody)?.notes.contains("Nobody took it in 7 days, so it came to you.") == true, "and why")
            t.expectNil(item(8, route: InboxModelSuite.live)?.age, "somebody is on it")
            t.expectEqual(item(31, route: InboxModelSuite.live)?.age?.stale, .aged)
            t.expectNil(item(31, route: InboxModelSuite.live, said: 20)?.age, "a newer word is activity")
        },
    ])
}
