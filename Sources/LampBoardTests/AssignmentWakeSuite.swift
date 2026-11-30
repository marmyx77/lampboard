import Foundation
import LampBoardCore
import TestKit

/// T-C12: what giving an item to a role does. Paperclip's
/// server/src/__tests__/heartbeat-paused-assignee-new-task.test.ts and
/// heartbeat-refused-assignment-wake.test.ts; the starting itself is the waker's.
enum AssignmentWakeSuite {

    static let t0 = Date(timeIntervalSince1970: 1_800_000_000)
    static func entry(_ to: String? = "shop/qa", _ more: [RegistroEvent.Change] = []) -> RegistroState.Entry {
        let item = RegistroItem(id: "i", kind: .question, title: "Try the page", owner: ItemOwner(project: "shop"), account: "a", author: "x", source: ItemSource(text: "x", via: "t"), createdAt: t0)
        var state = RegistroState(events: [RegistroEvent(at: t0, .created(item))])
        if let to { state.apply(RegistroEvent(at: t0.addingTimeInterval(1), .given(item: "i", to: to))) }
        for (n, change) in more.enumerated() { state.apply(RegistroEvent(at: t0.addingTimeInterval(Double(n + 2)), change)) }
        return state["i"]!
    }
    static func does(_ e: RegistroState.Entry = entry(), _ status: RoleLifecycle.Status? = .idle, _ holds: [RoleHold] = [], boss: RoleLifecycle.Status? = .idle) -> AssignmentWake {
        let members = [RoleChain.Member(slug: "qa", name: "Morgan", status: status, reportsTo: "cto"), .init(slug: "cto", status: boss)]
        return AssignmentWake.of(e, role: "qa", name: "Morgan", eligibility: .of("qa", among: members), holds: holds)
    }

    static let suite = TestSuite("AssignmentWake", [
        // theirs: server/src/__tests__/heartbeat-paused-assignee-new-task.test.ts › new task for a manually paused assignee › keeps the task waiting while the pause lasts and starts it once on resume
        // theirs: server/src/__tests__/heartbeat-refused-assignment-wake.test.ts › refused assignment wake during a temporary admission hold › keeps the task waiting during the hold and starts exactly one run once it clears
        TestCase("heartbeat-paused-assignee-new-task.test.ts :66, heartbeat-refused-assignment-wake.test.ts :98 it waits while the hold lasts, and when it is gone it is one wake: the same key however often it is looked at, another for another gift") { t in
            t.expectEqual(does(entry(), .paused, [.manual]), .waits(words: "Morgan can't work on it now (paused: you). It is still given to Morgan: it starts once when you resume it.", tells: false))
            let wake = does()
            t.expectEqual(wake, .wake(key: "given:i:1800000001000", words: "given: «Try the page»"))
            t.expectEqual(does(), wake)
            t.expectEqual(does(entry("qa")), wake, "by its bare name")
            t.expect(does(entry("shop/qa", [.given(item: "i", to: "you"), .given(item: "i", to: "shop/qa")])) != wake, "given back and again, it is another")
            for status in [RoleLifecycle.Status.running, .error] { t.expectEqual(does(entry(), status), wake) }
        },
        // theirs: server/src/__tests__/heartbeat-paused-assignee-new-task.test.ts › new task for a manually paused assignee › leaves in-progress work of a manually paused assignee alone instead of blocking it
        TestCase("heartbeat-paused-assignee-new-task.test.ts :85 what the person stopped is not passed up: theirs, STOP, the project's stop") { t in
            for holds in [[RoleHold.manual], [.stop], [.projectStop], [.manual, .stop]] {
                guard case .waits(_, let tells) = does(entry(), .paused, holds) else { return t.fail("\(holds)") }
                t.expect(!tells, "\(holds)")
            }
            guard case .waits(let words, false) = does(entry(), .idle, [.stop]) else { return t.fail("STOP on a role that stands") }
            t.expect(words.contains("(paused: STOP)"), words)
        },
        // theirs: server/src/__tests__/heartbeat-paused-assignee-new-task.test.ts › new task for a manually paused assignee › explains a stopped task in plain words when the assignee cannot run
        // theirs: server/src/__tests__/heartbeat-paused-assignee-new-task.test.ts › new task for a manually paused assignee › still escalates a new task whose assignee is paused by something other than a person
        TestCase("heartbeat-paused-assignee-new-task.test.ts :94, :105 kept still by its cap, that is said in plain words, and its manager is told") { t in
            let words = "Morgan can't work on it now (paused: its budget). It is still given to Morgan: resume or mend Morgan, or give it to another."
            t.expectEqual(does(entry(), .paused, [.budget]), .waits(words: words, tells: true))
            guard case .waits(let both, true) = does(entry(), .paused, [.manual, .budget]) else { return t.fail("both") }
            t.expect(both.contains("(paused: you + its budget)"), both)
            t.expectEqual(does(entry(), .paused, []), .waits(words: "Morgan can't work on it now (not ready). It is still given to Morgan: it starts once when you resume it.", tells: false))
        },
        // theirs: server/src/__tests__/heartbeat-refused-assignment-wake.test.ts › refused assignment wake during a temporary admission hold › does not wake a task whose assignee was removed while the hold lasted
        TestCase("heartbeat-refused-assignment-wake.test.ts :140 the role ended, was never added, cannot be read, or answers to one that ended: nothing is started") { t in
            for status in [RoleLifecycle.Status.terminated, .pendingApproval, nil] { t.expectEqual(does(entry(), status), .none) }
            t.expectEqual(does(entry(), .idle, boss: .terminated), .none)
            t.expectEqual(AssignmentWake.of(entry(), role: "qa", name: "Morgan", eligibility: .of("qa", among: []), holds: []), .none)
        },
        // theirs: server/src/__tests__/heartbeat-refused-assignment-wake.test.ts › refused assignment wake during a temporary admission hold › does not wake a task cancelled while the hold lasted
        TestCase("heartbeat-refused-assignment-wake.test.ts :150 closed, taken back, given to another, or never given: nothing is started; put off, it waits") { t in
            t.expectEqual(does(entry("shop/qa", [.withdrawn(item: "i", by: "x")])), .none)
            t.expectEqual(does(entry("shop/qa", [.given(item: "i", to: "you")])), .none)
            t.expectEqual(does(entry("shop/dev")), .none)
            t.expectEqual(does(entry("blog/qa")), .none)
            t.expectEqual(does(entry(nil)), .none)
            t.expectEqual(does(entry("shop/qa", [.snoozed(item: "i", until: t0.addingTimeInterval(0.5))])), does(entry()), "put off until before it was given, it is not put off")
            t.expectEqual(does(entry("shop/qa", [.snoozed(item: "i", until: t0.addingTimeInterval(600))])), .waits(words: "put off: Morgan is told when it comes back", tells: false))
        },
    ])
}
