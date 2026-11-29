import Foundation
import LampBoardCore
import TestKit

/// A role's standing and work, field by field: what each command and each write
/// leaves, and what it does not touch.
enum RoleEdgesSuite {

    typealias Bench = RoleBench
    static func bench(_ name: String, _ body: @escaping (Assertions) -> Void) -> TestCase { TestCase(name, body) }
    static func with(_ state: RoleState, holds: [RoleHold] = [], _ edit: (inout RoleStanding) -> Void = { _ in }) -> Bench {
        let b = Bench(state, holds: holds)
        edit(&b.store.rows[Bench.id]!)
        return b
    }
    static func claimed(_ state: RoleState, _ edit: (inout RoleStanding) -> Void = { _ in }) -> (Bench, RoleStanding) {
        let b = with(state, edit)
        return (b, b.claim("me")!)
    }

    static let suite = TestSuite("RoleEdges", commands + work + worker)

    static let commands: [TestCase] = [
        bench("a resume of a role that is not still is refused, whatever holds it") { t in
            for state in [RoleState.preparing, .verifying, .pendingApproval, .terminating, .cleaningUp, .terminated, .rejected] {
                guard case .refused = with(state, holds: [.budget]).command(.resume) else { t.fail(state.rawValue); continue }
            }
        },
        bench("a policy does not touch a role that waits for a yes, or is ending") { t in
            for state in [RoleState.pendingApproval, .terminating, .cleaningUp, .terminated, .rejected] {
                t.expectEqual(with(state).command(.reconcile, policy: [.budget]), .unchanged, state.rawValue)
            }
        },
        bench("a named hold is lifted alone") { t in
            let b = with(.paused, holds: [.manual, .budget])
            b.command(.resume, hold: .budget)
            t.expectEqual(b.role.holds, [.manual])
        },
        bench("a phase ends only with its host, every step of it, its owner and a lease that lives") { t in
            let (b, _) = claimed(.preparing) { $0.requiredSteps = ["a", "b"]; $0.operation?.hostComplete = true; $0.operation?.completedSteps = ["a"] }
            func done(_ owner: String? = "me") -> RoleStanding.Outcome { b.role.changed(.complete, .init(owner: owner, operationId: "n"), now: b.now) }
            t.expectEqual(done(), .stale)
            b.store.rows[Bench.id]?.operation?.completedSteps = ["a", "b"]
            t.expectEqual(done(nil), .stale)
            t.expectEqual(done("other"), .stale)
            b.store.rows[Bench.id]?.operation?.hostComplete = false
            t.expectEqual(done(), .stale)
            b.store.rows[Bench.id]?.operation?.hostComplete = true
            b.later(119.9)
            t.expectEqual(done().standing?.state, .verifying)
            b.later(0.1)
            t.expectEqual(done(), .stale)
            b.later(-1)
            b.store.rows[Bench.id]?.requiredSteps = nil
            t.expectEqual(done(), .stale, "steps not chosen are not done")
        },
        bench("what a move leaves: no error, no work, when it was paused, where a resume goes") { t in
            let b = with(.ready) { $0.error = "e"; $0.work = .error; $0.operation?.attempts = 4 }
            b.pause()
            t.expectNil(b.role.error)
            t.expectEqual(b.role.work, .idle)
            t.expectEqual(b.role.pausedAt, b.now)
            t.expectEqual(b.role.operation?.resumeState, .ready)
            t.expectEqual(b.role.operation?.attempts, 0)
            let at = b.now
            b.later(10); b.work()
            t.expectEqual(b.role.pausedAt, at, "paused since the pause was asked")
            b.resume(); b.work()
            t.expectNil(b.role.pausedAt)
            t.expectEqual(b.role.operation?.resumeState, .ready)
            let fresh = Bench(.verifying); fresh.work()
            t.expectEqual(fresh.role.operation?.resumeState, .ready)
            let ended = with(.ready) { $0.work = .running }
            ended.command(.terminate)
            t.expectEqual(ended.role.work, .idle)
            let trying = Bench(.verifying)
            trying.pause(); trying.work()
            t.expectEqual(trying.role.operation?.resumeState, .verifying, "carried through the pause")
        },
        bench("a retry takes away the error, the wait and the parking, and keeps the operation") { t in
            let b = with(.verifying) {
                $0.error = "e"
                $0.operation?.retryRequired = true; $0.operation?.verificationFailures = 3; $0.operation?.retryAt = Bench.t0; $0.operation?.waitingForSignal = true
            }
            b.command(.retry)
            t.expectNil(b.role.error)
            t.expectEqual(b.role.operation, RoleOperation(id: "op-0"))
            t.expectEqual(b.role.version, 1)
        },
        bench("the switches' holds are said once, after the role's own; ready alone is startable") { t in
            t.expectEqual(with(.ready, holds: [.stop]).role.holds(with: [.stop, .projectStop]), [.stop, .projectStop])
            t.expectEqual(with(.ready, holds: [.budget]).role.holds(with: [.projectStop, .stop]), [.budget, .stop, .projectStop])
            for state in RoleState.allCases { t.expectEqual(Bench(state).role.isInvokable(with: []), state == .ready, state.rawValue) }
            t.expectEqual(RoleHold.sentence([]), nil)
            t.expectEqual(RoleHold.sentence(RoleHold.allCases), "Paused: you + its budget + STOP + the project's stop + its setup")
        },
        bench("the commands from one state to another, the fewest: none, one, two, or none there are") { t in
            func path(_ a: RoleState, _ b: RoleState) -> [String]? { RoleLifecycle.path(from: a, to: b)?.map { $0.command.rawValue } }
            t.expectEqual(path(.ready, .ready), [])
            t.expectEqual(path(.ready, .pausing), ["pause"])
            t.expectEqual(path(.verifying, .pausing), ["pause"])
            t.expectEqual(path(.pausing, .resuming), ["complete", "resume"])
            t.expectEqual(path(.resuming, .verifying), ["complete"])
            t.expectEqual(path(.pendingApproval, .preparing), ["approve"])
            t.expectNil(path(.terminated, .ready))
            t.expectNil(path(.ready, .terminated))
        },
    ]

