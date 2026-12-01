import Foundation
@testable import LampBoardCore
import TestKit

/// The rules of wakes: Paperclip's cases at dadbc495, 1:1, and LampBoard's own
/// beside them. The file and the line are in each case's name.
enum WakeRulesSuite {

    static let t0 = Date(timeIntervalSince1970: 1_800_000_000)
    static func at(_ seconds: Double) -> Date { t0.addingTimeInterval(seconds) }

    typealias Throttle = RewakeThrottle
    static func sample(_ id: String, ok: Bool = true, ago: Double, progress: Bool = false) -> Throttle.Sample {
        .init(id: id, succeeded: ok, finishedAt: t0.addingTimeInterval(-ago), progress: progress)
    }

    static let throttle = TestSuite("Wakes: the throttle (issue-rewake-throttle.test.ts)", [
        // theirs: server/src/__tests__/issue-rewake-throttle.test.ts › isThrottleCandidateIssueRewake › throttles state-poll reasons and reason-less invokes
        TestCase(":34 throttles state-poll reasons and reason-less invokes") { t in
            for reason in [WakeReason.assigned, .continuationNeeded, .assignmentRecovery, .graphBackstop] {
                t.expect(Throttle.applies(reason: reason, by: .lampd), reason.rawValue)
            }
            t.expect(Throttle.applies(reason: nil, by: .lampd), "no reason")
        },
        // theirs: server/src/__tests__/issue-rewake-throttle.test.ts › isThrottleCandidateIssueRewake › keeps agent comments throttle-eligible without granting human comment privileges
        TestCase(":42 keeps agent comments throttle-eligible without granting human comment privileges") { t in
            t.expect(Throttle.applies(reason: .commented, comment: true, by: .role), "an agent's")
            t.expect(!Throttle.applies(reason: .commented, comment: true, by: .person), "a person's")
        },
        // theirs: server/src/__tests__/issue-rewake-throttle.test.ts › isThrottleCandidateIssueRewake › never throttles trusted explicit escalation wakes
        TestCase(":57 never throttles trusted explicit escalation wakes") { t in
            t.expect(!Throttle.applies(reason: .assigned, by: .lampd, freshSession: true), "a fresh session")
            t.expect(!Throttle.applies(reason: .assigned, by: .lampd, resume: true), "a resume")
        },
        // theirs: server/src/__tests__/issue-rewake-throttle.test.ts › isThrottleCandidateIssueRewake › keeps agent-authored explicit resume comments throttle-eligible
        TestCase(":62 keeps agent-authored explicit resume comments throttle-eligible") { t in
            t.expect(Throttle.applies(reason: .commented, comment: true, by: .role, resume: true), "an agent's resume")
            t.expect(Throttle.applies(reason: .assigned, by: .role, resume: true), "and with no comment")
            t.expect(!Throttle.applies(reason: .commented, comment: true, by: .role, freshSession: true), "a fresh session first")
        },
        // theirs: server/src/__tests__/issue-rewake-throttle.test.ts › isThrottleCandidateIssueRewake › passes event-shaped wake reasons through
        TestCase(":72 passes event-shaped wake reasons through; every reason is said") { t in
            for reason in [WakeReason.commented, .blockersResolved, .childrenCompleted, .monitorDue, .processLostRetry, .livenessContinuation] {
                t.expect(!Throttle.applies(reason: reason, by: .lampd), reason.rawValue)
            }
            let slowed: Set<WakeReason> = [.assigned, .continuationNeeded, .assignmentRecovery, .graphBackstop, .digest, .roleAsked]
            for reason in WakeReason.allCases { t.expectEqual(Throttle.applies(reason: reason, by: .lampd), slowed.contains(reason), reason.rawValue) }
        },
        // theirs: server/src/__tests__/issue-rewake-throttle.test.ts › computeIssueRewakeCooldownMs › starts at the base cooldown and doubles per extra no-progress run, capped
        TestCase(":88 starts at the base cooldown and doubles per extra no-progress run, capped") { t in
            t.expectEqual(Throttle.cooldown(streak: 2), 120)
            t.expectEqual(Throttle.cooldown(streak: 3), 240)
            t.expectEqual(Throttle.cooldown(streak: 5), 960)
            t.expectEqual(Throttle.cooldown(streak: 6), 1800)
            t.expectEqual(Throttle.cooldown(streak: 100), 1800)
        },
        // theirs: server/src/__tests__/issue-rewake-throttle.test.ts › evaluateIssueRewakeThrottle › allows when there is no run history
        TestCase(":97 allows when there is no run history") { t in
            t.expectEqual(Throttle.decide([], newInput: false, now: t0), .go(streak: 0))
        },
        // theirs: server/src/__tests__/issue-rewake-throttle.test.ts › evaluateIssueRewakeThrottle › allows below the no-progress threshold
        TestCase(":108 allows below the no-progress threshold") { t in
            t.expectEqual(Throttle.decide([sample("r1", ago: 10)], newInput: false, now: t0), .go(streak: 1))
        },
        // theirs: server/src/__tests__/issue-rewake-throttle.test.ts › evaluateIssueRewakeThrottle › blocks inside the cooldown once the streak reaches the threshold
        TestCase(":118 blocks inside the cooldown once the streak reaches the threshold") { t in
            t.expectEqual(Throttle.decide([sample("r2", ago: 10), sample("r1", ago: 40)], newInput: false, now: t0),
                          .wait(streak: 2, cooldown: 120, until: at(110)))
            t.expectEqual(Throttle.decide([sample("r2", ago: 119.9), sample("r1", ago: 150)], newInput: false, now: t0),
                          .wait(streak: 2, cooldown: 120, until: at(0.1)), "to its last moment")
        },
        // theirs: server/src/__tests__/issue-rewake-throttle.test.ts › evaluateIssueRewakeThrottle › allows again after the cooldown elapses
        TestCase(":138 allows again after the cooldown elapses, at its very end") { t in
            t.expectEqual(Throttle.decide([sample("r2", ago: 121), sample("r1", ago: 150)], newInput: false, now: t0), .go(streak: 2))
            t.expectEqual(Throttle.decide([sample("r2", ago: 120), sample("r1", ago: 150)], newInput: false, now: t0), .go(streak: 2))
        },
        // theirs: server/src/__tests__/issue-rewake-throttle.test.ts › evaluateIssueRewakeThrottle › escalates the cooldown as the streak grows
        TestCase(":151 escalates the cooldown as the streak grows") { t in
            let runs = [sample("r4", ago: 10), sample("r3", ago: 30), sample("r2", ago: 60), sample("r1", ago: 90)]
            t.expectEqual(Throttle.decide(runs, newInput: false, now: t0), .wait(streak: 4, cooldown: 480, until: at(470)))
        },
        // theirs: server/src/__tests__/issue-rewake-throttle.test.ts › evaluateIssueRewakeThrottle › resets at the most recent run with issue-visible progress
        TestCase(":170 resets at the most recent run with issue-visible progress") { t in
            let runs = [sample("r3", ago: 10), sample("r2", ago: 40, progress: true), sample("r1", ago: 70)]
            t.expectEqual(Throttle.decide(runs, newInput: false, now: t0), .go(streak: 1))
        },
        // theirs: server/src/__tests__/issue-rewake-throttle.test.ts › evaluateIssueRewakeThrottle › does not delay recovery after a failed run
        TestCase(":184 does not delay recovery after a failed run") { t in
            t.expectEqual(Throttle.decide([sample("r2", ok: false, ago: 10), sample("r1", ago: 40)], newInput: false, now: t0), .go(streak: 0))
            t.expectEqual(Throttle.decide([sample("r3", ago: 5), sample("r2", ok: false, ago: 10), sample("r1", ago: 40)], newInput: false, now: t0), .go(streak: 1))
        },
        // theirs: server/src/__tests__/issue-rewake-throttle.test.ts › evaluateIssueRewakeThrottle › allows when new issue input landed after the last run
        TestCase(":197 allows when new issue input landed after the last run") { t in
            t.expectEqual(Throttle.decide([sample("r2", ago: 10), sample("r1", ago: 40)], newInput: true, now: t0), .go(streak: 0))
        },
        TestCase("the streak looks six hours back and at eight runs, no further") { t in
            t.expectEqual(Throttle.streak((0..<12).map { sample("r\($0)", ago: Double($0)) }, now: t0), 8)
            t.expectEqual(Throttle.streak([sample("a", ago: 10), sample("b", ago: 6 * 3600), sample("c", ago: 6 * 3600 + 1)], now: t0), 2)
            t.expectEqual(Throttle.streak([.init(id: "open", succeeded: true, finishedAt: nil, progress: false), sample("b", ago: 1)], now: t0), 0)
        },
    ])

