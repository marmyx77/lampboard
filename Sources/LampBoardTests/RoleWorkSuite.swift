import Foundation
import LampBoardCore
import TestKit

/// T-L03, T-L04 and the worker's part of T-L05 and T-L15. Paperclip's
/// lifecycle.test.ts, restart-verification.test.ts, verification-retry.test.ts and
/// diagnostics.test.ts.
enum RoleWorkSuite {

    static func bench(_ name: String, _ state: RoleLifecycle.State? = .preparing, _ body: @escaping (Assertions, RoleBench) -> Void) -> TestCase {
        TestCase(name) { t in body(t, RoleBench(state)) }
    }
    static func failed(_ name: String, _ failure: RoleFailure = .testFailed, _ body: @escaping (Assertions, RoleBench) -> Void) -> TestCase {
        TestCase("verification-retry.test.ts " + name) { t in body(t, RoleBench.failed(failure)) }
    }

    static let suite = TestSuite("RoleWork", leases + retries + waits + verdicts + handoff)

    struct Private: Error, CustomStringConvertible { let description = "secret provider output" }

    static let leases: [TestCase] = [
        // theirs: server/src/modules/agent-lifecycle/__tests__/lifecycle.test.ts › commits the record before preparation and verifies before admission
        bench("lifecycle.test.ts :182 commits the record before preparation and verifies before admission") { t, b in
            t.expectEqual(b.role.status, .paused)
            b.driver.onHost = { role in
                t.expectEqual(b.role.state, role.state, "what is worked on is what is written")
                return .complete
            }
            b.work()
            t.expectEqual(b.driver.phases, [.preparing, .verifying])
            t.expectEqual(b.role.state, .ready)
            t.expectEqual(b.role.status, .idle)
        },
        // theirs: server/src/modules/agent-lifecycle/__tests__/lifecycle.test.ts › fences a late completion when termination replaces preparation
        bench("lifecycle.test.ts :892 fences a late completion when termination replaces preparation", .paused) { t, b in
            b.resume()
            guard let claimed = b.claim("old") else { return t.fail("not claimed") }
            b.write(b.role.choosing([], claimed, by: "old"))
            b.command(.terminate)
            t.expect(!b.write(b.role.hostCompleted(claimed, by: "old")))
            t.expectEqual(b.command(.complete, version: claimed.version, owner: "old"), .stale)
            t.expectEqual(b.role.state, .terminating)
        },
        // theirs: server/src/modules/agent-lifecycle/__tests__/lifecycle.test.ts › retains required plugin IDs and checks the operation and company on each reply
        bench("lifecycle.test.ts :922 a step's answer counts only for a step chosen, and only once") { t, b in
            b.driver.steps = ["files"]
            b.driver.onStep = { name in t.expectEqual(name, "files"); return .complete }
            b.work()
            t.expectEqual(b.role.requiredSteps, ["files"])
            t.expectEqual(b.driver.stepped, ["files", "files"], "once a phase")
        },
        // theirs: server/src/modules/agent-lifecycle/__tests__/lifecycle.test.ts › drives required resource work through setup, pause, resume, and confirmed cleanup
        bench("lifecycle.test.ts :943 drives required work through setup, pause, resume, and confirmed cleanup") { t, b in
            b.driver.steps = ["files"]
            b.work()
            b.pause(); b.work()
            t.expectEqual(b.role.state, .paused)
            b.resume(); b.work()
            t.expectEqual(b.role.state, .ready)
            b.command(.terminate); b.work()
            t.expectEqual(b.role.state, .terminated)
            t.expectEqual(b.driver.phases, [.preparing, .verifying, .pausing, .resuming, .terminating, .cleaningUp])
            t.expectEqual(b.driver.stepped.count, 6)
        },
        // theirs: server/src/modules/agent-lifecycle/__tests__/lifecycle.test.ts › keeps host completion and required plugin results across a worker restart
        bench("lifecycle.test.ts :988 keeps host completion and required results across a worker restart") { t, b in
            b.driver.steps = ["one", "two"]
            b.driver.onStep = { $0 == "one" ? .complete : .pending("later") }
            b.work()
            t.expectEqual(b.role.state, .preparing)
            t.expectEqual(b.role.operation?.hostComplete, true)
            t.expectEqual(b.role.operation?.completedSteps, ["one"])
            let asked = b.driver.asked
            b.driver.onStep = { _ in .complete }
            b.driver.steps = []
            b.command(.retry); b.work()
            t.expectEqual(b.role.state, .ready)
            t.expectEqual(b.driver.asked, asked, "the steps chosen are not chosen again")
            t.expectEqual(b.driver.count(.preparing), 1, "a step that was done is not done again")
            t.expectEqual(b.driver.stepped, ["one", "two", "two", "one", "two"])
        },
        // theirs: server/src/modules/agent-lifecycle/__tests__/lifecycle.test.ts › requires host and plugin completion and freezes the selected plugin IDs
        bench("lifecycle.test.ts :1013 requires host and step completion and freezes the selected steps") { t, b in
            guard let claimed = b.claim("test") else { return t.fail("not claimed") }
            t.expect(b.write(b.role.choosing(["a"], claimed, by: "test")))
            t.expect(!b.write(b.role.choosing([], claimed, by: "test")))
            t.expect(!b.write(b.role.stepCompleted("other", claimed, by: "test")))
            func complete() -> RoleStanding.Outcome { b.command(.complete, version: claimed.version, owner: "test") }
            t.expectEqual(complete(), .stale)
            t.expect(b.write(b.role.stepCompleted("a", claimed, by: "test")))
            t.expectEqual(complete(), .stale)
            t.expect(b.write(b.role.hostCompleted(claimed, by: "test")))
            t.expectEqual(complete().standing?.state, .verifying)
            t.expect(!b.write(b.role.stepCompleted("a", claimed, by: "test")))
        },
        // theirs: server/src/modules/agent-lifecycle/__tests__/lifecycle.test.ts › recovers an expired lease and never accepts an expired completion
        bench("lifecycle.test.ts :1151 recovers an expired lease and never accepts an expired completion", .paused) { t, b in
            b.resume()
            guard let claim = b.claim("first", at: b.now.addingTimeInterval(-180)) else { return t.fail("not claimed") }
            b.write(b.role.choosing([], claim, by: "first"))
            b.write(b.role.hostCompleted(claim, by: "first"))
            t.expectEqual(b.command(.complete, version: claim.version, owner: "first"), .stale)
            t.expect(b.claim("second") != nil)
            t.expectNil(b.claim("third"), "one holder at a time")
        },
        // theirs: server/src/modules/agent-lifecycle/__tests__/restart-verification.test.ts › verifies again at once when the verifier's process is proven gone, not after the lease
        bench("restart-verification.test.ts :66 verifies again at once when the verifier's process is proven gone, not after the lease", .verifying) { t, b in
            t.expect(b.claim("gone") != nil)
            t.expectNil(b.claim("next"))
            t.expect(b.write(b.role.released(holder: .init(bootId: "boot", pid: 7))))
            b.work()
            t.expectEqual(b.role.state, .ready)
        },
        // theirs: server/src/modules/agent-lifecycle/__tests__/restart-verification.test.ts › never takes over a verification whose process is alive
        bench("restart-verification.test.ts :76 never takes over a verification whose process is another than the one proven gone", .verifying) { t, b in
            t.expect(b.claim("alive") != nil)
            for holder in [RoleOperation.LeaseHolder(bootId: "boot", pid: 8), .init(bootId: "other", pid: 7)] {
                t.expect(!b.write(b.role.released(holder: holder)))
            }
            b.work()
            t.expectEqual(b.driver.phases, [])
            t.expectEqual(b.role.operation?.leaseOwner, "alive")
        },
        // theirs: server/src/modules/agent-lifecycle/__tests__/restart-verification.test.ts › stamps the claiming process on the lease and clears it with the lease
        bench("restart-verification.test.ts :87 stamps the claiming process on the lease and clears it with the lease", .verifying) { t, b in
            guard let claimed = b.claim("owner") else { return t.fail("not claimed") }
            t.expectEqual(claimed.operation?.leaseHolder, .init(bootId: "boot", pid: 7))
            t.expect(b.write(b.role.deferred(.init(), claimed, by: "owner", now: b.now)))
            t.expectNil(b.role.operation?.leaseHolder)
            t.expectNil(b.role.operation?.leaseOwner)
        },
        bench("a pass takes a role through eight phases at most, the oldest first, and only the phases it may") { t, b in
            for n in 1...3 { b.store.rows["example/r\(n)"] = RoleStanding(id: "example/r\(n)", state: .pausing, holds: [.manual], operation: RoleOperation(id: "o"), updatedAt: b.now.addingTimeInterval(Double(-n))) }
            t.expectEqual(try? b.worker.due(), ["example/r3", "example/r2", "example/r1", "example/qa"])
            var picky = b.worker
            picky.takes = { $0 != .verifying }
            try? picky.sweep()
            t.expectEqual(b.role.state, .verifying, "the phase that spends is not taken by a pass that may not")
            t.expectEqual(b.driver.count(.verifying), 0)
            t.expectEqual(b.store.rows["example/r1"]?.state, .paused)
        },
    ]