    static let work: [TestCase] = [
        bench("work is due from the moment its lease or its wait is over, and not a moment before") { t in
            let b = with(.pausing) { $0.operation?.leaseUntil = Bench.t0.addingTimeInterval(10) }
            t.expect(!b.role.isDue(Bench.t0.addingTimeInterval(9.999)))
            t.expect(b.role.isDue(Bench.t0.addingTimeInterval(10)))
            let w = with(.pausing) { $0.operation?.retryAt = Bench.t0.addingTimeInterval(10) }
            t.expect(!w.role.isDue(Bench.t0.addingTimeInterval(9.999)))
            t.expect(w.role.isDue(Bench.t0.addingTimeInterval(10)))
            for state in RoleState.allCases { t.expectEqual(Bench(state).role.isDue(Bench.t0), state.isWorkPending, state.rawValue) }
            t.expect(!with(.resuming) { $0.operation?.retryRequired = true }.role.hasWork)
            t.expect(with(.pausing) { $0.operation?.retryRequired = true }.role.hasWork, "a stop is never parked")
        },
        bench("a claim: the owner, two minutes, one attempt more, no word to look again") { t in
            let (b, s) = claimed(.verifying) { $0.operation?.recheckRequested = true; $0.operation?.attempts = 2 }
            t.expectEqual(s.operation?.leaseOwner, "me")
            t.expectEqual(s.operation?.leaseUntil, b.now.addingTimeInterval(120))
            t.expectEqual(s.operation?.attempts, 3)
            t.expectEqual(s.operation?.recheckRequested, false)
            b.later(60)
            t.expectEqual(b.role.renewed(s, by: "me", now: b.now)?.operation?.leaseUntil, b.now.addingTimeInterval(120))
            for body in [b.role.renewed(s, by: "other", now: b.now), b.role.hostCompleted(s, by: "other"), b.role.choosing(["x"], s, by: "other"),
                         b.role.deferred(.init(), s, by: "other", now: b.now)] { t.expectNil(body) }
            var old = s; old.version = 0
            t.expectNil(b.role.renewed(old, by: "me", now: b.now))
            var named = s; named.id = "example/other"
            t.expectNil(b.role.renewed(named, by: "me", now: b.now))
            let none = with(.pausing) { $0.operation = nil }
            t.expectEqual(none.claim("me")?.operation?.leaseOwner, "me")
        },
        bench("a wait for something outside, or a parking, is only where it may be") { t in
            let (b, s) = claimed(.preparing)
            let wait = b.role.deferred(.init(waitForSignal: true), s, by: "me", now: b.now)
            t.expectEqual(wait?.operation?.waitingForSignal, false)
            t.expectEqual(wait?.operation?.retryAt, b.now.addingTimeInterval(2))
            let park = b.role.deferred(.init(error: "e", retryRequired: true), s, by: "me", now: b.now)
            t.expectEqual(park?.operation?.retryRequired, false)
            t.expectEqual(park?.operation?.retryAt, b.now.addingTimeInterval(60))
            let (v, seen) = claimed(.verifying) { $0.error = "before" }
            let waited = v.role.deferred(.init(waitForSignal: true), seen, by: "me", now: v.now)
            t.expectNil(waited?.error)
            t.expectEqual(waited?.operation?.waitingForSignal, true)
            let (r, resumed) = claimed(.resuming)
            t.expectEqual(r.role.deferred(.init(error: "e", retryRequired: true), resumed, by: "me", now: r.now)?.operation?.retryRequired, true)
        },
        bench("a recheck, a wake and a release, each only of what it is for") { t in
            let parked = with(.verifying) { $0.error = "e"; $0.operation?.waitingForSignal = true; $0.operation?.retryAt = Bench.t0 }
            let again = parked.role.rechecked(now: parked.now)
            t.expectNil(again?.error)
            t.expectEqual(again?.operation, RoleOperation(id: "op-0"))
            for state in RoleState.allCases where ![.preparing, .verifying, .resuming].contains(state) { t.expectNil(Bench(state).role.rechecked(now: Bench.t0), state.rawValue) }
            let stopping = with(.pausing) { $0.operation?.retryAt = Bench.t0 }
            t.expectEqual(stopping.role.stoppingWoken()?.operation?.recheckRequested, false)
            t.expectNil(stopping.role.stoppingWoken()?.operation?.retryAt)
            let (held, _) = claimed(.terminating)
            t.expectEqual(held.role.stoppingWoken()?.operation?.recheckRequested, true)
            t.expectNil(Bench(.pausing).role.stoppingWoken(), "nothing waits")
            let holder = RoleOperation.LeaseHolder(bootId: "b", pid: 1)
            t.expectNil(with(.pausing) { $0.operation?.leaseHolder = holder }.role.released(holder: holder), "nobody holds it")
        },
        bench("a verdict's words, one by one") { t in
            func verdict(_ code: String, _ level: EnvironmentCheck.Level) -> RoleFailure? {
                EnvironmentTest(agent: "x", checks: [EnvironmentCheck(code, level, "x")], testedAt: Bench.t0, ran: true).verdict
            }
            for (code, want) in [("opencode_model_invalid", RoleFailure.modelUnavailable), ("codex_hello_probe_model_rejected", .modelUnavailable),
                                 ("claude_cli_version_incompatible", .modelUnavailable), ("x_hello_probe_failed", .testFailed)] {
                t.expectEqual(verdict(code, .error), want, code)
            }
            t.expectEqual(verdict("claude_hello_probe_passed", .warn), .testFailed, "said as a warning is not passed")
            t.expectNil(verdict("claude_hello_probe_passed", .info))
            t.expectEqual(RoleFailure.allCases.map(\.rawValue), ["harness_test_failed", "harness_auth_failed", "harness_model_unavailable", "harness_command_unavailable",
                                                                 "harness_cwd_invalid", "harness_probe_timed_out", "harness_probe_unexpected_output", "test_environment_unavailable"])
        },
    ]

