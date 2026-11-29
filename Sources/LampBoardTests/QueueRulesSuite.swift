import Foundation
import LampBoardCore
import TestKit

/// The rules of a queue and of what a run's end lets go: Paperclip's cases at dadbc495.
enum QueueRulesSuite {

    static let now = Date(timeIntervalSince1970: 1_800_000_000)
    static func ago(_ s: Double) -> Date { now.addingTimeInterval(-s) }

    typealias R = ReleasePolicy

    static let release = TestSuite("Release: what a run's end does (wake-queue/domain/policy.test.ts)", [
        // theirs: server/src/modules/wake-queue/domain/policy.test.ts › decidePreDrain › released: the issue row is missing
        // theirs: server/src/modules/wake-queue/domain/policy.test.ts › decidePreDrain › released: another run already holds executionRunId
        // theirs: server/src/modules/wake-queue/domain/policy.test.ts › decidePreDrain › blocked: a workspace-validation failure on an eligible todo issue
        // theirs: server/src/modules/wake-queue/domain/policy.test.ts › decidePreDrain › blocked: a configuration-incomplete failure on an eligible in_progress issue
        // theirs: server/src/modules/wake-queue/domain/policy.test.ts › decidePreDrain › proceed: a workspace-validation failure on an issue that is not todo or in_progress
        // theirs: server/src/modules/wake-queue/domain/policy.test.ts › decidePreDrain › proceed: a workspace-validation failure but the issue already has an assigned user
        // theirs: server/src/modules/wake-queue/domain/policy.test.ts › decidePreDrain › proceed: a workspace-validation failure but the assigned agent does not match the finishing run's agent
        // theirs: server/src/modules/wake-queue/domain/policy.test.ts › decidePreDrain › released: legacy execution needs reconciliation
        // theirs: server/src/modules/wake-queue/domain/policy.test.ts › decidePreDrain › released: an acknowledged execution cancellation
        // theirs: server/src/modules/wake-queue/domain/policy.test.ts › decidePreDrain › proceed: none of the pre-drain conditions apply
        // theirs: server/src/modules/wake-queue/domain/policy.test.ts › decidePreDrain › the blocked-notice check is evaluated before legacy-execution reconciliation
        // theirs: server/src/modules/wake-queue/domain/policy.test.ts › decidePreDrain › the blocked-notice check is evaluated before an acknowledged execution cancellation
        TestCase(":35 decidePreDrain, each case by its name") { t in
            func said(_ c: (inout R.PreDrain) -> Void) -> R.PreDrainVerdict { var f = R.PreDrain(); c(&f); return R.preDrain(f) }
            t.expectEqual(said { $0.itemPresent = false }, .released, "the issue row is missing")
            t.expectEqual(said { $0.runHoldsIt = false }, .released, "another run already holds it")
            t.expectEqual(said { $0.workspaceFailed = true; $0.status = .todo }, .blocked(.workspaceValidation), "on an eligible todo")
            t.expectEqual(said { $0.configurationFailed = true }, .blocked(.configurationIncomplete), "on an eligible in_progress")
            t.expectEqual(said { $0.workspaceFailed = true; $0.status = .inReview }, .proceed, "not todo or in_progress")
            t.expectEqual(said { $0.workspaceFailed = true; $0.status = .todo; $0.hasPerson = true }, .proceed, "a person has it")
            t.expectEqual(said { $0.workspaceFailed = true; $0.status = .todo; $0.sameRole = false }, .proceed, "another role's")
            t.expectEqual(said { $0.needsReconciliation = true }, .released); t.expectEqual(said { $0.stopAcknowledged = true }, .released)
            t.expectEqual(said { _ in }, .proceed)
            t.expectEqual(said { $0.workspaceFailed = true; $0.status = .todo; $0.needsReconciliation = true }, .blocked(.workspaceValidation), "the notice first")
            t.expectEqual(said { $0.configurationFailed = true; $0.status = .todo; $0.stopAcknowledged = true }, .blocked(.configurationIncomplete), "the notice first")
            t.expectEqual(said { $0.itemPresent = false; $0.workspaceFailed = true }, .released, "the row before the notice")
        },
        // theirs: server/src/modules/wake-queue/domain/policy.test.ts › decideQueuedCommentAction › cancel_empty: all queued comments discarded and no independent continuation
        // theirs: server/src/modules/wake-queue/domain/policy.test.ts › decideQueuedCommentAction › cancel_empty: self-authored comments discarded, error text reflects self-authorship
        // theirs: server/src/modules/wake-queue/domain/policy.test.ts › decideQueuedCommentAction › normalize: no live comments, but an independent continuation reason still rewrites the queued id list
        // theirs: server/src/modules/wake-queue/domain/policy.test.ts › decideQueuedCommentAction › proceed: an independent continuation reason keeps the wake alive with the live id set already matching
        // theirs: server/src/modules/wake-queue/domain/policy.test.ts › decideQueuedCommentAction › normalize: the live comment id set differs from the queued set
        // theirs: server/src/modules/wake-queue/domain/policy.test.ts › decideQueuedCommentAction › proceed: no queued comments
        // theirs: server/src/modules/wake-queue/domain/policy.test.ts › decideQueuedCommentAction › proceed: queued comments are all still live, matching the queued set
        TestCase(":144 decideQueuedCommentAction, each case by its name") { t in
            func said(_ c: (inout R.Words) -> Void) -> R.WordsVerdict { var f = R.Words(); c(&f); return R.words(f) }
            t.expectEqual(said { $0.hasIds = true; $0.differ = true }, .cancelEmpty(selfAuthored: false))
            t.expectEqual(said { $0.hasIds = true; $0.differ = true; $0.ownOnly = true }, .cancelEmpty(selfAuthored: true))
            t.expectEqual(said { $0.hasIds = true; $0.differ = true; $0.independent = true }, .normalize)
            t.expectEqual(said { $0.hasIds = true; $0.independent = true }, .proceed)
            t.expectEqual(said { $0.hasIds = true; $0.liveOthers = 1; $0.differ = true }, .normalize)
            t.expectEqual(said { _ in }, .proceed); t.expectEqual(said { $0.hasIds = true; $0.liveOthers = 1 }, .proceed)
        },
        // theirs: server/src/modules/wake-queue/domain/policy.test.ts › decideWakeOutcome › fail_not_invokable: the agent lookup returns not-found
        // theirs: server/src/modules/wake-queue/domain/policy.test.ts › decideWakeOutcome › defer_agent_pause: a paused recipient keeps its accepted request
        // theirs: server/src/modules/wake-queue/domain/policy.test.ts › decideWakeOutcome › fail_not_invokable: a pause cannot authorize a missing recipient
        // theirs: server/src/modules/wake-queue/domain/policy.test.ts › decideWakeOutcome › cancel_pause_hold: an explicit task hold still suppresses a paused recipient
        // theirs: server/src/modules/wake-queue/domain/policy.test.ts › decideWakeOutcome › defer_agent_pause: a permitted tree interaction cannot invoke a paused agent
        // theirs: server/src/modules/wake-queue/domain/policy.test.ts › decideWakeOutcome › fail_not_invokable: the agent is found but not invokable
        // theirs: server/src/modules/wake-queue/domain/policy.test.ts › decideWakeOutcome › cancel_pause_hold: an active pause hold with no verified tree-hold interaction
        // theirs: server/src/modules/wake-queue/domain/policy.test.ts › decideWakeOutcome › promote: an active pause hold but a verified tree-hold interaction wake survives it
        // theirs: server/src/modules/wake-queue/domain/policy.test.ts › decideWakeOutcome › promote: an invokable agent and no pause hold
        TestCase(":239 decideWakeOutcome, each case by its name") { t in
            func said(_ c: (inout R.Agent) -> Void) -> R.AgentVerdict { var f = R.Agent(); c(&f); return R.agent(f) }
            t.expectEqual(said { $0.found = false; $0.invokable = false }, .notInvokable); t.expectEqual(said { $0.invokable = false; $0.paused = true }, .deferPause)
            t.expectEqual(said { $0.found = false; $0.invokable = false; $0.paused = true }, .notInvokable)
            t.expectEqual(said { $0.invokable = false; $0.paused = true; $0.held = true }, .cancelHold)
            t.expectEqual(said { $0.invokable = false; $0.paused = true; $0.held = true; $0.survivesHold = true }, .deferPause)
            t.expectEqual(said { $0.invokable = false }, .notInvokable); t.expectEqual(said { $0.held = true }, .cancelHold)
            t.expectEqual(said { $0.held = true; $0.survivesHold = true }, .promote); t.expectEqual(said { _ in }, .promote)
        },
        // theirs: server/src/modules/wake-queue/domain/policy.test.ts › decideReleaseRecovery › released: neither the review-participant nor the immediate-recovery branch applies
        // theirs: server/src/modules/wake-queue/domain/policy.test.ts › decideReleaseRecovery › released: immediate recovery applies but the caller asked to suppress it
        // theirs: server/src/modules/wake-queue/domain/policy.test.ts › decideReleaseRecovery › released: immediate recovery applies but an existing execution path already covers it
        // theirs: server/src/modules/wake-queue/domain/policy.test.ts › decideReleaseRecovery › released: immediate recovery applies but the finishing run carried the disposition-repair retry reason
        // theirs: server/src/modules/wake-queue/domain/policy.test.ts › decideReleaseRecovery › released: immediate recovery applies but an explicit blocker path exists
        // theirs: server/src/modules/wake-queue/domain/policy.test.ts › decideReleaseRecovery › blocked_recovery_in_place: immediate recovery applies on a stranded-issue-recovery origin
        // theirs: server/src/modules/wake-queue/domain/policy.test.ts › decideReleaseRecovery › blocked: immediate recovery applies but the recovery agent is not invokable
        // theirs: server/src/modules/wake-queue/domain/policy.test.ts › decideReleaseRecovery › released: an automatic retry failed before provider work and the stranded sweep owns its bounded budget
        // theirs: server/src/modules/wake-queue/domain/policy.test.ts › decideReleaseRecovery › blocked: an automatic retry failed and provider work may have started
        // theirs: server/src/modules/wake-queue/domain/policy.test.ts › decideReleaseRecovery › blocked: a pre-provider retry failure still blocks when the recovery agent is not invokable
        // theirs: server/src/modules/wake-queue/domain/policy.test.ts › decideReleaseRecovery › blocked: immediate recovery applies and the run failed workspace validation
        // theirs: server/src/modules/wake-queue/domain/policy.test.ts › decideReleaseRecovery › blocked: immediate recovery applies and the run failed on incomplete configuration
        // theirs: server/src/modules/wake-queue/domain/policy.test.ts › decideReleaseRecovery › queue_recovery: immediate recovery applies and no suppression or block condition fires
        // theirs: server/src/modules/wake-queue/domain/policy.test.ts › decideReleaseRecovery › released: review-participant recovery applies but a persisted monitor already covers it
        // theirs: server/src/modules/wake-queue/domain/policy.test.ts › decideReleaseRecovery › blocked_recovery_in_place: review-participant recovery applies on a stranded-issue-recovery origin
        // theirs: server/src/modules/wake-queue/domain/policy.test.ts › decideReleaseRecovery › blocked: review-participant recovery applies but the finishing run was itself that recovery retry
        // theirs: server/src/modules/wake-queue/domain/policy.test.ts › decideReleaseRecovery › queue_review_participant_recovery: review-participant recovery applies and no suppression or block condition fires
        // theirs: server/src/modules/wake-queue/domain/policy.test.ts › decideReleaseRecovery › review-participant recovery is evaluated before immediate recovery when both apply
        TestCase(":325 decideReleaseRecovery, each case by its name") { t in
            func said(_ c: (inout R.Recovery) -> Void) -> R.RecoveryVerdict { var f = R.Recovery(); c(&f); return R.recovery(f) }
            t.expectEqual(said { _ in }, .released, "neither branch applies")
            func now(_ c: @escaping (inout R.Recovery) -> Void) -> R.RecoveryVerdict { said { $0.immediateApplies = true; c(&$0) } }
            t.expectEqual(now { $0.suppressed = true }, .released); t.expectEqual(now { $0.hasPath = true }, .released); t.expectEqual(now { $0.hasMonitor = true }, .released)
            t.expectEqual(now { $0.dispositionRepair = true }, .released); t.expectEqual(now { $0.explicitBlocker = true }, .released); t.expectEqual(now { $0.held = true }, .released)
            t.expectEqual(now { $0.strandedOrigin = true }, .blockedInPlace)
            t.expectEqual(now { $0.roleInvokable = false }, .blocked(.immediatePath)); t.expectEqual(now { $0.rolePresent = false }, .blocked(.immediatePath))
            t.expectEqual(now { $0.needsExplicit = true }, .blocked(.immediatePath))
            t.expectEqual(now { $0.alreadyFailed = true; $0.retryableBeforeWork = true }, .released, "the sweep owns its budget")
            t.expectEqual(now { $0.alreadyFailed = true }, .blocked(.immediatePath))
            t.expectEqual(now { $0.alreadyFailed = true; $0.retryableBeforeWork = true; $0.roleInvokable = false }, .blocked(.immediatePath))
            t.expectEqual(now { $0.workspaceFailed = true }, .blocked(.workspaceValidation)); t.expectEqual(now { $0.configurationFailed = true }, .blocked(.configurationIncomplete))
            t.expectEqual(now { $0.workspaceFailed = true; $0.configurationFailed = true }, .blocked(.workspaceValidation))
            t.expectEqual(now { _ in }, .queue)
            func review(_ c: @escaping (inout R.Recovery) -> Void) -> R.RecoveryVerdict { said { $0.reviewApplies = true; c(&$0) } }
            t.expectEqual(review { $0.hasMonitor = true }, .released); t.expectEqual(review { $0.hasPath = true }, .released); t.expectEqual(review { $0.held = true }, .released)
            t.expectEqual(review { $0.suppressed = true }, .released); t.expectEqual(review { $0.strandedOrigin = true }, .blockedInPlace)
            t.expectEqual(review { $0.reviewWasRecovery = true }, .blocked(.reviewParticipant)); t.expectEqual(review { $0.rolePresent = false }, .blocked(.reviewParticipant))
            t.expectEqual(review { $0.roleInvokable = false }, .blocked(.reviewParticipant)); t.expectEqual(review { _ in }, .queueReview)
            t.expectEqual(review { $0.immediateApplies = true; $0.alreadyFailed = true }, .queueReview, "the review's branch first")
        },
        // theirs: server/src/modules/wake-queue/domain/policy.test.ts › deriveImmediateRecoveryContextLabels › todo: the issue lost its assignment
        // theirs: server/src/modules/wake-queue/domain/policy.test.ts › deriveImmediateRecoveryContextLabels › not todo: an in_progress issue is a stalled continuation
        // theirs: server/src/modules/wake-queue/domain/policy.test.ts › deriveImmediateRecoveryContextLabels › not todo: any other status also derives the stalled-continuation labels
        TestCase(":526 deriveImmediateRecoveryContextLabels") { t in
            t.expectEqual(R.recoveryReason(.todo), .assignmentRecovery)
            for s in WorkState.allCases where s != .todo { t.expectEqual(R.recoveryReason(s), .continuationNeeded, s.rawValue) }
        },
    ])