    static let retries: [TestCase] = [
        TestCase("adapters/postgres.ts lifecyclePendingRetryDelayMs: 2 s doubling to 60") { t in
            t.expectEqual((1...7).map { RoleStanding.pendingDelay(passes: $0) }, [2, 4, 8, 16, 32, 60, 60])
        },
        bench("a step that says not yet waits longer each time, and says why") { t, b in
            b.driver.onHost = { _ in .pending("a run is still stopping") }
            for delay in [2.0, 4, 8] {
                b.work()
                t.expectEqual(b.role.operation?.retryAt, b.now.addingTimeInterval(delay))
                t.expectEqual(b.role.operation?.pendingReason, "a run is still stopping")
                b.work()
                b.later(delay)
            }
            t.expectEqual(b.driver.phases.count, 3, "never before its time")
        },
        // theirs: server/src/modules/agent-lifecycle/__tests__/verification-retry.test.ts › parks a real missing-default selection across restart and permits repair through the normal ready handoff
        bench("verification-retry.test.ts :58 parks a configuration failure across a restart and permits repair through the normal ready handoff") { t, b in
            b.driver.onHost = { if $0.state == .verifying { throw RoleFailure.signIn }; return .complete }
            b.work()
            t.expectEqual(b.role.operation?.retryRequired, true)
            t.expectNil(b.role.operation?.retryAt)
            t.expect(b.role.error?.contains("Sign in") == true, b.role.error ?? "")
            t.expectEqual(b.driver.readied, 0)
            let calls = b.driver.phases.count
            b.later(86_400); b.sweep()
            t.expectEqual(b.driver.phases.count, calls)
            b.driver.onHost = { _ in .complete }
            b.command(.retry); b.sweep()
            t.expectEqual(b.role.state, .ready)
            t.expectNil(b.role.error)
            t.expectEqual(b.driver.readied, 1)
        },
        // theirs: server/src/modules/agent-lifecycle/__tests__/verification-retry.test.ts › parks owned account failures after pause/resume and accepts a durable connection repair recheck
        bench("verification-retry.test.ts :96 a role parked after a resume accepts a repair's recheck (a resume fails plainly here: nothing is parked)", .verifying) { t, b in
            b.store.rows[RoleBench.id]?.operation?.retryRequired = true
            t.expect(!b.write(b.role.rechecked(now: b.now)))
            t.expect(b.write(b.role.rechecked(repaired: true, now: b.now)))
            b.work()
            t.expectEqual(b.role.state, .ready)
        },
        // theirs: server/src/modules/agent-lifecycle/__tests__/verification-retry.test.ts › persists a failed test across worker restarts without scanning, claiming, or probing it again
        failed(":132 persists a failed test across worker restarts without scanning, claiming, or probing it again") { t, b in
            t.expectEqual(b.role.state, .verifying)
            t.expectEqual(b.role.operation?.retryRequired, true)
            t.expectNil(b.role.operation?.retryAt)
            t.expectNil(b.role.operation?.leaseOwner)
            t.expect(b.role.error?.contains("Nothing is tried again") == true)
            let before = b.role, calls = b.driver.phases.count
            b.later(86_400); b.sweep(); b.work()
            t.expectNil(b.claim("new-owner"))
            t.expectEqual(b.driver.phases.count, calls)
            t.expectEqual(b.role, before)
        },
        // theirs: server/src/modules/agent-lifecycle/__tests__/verification-retry.test.ts › does not let an in-flight failed verifier overwrite a completed connection repair
        bench("verification-retry.test.ts :154 does not let an in-flight failed verifier overwrite a completed repair", .verifying) { t, b in
            b.store.rows[RoleBench.id]?.operation?.verificationFailures = 2
            b.store.rows[RoleBench.id]?.requiredSteps = []
            guard let claimed = b.claim("old") else { return t.fail("not claimed") }
            t.expect(b.write(b.role.rechecked(expecting: 1, repaired: true, now: b.now)))
            t.expect(b.write(b.role.deferred(.init(error: "Old missing account", retryRequired: true), claimed, by: "old", now: b.now)))
            t.expectNil(b.role.error)
            t.expectEqual(b.role.operation?.retryRequired, false)
            t.expectNil(b.role.operation?.retryAt)
            t.expectEqual(b.role.operation?.verificationFailures, 0)
            t.expect(b.claim("new") != nil)
        },
        // theirs: server/src/modules/agent-lifecycle/__tests__/verification-retry.test.ts › permits an explicit retry of the same operation and completes verification before readiness
        failed(":176 permits an explicit retry of the same operation and completes verification before readiness") { t, b in
            let operation = b.role.operation?.id
            b.driver.onHost = { role in
                t.expectEqual(b.role.state, .verifying)
                t.expectEqual(b.role.operation?.retryRequired, false)
                t.expectEqual(b.role.operation?.verificationFailures, 0)
                t.expectEqual(role.operation?.id, operation)
                return .complete
            }
            b.command(.retry); b.work()
            t.expectEqual(b.role.state, .ready)
        },
        // theirs: server/src/modules/agent-lifecycle/__tests__/verification-retry.test.ts › does not spend verification retries on claims deferred before the host test
        bench("verification-retry.test.ts :197 does not spend verification retries on claims deferred before the host test", .verifying) { t, b in
            b.driver.onHost = { _ in throw RoleFailure.testFailed }
            var deferring = true
            var worker = b.worker
            var asked = 0
            worker.canRun = { asked += 1; return !deferring || asked % 2 == 1 }
            func due() { asked = 0; b.later(61); try? worker.process(RoleBench.id) }
            due(); due()
            t.expectEqual(b.driver.phases, [])
            t.expectEqual(b.role.operation?.attempts, 2)
            t.expectEqual(b.role.operation?.verificationFailures, 0)
            deferring = false
            due()
            t.expectEqual(b.role.operation?.verificationFailures, 1)
            deferring = true; due()
            t.expectEqual(b.role.operation?.verificationFailures, 1)
            deferring = false
            due()
            t.expectEqual(b.role.operation?.retryRequired, false)
            due()
            t.expectEqual(b.driver.phases.count, 3)
            t.expectEqual(b.role.operation?.verificationFailures, 3)
            t.expectEqual(b.role.operation?.retryRequired, true)
        },
        // theirs: server/src/modules/agent-lifecycle/__tests__/verification-retry.test.ts › recovers from a generic failed test before the automatic retry budget is exhausted
        failed(":254 recovers from a generic failed test before the automatic retry budget is exhausted", .timedOut) { t, b in
            b.driver.onHost = { _ in throw RoleFailure.testFailed }
            b.later(61); b.work()
            t.expectEqual(b.role.operation?.retryRequired, false)
            b.driver.onHost = { _ in .complete }
            b.later(61); b.work()
            t.expectEqual(b.role.state, .ready)
        },
        // theirs: server/src/modules/agent-lifecycle/__tests__/verification-retry.test.ts › rechecks changed execution configuration but leaves a name edit waiting
        failed(":266 rechecks changed execution configuration but leaves anything else waiting") { t, b in
            t.expect(!b.write(b.role.rechecked(now: b.now)))
            t.expectEqual(b.role.operation?.retryRequired, true)
            b.driver.onHost = { _ in .complete }
            t.expect(b.write(b.role.rechecked(repaired: true, now: b.now)))
            t.expectEqual(b.role.operation?.verificationFailures, 0)
            b.work()
            t.expectEqual(b.role.state, .ready)
        },
        // theirs: server/src/modules/agent-lifecycle/__tests__/verification-retry.test.ts › does not let a stale verification failure park newly saved configuration
        failed(":281 does not let a stale verification failure park newly saved configuration", .signIn) { t, b in
            b.command(.retry)
            guard let claimed = b.claim("old") else { return t.fail("not claimed") }
            b.store.rows[RoleBench.id]?.version += 1
            t.expect(!b.write(b.role.deferred(.init(error: "Old failure", retryRequired: true), claimed, by: "old", now: b.now)))
            t.expectEqual(b.role.operation?.retryRequired, false)
        },
        // theirs: server/src/modules/agent-lifecycle/__tests__/verification-retry.test.ts › keeps automatic recovery for %s
        TestCase("verification-retry.test.ts :293 keeps automatic recovery for a timeout, an unavailable environment and what is not classified") { t in
            for failure in [RoleFailure.timedOut, .environmentUnavailable] {
                let b = RoleBench.failed(failure)
                t.expectEqual(b.role.operation?.retryRequired, false)
                t.expectEqual(b.role.operation?.retryAt, b.now.addingTimeInterval(60))
                b.later(60)
                t.expect(b.claim("automatic") != nil)
            }
            let b = RoleBench()
            b.driver.onHost = { if $0.state == .verifying { throw Private() }; return .complete }
            b.work()
            t.expectEqual(b.role.operation?.retryAt, b.now.addingTimeInterval(60))
            t.expect(b.role.error?.contains("secret") == false)
        },
        // theirs: server/src/modules/agent-lifecycle/__tests__/verification-retry.test.ts › still completes termination and cleanup when verification needs repair
        failed(":302 still completes termination and cleanup when verification needs repair") { t, b in
            b.driver.onHost = { _ in .complete }
            b.command(.terminate); b.work()
            t.expectEqual(b.role.state, .terminated)
            t.expect(b.driver.phases.contains(.cleaningUp))
        },
        // theirs: server/src/modules/agent-lifecycle/__tests__/diagnostics.test.ts › lifecycle failure diagnostics › bounds retries for due work while plugins are unavailable and stops reading after shutdown
        bench("diagnostics.test.ts :159 a phase that cannot be done is tried at its time and not more, and not after a stop") { t, b in
            b.driver.steps = ["x"]
            b.driver.onStep = { _ in throw Private() }
            for _ in 0..<5 { b.work() }
            t.expectEqual(b.driver.stepped.count, 1)
            b.later(60); b.work()
            t.expectEqual(b.driver.stepped.count, 2)
            b.running = false
            b.later(600); b.sweep()
            t.expectEqual(b.driver.stepped.count, 2)
        },
        // theirs: server/src/modules/agent-lifecycle/__tests__/lifecycle.test.ts › defers automatic policy changes while a task holds the agent lock
        bench("lifecycle.test.ts :870 retains the failed phase and the same operation for retry") { t, b in
            b.driver.onHost = { if $0.state == .verifying { throw Private() }; return .complete }
            b.work()
            t.expectEqual(b.role.state, .verifying)
            t.expect(b.role.error?.contains("secret") == false)
            b.driver.onHost = { _ in .complete }
            b.command(.retry); b.work()
            t.expectEqual(b.role.state, .ready)
        },
        bench("a retry asked while somebody works is a word to look again, not a second worker", .verifying) { t, b in
            t.expect(b.claim("working") != nil)
            b.command(.retry)
            t.expectEqual(b.role.operation?.leaseOwner, "working")
            t.expectEqual(b.role.operation?.recheckRequested, true)
        },
    ]

