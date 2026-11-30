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

    /// The card's row, read as lampd reads it for the Mac and the phone; a problem shows after its grace.
    static func row(_ p: LampDPaths, _ id: String) -> InboxList.Row? {
        let state = RegistroStore(paths: p).state()
        return InboxList.rows(RegistroInboxJSON.payload(RegistroInbox(state: state, context: ItemReach.context(paths: p, state: state, now: t0 + 2000, heartbeat: t0 + 2000))))
            .first { $0.id == id }
    }

    /// A card as lampd's own would be, filed by hand; sealed when said.
    @discardableResult
    static func filed(_ p: LampDPaths, _ id: String, project: String = "shop", role: String? = nil, author: String = "lampd", step: String, sealed: Bool, proof: String? = nil) -> RegistroItem {
        var item = RegistroItem(id: id, kind: .problem, title: "Task t1 failed", owner: ItemOwner(project: project, role: role), account: "-", author: author,
                                source: ItemSource(text: id, via: ItemSource.executor), createdAt: t0 + 200)
        item.step = step
        if sealed { item = CardProof(paths: p).seal(item) }
        if let proof { item.stepProof = proof }
        try? RegistroStore(paths: p).append([RegistroEvent(at: t0 + 200, .created(item))])
        return item
    }

    static let suite = TestSuite("lampd: a card's step, pressed", [

        TestCase("A-A16: «Try once more» on a failed run's card starts one run, as `task retry` would; pressed again it is the same run; the card goes with it") { t in
            WorkF.with(t) { p in
                let m = RetrySuite.machine(p)
                RetrySuite.taskFailed(p, m, "t1", failure: WorkF.busy)
                m.executor.dispatchDue(now: t0 + 35, enabled: []); _ = m.run(t0 + 36, failure: WorkF.busy)
                m.executor.dispatchDue(now: t0 + 100, enabled: []); _ = m.run(t0 + 101, failure: WorkF.busy)
                guard let card = failedCard(m) else { return t.fail("no card") }
                t.expect(card.item.stepProof != nil, "lampd seals the step it writes")
                let row = row(p, card.item.id)
                t.expect(row?.facts?.verbs.contains("step") == true, "its machine says it runs it")
                var desk = ItemDesk(paths: p)
                desk.caller = { .person }
                let before = m.runs().count
                let press = RegistroAction(item: card.item.id, verb: .step)
                // Two presses at once, from the Mac and the phone: one run.
                let said = Locked<[ItemRefusal?]>([])
                DispatchQueue.concurrentPerform(iterations: 2) { _ in
                    let one = desk.step(press, now: t0 + 300, executor: { m.executor })
                    said.with { $0.append(one) }
                }
                t.expectEqual(said.value.filter { $0 == nil }.count, 1, "one of them starts it: \(said.value.compactMap { $0?.why })")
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

        TestCase("S1: a card with lampd's name and the executor's road, unsealed or sealed by somebody else, is no step: nothing runs") { t in
            WorkF.with(t) { p in
                let m = RetrySuite.machine(p)
                RetrySuite.taskFailed(p, m, "t1", failure: WorkF.busy)
                m.executor.dispatchDue(now: t0 + 35, enabled: []); _ = m.run(t0 + 36, failure: WorkF.busy)
                m.executor.dispatchDue(now: t0 + 100, enabled: []); _ = m.run(t0 + 101, failure: WorkF.busy)
                var desk = ItemDesk(paths: p)
                desk.caller = { .person }
                let before = m.runs().count
                filed(p, "forged", step: "lampd task retry --id t1", sealed: false)
                filed(p, "made-up", step: "lampd task retry --id t1", sealed: false, proof: "decision-spec-v1." + String(repeating: "0", count: 64))
                // Sealed for another step, then the step changed: the seal is of what lampd wrote.
                var moved = CardProof(paths: p).seal(RegistroItem(id: "moved", kind: .problem, title: "Task t2 failed", owner: ItemOwner(project: "shop", role: nil), account: "-",
                                                                   author: "lampd", source: ItemSource(text: "x", via: ItemSource.executor), createdAt: t0 + 200, step: "lampd task retry --id t2"))
                t.expect(moved.stepProof != nil, "sealed for t2")
                moved.step = "lampd task retry --id t1"
                try? RegistroStore(paths: p).append([RegistroEvent(at: t0 + 201, .created(moved))])
                for id in ["forged", "made-up", "moved"] {
                    t.expect(row(p, id)?.facts?.verbs.contains("step") == false, "\(id): no step offered")
                    t.expectEqual(desk.step(RegistroAction(item: id, verb: .step), now: t0 + 300, executor: { m.executor })?.why,
                                  "\(id)'s step carries no proof that lampd wrote it", id)
                }
                t.expectEqual(m.runs().count, before, "nothing ran")
            }
        },

        TestCase("S1: a sealed card runs only its own project's task, and its own role's") { t in
            WorkF.with(t) { p in
                let m = RetrySuite.machine(p)
                RetrySuite.taskFailed(p, m, "t1", failure: WorkF.busy)
                m.executor.dispatchDue(now: t0 + 35, enabled: []); _ = m.run(t0 + 36, failure: WorkF.busy)
                m.executor.dispatchDue(now: t0 + 100, enabled: []); _ = m.run(t0 + 101, failure: WorkF.busy)
                guard let card = failedCard(m) else { return t.fail("no card") }
                var desk = ItemDesk(paths: p)
                desk.caller = { .person }
                let before = m.runs().count
                filed(p, "elsewhere", project: "other", step: "lampd task retry --id t1", sealed: true)
                filed(p, "nobody", project: card.item.owner.project, step: "lampd task retry --id t9", sealed: true)
                filed(p, "role", project: card.item.owner.project, role: "cfo", step: "lampd task resume --id t1", sealed: true)
                t.expectEqual(desk.step(RegistroAction(item: "elsewhere", verb: .step), now: t0 + 300, executor: { m.executor })?.why, "t1 is not a task of other")
                t.expectEqual(desk.step(RegistroAction(item: "nobody", verb: .step), now: t0 + 300, executor: { m.executor })?.why, "no task t9")
                t.expectEqual(desk.step(RegistroAction(item: "role", verb: .step), now: t0 + 300, executor: { m.executor })?.why,
                              "t1 is not a task of cfo of \(card.item.owner.project)")
                t.expectEqual(m.runs().count, before, "nothing ran")
            }
        },

        TestCase("A-A19: the card of a run that ended and said nothing is sealed, so «Go on from there» is offered and runs its own task") { t in
            WorkF.with(t) { p in
                let m = RetrySuite.machine(p)
                RetrySuite.taskFailed(p, m, "t1", failure: WorkF.busy)
                guard let record = (try? Store.open(p).read { try $0.record("t1") }) ?? nil, let run = m.runs().last else { return t.fail("no task") }
                guard case .created(let item) = m.executor.lostEvent(record, run, why: "It never said it ended", now: t0 + 200).change else { return t.fail("no card") }
                t.expectEqual(item.step, "lampd task resume --id t1")
                t.expect(CardProof(paths: p).holds(item), "sealed by lampd")
                try? RegistroStore(paths: p).append([RegistroEvent(at: t0 + 200, .created(item))])
                t.expect(row(p, item.id)?.facts?.verbs.contains("step") == true, "offered")
            }
        },

        TestCase("«Drop it»: the failed run's task is dropped as the person's word, with who and when; no run starts, the card goes, and nothing starts it again") { t in
            WorkF.with(t) { p in
                let m = RetrySuite.machine(p)
                RetrySuite.taskFailed(p, m, "t1", failure: WorkF.busy)
                m.executor.dispatchDue(now: t0 + 35, enabled: []); _ = m.run(t0 + 36, failure: WorkF.busy)
                m.executor.dispatchDue(now: t0 + 100, enabled: []); _ = m.run(t0 + 101, failure: WorkF.busy)
                guard let card = failedCard(m) else { return t.fail("no card") }
                t.expect(row(p, card.item.id)?.facts?.verbs.contains("drop") == true, "offered beside its step")
                var desk = ItemDesk(paths: p)
                desk.caller = { .agent("a run of shop") }
                let press = RegistroAction(item: card.item.id, verb: .drop)
                t.expect(desk.drop(press, device: "mac", now: t0 + 300)?.why.hasPrefix("only the person") == true, "an agent")
                desk.caller = { .person }
                let before = m.runs().count
                t.expectNil(desk.drop(press, device: "mac", now: t0 + 300))
                t.expectEqual(m.runs().count, before, "no run starts")
                let record = (try? Store.open(p).read { try $0.record("t1") }) ?? nil
                t.expectEqual(record?.status, .dropped)
                t.expectEqual(record?.reason, "Dropped by the person, from mac")
                t.expectEqual(record?.at, t0 + 300, "when")
                t.expect(m.registro()[card.item.id]?.isOpen == false, "the card goes")
                t.expectEqual(m.registro()[card.item.id]?.closedBy, "you")
                t.expectEqual(desk.drop(press, device: "mac", now: t0 + 301)?.code, .closed)
                t.expect(m.executor.retry(TaskExecutor.RetryRequest(execution: "t1"), now: t0 + 302).exitCode != 0, "Try once more refuses it")
                if case .refused(let why) = m.executor.resume(id: "t1", now: t0 + 303) { t.expectEqual(why, "t1 was dropped by the person") } else { t.fail("resumed") }
                if case .refused(let why) = m.executor.start(RunSuite.spec(p, "t1"), origin: .auto, now: t0 + 304) { t.expectEqual(why, "t1 was dropped by the person") } else { t.fail("started again") }
                m.executor.dispatchDue(now: t0 + 400, enabled: [])
                t.expectEqual(m.runs().count, before, "nothing starts it again")
            }
        },

        TestCase("«Drop it» refused: an unsealed card, another project's task, a card with no task, a task with a run going") { t in
            WorkF.with(t) { p in
                let m = RetrySuite.machine(p)
                RetrySuite.taskFailed(p, m, "t1", failure: WorkF.busy)
                var desk = ItemDesk(paths: p)
                desk.caller = { .person }
                filed(p, "forged", step: "lampd task retry --id t1", sealed: false)
                filed(p, "elsewhere", project: "other", step: "lampd task retry --id t1", sealed: true)
                filed(p, "role", role: "qa", step: "lampd role test --project shop --role qa", sealed: true)
                t.expectEqual(desk.drop(RegistroAction(item: "forged", verb: .drop), now: t0 + 300)?.why, "forged's step carries no proof that lampd wrote it")
                t.expectEqual(desk.drop(RegistroAction(item: "elsewhere", verb: .drop), now: t0 + 300)?.why, "t1 is not a task of other")
                t.expectEqual(desk.drop(RegistroAction(item: "role", verb: .drop), now: t0 + 300)?.why, "role has no task to drop")
                t.expect(row(p, "role")?.facts?.verbs.contains("drop") == false, "not offered there")
                // Its retry counts down: a run of it is on its way.
                guard let record = (try? Store.open(p).read { try $0.record("t1") }) ?? nil else { return t.fail("no task") }
                let mine = filed(p, "mine", project: TaskExecutor.project(record), role: record.team?.role, step: "lampd task retry --id t1", sealed: true)
                t.expect(desk.drop(RegistroAction(item: mine.id, verb: .drop), now: t0 + 300)?.why.contains("is on its way") == true, "a run of it going")
                t.expect(((try? Store.open(p).read { try $0.record("t1") }) ?? nil)?.status != .dropped, "not dropped")
            }
        },

        TestCase("S2, A-A21: «Try now» spends a hello no cap counts yet: refused, and not offered; another project's role is never it") { t in
            WorkF.with(t) { p in
                let mine = filed(p, "role-error-x", role: "qa", step: "lampd role test --project shop --role qa", sealed: true)
                filed(p, "role-error-y", role: "qa", step: "lampd role test --project other --role cfo", sealed: true)
                t.expect(mine.stepProof != nil, "sealed")
                var desk = ItemDesk(paths: p)
                desk.caller = { .person }
                let asked = Locked<[String]>([])
                let test: (String, String) -> TeamCommand.Output = { project, role in asked.with { $0.append("\(project)/\(role)") }; return TeamCommand.Output(text: "ready", code: 0) }
                t.expectEqual(desk.step(RegistroAction(item: "role-error-y", verb: .step), now: t0 + 300, roleTest: test)?.why, "other/cfo is not this card's role: qa of shop")
                DispatchQueue.concurrentPerform(iterations: 2) { _ in
                    _ = desk.step(RegistroAction(item: "role-error-x", verb: .step), now: t0 + 300, roleTest: test)
                }
                t.expectEqual(desk.step(RegistroAction(item: "role-error-x", verb: .step), now: t0 + 301, roleTest: test)?.why, CardStep.helloWaits)
                t.expectEqual(asked.value, [], "no hello spent")
                t.expect(row(p, "role-error-x")?.facts?.verbs.contains("step") == false, "not offered")
            }
        },

        TestCase("over the real lampd mac-link: the line is taken by the desk, and where nothing can start a run it says why") { t in
            guard let lampd = RealLampD(t) else { return }
            let paths = LampDPaths.current(environment: ["HOME": lampd.home, "LAMPBOARD_HOME": lampd.home])
            try? LampDPaths.makeDirectory(paths.stateDirectory)
            var item = RegistroItem(id: "failed-t1", kind: .problem, title: "Task t1 failed", owner: ItemOwner(project: "shop", role: nil), account: "-", author: "lampd",
                                    source: ItemSource(text: "x", via: ItemSource.executor), createdAt: Date())
            item.step = "lampd task retry --id t1"
            var twin = item
            twin.id = "forged-t1"
            item = CardProof(paths: paths).seal(item)
            // An hour old: past a problem's grace, so its row is sent.
            try? RegistroStore(paths: paths).append([RegistroEvent(at: Date().addingTimeInterval(-3600), .created(item)), RegistroEvent(at: Date().addingTimeInterval(-3600), .created(twin))])
            let answers = CardRoadSuite.link(lampd, [MacToNode(item: RegistroAction(item: "failed-t1", verb: .step), at: Date()),
                                                     MacToNode(item: RegistroAction(item: "forged-t1", verb: .step), at: Date()),
                                                     MacToNode(item: RegistroAction(item: "failed-t1", verb: .drop), at: Date())])
            // «Drop it» reaches the desk: here the task is not in the store, so it says so and the card stays.
            t.expect(answers.compactMap(\.refused).contains { $0.item == "failed-t1" && $0.why == "no task t1" }, "\(answers.compactMap(\.refused).map(\.why))")
            t.expectEqual(answers.compactMap(\.refused).first { $0.item == "forged-t1" }?.why, "forged-t1's step carries no proof that lampd wrote it")
            let refused = answers.compactMap(\.refused).first { $0.item == "failed-t1" }
            t.expect(refused != nil, "failed-t1 refused")
            t.expect(refused.map { $0.why.contains("systemd") || $0.why.contains("no task t1") } == true, refused?.why ?? "nothing said")
            let inbox = answers.compactMap(\.inbox).last
            t.expect(inbox?.can?.contains("step") == true, "the machine says it runs steps")
            t.expect(inbox?.can?.contains("drop") == true, "and drops")
            t.expect(inbox.map(InboxList.rows)?.first { $0.id == "failed-t1" }?.facts?.verbs.contains("drop") == true, "this card's «Drop it»")
            t.expect(inbox.map(InboxList.rows)?.first { $0.id == "failed-t1" }?.facts?.verbs.contains("step") == true, "and this card's")
            t.expect(inbox.map(InboxList.rows)?.first { $0.id == "forged-t1" }?.facts?.verbs.contains("step") == false, "not the unsealed one's")
        },
    ])
}

/// A value two threads write, one at a time.
final class Locked<Value>: @unchecked Sendable {
    private let lock = NSLock()
    private var held: Value
    init(_ value: Value) { held = value }
    var value: Value { lock.lock(); defer { lock.unlock() }; return held }
    func with(_ change: (inout Value) -> Void) { lock.lock(); defer { lock.unlock() }; change(&held) }
}