    typealias C = ContinuationPolicy
    static func settled(_ kind: Engine.RequestKind, _ state: RequestState, _ policy: Engine.Continuation, _ c: (inout C.Settled) -> Void = { _ in }) -> C.Wake? {
        var s = C.Settled(id: "r1", kind: kind, state: state, policy: policy); c(&s); return C.after(s)
    }

    static let continuation = TestSuite("Continuation: a settled request and who it wakes (issue-thread-interaction-routes.test.ts)", [
        // theirs: server/src/__tests__/issue-thread-interaction-routes.test.ts › issue thread interaction routes › accepts request confirmations and wakes the current assignee when configured for accept-only wakeups
        TestCase(":1436 accepts request confirmations and wakes the current assignee when configured for accept-only wakeups") { t in
            t.expectEqual(settled(.requestConfirmation, .accepted, .wakeAssigneeOnAccept)?.key, "interaction:r1:accepted")
            t.expect(settled(.askUserQuestions, .answered, .wakeAssigneeOnAccept) != nil, "an answer is their acceptance")
            t.expect(settled(.requestConfirmation, .accepted, .none) == nil, "none is none"); t.expect(settled(.requestConfirmation, .accepted, .wakeAssignee) != nil, "always")
        },
        // theirs: server/src/__tests__/issue-thread-interaction-routes.test.ts › issue thread interaction routes › does not emit a continuation wake when request confirmations are rejected
        TestCase(":2285 does not emit a continuation wake when request confirmations are rejected") { t in
            t.expect(settled(.requestConfirmation, .rejected, .wakeAssigneeOnAccept) == nil, "accept-only"); t.expect(settled(.requestConfirmation, .rejected, .none) == nil, "none")
        },
        // theirs: server/src/__tests__/issue-thread-interaction-routes.test.ts › issue thread interaction routes › wakes the assignee to revise a rejected plan even when its policy is accept-only
        TestCase(":2319 wakes the assignee to revise a rejected plan even when its policy is accept-only") { t in
            for policy in Engine.Continuation.allCases {
                let wake = settled(.requestConfirmation, .rejected, policy) { $0.isPlan = true; $0.reason = "Too long" }
                t.expect(wake?.message.contains("Why: Too long") == true && wake?.message.contains("Revise the plan") == true, "\(policy): \(wake?.message ?? "nobody")")
            }
            t.expect(settled(.suggestTasks, .rejected, .wakeAssigneeOnAccept) { $0.isPlan = true } == nil, "a confirmation's alone")
        },
        // theirs: server/src/__tests__/issue-thread-interaction-routes.test.ts › issue thread interaction routes › delivers generic confirmation rejection feedback as the next turn message
        TestCase(":2381 delivers generic confirmation rejection feedback as the next turn message") { t in
            t.expectEqual(settled(.requestConfirmation, .rejected, .wakeAssignee) { $0.reason = "  Not now  " }?.message, "r1 was rejected.\nWhy: Not now")
        },
        // theirs: server/src/__tests__/issue-thread-interaction-routes.test.ts › issue thread interaction routes › overrides accept-only continuation when rejection consumes the last review path
        TestCase(":2488 overrides accept-only continuation when rejection consumes the last review path") { t in
            let lost = settled(.requestConfirmation, .rejected, .wakeAssigneeOnAccept) { $0.reviewPathLost = true }
            t.expectEqual(lost?.reviewPathLost, true); t.expect(lost?.message.contains("Nothing else will look") == true, lost?.message ?? "")
            t.expect(settled(.requestConfirmation, .expired, .none) { $0.reviewPathLost = true } != nil, "expired too, when it was the last")
            t.expectEqual(settled(.requestConfirmation, .accepted, .wakeAssignee) { $0.reviewPathLost = true }?.reviewPathLost, false, "its own continuation is the way")
        },
        // theirs: server/src/__tests__/issue-thread-interaction-routes.test.ts › issue thread interaction routes › does not emit an accept-only continuation wake for rejected suggested tasks
        TestCase(":2585 does not emit an accept-only continuation wake for rejected suggested tasks; expired wakes nobody; a closed item neither") { t in
            t.expect(settled(.suggestTasks, .rejected, .wakeAssigneeOnAccept) == nil, "rejected"); t.expect(settled(.askUserQuestions, .expired, .wakeAssignee) == nil, "expired")
            t.expect(settled(.askUserQuestions, .answered, .wakeAssignee) { $0.hasAssignee = false } == nil, "nobody"); t.expect(settled(.askUserQuestions, .pending, .wakeAssignee) == nil, "pending")
            let wake = settled(.requestItemVerdicts, .answered, .wakeAssignee) { $0.selected = ["a", "b"]; $0.newlyResolved = ["x"] }
            t.expectEqual(wake?.message, "r1 was answered.\nChosen: a, b\nNewly resolved: x")
        },
        // theirs: server/src/__tests__/decision-wakeup.test.ts › createDecisionWakeOriginAgent › does not enqueue when the heartbeat runtime is disabled
        // theirs: server/src/__tests__/decision-wakeup.test.ts › createDecisionWakeOriginAgent › maps a decision continuation onto the enabled heartbeat runtime
        TestCase("decision-wakeup.test.ts:13, :17 does not enqueue when the engine is off; maps a decision onto it when it is on") { t in
            t.expect(C.decision("d1", item: "i1", outcome: .decided, engineOn: false) == nil, "off")
            let on = C.decision("d1", item: "i1", outcome: .decided, engineOn: true)
            t.expectEqual(on?.key, "decision:d1:decided"); t.expectEqual(on?.reason, .decisionResolved)
            t.expectEqual(on?.payload, .object(["item": .string("i1"), "decision": .string("d1"), "outcome": .string("decision_decided")]))
        },
    ])