    typealias Target = WakeJoin.Target

    static let zombies = TestSuite("Wakes: a running row nobody holds (heartbeat-zombie-guard.test.ts)", [
        // theirs: server/src/__tests__/heartbeat-zombie-guard.test.ts › isZombieRun › returns true for a running run not tracked in runningProcesses
        TestCase(":11 returns true for a running run not tracked in runningProcesses") { t in
            t.expect(WakeJoin.isZombie(Target(id: "r", state: .running, tracked: false)), "running, nobody's")
        },
        // theirs: server/src/__tests__/heartbeat-zombie-guard.test.ts › isZombieRun › returns false for a queued run not tracked in runningProcesses
        TestCase(":18 returns false for a queued run not tracked in runningProcesses") { t in
            t.expect(!WakeJoin.isZombie(Target(id: "r", state: .queued, tracked: false)), "queued")
            t.expect(!WakeJoin.isZombie(Target(id: "r", state: .scheduled, tracked: false)), "scheduled")
        },
        // theirs: server/src/__tests__/heartbeat-zombie-guard.test.ts › isZombieRun › returns false for a running run that IS tracked in runningProcesses
        TestCase(":25 returns false for a running run that IS tracked in runningProcesses") { t in
            t.expect(!WakeJoin.isZombie(Target(id: "r", state: .running)), "tracked")
        },
        // theirs: server/src/__tests__/heartbeat-zombie-guard.test.ts › isZombieRun › returns false for a failed run not tracked in runningProcesses
        // theirs: server/src/__tests__/heartbeat-zombie-guard.test.ts › isZombieRun › returns false for a completed run not tracked in runningProcesses
        TestCase(":32, :39 returns false for a failed or a completed run not tracked") { t in
            for state in RunState.ended { t.expect(!WakeJoin.isZombie(Target(id: "r", state: state, tracked: false)), state.rawValue) }
        },
        // theirs: server/src/__tests__/heartbeat-zombie-guard.test.ts › filterZombieCoalesceTarget › returns null for a zombie running run (the critical bug fix)
        TestCase(":58 returns null for a zombie running run (the critical bug fix), in every state a process may be in") { t in
            for state in RunState.live { t.expectNil(WakeJoin.standing(Target(id: "z", state: state, tracked: false)), state.rawValue) }
        },
        // theirs: server/src/__tests__/heartbeat-zombie-guard.test.ts › filterZombieCoalesceTarget › passes through a legitimate running run that IS tracked
        TestCase(":66 passes through a legitimate running run that IS tracked") { t in
            t.expectEqual(WakeJoin.standing(Target(id: "r", state: .running))?.id, "r")
        },
        // theirs: server/src/__tests__/heartbeat-zombie-guard.test.ts › filterZombieCoalesceTarget › passes through a queued run not tracked (queued runs are not zombies)
        TestCase(":75 passes through a queued run not tracked (queued runs are not zombies)") { t in
            t.expectEqual(WakeJoin.standing(Target(id: "q", state: .queued, tracked: false))?.id, "q")
        },
        // theirs: server/src/__tests__/heartbeat-zombie-guard.test.ts › filterZombieCoalesceTarget › passes through null target unchanged
        TestCase(":83 passes through null target unchanged") { t in t.expectNil(WakeJoin.standing(nil)) },
        // theirs: server/src/__tests__/heartbeat-zombie-guard.test.ts › filterZombieCoalesceTarget › passes through a failed run (terminal state, not a zombie)
        // theirs: server/src/__tests__/heartbeat-zombie-guard.test.ts › filterZombieCoalesceTarget › passes through a completed run (terminal state, not a zombie)
        TestCase(":91, :98 passes through a failed and a completed run (terminal, not a zombie)") { t in
            t.expectEqual(WakeJoin.standing(Target(id: "f", state: .failed, tracked: false))?.id, "f")
            t.expectEqual(WakeJoin.standing(Target(id: "s", state: .succeeded, tracked: false))?.id, "s")
        },
        // theirs: server/src/__tests__/heartbeat-zombie-guard.test.ts › filterZombieCoalesceTarget › filters multiple zombie runs independently (post-restart scenario)
        TestCase(":107 filters multiple zombie runs independently (post-restart scenario)") { t in
            let left = (0..<3).compactMap { WakeJoin.standing(Target(id: "z\($0)", state: .running, tracked: false)) }
            t.expect(left.isEmpty, "none stands")
        },
        // theirs: server/src/__tests__/heartbeat-zombie-guard.test.ts › filterZombieCoalesceTarget › correctly distinguishes zombie from live when multiple runs exist
        TestCase(":117 correctly distinguishes zombie from live when multiple runs exist") { t in
            let runs = [Target(id: "live", state: .running), Target(id: "zombie", state: .running, tracked: false)]
            t.expectEqual(runs.compactMap { WakeJoin.standing($0)?.id }, ["live"])
            t.expectEqual(WakeJoin.target([Target(id: "zombie", state: .running, tracked: false)], reason: .digest), .alone, "a wake is not lost in it")
        },
    ])