    static func waiting() -> RoleBench {
        let b = RoleBench()
        b.driver.onHost = { $0.state == .verifying ? .waiting : .complete }
        b.work()
        return b
    }

    static let waits: [TestCase] = [
        // theirs: server/src/modules/agent-lifecycle/__tests__/diagnostics.test.ts › lifecycle readiness handoff › defers event-owned host verification without marking host or readiness complete
        // theirs: server/src/modules/agent-lifecycle/__tests__/verification-retry.test.ts › parks healthy external verification without a retry deadline, claim or readiness bypass
        TestCase("diagnostics.test.ts :28 and verification-retry.test.ts :327 a check something outside will end waits with no deadline, no claim and no way to ready") { t in
            let b = waiting()
            t.expectEqual(b.role.state, .verifying)
            t.expectEqual(b.role.operation?.waitingForSignal, true)
            t.expectEqual(b.role.operation?.hostComplete, false)
            t.expectNil(b.role.operation?.retryAt)
            t.expectNil(b.role.error)
            let calls = b.driver.phases.count
            b.later(86_400); b.sweep(); b.work()
            t.expectNil(b.claim("unnotified"))
            t.expectEqual(b.driver.phases.count, calls)
            t.expectEqual(b.driver.readied, 0)
        },
        // theirs: server/src/modules/agent-lifecycle/__tests__/verification-retry.test.ts › retains a committed recheck %s the active attempt parks
        // theirs: server/src/modules/agent-lifecycle/__tests__/verification-retry.test.ts › retains a committed recheck when an expired attempt returns its earlier wait
        TestCase("verification-retry.test.ts :343 and :371 a recheck written while the attempt is going, or after it parked, is kept") { t in
            let during = RoleBench()
            during.driver.onHost = { role in
                guard role.state == .verifying, during.driver.count(.verifying) == 1 else { return .complete }
                t.expect(during.write(during.role.rechecked(now: during.now)))
                return .waiting
            }
            during.work()
            t.expectEqual(during.role.operation?.waitingForSignal, false)
            t.expectNil(during.role.operation?.retryAt)
            during.work()
            t.expectEqual(during.role.state, .ready)
            t.expectEqual(during.driver.count(.verifying), 2)
            let after = waiting()
            t.expect(after.write(after.role.rechecked(now: after.now)))
            after.driver.onHost = { _ in .complete }
            after.work()
            t.expectEqual(after.role.state, .ready)
            // The lease had already run out when the recheck came.
            let late = waiting()
            t.expect(late.write(late.role.rechecked(now: late.now)))
            guard let claimed = late.claim("expired", at: late.now.addingTimeInterval(-121)) else { return t.fail("not claimed") }
            t.expect(late.write(late.role.rechecked(now: late.now)))
            t.expectEqual(late.role.operation?.recheckRequested, true)
            t.expect(late.write(late.role.deferred(.init(waitForSignal: true), claimed, by: "expired", now: late.now)))
            t.expectEqual(late.role.operation?.waitingForSignal, false)
            t.expect(late.role.isDue(late.now))
        },
        // theirs: server/src/modules/agent-lifecycle/__tests__/verification-retry.test.ts › rolls back the recheck with its producer and coalesces redundant committed signals
        // theirs: server/src/modules/agent-lifecycle/__tests__/verification-retry.test.ts › finishes a committed recheck on a new owner without a post-commit scheduling call
        TestCase("verification-retry.test.ts :396 and :414 a recheck that was not written changes nothing; two are one, and the next pass ends it") { t in
            let b = waiting()
            _ = b.role.rechecked(now: b.now)
            t.expectEqual(b.role.operation?.waitingForSignal, true)
            b.write(b.role.rechecked(now: b.now)); b.write(b.role.rechecked(now: b.now))
            b.driver.onHost = { _ in .complete }
            b.sweep()
            let calls = b.driver.phases.count
            b.sweep()
            t.expectEqual(b.driver.phases.count, calls)
            t.expectEqual(b.role.state, .ready)
        },
        // theirs: server/src/modules/agent-lifecycle/__tests__/verification-retry.test.ts › does not rearm a parked wait after a company or version mismatch, pause or required manual repair
        TestCase("verification-retry.test.ts :441 does not rearm a parked wait after a version mismatch, a pause or a required manual repair") { t in
            let b = waiting()
            t.expectNil(b.role.rechecked(expecting: b.role.version - 1, now: b.now))
            b.pause()
            b.driver.onHost = { _ in .complete }
            b.work()
            t.expectNil(b.role.rechecked(now: b.now))
            t.expectEqual(b.role.state, .paused)
            let manual = RoleBench.failed()
            t.expectNil(manual.role.rechecked(now: manual.now))
            t.expectNil(manual.role.rechecked(onlyIfWaiting: true, repaired: true, now: manual.now))
        },
        bench("a run that ended lets the stopping go on at once", .terminating) { t, b in
            b.driver.onHost = { _ in .pending("a process is alive") }
            b.work()
            t.expect(!b.role.isDue(b.now))
            t.expect(b.write(b.role.stoppingWoken()))
            t.expect(b.role.isDue(b.now))
            t.expectNil(RoleBench(.ready).role.stoppingWoken())
        },
        bench("only a check may wait for something outside", .preparing) { t, b in
            b.driver.onHost = { _ in .waiting }
            b.work()
            t.expectEqual(b.role.state, .preparing)
            t.expectNotNil(b.role.error)
            t.expectEqual(b.role.operation?.waitingForSignal, false)
        },
    ]