    typealias Q = QueueLine
    static func run(_ id: String, _ age: Double = 10, _ reason: WakeReason? = nil, person: Bool = false, readiness: Int = 0, priority: Int = 0) -> Q.Run {
        .init(id: id, createdAt: ago(age), reason: reason, byPerson: person, readiness: readiness, priority: priority)
    }
    static func ids(_ runs: [Q.Run], _ r: Int = 0, _ o: Int = 0) -> String { Q.order(runs, now: now, sinceRecovery: r, sinceOldest: o).map(\.id).joined(separator: " ") }

    static let queue = TestSuite("Queue: the line, the backoff, the re-drive", [
        // theirs: server/src/services/heartbeat/queued-run-line.test.ts › queuedRunDispatchLine › matches the dispatcher's own claim-every-run order
        TestCase("queued-run-line.test.ts:45 a person's first, then work, then recovery, then its backlog; what is not ready last") { t in
            let runs = [run("backlog", 1900, .continuationNeeded), run("notready", 5, readiness: 3), run("recovery", 30, .continuationNeeded), run("work", 20), run("person", 10, .taskRetry), run("asked", 8, person: true)]
            t.expectEqual(ids(runs), "person asked work recovery backlog notready")
            t.expectEqual(ids([run("a", 5, priority: 1), run("b", 4, priority: 0), run("c", 3, readiness: 1), run("d", 9, priority: 1)]), "b d a c", "ready, priority, age")
            t.expectEqual(ids([run("x", 5), run("y", 5)]), "x y", "as they came")
            t.expectEqual(run("r", 1800, .continuationNeeded).kind(now), .recovery); t.expectEqual(run("r", 1800.5, .continuationNeeded).kind(now), .recoveryBacklog)
            t.expectEqual(run("r", 30, .continuationNeeded, person: true).kind(now), .person)
        },
        TestCase("recovery's share: the fourth start, never out of a person's turn, the one that has aged first") { t in
            let runs = [run("w1", 40), run("w2", 30), run("w3", 20), run("w4", 10), run("rec", 50, .continuationNeeded)]
            t.expectEqual(ids(runs), "w1 w2 w3 rec w4"); t.expectEqual(ids(runs, 3), "rec w1 w2 w3 w4"); t.expectEqual(ids(runs, 2), "w1 rec w2 w3 w4")
            t.expectEqual(ids(runs + [run("p", 5, person: true)], 3), "p rec w1 w2 w3 w4")
            t.expectEqual(ids([run("w", 5), run("fresh", 60, .continuationNeeded), run("aged", 3600, .continuationNeeded)], 3), "aged w fresh")
        },
        TestCase("the oldest's share: the fourth start goes to what has waited an hour, a person's before work's") { t in
            let new = (0..<5).map { run("p\($0)", Double(50 - $0), person: true) }
            t.expectEqual(ids(new + [run("old", 3600)]), "p0 p1 p2 old p3 p4"); t.expectEqual(ids(new + [run("young", 3599)]), "p0 p1 p2 p3 p4 young")
            var task = run("mine", 3700); task.personTask = true
            t.expectEqual(ids([run("w1", 10), run("old", 7200), task], 0, 3), "mine old w1")
            var deferred = run("old", 7200); deferred.shareDeferred = true
            t.expectEqual(ids(new + [deferred], 0, 3).hasSuffix("old"), true, "deferred, it takes no share")
        },
        // theirs: server/src/services/heartbeat/queued-run-line.test.ts › queuedRunDispatchLine › orders a 10,000-run queue without rescanning it per step
        TestCase("queued-run-line.test.ts:58 every run once, whatever the queue; its place in eight lines") { t in
            var dice = SystemRandomNumberGenerator()
            for n in 0..<60 {
                let runs = (0..<n).map { i in run("\(i)", Double.random(in: 0...8000, using: &dice), [nil, .continuationNeeded, .taskRetry, .assigned].randomElement(using: &dice)!, person: Bool.random(using: &dice), readiness: Int.random(in: 0...3, using: &dice), priority: Int.random(in: 0...3, using: &dice)) }
                let out = Q.order(runs, now: now)
                t.expectEqual(out.count, n); t.expectEqual(Set(out.map(\.id)).count, n)
            }
            let places = Q.places((0..<10).map { run("r\($0)") })
            t.expectEqual(places.count, 8); t.expectEqual(places[0], "r0: next"); t.expectEqual(places[2], "r2: 3 in line, after r1")
        },
        TestCase("a claim refused: 5, 10, 20 s to a minute; two seconds for a person's; forgotten when the task changes (queue.ts:395)") { t in
            t.expectEqual((1...6).map { ClaimBackoff.delay($0, person: false) }, [5, 10, 20, 40, 60, 60]); t.expectEqual(ClaimBackoff.delay(9, person: true), 2); t.expectEqual(ClaimBackoff.delay(99, person: false), 60)
            var b = ClaimBackoff()
            t.expect(b.allows("r", mark: "m", person: false, now: now), "never refused")
            b.note("r", mark: "m", at: now); b.note("r", mark: "m", at: now)
            t.expect(!b.allows("r", mark: "m", person: false, now: now.addingTimeInterval(9.9)), "ten seconds"); t.expect(b.allows("r", mark: "m", person: false, now: now.addingTimeInterval(10)), "and then")
            t.expect(!b.allows("r", mark: "m", person: true, now: now.addingTimeInterval(1.9)), "a person's"); t.expect(b.allows("r", mark: "m", person: true, now: now.addingTimeInterval(2)), "two")
            t.expect(b.allows("r", mark: "changed", person: false, now: now), "the task changed"); t.expect(b.allows("other", mark: "m", person: false, now: now), "its own")
            b.note("r", mark: "changed", at: now)
            t.expect(b.allows("r", mark: "changed", person: false, now: now.addingTimeInterval(5)), "counted from one again")
            b.forget("r"); t.expect(b.allows("r", mark: "changed", person: false, now: now), "forgotten")
        },
        // theirs: server/src/services/queued-run-dispatch-liveness.test.ts › queued run re-drive schedule › waits out the bound, then re-drives with a doubling interval up to the cap
        TestCase("queued-run-dispatch-liveness.test.ts:14 waits out the bound, then re-drives with a doubling interval up to the cap") { t in
            var at = now, schedule = Redrive()
            let queued = [Redrive.Run("a", "company-a", now)]
            var out = schedule.refresh(queued, now: at)
            t.expectEqual(out.projects, []); t.expectEqual(out.next, now.addingTimeInterval(60))
            at += 60
            var intervals: [Double] = []
            for _ in 0..<8 {
                out = schedule.refresh(queued, now: at)
                t.expectEqual(out.projects, ["company-a"]); t.expectEqual(out.next, at.addingTimeInterval(1))
                out = schedule.refresh(queued, now: at)
                t.expectEqual(out.projects, []); intervals.append(out.next!.timeIntervalSince(at)); at = out.next!
            }
            t.expectEqual(Array(intervals.prefix(4)), [60, 120, 240, 480]); t.expectEqual(intervals.max(), 900)
        },
        // theirs: server/src/services/queued-run-dispatch-liveness.test.ts › queued run re-drive schedule › goes quiet once nothing is left undispatched and starts over for a run that returns
        TestCase("queued-run-dispatch-liveness.test.ts:33 goes quiet once nothing is left undispatched and starts over for a run that returns") { t in
            var schedule = Redrive()
            let stale = Redrive.Run("stale", "company-b", ago(600))
            t.expectEqual(schedule.refresh([stale], now: now).projects, ["company-b"])
            let quiet = schedule.refresh([], now: now)
            t.expectEqual(quiet.projects, []); t.expectNil(quiet.next)
            t.expectEqual(schedule.refresh([stale], now: now.addingTimeInterval(0.001)).projects, ["company-b"])
        },
        // theirs: server/src/services/queued-run-dispatch-liveness.test.ts › queued run re-drive schedule › refreshes only the companies a pass read and keeps every other company's runs due
        TestCase("queued-run-dispatch-liveness.test.ts:43 refreshes only the companies a pass read and keeps every other company's runs due") { t in
            var schedule = Redrive()
            t.expectEqual(schedule.refresh([.init("held", "company-held", ago(30)), .init("stranded", "company-stranded", ago(30))], now: now).next, now.addingTimeInterval(30))
            let one = schedule.refresh(of: ["company-held"], [], now: now)
            t.expectEqual(one.projects, []); t.expectEqual(one.next, now.addingTimeInterval(30))
            let two = schedule.refresh(of: ["company-stranded"], [], now: now)
            t.expectEqual(two.projects, []); t.expectNil(two.next)
        },
    ])

    static let suites = [release, continuation, queue]
}