    static let join = TestSuite("Wakes: which run takes them", [
        // theirs: server/src/__tests__/heartbeat-running-followup.test.ts › shouldQueueFollowupForRunningIssueWake › preserves a deferred fallback while the source turn is still running
        TestCase("heartbeat-running-followup.test.ts:5 preserves a deferred fallback while the source turn is still running") { t in
            t.expect(WakeJoin.followsUp(reason: .commented, comment: false, interactionAnswered: true), "an answer is new input")
        },
        // theirs: server/src/__tests__/heartbeat-running-followup.test.ts › shouldQueueFollowupForRunningIssueWake › still coalesces a generic issue wake without new input
        TestCase("heartbeat-running-followup.test.ts:16 still coalesces a generic issue wake without new input") { t in
            t.expect(!WakeJoin.followsUp(reason: .commented, comment: false, interactionAnswered: false), "nothing new")
        },
        // theirs: server/src/__tests__/heartbeat-workspace-session.test.ts › shouldDeferFollowupWakeForSameIssue › defers a same-agent follow-up for mention-style comment wakes while a run is active
        TestCase("heartbeat-workspace-session.test.ts:2192 defers a same-agent follow-up for mention-style comment wakes while a run is active") { t in
            t.expect(WakeJoin.defers(behind: .running, sameRole: true, comment: true, freshSession: false), "behind")
            t.expect(!WakeJoin.defers(behind: .running, sameRole: false, comment: true, freshSession: false), "another role's is not this one's")
        },
        // theirs: server/src/__tests__/heartbeat-workspace-session.test.ts › shouldDeferFollowupWakeForSameIssue › defers a same-agent follow-up when a fresh session is explicitly requested
        TestCase("heartbeat-workspace-session.test.ts:2203 defers a same-agent follow-up when a fresh session is explicitly requested") { t in
            t.expect(WakeJoin.defers(behind: .running, sameRole: true, comment: false, freshSession: true), "behind")
        },
        // theirs: server/src/__tests__/heartbeat-workspace-session.test.ts › shouldDeferFollowupWakeForSameIssue › does not defer when the existing run is only queued
        TestCase("heartbeat-workspace-session.test.ts:2214 does not defer when the existing run is only queued") { t in
            t.expect(!WakeJoin.defers(behind: .queued, sameRole: true, comment: false, freshSession: true), "queued")
            t.expect(!WakeJoin.defers(behind: nil, sameRole: true, comment: true, freshSession: true), "none")
        },
        // theirs: server/src/__tests__/heartbeat-workspace-session.test.ts › shouldDeferFollowupWakeForSameIssue › does not defer normal same-agent wakes without a comment or fresh-session request
        TestCase("heartbeat-workspace-session.test.ts:2225 does not defer normal same-agent wakes without a comment or fresh-session request") { t in
            t.expect(!WakeJoin.defers(behind: .running, sameRole: true, comment: false, freshSession: false), "normal")
        },
        // theirs: server/src/__tests__/heartbeat-workspace-session.test.ts › comment wake batching › updates the latest comment when coalescing queued follow-up wakes
        TestCase("heartbeat-workspace-session.test.ts:2984 updates the latest comment when coalescing queued follow-up wakes") { t in
            let merged = WakeWords.Context(comments: ["comment-1"], reasons: ["issue_commented"], rendered: "latest comment-1", scope: "issue-1")
                .merging(.init(comments: ["comment-2"], reasons: ["issue_commented"], scope: "issue-1"))
            t.expectEqual(merged.comments, ["comment-1", "comment-2"])
            t.expectEqual(merged.latestComment, "comment-2")
            t.expectNil(merged.rendered, "what was rendered from the old ids is gone")
            t.expectEqual(merged.reasons, ["issue_commented"], "a reason once")
        },
        // theirs: server/src/__tests__/heartbeat-workspace-session.test.ts › comment wake batching › keeps forceFreshSession sticky once any coalesced wake requests it
        TestCase("heartbeat-workspace-session.test.ts:3008 keeps forceFreshSession sticky once any coalesced wake requests it") { t in
            t.expect(WakeWords.Context(freshSession: true).merging(.init(freshSession: false)).freshSession, "first")
            t.expect(WakeWords.Context(freshSession: false).merging(.init(freshSession: true)).freshSession, "second")
            t.expect(!WakeWords.Context().merging(.init()).freshSession, "neither")
        },
        TestCase("in order: the queued run, the scheduled retry, the one going (queue.ts:5300-5395)") { t in
            let queued = Target(id: "q", state: .queued), scheduled = Target(id: "s", state: .scheduled), live = Target(id: "r", state: .running)
            t.expectEqual(WakeJoin.target([live, scheduled, queued], reason: .digest), .join("q"))
            t.expectEqual(WakeJoin.target([live, scheduled], reason: .itemBlocked), .join("s"), "a retry that waits has not read it")
            t.expectEqual(WakeJoin.target([live], reason: .digest), .coalesce("r"))
            t.expectEqual(WakeJoin.target([live], reason: .itemBlocked), .behind("r"), "it came after that turn read")
            t.expectEqual(WakeJoin.target([live], reason: .digest, comment: true), .behind("r"))
            t.expectEqual(WakeJoin.target([live], reason: .commented, interactionAnswered: true), .behind("r"))
            t.expectEqual(WakeJoin.target([live], reason: .commented, freshSession: true), .behind("r"))
            t.expectEqual(WakeJoin.target([live], reason: .commented), .coalesce("r"))
            t.expectEqual(WakeJoin.target([], reason: .itemBlocked), .alone)
            t.expectEqual(WakeJoin.target([Target(id: "e", state: .failed)], reason: .digest), .alone, "an ended one takes nothing")
        },
        // theirs: server/src/modules/wake-queue/application/use-cases.test.ts › admitWakeBehindIssueExecution › gives manual input its own run boundary even when the active receipt has the same requester
        TestCase("the person's own words never join another run (use-cases.test.ts:1279)") { t in
            for state in [RunState.queued, .scheduled, .running, .stopping] {
                t.expectEqual(WakeJoin.target([Target(id: "r", state: state)], reason: .personMessage, manual: true, comment: true), .behind("r"), state.rawValue)
            }
            t.expectEqual(WakeJoin.target([], reason: .personMessage, manual: true), .alone)
        },
        // theirs: server/src/modules/wake-queue/domain/context.test.ts › context compaction wakes › never merge with ordinary wakes, in either order
        TestCase("context.test.ts:149 never merge with ordinary wakes, in either order") { t in
            let answered = WakeWords.Context(interaction: "i1"), plain = WakeWords.Context(comments: ["c"])
            t.expect(WakeWords.Context.mustNotJoin(active: answered, incoming: plain), "behind an answer")
            t.expect(WakeWords.Context.mustNotJoin(active: plain, incoming: answered), "an answer behind it")
            t.expect(WakeWords.Context.mustNotJoin(active: answered, incoming: .init(interaction: "i2")), "two answers")
            t.expect(!WakeWords.Context.mustNotJoin(active: plain, incoming: plain), "two plain ones do")
        },
    ])