    static func test(_ status: EnvironmentTest.Status, _ codes: [String]) -> EnvironmentTest {
        var checks = codes.map { EnvironmentCheck($0, .info, $0) }
        if status == .warn { checks.append(EnvironmentCheck("x_note", .warn, "x")) }
        if status == .fail { checks.append(EnvironmentCheck("x_error", .error, "x")) }
        return EnvironmentTest(agent: "test", checks: checks, testedAt: RoleBench.t0, ran: true)
    }

    static let verdicts: [TestCase] = [
        // theirs: server/src/__tests__/agent-harness-verification.test.ts › saved harness verification › classifies %s without keeping provider output
        TestCase("agent-harness-verification.test.ts :11 classifies a check without keeping provider output") { t in
            for (code, want) in [("opencode_hello_probe_auth_required", RoleFailure.signIn), ("opencode_hello_probe_model_unavailable", .modelUnavailable),
                                 ("opencode_command_unresolvable", .commandUnavailable), ("opencode_cwd_invalid", .folderInvalid),
                                 ("opencode_hello_probe_timed_out", .timedOut), ("opencode_hello_probe_unexpected_output", .unexpectedOutput),
                                 ("private provider error", .testFailed)] {
                t.expectEqual(test(.fail, [code]).verdict, want, code)
            }
        },
        // theirs: server/src/__tests__/agent-harness-verification.test.ts › saved harness verification › preserves a retryable failed check before classifying configuration failures
        TestCase("agent-harness-verification.test.ts :32 preserves a retryable failed check before classifying configuration failures") { t in
            var temporary = test(.fail, ["opencode_cwd_invalid", "opencode_command_unresolvable"])
            temporary.checks[0].level = .error
            temporary.checks[0].retryable = true
            t.expectEqual(temporary.verdict, .environmentUnavailable)
            temporary.checks[0].level = .info
            t.expectEqual(temporary.verdict, .commandUnavailable)
        },
        // theirs: server/src/__tests__/agent-harness-verification.test.ts › saved harness verification › rejects %s with %j
        TestCase("agent-harness-verification.test.ts :39 rejects, the cases of agents that are here") { t in
            for (status, codes) in [(EnvironmentTest.Status.fail, []), (.warn, ["claude_hello_probe_auth_required"]), (.warn, ["gemini_hello_probe_timed_out"]),
                                    (.pass, ["claude_hello_probe_skipped_custom_command"]), (.warn, ["cli_version_probe_mismatch"]),
                                    (.pass, ["adapter_auth_missing"]), (.warn, ["claude_hello_probe_passed", "claude_hello_probe_auth_required"])] {
                t.expectNotNil(test(status, codes).verdict, "\(status) \(codes)")
            }
        },
        // theirs: server/src/__tests__/agent-harness-verification.test.ts › saved harness verification › accepts %s with %j
        TestCase("agent-harness-verification.test.ts :49 accepts, the cases of agents that are here") { t in
            for (status, codes) in [(EnvironmentTest.Status.pass, ["command_command_resolvable"]), (.warn, ["claude_hello_probe_passed", "optional_environment_warning"]),
                                    (.pass, ["codex_hello_probe_succeeded"])] {
                t.expectNil(test(status, codes).verdict, "\(status) \(codes)")
            }
        },
        // theirs: server/src/services/agent-environment-test-status.test.ts › managed Runner connection test status › does not turn a failed hello into a successful Cloud connection
        // theirs: server/src/services/agent-environment-test-status.test.ts › managed Runner connection test status › does not promote a runtime error before the provider probe
        // theirs: server/src/services/agent-environment-test-status.test.ts › managed Runner connection test status › does not promote a missing hello receipt
        // theirs: server/src/services/agent-environment-test-status.test.ts › managed Runner connection test status › never promotes an unexplained warning without the exact deferred check
        // theirs: server/src/services/agent-environment-test-status.test.ts › managed Runner connection test status › preserves an unexplained provider warning even with a hello receipt
        TestCase("agent-environment-test-status.test.ts :99, :106, :113, :138, :143 a warning with no passed hello, or an error, is never a pass") { t in
            t.expectNotNil(test(.warn, ["claude_hello_probe_failed"]).verdict)
            t.expectNotNil(test(.fail, ["claude_hello_probe_passed"]).verdict)
            t.expectNotNil(test(.warn, []).verdict)
            t.expectNotNil(test(.pass, ["claude_hello_probe_skipped_unresolved_command"]).verdict)
            t.expectNil(test(.warn, ["claude_hello_probe_passed"]).verdict)
        },
        // theirs: server/src/modules/agent-lifecycle/__tests__/diagnostics.test.ts › lifecycle failure diagnostics › waits for repair only for a host verification failure: %s
        TestCase("diagnostics.test.ts :83 waits for repair only for a host verification failure") { t in
            for failure in [RoleFailure.signIn, .modelUnavailable, .commandUnavailable, .folderInvalid, .unexpectedOutput] {
                t.expect(RoleFailure.parks(.init(stage: .host, phase: .verifying), failure), failure.rawValue)
                t.expect(!RoleFailure.parks(.init(stage: .step, phase: .verifying), failure), failure.rawValue)
                t.expect(!RoleFailure.parks(.init(stage: .host, phase: .cleaningUp), failure), failure.rawValue)
            }
        },
        // theirs: server/src/modules/agent-lifecycle/__tests__/diagnostics.test.ts › lifecycle failure diagnostics › allows two automatic retries of a generic failed test before waiting for repair
        TestCase("diagnostics.test.ts :107 allows two automatic retries of a generic failed test before waiting for repair") { t in
            for failures in [1, 2, 3, 8_000] {
                t.expectEqual(RoleFailure.parks(.init(stage: .host, phase: .verifying, failures: failures), RoleFailure.testFailed), failures >= 3)
            }
        },
        // theirs: server/src/modules/agent-lifecycle/__tests__/diagnostics.test.ts › lifecycle failure diagnostics › persists safe actionable errors for %s
        // theirs: server/src/modules/agent-lifecycle/__tests__/diagnostics.test.ts › lifecycle failure diagnostics › does not treat prototype properties as allowed failure codes
        // theirs: server/src/modules/agent-lifecycle/__tests__/diagnostics.test.ts › lifecycle failure diagnostics › logs known codes without provider error contents
        TestCase("diagnostics.test.ts :114, :135 and :187 the words are fixed, whatever was thrown") { t in
            t.expect(RoleFailure.message(.init(stage: .host, phase: .verifying), RoleFailure.modelUnavailable)
                .hasPrefix("The role's test failed. The selected model is unavailable."))
            t.expectEqual(RoleFailure.message(.init(stage: .step, phase: .verifying), Private()), "The role's test: a required step failed. It could not be completed.")
            t.expectEqual(RoleFailure.message(.init(stage: .chooseSteps, phase: .verifying), Private()), "The role's test: finding its steps failed. It could not be completed.")
            t.expectEqual(RoleFailure.message(.init(stage: .transition, phase: .verifying), Private()), "The role's test: saving progress failed. It could not be completed.")
            for failure in RoleFailure.allCases { t.expect(!RoleFailure.message(.init(stage: .host, phase: .verifying), failure).contains("secret")) }
        },
        // theirs: server/src/modules/agent-lifecycle/__tests__/lifecycle.test.ts › runs the saved harness test and keeps a failed configuration out of ready
        bench("lifecycle.test.ts :470 runs the saved test and keeps a failed configuration out of ready") { t, b in
            var answer = test(.fail, ["claude_command_unresolvable"])
            b.driver.onHost = { if $0.state == .verifying, let failure = answer.verdict { throw failure }; return .complete }
            b.work()
            t.expectEqual(b.role.state, .verifying)
            t.expectEqual(b.role.status, .paused)
            answer = test(.pass, ["claude_hello_probe_passed"])
            b.write(b.role.rechecked(repaired: true, now: b.now)); b.work()
            t.expectEqual(b.role.state, .ready)
        },
        // theirs: server/src/modules/agent-lifecycle/__tests__/lifecycle.test.ts › keeps %s authentication warnings out of ready
        bench("lifecycle.test.ts :481 keeps authentication warnings out of ready") { t, b in
            b.driver.onHost = { if $0.state == .verifying, let failure = test(.warn, ["claude_hello_probe_auth_required"]).verdict { throw failure }; return .complete }
            b.work()
            t.expectEqual(b.role.state, .verifying)
            t.expect(b.role.error?.hasPrefix("The role's test failed. Authentication failed.") == true, b.role.error ?? "")
        },
    ]

