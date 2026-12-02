import Foundation
import LampBoardCore
@testable import LampDKit
import TestKit

/// Red 6's siblings (D410, E-W19): retries off and the team's roles on, the wakes lampd writes by
/// itself about a piece of work (all its parts ended, what it waits for stuck, a check set on it)
/// never start again a role whose last run on it failed: that is one more try by itself. They are
/// asked once the person turns retries on. A dependency ended already kept this rule.
enum RetrySiblingsSuite {

    typealias Team = WorkWakesSuite.Team

    /// The role's run on the item, failed; retries off, the team's roles on.
    static func failed(_ s: Team, _ item: String, _ role: String) {
        WakeLaneSuite.on(s)
        _ = s.person(["assign", "--item", item, "--to", role])
        s.settle(3, failure: "boom")
    }

    static func reasons(_ s: Team, _ role: String, _ reason: WakeReason) -> [String] {
        s.m.wakes().filter { $0.role == role && $0.reason == reason.rawValue }.map { "\($0.state.rawValue)\($0.holdReason.map { "(\($0))" } ?? "")" }
    }

    static func retriesOn(_ s: Team) { s.put(RetrySwitch.name) }

    static let suite = TestSuite("lampd: retries off, no wake of lampd's tries failed work again (red 6)", [

        TestCase("E-W17, red 6: all its parts ended does not start again by itself the role whose run on it failed; asked once retries are on") { t in
            WakeLaneSuite.with(t, ["p", "c1"]) { s in
                failed(s, "p", "qa")
                t.expect(s.runs("qa").contains("qa failed"), "\(s.runs("qa"))")
                let before = WakeLaneSuite.ran(s, "qa")
                _ = s.person(["assign", "--item", "c1", "--to", "cto", "--backlog"])
                _ = s.person(["part", "--item", "c1", "--of", "p"])
                try Store.open(s.p).write { try $0.query("UPDATE work SET state = 'todo' WHERE item = 'c1'") }
                s.close("c1")
                s.settle(4)
                t.expectEqual(reasons(s, "qa", .childrenCompleted), [], "\(s.m.said())")
                t.expectEqual(WakeLaneSuite.ran(s, "qa"), before)
                retriesOn(s)
                s.settle(4)
                t.expectEqual(reasons(s, "qa", .childrenCompleted), ["delivered"], "\(s.m.said())")
            }
        },

        TestCase("E-W18, red 6: what it waits for stuck on the person does not start again by itself the waiter whose run on it failed; asked once retries are on") { t in
            WakeLaneSuite.with(t) { s in
                failed(s, "a", "qa")
                t.expect(s.runs("qa").contains("qa failed"), "\(s.runs("qa"))")
                let before = WakeLaneSuite.ran(s, "qa")
                WorkCausesSuite.waiting(s, "a", "qa", on: ["b"])
                _ = s.person(["assign", "--item", "b", "--to", "cto", "--backlog"])
                try Store.open(s.p).write { tx in
                    try tx.query("UPDATE work SET state = 'blocked' WHERE item = 'b'")
                    try tx.fact("b", [("blockedAt", .text(EngineRowCodec.stamp(s.now))), ("blockedBy", .text("shop/cto"))])
                }
                s.settle(6)
                t.expectEqual(reasons(s, "qa", .blockerStalled), [], "\(s.m.said())")
                t.expectEqual(WakeLaneSuite.ran(s, "qa"), before)
                retriesOn(s)
                s.settle(4)
                t.expectEqual(reasons(s, "qa", .blockerStalled), ["delivered"], "\(s.m.said())")
            }
        },

        // theirs: server/src/services/heartbeat/issue-monitor-deferral.ts (a due monitor parks while its issue is held for recovery) at dadbc495
        TestCase("E-M4, red 6: a check set on it, due, does not start again by itself the role whose run on it failed; it waits, and wakes once retries are on") { t in
            WakeLaneSuite.with(t) { s in
                failed(s, "a", "qa")
                t.expect(s.runs("qa").contains("qa failed"), "\(s.runs("qa"))")
                let before = WakeLaneSuite.ran(s, "qa")
                let set = MonitorCommand.run(paths: s.p, option: { ["item": "a", "in": "60", "note": "the deploy"][$0] }, clear: false,
                                             person: false, role: .init(project: "shop", role: "qa"), now: s.now)
                t.expectEqual(set.code, 0, set.text)
                s.settle(4)
                t.expectEqual(reasons(s, "qa", .monitorDue), [], "\(s.m.said())")
                t.expectEqual(WakeLaneSuite.ran(s, "qa"), before)
                t.expect(MonitorDesk(paths: s.p).of("a") != nil, "the check is kept")
                retriesOn(s)
                s.settle(4)
                t.expectEqual(reasons(s, "qa", .monitorDue), ["delivered"], "\(s.m.said())")
            }
        },
    ])
}