    static let words = TestSuite("Wakes: what they say, made when the run starts", [
        // theirs: server/src/modules/wake-queue/domain/context.test.ts › enrichPromotedWakeContext › clears stale derived comment projections when the canonical id list is empty, but keeps an independent interaction continuation
        TestCase("context.test.ts:5 clears stale derived comment projections when the canonical id list is empty, but keeps an independent interaction continuation") { t in
            let out = WakeWords.Context(interaction: "i1", rendered: "old").atDispatch(isInteraction: true)
            t.expectNil(out.rendered); t.expectEqual(out.interaction, "i1"); t.expectEqual(out.comments, [])
            t.expectNil(out.latestComment)
        },
        // theirs: server/src/modules/wake-queue/domain/context.test.ts › enrichPromotedWakeContext › sets the canonical id and latest-id fields when the recomputed list has entries, and still clears the stale projections
        TestCase("context.test.ts:39 sets the canonical id and latest-id fields when the recomputed list has entries, and still clears the stale projections") { t in
            let out = WakeWords.Context(comments: ["a", "b"], rendered: "old").atDispatch(isInteraction: false)
            t.expectEqual(out.comments, ["a", "b"]); t.expectEqual(out.latestComment, "b"); t.expectNil(out.rendered)
        },
        // theirs: server/src/modules/wake-queue/domain/context.test.ts › enrichPromotedWakeContext › adds a new id from the payload to the canonical list and clears the stale projections
        TestCase("context.test.ts:67 adds a new id from the payload to the canonical list and clears the stale projections") { t in
            let out = WakeWords.Context(comments: ["a"], rendered: "old").atDispatch(adding: "b", isInteraction: false)
            t.expectEqual(out.comments, ["a", "b"]); t.expectNil(out.rendered)
            t.expectEqual(WakeWords.Context(comments: ["a"]).atDispatch(adding: "a", isInteraction: false).comments, ["a"], "each once")
        },
        // theirs: server/src/modules/wake-queue/domain/context.test.ts › enrichPromotedWakeContext › keeps the raw issue, execution-stage, and accepted-plan fields a dispatch rebuild needs, alongside the cleared text projections
        TestCase("context.test.ts:87 keeps the raw fields a dispatch rebuild needs, alongside the cleared text projections") { t in
            let out = WakeWords.Context(comments: ["a"], reasons: ["issue_assigned"], freshSession: true, rendered: "old", scope: "i").atDispatch(isInteraction: false)
            t.expectEqual(out, .init(comments: ["a"], reasons: ["issue_assigned"], freshSession: true, scope: "i"))
        },
        // theirs: server/src/modules/wake-queue/domain/context.test.ts › enrichPromotedWakeContext › restores the issue scope of a payload-only receipt without overwriting a queued context
        TestCase("context.test.ts:125 restores the issue scope of a payload-only receipt without overwriting a queued context") { t in
            t.expectEqual(WakeWords.Context().atDispatch(scope: "issue-2", isInteraction: false).scope, "issue-2")
            t.expectEqual(WakeWords.Context(scope: "issue-1").atDispatch(scope: "issue-2", isInteraction: false).scope, "issue-1")
        },
        TestCase("an answer that another wake brought is not this one's (normalizeInteractionContinuationWakeContext)") { t in
            t.expectNil(WakeWords.Context(interaction: "i1").atDispatch(isInteraction: false).interaction)
        },
        TestCase("the bounds: eight messages, 4,000 characters each, 12,000 together, the newest kept, what is left out said (run-preparation.ts:140-150)") { t in
            func message(_ i: Int, _ n: Int) -> WakeWords.Message { .init(id: "m\(i)", by: "you", at: at(Double(i)), text: String(repeating: "x", count: n)) }
            let nine = WakeWords.render((0..<9).map { message($0, 10) }, more: "read it")
            t.expectEqual(nine.count, 9); t.expectEqual(nine.first, "(1 earlier left out: read it)")
            t.expect(nine[1].contains("08:00:01"), "the first left out is the oldest: \(nine[1])")
            t.expectEqual(WakeWords.render((0..<8).map { message($0, 10) }, more: "read it").count, 8, "eight are whole")
            let long = WakeWords.render([message(0, 4_001)], more: "read it")[0]
            t.expect(long.hasSuffix("[cut at 4000 of 4001 characters: read it]"), String(long.suffix(60)))
            t.expect(!WakeWords.render([message(0, 4_000)], more: "read it")[0].contains("cut at"), "4,000 is whole")
            let four = WakeWords.render((0..<4).map { message($0, 4_000) }, more: "read it")
            t.expectEqual(four.count, 4); t.expectEqual(four.first, "(1 earlier left out: read it)", "12,000 together are three")
            t.expectEqual(WakeWords.cut("abc", 3, more: "m"), "abc"); t.expectEqual(WakeWords.cut("abcd", 3, more: "m"), "abc [cut at 3 of 4 characters: m]")
            t.expectEqual(WakeWords.some(["a", "b"], 2, more: "m"), ["a", "b"]); t.expectEqual(WakeWords.some(["a", "b", "c"], 2, more: "m"), ["a", "b", "(1 more: m)"])
            t.expectEqual([WakeWords.messages, WakeWords.messageChars, WakeWords.messagesTotal, WakeWords.descriptionChars, WakeWords.attachments], [8, 4_000, 12_000, 12_000, 20])
        },
    ])