    static let handoff: [TestCase] = [
        // theirs: server/src/modules/agent-lifecycle/__tests__/diagnostics.test.ts › lifecycle readiness handoff › notifies the scheduler only after host, plugins, and readiness have committed
        bench("diagnostics.test.ts :39 notifies the scheduler only after host, steps, and readiness have committed", .verifying) { t, b in
            b.driver.steps = ["s"]
            b.driver.onReady = { ready in
                t.expectEqual(b.role.state, .ready, "written before it is said")
                t.expectEqual(ready.version, 2)
                t.expectEqual(b.driver.stepped, ["s"])
            }
            b.work()
            t.expectEqual(b.driver.readied, 1)
        },
        // theirs: server/src/modules/agent-lifecycle/__tests__/diagnostics.test.ts › lifecycle readiness handoff › does not dispatch when %s prevents readiness
        TestCase("diagnostics.test.ts :58 does not dispatch when the host, a step, the transition or a hold prevents readiness") { t in
            for stage in ["host", "step", "transition", "hold"] {
                let b = RoleBench(.verifying)
                b.driver.steps = ["s"]
                switch stage {
                case "host": b.driver.onHost = { _ in .pending("x") }
                case "step": b.driver.onStep = { _ in .pending("x") }
                case "transition": b.driver.onStep = { _ in b.store.rows[RoleBench.id]?.version += 1; return .complete }
                default: b.store.rows[RoleBench.id]?.holds = [.budget]
                }
                b.driver.onReady = { _ in t.fail("dispatched by \(stage)") }
                if stage == "transition" { b.later(0) }
                try? b.worker.process(RoleBench.id)
                t.expect(b.role.state != .ready || stage == "transition", stage)
            }
        },
        // theirs: server/src/modules/agent-lifecycle/__tests__/diagnostics.test.ts › lifecycle readiness handoff › preserves committed readiness after a dispatch failure for the queue sweep to recover
        bench("diagnostics.test.ts :69 preserves committed readiness after a dispatch failure for the sweep to recover", .verifying) { t, b in
            b.driver.onReady = { _ in throw Private() }
            b.work()
            t.expectEqual(b.role.state, .ready)
            t.expectNil(b.role.error)
            t.expectEqual(b.driver.phases, [.verifying])
            t.expectEqual(b.reports.last?.stage, .ready)
        },
        // theirs: server/src/modules/agent-lifecycle/__tests__/diagnostics.test.ts › lifecycle failure diagnostics › reports %s failures with the available context
        TestCase("diagnostics.test.ts :140 reports failures with the available context") { t in
            let b = RoleBench(.verifying)
            b.driver.onHost = { _ in throw Private() }
            b.work()
            t.expectEqual(b.reports.map(\.stage), [.host])
            t.expectEqual(b.reports.first?.phase, .verifying)
            let locked = RoleBench(.verifying)
            locked.store.failing = Private()
            locked.work()
            t.expectEqual(locked.reports.map(\.stage), [.claim])
        },
    ]
}
