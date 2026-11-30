import Foundation
import LampBoardCore
@testable import LampDKit
import TestKit

/// A card of lampd's own, its step pressed on the Mac or the phone (D346): the same verbs as the
/// command line, and nothing else.
enum CardStepSuite {

    static let t0 = WorkF.t0
    typealias Machine = WorkF.Machine

    static func failedCard(_ m: Machine) -> RegistroState.Entry? { AttentionDeskSuite.cards(m, AttentionDesk.failedPrefix).first }

    static let suite = TestSuite("lampd: a card's step, pressed", [

        TestCase("A-A16: «Try once more» on a failed run's card starts one run, as `task retry` would; pressed again it is the same run; the card goes with it") { t in
            WorkF.with(t) { p in
                let m = RetrySuite.machine(p)
                RetrySuite.taskFailed(p, m, "t1", failure: WorkF.busy)
                m.executor.dispatchDue(now: t0 + 35, enabled: []); _ = m.run(t0 + 36, failure: WorkF.busy)
                m.executor.dispatchDue(now: t0 + 100, enabled: []); _ = m.run(t0 + 101, failure: WorkF.busy)
                guard let card = failedCard(m) else { return t.fail("no card") }
                let row = InboxList.rows(RegistroInboxJSON.payload(RegistroInbox(state: m.registro(), context: .init(now: t0 + 2000, heartbeat: t0 + 2000))))
                    // A problem shows after its grace.
                    .first { $0.id == card.item.id }
                t.expect(row?.facts?.verbs.contains("step") == true, "its machine says it runs it")
                var desk = ItemDesk(paths: p)
                desk.caller = { .person }
                let before = m.runs().count
                let press = RegistroAction(item: card.item.id, verb: .step)
                t.expectNil(desk.step(press, now: t0 + 300, executor: { m.executor }))
                t.expectEqual(m.runs().count, before + 1, "one new run")
                t.expect(desk.step(press, now: t0 + 301, executor: { m.executor })?.why.hasSuffix("is still going") == true, "pressed again: the run it started goes")
                t.expectEqual(m.runs().count, before + 1, "and no second one")
                _ = m.executor.claim(id: "t1", run: before + 1, now: t0 + 302)
                m.executor.dispatchDue(now: t0 + 303, enabled: [])
                t.expectNil(failedCard(m), "the newer run is the answer")
                t.expectEqual(desk.step(press, now: t0 + 304, executor: { m.executor })?.code, .closed)
            }
        },

        TestCase("refused: an agent, an item with no step, a step lampd did not write, a step in another shape") { t in
            WorkF.with(t) { p in
                let m = RetrySuite.machine(p)
                RetrySuite.taskFailed(p, m, "t1", failure: WorkF.busy)
                m.executor.dispatchDue(now: t0 + 35, enabled: []); _ = m.run(t0 + 36, failure: WorkF.busy)
                m.executor.dispatchDue(now: t0 + 100, enabled: []); _ = m.run(t0 + 101, failure: WorkF.busy)
                guard let card = failedCard(m) else { return t.fail("no card") }
                var desk = ItemDesk(paths: p)
                desk.caller = { .agent("a run of shop") }
                let before = m.runs().count
                t.expect(desk.step(RegistroAction(item: card.item.id, verb: .step), now: t0 + 300, executor: { m.executor })?.why.hasPrefix("only the person") == true, "an agent")
                desk.caller = { .person }
                func filed(_ id: String, author: String, step: String) {
                    var item = RegistroItem(id: id, kind: .problem, title: id, owner: ItemOwner(project: "shop", role: nil), account: "-", author: author,
                                            source: ItemSource(text: id, via: ItemSource.executor), createdAt: t0 + 200)
                    item.step = step
                    try? RegistroStore(paths: p).append([RegistroEvent(at: t0 + 200, .created(item))])
                }
                filed("forged", author: "an agent", step: "lampd task retry --id t1")
                filed("shell", author: "lampd", step: "lampd task retry --id t1; touch /tmp/x")
                filed("plain", author: "lampd", step: "open the dashboard")
                for id in ["forged", "shell", "plain"] {
                    t.expectEqual(desk.step(RegistroAction(item: id, verb: .step), now: t0 + 300, executor: { m.executor })?.why, "\(id) has no step lampd runs", id)
                }
                t.expectEqual(desk.step(RegistroAction(item: "nobody", verb: .step), now: t0 + 300, executor: { m.executor })?.code, .notFound)
                t.expectEqual(m.runs().count, before, "nothing ran")
            }
        },

        TestCase("A-A21: «Try now» on a role in error runs its test, and says why when it does not pass") { t in
            WorkF.with(t) { p in
                var item = RegistroItem(id: "role-error-x", kind: .problem, title: "qa of shop is in error", detail: "500", owner: ItemOwner(project: "shop", role: "qa"),
                                        account: "-", author: "lampd", source: ItemSource(text: "500", via: ItemSource.executor), createdAt: t0)
                item.step = "lampd role test --project shop --role qa"
                try? RegistroStore(paths: p).append([RegistroEvent(at: t0, .created(item))])
                var desk = ItemDesk(paths: p)
                desk.caller = { .person }
                var asked: [String] = []
                let press = RegistroAction(item: "role-error-x", verb: .step)
                t.expectNil(desk.step(press, now: t0 + 1, roleTest: { asked.append("\($0)/\($1)"); return TeamCommand.Output(text: "qa is ready", code: 0) }))
                t.expectEqual(asked, ["shop/qa"])
                t.expectEqual(desk.step(press, now: t0 + 2, roleTest: { _, _ in TeamCommand.Output(text: "qa: the service said 500\nmore", code: 1) })?.why, "qa: the service said 500")
            }
        },

        TestCase("over the real lampd mac-link: the line is taken by the desk, and where nothing can start a run it says why") { t in
            guard let lampd = RealLampD(t) else { return }
            let paths = LampDPaths.current(environment: ["HOME": lampd.home, "LAMPBOARD_HOME": lampd.home])
            try? LampDPaths.makeDirectory(paths.stateDirectory)
            var item = RegistroItem(id: "failed-t1", kind: .problem, title: "Task t1 failed", owner: ItemOwner(project: "shop", role: nil), account: "-", author: "lampd",
                                    source: ItemSource(text: "x", via: ItemSource.executor), createdAt: Date())
            item.step = "lampd task retry --id t1"
            // An hour old: past a problem's grace, so its row is sent.
            try? RegistroStore(paths: paths).append([RegistroEvent(at: Date().addingTimeInterval(-3600), .created(item))])
            let answers = CardRoadSuite.link(lampd, [MacToNode(item: RegistroAction(item: "failed-t1", verb: .step), at: Date())])
            let refused = answers.compactMap(\.refused).first
            t.expectEqual(refused?.item, "failed-t1")
            t.expect(refused.map { $0.why.contains("systemd") || $0.why.contains("no task t1") } == true, refused?.why ?? "nothing said")
            let inbox = answers.compactMap(\.inbox).last
            t.expect(inbox?.can?.contains("step") == true, "the machine says it runs steps")
            t.expect(inbox.map(InboxList.rows)?.first { $0.id == "failed-t1" }?.facts?.verbs.contains("step") == true, "and this card's")
        },
    ])
}