    static let admission = TestSuite("Wakes: the gates, in their order (queue.ts:3218-5180)", [
        TestCase("each gate alone, with its answer") { t in
            func said(_ reason: WakeReason = .itemBlocked, item: Bool = true, _ change: (inout WakeAdmission.Facts) -> Void) -> WakeAdmission.Verdict {
                var facts = WakeAdmission.Facts(); change(&facts)
                return WakeAdmission.decide(reason: reason, hasItem: item, facts)
            }
            t.expectEqual(said { _ in }, .admit)
            t.expectEqual(said { $0.draining = true }, .keep, "a drain is not a skip")
            t.expectEqual(said { $0.projectActive = false }, .skip(.projectInactive))
            t.expectEqual(said(item: false) { $0.itemRequired = true }, .skip(.itemRequired))
            t.expectEqual(said { $0.itemRequired = true }, .admit)
            t.expectEqual(said { $0.budget = "role"; $0.budgetUntil = at(9) }, .hold(.budget, until: at(9)))
            t.expectEqual(said { $0.notInvokable = "terminated" }, .skip(.notInvokable))
            t.expectEqual(said { $0.paused = "manual" }, .hold(.paused, until: nil))
            t.expectEqual(said(.timer) { $0.timerOff = true }, .skip(.timerDisabled))
            t.expectEqual(said { $0.timerOff = true }, .admit, "a timer's switch is the timer's")
            t.expectEqual(said { $0.onDemandOff = true }, .skip(.onDemandDisabled))
            t.expectEqual(said(.timer) { $0.onDemandOff = true }, .admit)
            t.expectEqual(said(.timer) { $0.noWork = true }, .skip(.noWork))
            t.expectEqual(said(.digest) { $0.noWork = true }, .skip(.noWork))
            t.expectEqual(said { $0.noWork = true }, .admit, "a cause is its own work")
            t.expectEqual(said(.personMessage) { $0.noWork = true }, .admit)
            t.expectEqual(said { $0.stopped = true }, .hold(.stopped, until: nil))
            t.expectEqual(said { $0.dependencyUnchanged = true }, .skip(.dependencyUnchanged))
            t.expectEqual(said { $0.cooldownUntil = at(5) }, .hold(.cooldown, until: at(5)))
            t.expectEqual(said { $0.dailyCapUntil = at(6) }, .hold(.dailyCap, until: at(6)))
        },
        TestCase("the first that applies answers: every pair in order") { t in
            let gates: [(String, (inout WakeAdmission.Facts) -> Void, WakeAdmission.Verdict)] = [
                ("drain", { $0.draining = true }, .keep),
                ("inactive", { $0.projectActive = false }, .skip(.projectInactive)),
                ("item", { $0.itemRequired = true }, .skip(.itemRequired)),
                ("budget", { $0.budget = "x" }, .hold(.budget, until: nil)),
                ("invokable", { $0.notInvokable = "x" }, .skip(.notInvokable)),
                ("paused", { $0.paused = "x" }, .hold(.paused, until: nil)),
                ("timer", { $0.timerOff = true }, .skip(.timerDisabled)),
                ("no work", { $0.noWork = true }, .skip(.noWork)),
                ("stop", { $0.stopped = true }, .hold(.stopped, until: nil)),
                ("dependency", { $0.dependencyUnchanged = true }, .skip(.dependencyUnchanged)),
                ("cooldown", { $0.cooldownUntil = t0 }, .hold(.cooldown, until: t0)),
                ("cap", { $0.dailyCapUntil = t0 }, .hold(.dailyCap, until: t0)),
            ]
            for (i, first) in gates.enumerated() {
                for later in gates[(i + 1)...] {
                    var facts = WakeAdmission.Facts(); later.1(&facts); first.1(&facts)
                    t.expectEqual(WakeAdmission.decide(reason: .timer, hasItem: false, facts), first.2, "\(first.0) before \(later.0)")
                }
            }
        },
        TestCase("what waits for another cause, or the person, and what goes by itself") { t in
            t.expectEqual(Set(WakeAdmission.Hold.allCases.filter(\.waitsForAnother)), [.retryOff, .stoppedByPerson, .automaticOff, .interrupted])
        },
        TestCase("each reason's flags (W2): new input, slowed, recovery, the person's, a fresh session, lampd's own") { t in
            func flags(_ keep: (WakeReason) -> Bool) -> Set<String> { Set(WakeReason.allCases.filter(keep).map(\.rawValue)) }
            let derived: Set<String> = ["item_blocked", "problem_broken", "problem_back", "item_passed_on", "item_given", "item_delivered", "deadline_fell", "person_answered"]
            t.expectEqual(flags(\.carriesNewInput), derived.union(["person_message", "task_resumed", "decision_resolved", "interaction_pending", "interaction_resolved", "approval_approved", "issue_blockers_resolved", "issue_recovery_action_restored", "routine_run", "task_watchdog_review"]))
            t.expectEqual(flags(\.isThrottled), ["issue_assigned", "issue_continuation_needed", "issue_assignment_recovery", "issue_graph_liveness_backstop", "digest", "role_asked"])
            t.expectEqual(flags(\.isRecovery), ["issue_recovery_action_restored", "issue_continuation_needed"])
            t.expectEqual(flags(\.isPerson), ["task_retry", "person_message", "task_resumed"])
            t.expectEqual(flags { $0.needsFreshSession(scoped: true) }, ["issue_assigned", "execution_approval_requested", "execution_review_participant_recovery"])
            t.expectEqual(flags { $0.needsFreshSession(scoped: false) }, ["issue_assigned", "execution_approval_requested", "execution_review_participant_recovery", "heartbeat_timer"])
            t.expectEqual(flags(\.isDerived), derived)
            t.expectEqual(WakeBrake.Trigger.allCases.map { WakeReason(trigger: $0) }, [.personMessage, .digest, .digest, .timer])
            t.expectEqual(WakeReason(trigger: nil), .digest)
        },
        TestCase("a cause's key (W3): the same for the same thing, another for another time") { t in
            t.expectEqual(WakeKey.item(.itemBlocked, "b1", "v1#1"), "item_blocked:b1:v1#1")
            t.expectEqual(WakeKey.item(.personAnswered, "q", at: t0), "person_answered:q:1800000000000")
            t.expect(WakeKey.item(.personAnswered, "q", at: t0) != WakeKey.item(.personAnswered, "q", at: at(0.001)), "a millisecond apart")
            let keys = [WakeKey.interaction("i", status: "answered"), WakeKey.interaction("i", status: "rejected"), WakeKey.decision("i", outcome: "answered"),
                        WakeKey.dependency("i", state: "a"), WakeKey.handoff(run: "i"), WakeKey.monitor("i", due: t0), WakeKey.quotaReset(account: "i", at: t0),
                        WakeKey.retry(of: "i", attempt: 1), WakeKey.retry(of: "i", attempt: 2), WakeKey.livenessContinuation(run: "i", attempt: 1), WakeKey.comment("i"),
                        WakeKey.before("i", "timer", at: t0)]
            t.expectEqual(Set(keys).count, keys.count, "no two causes share one: \(keys)")
        },
    ])

