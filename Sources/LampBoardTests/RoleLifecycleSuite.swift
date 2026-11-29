import Foundation
import LampBoardCore
import TestKit

/// T-L01 and T-L02: the table of a role's life, and its several holds. Paperclip's
/// lifecycle.test.ts and policy-sweep.test.ts.
enum RoleLifecycleSuite {

    typealias L = RoleLifecycle

    static func next(_ state: L.State, _ command: L.Command, back: L.State = .ready) -> L.State? {
        if case .success(let found) = L.transition(state, command, back: back) { return found }
        return nil
    }

    static func bench(_ name: String, _ state: L.State? = .preparing, holds: [RoleHold] = [],
                      _ body: @escaping (Assertions, RoleBench) -> Void) -> TestCase {
        TestCase(name) { t in body(t, RoleBench(state, holds: holds)) }
    }

    static let suite = TestSuite("RoleLifecycle", table + holds)

    static let table: [TestCase] = [
        // theirs: server/src/modules/agent-lifecycle/__tests__/lifecycle.test.ts › lifecycle transition rules › does not bypass authorization, verification, or cleanup
        TestCase("lifecycle.test.ts :1164 does not bypass authorization, verification, or cleanup") { t in
            t.expectNil(next(.pendingApproval, .resume))
            t.expectEqual(next(.preparing, .complete), .verifying)
            t.expectEqual(next(.terminating, .complete), .cleaningUp)
            t.expectEqual(next(.cleaningUp, .complete), .terminated)
            t.expectNil(next(.terminated, .resume))
            t.expectEqual(next(.terminating, .terminate), .terminating)
        },
        TestCase("domain/policy.ts, every state against every command: what is not in the table is refused") { t in
            let pending: [L.State] = [.preparing, .verifying, .pausing, .resuming, .terminating, .cleaningUp]
            var allowed: [L.Command: [L.State: L.State]] = [:]
            allowed[.retry] = Dictionary(uniqueKeysWithValues: pending.map { ($0, $0) })
            allowed[.terminate] = Dictionary(uniqueKeysWithValues: L.State.allCases.map { state in
                (state, [.terminated, .rejected, .terminating, .cleaningUp].contains(state) ? state : .terminating)
            })
            allowed[.approve] = [.pendingApproval: .preparing]
            allowed[.reject] = [.pendingApproval: .rejected, .rejected: .rejected]
            allowed[.pause] = [.paused: .paused, .pausing: .pausing, .ready: .pausing, .preparing: .pausing, .verifying: .pausing, .resuming: .pausing]
            allowed[.resume] = [.ready: .ready, .resuming: .resuming, .paused: .resuming]
            allowed[.complete] = [.preparing: .verifying, .verifying: .ready, .pausing: .paused, .resuming: .ready,
                                  .terminating: .cleaningUp, .cleaningUp: .terminated]
            allowed[.reconcile] = [:]
            for state in L.State.allCases {
                for command in L.Command.allCases {
                    t.expectEqual(next(state, command), allowed[command]?[state], "\(command.rawValue) of \(state.rawValue)")
                }
            }
            t.expectEqual(next(.resuming, .complete, back: .verifying), .verifying, "a resume goes back where it was")
            t.expectEqual(next(.resuming, .complete, back: .terminated), .ready, "and nowhere else")
        },
        TestCase("domain/policy.ts compatibilityStatus, isLifecycleWorkPending, assertAgentPurgeAllowed, state by state") { t in
            for state in L.State.allCases {
                let want: L.Status = state == .ready ? .idle : state == .pendingApproval ? .pendingApproval
                    : [.terminating, .cleaningUp, .terminated, .rejected].contains(state) ? .terminated : .paused
                t.expectEqual(L.status(state), want, state.rawValue)
                t.expectEqual(L.purgeRefusal(state) == nil, state == .terminated || state == .rejected, state.rawValue)
            }
            t.expectEqual(L.status(.ready, work: .running), .running)
            t.expectEqual(L.status(.ready, work: .error), .error)
            t.expectEqual(L.status(.paused, work: .error), .paused, "a role that is still shows that it is")
            t.expectEqual(L.State.allCases.filter(\.isPending), [.preparing, .verifying, .pausing, .resuming, .terminating, .cleaningUp])
        },
        bench("a state changed is another version, with an operation of its own", .ready) { t, b in
            b.pause()
            t.expectEqual(b.role.version, 2)
            t.expect(b.role.operation?.id != "op-0")
            t.expectEqual(b.command(.pause, hold: .manual, version: 1), .stale, "the word of another moment is not heard")
            t.expectEqual(b.command(.pause, hold: .manual), .unchanged)
            guard case .refused = b.command(.pause, hold: .stop) else { return t.fail("STOP is never stored as a hold") }
        },
    ]