    static let worker: [TestCase] = [
        bench("a resume chooses its steps again; a pause keeps the ones it had") { t in
            let b = Bench()
            b.work()
            b.driver.steps = ["x"]
            b.pause(); b.work()
            t.expectEqual(b.driver.stepped, [])
            b.resume(); b.work()
            t.expectEqual(b.driver.stepped, ["x"])
        },
        bench("a pass that may not take a phase does not see it due, nor take it when named") { t in
            let b = Bench(.verifying)
            var picky = b.worker
            picky.takes = { $0 != .verifying }
            t.expectEqual(try? picky.due(), [])
            try? picky.process(Bench.id)
            t.expectEqual(b.driver.phases, [])
            t.expectEqual(b.role.operation?.attempts, 0, "not even claimed")
        },
        bench("readiness written while it was told to stop is kept, and handed over by nobody") { t in
            let b = Bench(.verifying)
            b.driver.onHost = { _ in b.running = false; return .complete }
            b.work()
            t.expectEqual(b.role.state, .ready)
            t.expectEqual(b.driver.readied, 0)
        },
        bench("only the test itself, failed plainly, counts against a role") { t in
            let step = Bench(.verifying)
            step.driver.steps = ["s"]
            step.driver.onStep = { _ in throw RoleFailure.testFailed }
            step.work()
            t.expectEqual(step.role.operation?.verificationFailures, 0)
            let other = Bench(.verifying)
            other.driver.onHost = { _ in throw RoleFailure.timedOut }
            other.work()
            t.expectEqual(other.role.operation?.verificationFailures, 0)
            let early = Bench(.preparing)
            early.driver.onHost = { _ in throw RoleFailure.testFailed }
            early.work()
            t.expectEqual(early.role.operation?.verificationFailures, 0)
            let plain = Bench(.verifying)
            plain.driver.onHost = { _ in throw RoleFailure.testFailed }
            plain.work()
            t.expectEqual(plain.role.operation?.verificationFailures, 1)
        },
        bench("the lease is renewed while a step of the machine's runs, and only then") { t in
            let b = RoleBench(.preparing)
            var seen: [Date?] = []
            b.driver.onHost = { _ in
                seen.append(b.role.operation?.leaseUntil)
                // As long as the lease itself, with the timer ticking in it.
                b.later(119)
                for _ in 0..<200 where b.role.operation?.leaseUntil == seen[0] { usleep(10_000) }
                seen.append(b.role.operation?.leaseUntil)
                b.later(60)
                t.expect(!b.role.isDue(b.now), "no second worker takes it")
                return .pending("later")
            }
            let worker = RoleWorker(store: b.store, driver: b.driver, switches: { _ in [] }, holder: .init(bootId: "boot", pid: 7),
                                    report: { _, _ in }, canRun: { true }, now: { b.now }, newId: { b.name() }, renewal: 0.03)
            try? worker.process(RoleBench.id)
            t.expectEqual(seen, [RoleBench.t0.addingTimeInterval(120), RoleBench.t0.addingTimeInterval(239)])
            let after = b.role
            usleep(120_000)
            t.expectEqual(b.role, after, "and the timer ends with it")
        },
        bench("a step not done yet says so") { t in
            let b = Bench(.preparing)
            b.driver.steps = ["s"]
            b.driver.onStep = { _ in .pending("x") }
            b.work()
            t.expectEqual(b.role.operation?.pendingReason, "step_pending")
        },
        bench("a role that is not there is nothing to do") { t in
            let b = Bench(nil)
            b.work(); b.sweep()
            t.expectEqual(b.driver.phases, [])
            t.expectEqual(b.store.rows.count, 0)
        },
    ]
}
