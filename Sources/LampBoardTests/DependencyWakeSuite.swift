import Foundation
import LampBoardCore
import TestKit

/// A piece of work that waited (E-W16), one whose runs always fail (E-W19), one that stands
/// behind a stall (E-W18), and who is woken by a checkout (E-W15).
enum DependencyWakeSuite {

    private static let t0 = Date(timeIntervalSince1970: 4_070_952_000)
    private static let first = t0 - 7200, second = t0 - 3600

    private static func run(_ state: RunState, _ minutes: Double, _ id: String = UUID().uuidString) -> DependencyBreaker.Run { .init(id: id, state: state, endedAt: t0 - minutes * 60) }
    private static func decide(_ runs: [DependencyBreaker.Run], changed: Date? = nil) -> DependencyBreaker.Verdict { DependencyBreaker.decide(runs, changed: changed, now: t0) }
    private static func restored(_ before: WorkState = .inProgress, _ after: WorkState = .blocked, from: String? = "cto", to: String? = "cto", edited: Bool = false, by: String? = nil) -> Bool {
        DependencyWake.wakes(.init(before: before, after: after, ownerBefore: from, ownerAfter: to, edited: edited, by: by))
    }

    static let suite = TestSuite("What waited is woken once, and later when it fails", [

        // theirs: server/src/services/issue-dependency-wakeups.test.ts › buildIssueBlockersResolvedWakeStateKey › is identical for the same dependent, blockers, and blockedTransitionAt
        TestCase("one ready state is one key, in whatever order it is said") { t in
            t.expectEqual(DependencyWake.key("a", blockers: ["c", "b", "b", ""], blockedAt: first), DependencyWake.key("a", blockers: ["b", "c"], blockedAt: first))
            t.expect(DependencyWake.key("a", blockers: ["b"], blockedAt: first).hasPrefix("dependency:a:1:"))
            t.expect(DependencyWake.key("a", blockers: ["b"], blockedAt: first) != DependencyWake.key("a", blockers: ["c"], blockedAt: first))
            t.expect(DependencyWake.key("a", blockers: ["b"], blockedAt: first) != DependencyWake.key("z", blockers: ["b"], blockedAt: first))
        },
        // theirs: server/src/services/issue-dependency-wakeups.test.ts › buildIssueBlockersResolvedWakeStateKey › changes when blockedTransitionAt changes
        TestCase("another cycle is another key") { t in
            t.expect(DependencyWake.key("a", blockers: ["b"], blockedAt: first) != DependencyWake.key("a", blockers: ["b"], blockedAt: second))
        },
        // theirs: server/src/services/issue-dependency-wakeups.test.ts › buildIssueBlockersResolvedWakeStateKey › hashes a null cycle as none and differs from any timestamp
        TestCase("with no cycle it is a key of its own") { t in
            t.expect(DependencyWake.key("a", blockers: ["b"], blockedAt: nil) != DependencyWake.key("a", blockers: ["b"], blockedAt: first))
        },
        // theirs: server/src/__tests__/issue-dependency-restore-wake-policy.test.ts › shouldWakeOnRestoredBlockedDependency › wakes the assignee when the board blocks an issue whose blockers are already resolved
        TestCase("said to wait by the person, with nothing to wait for: its role is woken") { t in t.expect(restored()) },
        // theirs: server/src/__tests__/issue-dependency-restore-wake-policy.test.ts › shouldWakeOnRestoredBlockedDependency › does not wake the assignee agent that blocked its own issue (re-block loop regression)
        TestCase("said to wait by its own role: never woken back") { t in t.expect(!restored(by: "cto") && !restored(edited: true, by: "cto")) },
        // theirs: server/src/__tests__/issue-dependency-restore-wake-policy.test.ts › shouldWakeOnRestoredBlockedDependency › still wakes when another agent blocks the issue or the assignee changes
        TestCase("by another role, or given to another: woken") { t in t.expect(restored(by: "qa") && restored(from: "cto", to: "qa", by: "qa")) },
        // theirs: server/src/__tests__/issue-dependency-restore-wake-policy.test.ts › shouldWakeOnRestoredBlockedDependency › keeps the existing gates: already blocked with no edit, not blocked, or unassigned
        TestCase("already waiting with nothing edited, not waiting, or nobody's: not woken") { t in
            t.expect(!restored(.blocked) && restored(.blocked, edited: true) && !restored(.inProgress, .todo) && !restored(to: nil))
        },
        // theirs: server/src/__tests__/heartbeat-issue-liveness-escalation.test.ts › heartbeat issue graph liveness escalation › does not re-wake an assignee agent that opened the current blocked cycle itself
        // theirs: server/src/__tests__/heartbeat-issue-liveness-escalation.test.ts › heartbeat issue graph liveness escalation › heals a self-blocked issue after a later board edit in the same blocked cycle
        // theirs: server/src/__tests__/heartbeat-issue-liveness-escalation.test.ts › heartbeat issue graph liveness escalation › heals a self-block after later blocker %s
        // theirs: server/src/__tests__/heartbeat-issue-liveness-escalation.test.ts › heartbeat issue graph liveness escalation › still heals when someone other than the assignee opened the blocked cycle
        TestCase("the backstop: not one its own role said to wait, unless something moved after") { t in
            t.expect(!DependencyWake.heals(owner: "cto", blockedBy: "cto", blockedAt: second, changedAt: first))
            t.expect(!DependencyWake.heals(owner: "cto", blockedBy: "cto", blockedAt: second, changedAt: nil))
            t.expect(!DependencyWake.heals(owner: "cto", blockedBy: "cto", blockedAt: second, changedAt: second), "at the same moment is not after")
            t.expect(DependencyWake.heals(owner: "cto", blockedBy: "cto", blockedAt: first, changedAt: second))
            t.expect(DependencyWake.heals(owner: "cto", blockedBy: "person", blockedAt: second, changedAt: first))
        },
        TestCase("the parts of a piece of work, all ended, are one key; a part ended again is another") { t in
            let key = DependencyWake.key(parent: "p", parts: [("a", .done, first), ("b", .cancelled, nil)])
            t.expectEqual(key, DependencyWake.key(parent: "p", parts: [("b", .cancelled, nil), ("a", .done, first)]))
            t.expect(key != DependencyWake.key(parent: "p", parts: [("a", .done, second), ("b", .cancelled, nil)]))
            t.expect(key != DependencyWake.key(parent: "p", parts: [("a", .done, first)]))
        },

        // theirs: server/src/services/recovery/dependency-wake-circuit-breaker.test.ts › dependencyWakeBackoffMs › grows by five per failure and is capped
        TestCase("the wait grows by five, up to a day") { t in
            t.expectEqual([1, 2, 3, 4].map(DependencyBreaker.wait), [60, 300, 1500, 7500])
            t.expectEqual(DependencyBreaker.wait(50), 86400)
            t.expectEqual(DependencyBreaker.wait(0), 0)
        },
        // theirs: server/src/services/recovery/dependency-wake-circuit-breaker.test.ts › decideDependencyWakeCircuit › stays closed with no failed runs
        TestCase("with none failed it does not wait") { t in
            t.expectEqual(decide([]), .closed(failures: 0))
            t.expectEqual(decide([run(.succeeded, 0)]), .closed(failures: 0))
        },
        // theirs: server/src/services/recovery/dependency-wake-circuit-breaker.test.ts › decideDependencyWakeCircuit › backs off after a recent failure and closes once the backoff has passed
        TestCase("after a failure it waits, and once the wait is over it goes") { t in
            t.expectEqual(decide([run(.failed, 0)]), .backoff(failures: 1, until: t0 + 60))
            t.expectEqual(decide([run(.failed, 2)]), .closed(failures: 1))
            t.expectEqual(decide([run(.failed, 2), run(.timedOut, 3)]).failures, 2)
            t.expect(decide([run(.failed, 2), run(.timedOut, 3)]) != .closed(failures: 2))
        },
        // theirs: server/src/services/recovery/dependency-wake-circuit-breaker.test.ts › decideDependencyWakeCircuit › probes again after the capped backoff, however long the streak
        TestCase("after a day it tries again, however many failed") { t in t.expectEqual(decide((0..<12).map { run(.failed, 1441 + Double($0)) }), .closed(failures: 12)) },
        // theirs: server/src/services/recovery/dependency-wake-circuit-breaker.test.ts › decideDependencyWakeCircuit › counts a failed run once even when several wake receipts point to it
        TestCase("a run counts once") { t in t.expectEqual(decide([run(.failed, 3, "s"), run(.failed, 3, "s"), run(.failed, 3, "s")]), .closed(failures: 1)) },
        // theirs: server/src/services/recovery/dependency-wake-circuit-breaker.test.ts › decideDependencyWakeCircuit › treats interrupted runs as neutral
        TestCase("one interrupted is neither") { t in t.expectEqual(decide([run(.interrupted, 0), run(.failed, 1), run(.failed, 2)]).failures, 2) },
        // theirs: server/src/services/recovery/dependency-wake-circuit-breaker.test.ts › decideDependencyWakeCircuit › resets on a run that did not fail, whatever woke it
        TestCase("one that did not fail begins the count again") { t in
            t.expectEqual(decide([run(.failed, 0), run(.succeeded, 1), run(.failed, 2), run(.failed, 3)]).failures, 1)
            t.expectEqual(decide([run(.cancelled, 0), run(.failed, 1)]), .closed(failures: 0))
        },
        // theirs: server/src/services/recovery/dependency-wake-circuit-breaker.test.ts › decideDependencyWakeCircuit › orders runs by finish time
        TestCase("by when they ended") { t in t.expectEqual(decide([run(.failed, 2), run(.succeeded, 3), run(.failed, 0)]).failures, 2) },
        // theirs: server/src/services/recovery/dependency-wake-circuit-breaker.test.ts › decideDependencyWakeCircuit › ignores failures from before the latest blocker change
        TestCase("only what was tried since what it waits for changed") { t in
            let runs = [run(.failed, 0), run(.failed, 2), run(.failed, 3)]
            t.expectEqual(decide(runs, changed: t0 - 90), .backoff(failures: 1, until: t0 + 60))
            t.expectEqual(decide(runs, changed: t0), .closed(failures: 0))
        },

        // theirs: server/src/__tests__/issues-checkout-wakeup.test.ts › shouldWakeAssigneeOnCheckout › keeps wakeup behavior for board actors
        TestCase("the person's word wakes") { t in t.expect(DependencyWake.wakesOnCheckout(byRole: nil, isRole: false, owner: "a", run: nil)) },
        // theirs: server/src/__tests__/issues-checkout-wakeup.test.ts › shouldWakeAssigneeOnCheckout › skips wakeup for agent self-checkout in an active run
        TestCase("a role that takes its own, in its own run, wakes nobody") { t in t.expect(!DependencyWake.wakesOnCheckout(byRole: "a", isRole: true, owner: "a", run: "r")) },
        // theirs: server/src/__tests__/issues-checkout-wakeup.test.ts › shouldWakeAssigneeOnCheckout › still wakes when checkout run id is missing
        TestCase("with no run of its own, it does") { t in t.expect(DependencyWake.wakesOnCheckout(byRole: "a", isRole: true, owner: "a", run: nil)) },
        // theirs: server/src/__tests__/issues-checkout-wakeup.test.ts › shouldWakeAssigneeOnCheckout › still wakes when agent checks out on behalf of another agent id
        TestCase("and for another") { t in t.expect(DependencyWake.wakesOnCheckout(byRole: "a", isRole: true, owner: "b", run: "r")) },
        TestCase("one stall and one who waits are one key, and each try after a delivery that failed is another") { t in
            t.expectEqual(StallWake.key("a", since: first, waiter: "b"), StallWake.key("a", since: first, waiter: "b", attempt: 0))
            t.expectEqual(Set([StallWake.key("a", since: first, waiter: "b"), StallWake.key("a", since: second, waiter: "b"), StallWake.key("a", since: first, waiter: "c"), StallWake.key("a", since: first, waiter: "b", attempt: 1)]).count, 4)
        },
    ])
}
