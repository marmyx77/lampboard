import Foundation
@testable import LampBoardCore
@testable import LampDKit
import TestKit

/// The role page says its account's quota hold (J2): it asked LimitDesk by the team's bare
/// account name, «default», while runs are stored under «claude:default», and found nothing.
enum CrewQuotaSuite {

    static let t0 = InterviewLinkSuite.t0

    static let suite = TestSuite("lampd: a role's page and its account's quota", [
        TestCase("J2: a run of the team ended on its quota, stored under claude:default: the role page says the hold, until the reset") { t in
            let p = InterviewLinkSuite.home(), reset = t0.addingTimeInterval(3600)
            _ = try? Store.open(p).write { tx in
                try tx.put(TaskRecord(id: "q1", spec: TaskSpec(id: "q1", adapter: .claude, folder: p.home + "/bakery", instructions: "x"), origin: .auto,
                                      team: .init(project: "bakery", role: "chief"), status: .failed, at: t0))
                var row = Engine.Run(execution: "q1", n: 1, project: "bakery", role: "chief", state: .failed, unit: "lampboard-task-q1", account: TaskExecutor.accountKey(claude: nil), at: t0)
                row.queuedAt = t0; row.startedAt = t0; row.endedAt = t0 + 5
                row.failure = TaskFailure(code: .quota, detail: "usage limit reached", resetsAt: reset)
                try tx.insert(row)
            }
            t.expectEqual(TaskExecutor.accountKey(claude: nil), "claude:default")
            guard let team = TeamsConfig.load(p.teamsFile).projects["bakery"] else { return t.fail("no team") }
            t.expectEqual(TaskExecutor.accountKey(team: team), TaskExecutor.accountKey(TaskSpec(id: "x", adapter: .claude, folder: p.home, instructions: "x")), "one form for runs and reads")
            let chief = CrewRead(paths: p, now: t0.addingTimeInterval(60)).team("bakery")?.roles.first { $0.slug == "chief" }
            t.expectNotNil(chief?.quota, "the hold is said")
            t.expectEqual(chief?.quotaUntil, reset.addingTimeInterval(AccountLimit.afterReset), "until its reset")
        },
    ])
}
