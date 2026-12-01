import Foundation
@testable import LampBoardCore
import TestKit

/// T-L20: what a role's ended run makes of the role, its pure part (Paperclip's
/// server/src/services/heartbeat/agent-status.ts at dadbc495).
enum RoleRunSettleSuite {
    static let at = Date(timeIntervalSince1970: 1_800_000_000)

    static let suite = TestSuite("A role settled by its run's end (T-L20)", [
        TestCase("failed or out of time: error, in fixed words; any other end: idle, its run's error taken away") { t in
            let ready = RoleStanding(id: "shop/qa", state: .ready, updatedAt: at)
            let failed = RoleRunSettle.settled(ready, .failed, code: .unclassified, now: at)
            t.expectEqual(failed?.work, .error)
            t.expectEqual(failed?.error, "its last run failed (unclassified)")
            t.expectEqual(RoleRunSettle.settled(ready, .timedOut, code: .timeout, now: at)?.error, "its last run ran out of time (timeout)")
            for end in [RoleRunSettle.Outcome.succeeded, .cancelled, .interrupted] {
                let back = failed.flatMap { RoleRunSettle.settled($0, end, code: nil, now: at) }
                t.expectEqual(back?.work, .idle, end.rawValue)
                t.expectNil(back?.error, end.rawValue)
            }
            t.expectNil(RoleRunSettle.settled(ready, .succeeded, code: nil, now: at), "idle stays idle: nothing written")
        },
        TestCase("a spent quota keeps it idle; a role that is not ready is not settled; a life's own error is not a run's to take") { t in
            let ready = RoleStanding(id: "shop/qa", state: .ready, updatedAt: at)
            t.expectNil(RoleRunSettle.settled(ready, .failed, code: .quota, now: at))
            t.expectNil(RoleRunSettle.settled(ready, .failed, code: .modelQuota, now: at))
            let paused = RoleStanding(id: "shop/qa", state: .paused, updatedAt: at)
            t.expectNil(RoleRunSettle.settled(paused, .failed, code: .unclassified, now: at))
            var tested = ready
            tested.error = "The test failed: the agent did not say hello"
            t.expectNil(RoleRunSettle.settled(tested, .succeeded, code: nil, now: at))
            t.expectEqual(RoleRunSettle.outcome(passed: false, cancelled: false, interrupted: false, code: .inactivity), .timedOut)
            t.expectEqual(RoleRunSettle.outcome(passed: false, cancelled: true, interrupted: false, code: .unclassified), .cancelled)
        },
    ])
}