    static func pending(_ id: String, _ reason: WakeReason, _ seconds: Double = 0, comment: Bool = false, by: RewakeThrottle.Actor = .lampd,
                        held: WakeAdmission.Hold? = nil) -> WakeBrake.Pending {
        .init(id: id, reason: reason, at: at(seconds), comment: comment, actor: by, held: held)
    }

    static let brake = TestSuite("Wakes: when they go", [
        TestCase("the person's runs at once, inside the minimum interval, and takes what waits with it") { t in
            let s = WakeBrake.Situation(now: at(10), lastStart: at(9))
            t.expectEqual(WakeBrake.decide([pending("b", .itemBlocked, 8), pending("m", .personMessage, 10, by: .person)], s), .run(.personMessage, wakes: ["b", "m"]))
            t.expectEqual(WakeBrake.decide([pending("c", .digest, 8, comment: true, by: .person)], s), .run(.digest, wakes: ["c"]), "their words, whatever the reason")
            t.expectEqual(WakeBrake.decide([pending("c", .digest, 8, comment: true, by: .role)], s).runs, false, "a role's are not")
        },
        TestCase("wakes close together are gathered for a minute, to its very end, and go in one run") { t in
            let two = [pending("a", .itemBlocked, 0), pending("b", .problemBroken, 59)]
            t.expectEqual(WakeBrake.decide(two, .init(now: at(59.9))), .hold(.gathering, until: at(60)))
            t.expectEqual(WakeBrake.decide(two, .init(now: at(60))), .run(.itemBlocked, wakes: ["a", "b"]))
        },
        TestCase("never two runs closer than two minutes") { t in
            let one = [pending("a", .itemBlocked, 0)]
            t.expectEqual(WakeBrake.decide(one, .init(now: at(119), lastStart: at(0))), .hold(.minInterval, until: at(120)))
            t.expectEqual(WakeBrake.decide(one, .init(now: at(120), lastStart: at(0))), .run(.itemBlocked, wakes: ["a"]))
        },
        TestCase("a routine's moment goes at its minute: not gathered, not spaced; it takes what waits with it; STOP still holds it (R03)") { t in
            let both = [pending("a", .itemBlocked, 0), pending("r", .routine, 1, comment: true)]
            t.expectEqual(WakeBrake.decide(both, .init(now: at(2), lastStart: at(1))), .run(.itemBlocked, wakes: ["a", "r"]))
            t.expectEqual(WakeBrake.decide([pending("r", .routine, 1, comment: true)], .init(now: at(1))), .run(.routine, wakes: ["r"]))
            t.expectEqual(WakeBrake.decide([pending("r", .routine, 1)], .init(now: at(2), stopped: true)), .hold(.stopped, until: nil))
            t.expect(WakeReason.routine.carriesNewInput && !WakeReason.routine.isThrottled && !WakeReason.routine.isPerson && !WakeReason.routine.isDerived, "its own cause, never slowed, not the person's")
        },
        TestCase("runs that moved nothing slow the wakes that say how things stand, and nothing else") { t in
            let runs = [Throttle.Sample(id: "2", succeeded: true, finishedAt: at(300), progress: false), .init(id: "1", succeeded: true, finishedAt: at(100), progress: false)]
            let s = WakeBrake.Situation(now: at(400), lastStart: at(200), runs: runs)
            t.expectEqual(WakeBrake.decide([pending("d", .digest, 310)], s), .hold(.cooldown, until: at(420)))
            t.expectEqual(WakeBrake.decide([pending("d", .digest, 310), pending("b", .itemBlocked, 320)], s), .run(.itemBlocked, wakes: ["d", "b"]), "a cause takes it along")
            t.expectEqual(WakeBrake.decide([pending("d", .digest, 310)], .init(now: at(400), lastStart: at(200), runs: runs, newInput: true)), .run(.digest, wakes: ["d"]))
            t.expectEqual(WakeBrake.decide([pending("d", .digest, 310)], .init(now: at(420), lastStart: at(200), runs: runs)), .run(.digest, wakes: ["d"]))
        },
        TestCase("STOP holds every wake, the person's too") { t in
            t.expectEqual(WakeBrake.decide([pending("m", .personMessage, by: .person)], .init(now: at(500), stopped: true)), .hold(.stopped, until: nil))
        },
        TestCase("a wake whose run failed asks for nothing alone, and goes with the next that does") { t in
            for hold in [WakeAdmission.Hold.retryOff, .stoppedByPerson] {
                t.expectEqual(WakeBrake.decide([pending("r", .itemBlocked, held: hold)], .init(now: at(9_000))), .nothing, hold.rawValue)
                t.expectEqual(WakeBrake.decide([pending("r", .itemBlocked, held: hold), pending("n", .problemBroken, 100)], .init(now: at(9_000))),
                              .run(.problemBroken, wakes: ["r", "n"]), hold.rawValue)
            }
            for hold in [WakeAdmission.Hold.gathering, .stopped, .running, .paused, .startLost, .behind] {
                t.expect(WakeBrake.decide([pending("r", .itemBlocked, held: hold)], .init(now: at(9_000))).runs, hold.rawValue)
            }
            t.expectEqual(WakeBrake.decide([], .init(now: t0)), .nothing)
            // Its age starts no gathering: the new one's does.
            t.expectEqual(WakeBrake.decide([pending("r", .itemBlocked, 0, held: .retryOff), pending("n", .problemBroken, 8_990)], .init(now: at(9_000))),
                          .hold(.gathering, until: at(9_050)))
        },
        TestCase("as lampd prints it") { t in
            t.expectEqual(WakeBrake.Verdict.run(.digest, wakes: ["a", "b", "c"]).line, "run digest (3 wakes in one)")
            t.expectEqual(WakeBrake.Verdict.run(.digest, wakes: ["a"]).line, "run digest")
            t.expectEqual(WakeBrake.Verdict.nothing.line, "skip no_work")
            t.expectEqual(WakeBrake.Verdict.hold(.minInterval, until: t0).line, "hold min_interval until 2027-01-15T08:00:00Z")
        },
    ])

    static let suites = [throttle, zombies, join, words, admission, brake]
}
