import Foundation
import LampBoardCore
@testable import LampDKit
import TestKit

/// What a run's life leaves the person, over the engine (A-A16, A-A19, A-A21).
enum AttentionDeskSuite {

    static let t0 = WorkF.t0
    typealias Machine = WorkF.Machine
    static func cards(_ m: Machine, _ prefix: String) -> [RegistroState.Entry] { m.registro().all.filter { $0.isOpen && ($0.item.identityKey?.hasPrefix(prefix) ?? false) } }

    static let suite = TestSuite("lampd: what a run's life leaves the person", [

        // theirs: server/src/__tests__/attention-service-confirmations.test.ts › attention service: failed runs and confirmations › suppresses failed-run attention after a newer run for the same issue
        // theirs: server/src/__tests__/attention-service-confirmations.test.ts › attention service: failed runs and confirmations › hides a failed run only after a newer run of the same agent on the same issue or task
        TestCase("A-A16: a task fails three times: one card, with the step that tries it again; a newer run takes it away; another task's run does not") { t in
            WorkF.with(t) { p in
                let m = RetrySuite.machine(p)
                RetrySuite.taskFailed(p, m, "t1", failure: WorkF.busy)
                m.executor.dispatchDue(now: t0 + 35, enabled: []); _ = m.run(t0 + 36, failure: WorkF.busy)
                m.executor.dispatchDue(now: t0 + 100, enabled: []); _ = m.run(t0 + 101, failure: WorkF.busy)
                let card = cards(m, AttentionDesk.failedPrefix)
                t.expectEqual(card.count, 1); t.expectEqual(card.first?.item.step, AttentionDesk.retryStep("t1"))
                _ = m.executor.start(RunSuite.spec(p, "other"), origin: .person, now: t0 + 200)
                _ = m.executor.claim(id: "other", run: 1, now: t0 + 201)
                m.executor.dispatchDue(now: t0 + 202, enabled: [])
                t.expectEqual(cards(m, AttentionDesk.failedPrefix).count, 1, "another task's run")
                guard case .started = m.executor.retry(.init(execution: "t1"), now: t0 + 300) else { return t.fail("the step does not work") }
                _ = m.executor.claim(id: "t1", run: 4, now: t0 + 301)
                m.executor.dispatchDue(now: t0 + 302, enabled: [])
                t.expectEqual(cards(m, AttentionDesk.failedPrefix).count, 0, "the newer run is the answer now")
                let closed = m.registro().all.first { $0.item.identityKey == "executor:failed:t1" }
                t.expectEqual(closed?.closed?.reason, .recovered); t.expectEqual(closed?.closedBy, AttentionDesk.newerRun)
            }
        },

        // theirs: server/src/__tests__/attention-current-cards.test.ts › attention current cards (PAP-749 task 2a) › keeps unresolved ownership recovery visible when a task is %s
        TestCase("A-A19: a run nobody can prove ended: one card that says so with what to do; it stays while nothing is done, and goes when it is resumed") { t in
            WorkF.with(t) { p in
                let m = Machine(p)
                _ = m.executor.start(RunSuite.spec(p), origin: .person, now: t0)
                _ = m.executor.claim(id: "t1", run: 1, now: t0 + 1)
                m.control.states["lampboard-task-t1"] = .unknown
                m.executor.reap(now: t0 + 1 + TaskExecutor.lostLimit(TaskRunner.defaultDeadline) + 10)
                let at = t0 + TaskExecutor.lostLimit(TaskRunner.defaultDeadline) + 20
                m.executor.dispatchDue(now: at, enabled: [])
                let card = cards(m, AttentionDesk.failedPrefix)
                t.expectEqual(card.count, 1); t.expect(card.first?.item.detail?.contains("lampd task resume --id t1") == true, card.first?.item.detail ?? "")
                m.executor.dispatchDue(now: at + 3600, enabled: [])
                t.expectEqual(cards(m, AttentionDesk.failedPrefix).count, 1, "nothing done, it stays")
                _ = m.executor.resume(id: "t1", now: at + 3700)
                _ = m.executor.claim(id: "t1", run: 2, now: at + 3701)
                m.executor.dispatchDue(now: at + 3702, enabled: [])
                t.expectEqual(cards(m, AttentionDesk.failedPrefix).count, 0)
            }
        },

        // theirs: server/src/__tests__/attention-current-cards.test.ts › attention current cards (PAP-749 task 2a) › clears an agent's last provider error when the task finishes without another run
        TestCase("A-A21: a role in error: one card with its reason; a new reason is a new card; gone when it is well") { t in
            WorkF.with(t) { p in
                let m = Machine(p)
                func set(_ error: String?, _ s: Double) throws {
                    try Store.open(p).write { tx in
                        var role = try tx.get(Engine.Role.self, "shop/qa") ?? Engine.Role(project: "shop", role: "qa", state: .ready, at: t0)
                        role.error = error
                        try tx.save(role)
                    }
                    m.executor.dispatchDue(now: t0 + s, enabled: [])
                }
                try set("its command is not there: /opt/qa/run", 10)
                try set("its command is not there: /opt/qa/run", 20)
                t.expectEqual(cards(m, AttentionDesk.rolePrefix).map { $0.item.detail ?? "" }, ["its command is not there: /opt/qa/run"])
                try set("its folder is gone", 30)
                t.expectEqual(cards(m, AttentionDesk.rolePrefix).map { $0.item.detail ?? "" }, ["its folder is gone"])
                try set(nil, 40)
                t.expectEqual(cards(m, AttentionDesk.rolePrefix).count, 0)
            }
        },
    ])
}