    static let holds: [TestCase] = [
        TestCase("a retry at the moment a lease ends takes the work; a moment before, it only asks for another look (T-L25)") { t in
            let now = Date(timeIntervalSince1970: 1_800_000_000)
            for (left, taken) in [(-1.0, true), (0, true), (1, false)] {
                var op = RoleOperation(id: "o")
                op.leaseOwner = "w"; op.leaseUntil = now.addingTimeInterval(left); op.retryRequired = true
                var standing = RoleStanding(id: "p/r", state: .verifying, operation: op, updatedAt: now)
                standing.error = "why"
                let after = standing.changed(.retry, .init(operationId: "n"), now: now).standing
                t.expectEqual(after?.operation?.leaseOwner, taken ? nil : "w", "\(left)")
                t.expectEqual(after?.operation?.recheckRequested, !taken, "\(left)")
                t.expectEqual(after?.operation?.retryRequired, !taken, "\(left)")
                t.expectEqual(after?.error, taken ? nil : "why", "\(left)")
                t.expectEqual(after?.operation?.id, "o", "the same operation")
            }
        },
        // theirs: server/src/modules/agent-lifecycle/__tests__/lifecycle.test.ts › keeps a manual hold when company policy changes
        bench("lifecycle.test.ts :859 keeps a manual hold when company policy changes (here the project's stop)") { t, b in
            b.work()
            t.expectEqual(b.role.state, .ready)
            b.pause(); b.work()
            b.switches = [.projectStop]; b.work()
            b.switches = []; b.work()
            t.expectEqual(b.role.state, .paused)
            t.expectEqual(b.role.holds, [.manual])
            b.resume(); b.work()
            t.expectEqual(b.role.state, .ready)
        },
        // theirs: server/src/modules/agent-lifecycle/__tests__/lifecycle.test.ts › limits %s budget reconciliation to the edited agent
        bench("lifecycle.test.ts :838 limits budget reconciliation to the edited agent", .ready) { t, b in
            b.store.rows["example/other"] = RoleStanding.legacy("example/other", at: b.now)
            b.switches = [.stop]
            b.budget(true)
            t.expectEqual(b.role.holds, [.budget], "STOP is not written with it")
            t.expectEqual(b.store.rows["example/other"]?.holds, [])
        },
        // theirs: server/src/modules/agent-lifecycle/__tests__/lifecycle.test.ts › blocks invocation without synchronously projecting inherited company holds
        bench("lifecycle.test.ts :850 blocks invocation without synchronously projecting inherited company holds", .ready) { t, b in
            t.expect(b.role.isInvokable(with: []))
            for hold in [RoleHold.stop, .projectStop] {
                t.expect(!b.role.isInvokable(with: [hold]), hold.rawValue)
                t.expectEqual(b.role.holds, [], "read where it is, never copied")
            }
        },
        // theirs: server/src/modules/agent-lifecycle/__tests__/lifecycle.test.ts › defers automatic policy changes while a task holds the agent lock
        bench("lifecycle.test.ts :871 defers automatic policy changes while a task holds the agent lock (here the transaction: a word of another version is not heard)", .paused, holds: [.manual]) { t, b in
            t.expectEqual(b.command(.reconcile, version: 9, policy: [.manual, .budget]), .stale)
            t.expectEqual(b.command(.reconcile, version: 1, policy: [.manual, .budget]).standing?.holds, [.manual, .budget])
        },
        // theirs: server/src/modules/agent-lifecycle/__tests__/policy-sweep.test.ts › applies a supplied agent budget hold inside the caller transaction without reading policies
        bench("policy-sweep.test.ts :89 applies a supplied agent budget hold without reading policies, and takes only its own away", .paused, holds: [.manual]) { t, b in
            b.budget(true)
            t.expectEqual(b.role.holds, [.manual, .budget])
            t.expectEqual(b.role.version, 1, "no phase is begun by a second hold")
            b.budget(false)
            t.expectEqual(b.role.state, .paused)
            t.expectEqual(b.role.holds, [.manual])
        },
        // theirs: server/src/modules/agent-lifecycle/__tests__/policy-sweep.test.ts › repairs an inherited hold whose lifecycle phase was not projected before restart
        bench("policy-sweep.test.ts :58 repairs an inherited hold whose phase was not projected before a restart (here STOP: nothing to repair, the claim reads it)") { t, b in
            b.switches = [.stop]
            b.work()
            t.expectEqual(b.driver.phases, [], "preparing does not go on under STOP")
            t.expectEqual(b.role.state, .preparing)
            b.switches = []
            b.work()
            t.expectEqual(b.role.state, .ready, "and it goes on by itself from where it was")
        },
        // theirs: server/src/modules/agent-lifecycle/__tests__/policy-sweep.test.ts › recovers committed holds on startup and wakes after new commits without idle polling
        bench("policy-sweep.test.ts :119 recovers committed holds: a budget hold written and not carried out is carried out by the next pass", .ready) { t, b in
            b.budget(true)
            t.expectEqual(b.role.state, .pausing)
            b.sweep()
            t.expectEqual(b.role.state, .paused)
            t.expectEqual(b.role.holds, [.budget])
            b.sweep()
            t.expectEqual(b.driver.phases, [.pausing], "and a pass with nothing to do does nothing")
        },
        bench("the person's Resume lifts what is theirs; the budget stays, and the role with it (pause by hand, then budget, then raise)", .ready) { t, b in
            b.pause(); b.work()
            b.budget(true)
            t.expectEqual(RoleHold.sentence(b.role.holds(with: [])), "Paused: you + its budget")
            t.expectEqual(RoleHold.sentence(b.role.holds(with: [.stop])), "Paused: you + its budget + STOP")
            b.resume()
            t.expectEqual(b.role.holds, [.budget])
            t.expectEqual(b.role.state, .paused)
            b.budget(false); b.work()
            t.expectEqual(b.role.state, .ready)
            // The other order: the budget lifted first, the person's stays.
            b.pause(); b.work(); b.budget(true); b.budget(false); b.work()
            t.expectEqual(b.role.state, .paused)
            t.expectEqual(b.role.holds, [.manual])
        },
        bench("STOP weakens nothing while it is a hold: with it on, no state of a role is startable and only a stopping or an end goes on", nil) { t, _ in
            for hold in [RoleHold.stop, .projectStop] {
                for state in RoleLifecycle.State.allCases {
                    let b = RoleBench(state)
                    t.expect(!b.role.isInvokable(with: [hold]), state.rawValue)
                    b.switches = [hold]
                    t.expectEqual(b.claim("w") != nil, [.pausing, .terminating, .cleaningUp].contains(state), state.rawValue)
                    // No command of anybody's lifts it.
                    b.command(.resume); b.command(.retry); b.command(.reconcile, policy: [])
                    t.expect(!b.role.isInvokable(with: [hold]), "after the commands, \(state.rawValue)")
                }
            }
        },
        bench("pausing under way: a resume asked meanwhile waits for the stop, then goes on by itself", .ready) { t, b in
            b.pause()
            b.resume()
            t.expectEqual(b.role.state, .pausing, "the stop stays owed")
            t.expectEqual(b.role.holds, [])
            t.expectEqual(b.role.operation?.pauseCause, [.manual])
            b.work()
            t.expectEqual(b.role.state, .ready)
            t.expectEqual(b.driver.phases, [.pausing, .resuming])
        },
        // theirs: server/src/modules/agent-lifecycle/__tests__/lifecycle.test.ts › keeps a budget pause's cause when the budget is resumed before the pause's Stop runs
        // theirs: server/src/modules/agent-lifecycle/__tests__/lifecycle.test.ts › records why a budget pause started on its lifecycle operation
        bench("lifecycle.test.ts :444 and :460 a budget pause says why it began even when the budget is raised before the stop runs", .ready) { t, b in
            b.budget(true)
            t.expectEqual(b.role.operation?.pauseCause, [.budget])
            b.budget(false)
            t.expectEqual(b.role.state, .pausing)
            t.expectEqual(b.role.holds, [])
            t.expectEqual(b.role.operation?.pauseCause, [.budget])
        },
        bench("a role being prepared is paused and goes back to being prepared, never past it") { t, b in
            b.pause(); b.work()
            t.expectEqual(b.role.state, .paused)
            b.resume(); b.work()
            t.expectEqual(b.driver.phases, [.pausing, .resuming, .preparing, .verifying])
            t.expectEqual(b.role.state, .ready)
        },
        bench("a hold put while it was being tried keeps it out of ready", .verifying) { t, b in
            b.store.rows[RoleBench.id]?.holds = [.budget]
            b.work()
            t.expectEqual(b.role.state, .paused)
        },
    ]
}
