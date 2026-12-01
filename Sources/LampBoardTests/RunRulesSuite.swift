import Foundation
import LampBoardCore
import TestKit

/// What a run leaves: the session for the next, who stopped it, whether it is tried
/// again. Paperclip's cases at dadbc495, 1:1, and LampBoard's own beside them.
enum RunRulesSuite {

    static let t0 = Date(timeIntervalSince1970: 1_800_000_000)
    static func at(_ seconds: Double) -> Date { t0.addingTimeInterval(seconds) }

    static let full = "20260601_141558_c861e4"
    static func params(_ id: String) -> NextSession.Params { NextSession.params(id) }
    /// A codec that shows sixteen characters, as their truncating one.
    static let cutting = NextSession.Codec { NextSession.id($0).map { String($0.prefix(16)) } }
    static func state(_ id: String) -> NextSession.State { .init(params: params(id), displayId: id, session: id) }

    static func resuming(before: String? = nil, after: String? = nil, run: NextSession.Params? = nil,
                         kept: (params: NextSession.Params?, displayId: String?, run: String?)? = nil,
                         codec: NextSession.Codec = cutting) -> (displayId: String?, params: NextSession.Params?)? {
        NextSession.resuming(run: "run-1", before: before, after: after, runParams: run, kept: kept, form: .dated, codec: codec)
    }

    static let sessions = TestSuite("Runs: the next session (heartbeat-workspace-session.test.ts)", [
        // theirs: server/src/__tests__/heartbeat-workspace-session.test.ts › buildExplicitResumeSessionOverride › does not synthesize [that adapter] resume params from a truncated display id
        TestCase(":3083 does not synthesize resume params from a truncated display id") { t in
            t.expect(resuming(after: "20260601_141558_", kept: (params("20260601_141000_c861e4"), "20260601_141000_", "run-2")) == nil, "nothing")
        },
        // theirs: server/src/__tests__/heartbeat-workspace-session.test.ts › buildExplicitResumeSessionOverride › uses validated [that adapter] run result params before truncated display ids
        TestCase(":3102 uses validated run result params before truncated display ids") { t in
            let out = resuming(after: "20260601_141558_", run: params(full))
            t.expectEqual(out?.displayId, full); t.expectEqual(out?.params, params(full))
        },
        // theirs: server/src/__tests__/heartbeat-workspace-session.test.ts › buildExplicitResumeSessionOverride › keeps [that adapter] run result params and display id together when falling back from a prior session
        TestCase(":3123 keeps run result params and display id together when falling back from a prior session") { t in
            let out = resuming(before: "20260601_140000_old123", after: "20260601_141558_", run: params(full))
            t.expectEqual(out?.displayId, full); t.expectEqual(out?.params, params(full))
        },
        // theirs: server/src/__tests__/heartbeat-workspace-session.test.ts › buildExplicitResumeSessionOverride › ignores invalid [that adapter] run result params
        TestCase(":3144 ignores invalid run result params") { t in
            t.expect(resuming(after: "20260601_141558_", run: params("from")) == nil, "prose is no session")
        },
        // theirs: server/src/__tests__/heartbeat-workspace-session.test.ts › buildExplicitResumeSessionOverride › keeps full [that adapter] task-session params even when the saved display id is truncated
        TestCase(":3160 keeps full task-session params even when the saved display id is truncated") { t in
            let out = resuming(after: "20260601_141558_", kept: (params(full), "20260601_141558_", "run-1"))
            t.expectEqual(out?.displayId, full); t.expectEqual(out?.params, params(full))
        },
        // theirs: server/src/__tests__/heartbeat-workspace-session.test.ts › buildExplicitResumeSessionOverride › falls back from a poisoned [that adapter] session-after value to a valid session-before value
        TestCase(":3184 falls back from a poisoned session-after value to a valid session-before value") { t in
            let out = resuming(before: full, after: "from", codec: .plain)
            t.expectEqual(out?.displayId, full); t.expectEqual(out?.params, params(full))
        },
        // theirs: server/src/__tests__/heartbeat-workspace-session.test.ts › buildExplicitResumeSessionOverride › reuses saved task session params when they belong to the selected failed run
        TestCase("(:3040) reuses the kept params when they are the chosen run's; another adapter's id is taken as it is") { t in
            let kept: (params: NextSession.Params?, displayId: String?, run: String?) = (["sessionId": .string("s-9"), "cwd": .string("/w")], "s-9", "run-1")
            let out = NextSession.resuming(run: "run-1", before: "session-before", after: "session-after", kept: kept)
            t.expectEqual(out?.params, kept.params); t.expectEqual(out?.displayId, "s-9")
            let other = NextSession.resuming(run: "run-2", before: "session-before", after: "session-after", kept: kept)
            t.expectEqual(other?.params, params("session-after"), "the run's own, after first"); t.expectEqual(other?.displayId, "session-after")
            t.expectEqual(NextSession.resuming(run: "run-2", before: "session-before", after: nil, kept: kept)?.displayId, "session-before")
            t.expectEqual(NextSession.resuming(run: "run-2", before: nil, after: "s-9", kept: kept)?.params, kept.params, "the same conversation: its whole params")
            t.expect(NextSession.resuming(run: "run-2", before: nil, after: nil, kept: nil) == nil, "none")
        },
        // theirs: server/src/__tests__/heartbeat-workspace-session.test.ts › resolveNextSessionState › preserves previous valid [that adapter] session state when failed adapter output reports prose tokens
        TestCase(":3204 preserves previous valid session state when failed adapter output reports prose tokens") { t in
            let said = NextSession.Said(params: .said(params("from")), session: .said("from"), displayId: .said("from"))
            t.expectEqual(NextSession.resolve(said, form: .dated, codec: cutting, succeeded: false, previous: state(full)), state(full))
        },
        // theirs: server/src/__tests__/heartbeat-workspace-session.test.ts › resolveNextSessionState › drops poisoned previous [that adapter] session state instead of passing it to the next run
        TestCase(":3236 drops poisoned previous session state instead of passing it to the next run") { t in
            t.expectEqual(NextSession.resolve(.init(session: .said("from")), form: .dated, codec: cutting, succeeded: false, previous: state("from")), .none)
        },
        // theirs: server/src/__tests__/heartbeat-workspace-session.test.ts › resolveNextSessionState › derives [that adapter] display state from canonical params instead of adapter-truncated display ids
        TestCase(":3263 derives display state from canonical params instead of adapter-truncated display ids") { t in
            let said = NextSession.Said(params: .said(params(full)), displayId: .said("20260601_141558_"))
            t.expectEqual(NextSession.resolve(said, form: .dated, codec: cutting, succeeded: true, previous: .none), state(full))
        },
        // theirs: server/src/__tests__/heartbeat-workspace-session.test.ts › resolveNextSessionState › uses one canonical [that adapter] explicit session candidate instead of mixing valid and invalid fields
        TestCase(":3291 uses one canonical explicit session candidate instead of mixing valid and invalid fields") { t in
            let said = NextSession.Said(params: .said(params("from")), session: .said(full), displayId: .said("20260601_141558_"))
            t.expectEqual(NextSession.resolve(said, form: .dated, codec: cutting, succeeded: true, previous: state("20260601_140000_previous")), state(full))
        },
        // theirs: server/src/__tests__/heartbeat-workspace-session.test.ts › resolveNextSessionState › keeps non-[that adapter] arbitrary session ids unchanged
        TestCase(":3322 keeps other adapters' arbitrary session ids unchanged") { t in
            t.expectEqual(NextSession.resolve(.init(session: .said("from")), succeeded: false, previous: .none).session, "from")
        },
        // theirs: server/src/services/heartbeat/run-completion.test.ts › clears only the completed task session when the adapter requests a reset
        TestCase("run-completion.test.ts:839 clears only the completed task session when the adapter requests a reset, whatever else it said") { t in
            for form in NextSession.Form.allCases {
                t.expectEqual(NextSession.resolve(.init(clear: true, params: .said(params(full)), session: .said(full)), form: form, succeeded: true, previous: state(full)), .none, form.rawValue)
            }
        },
        // theirs: server/src/services/heartbeat/run-completion.test.ts › persists usage, accounting, final logs, presentation and the next task session
        TestCase("run-completion.test.ts:468 the next session is the one said, else the one there was; said to be none, it is none") { t in
            t.expectEqual(NextSession.resolve(.init(session: .said("new")), succeeded: true, previous: state("old")), state("new"))
            t.expectEqual(NextSession.resolve(.init(), succeeded: true, previous: state("old")), state("old"))
            t.expectEqual(NextSession.resolve(.init(), succeeded: false, previous: state("old")), state("old"))
            t.expectEqual(NextSession.resolve(.init(session: .said(nil)), succeeded: true, previous: state("old")), .none)
            t.expectEqual(NextSession.resolve(.init(params: .said(nil)), succeeded: true, previous: state("old")), .none)
            t.expectEqual(NextSession.resolve(.init(params: .said(params("p")), session: .said("s")), succeeded: true, previous: .none).session, "s")
            t.expectEqual(NextSession.resolve(.init(params: .said(params("p"))), succeeded: true, previous: .none), state("p"))
            t.expectEqual(NextSession.resolve(.init(displayId: .said("shown")), succeeded: true, previous: state("old")),
                          .init(params: params("old"), displayId: "shown", session: "old"))
        },
        TestCase("a run that says nothing keeps the one it had; one it names is kept when it succeeded") { t in
            t.expectEqual(NextSession.resolve(.init(), form: .dated, succeeded: true, previous: state(full)), state(full))
            t.expectEqual(NextSession.resolve(.init(displayId: .said(full)), form: .dated, succeeded: true, previous: .none), state(full))
            t.expectEqual(NextSession.resolve(.init(session: .said("20260601_150000_other1")), form: .dated, succeeded: false, previous: state(full)), state(full))
            let uuid = "11111111-1111-4111-8111-111111111111"
            t.expectEqual(NextSession.resolve(.init(session: .said(uuid)), form: .dated, succeeded: true, previous: state(full)), state(uuid))
            for bad in ["from", "20260601_141558_", "20260601_141558_abc", "x" + full, full + " ", "\(full)\n", uuid + "0", ""] {
                t.expect(!NextSession.Form.dated.accepts(bad), "not a session: «\(bad)»")
            }
            for good in [full, "20260601_141558_a-b_", uuid] { t.expect(NextSession.Form.dated.accepts(good), good) }
            t.expect(!NextSession.Form.anything.accepts(" "), "blank"); t.expect(!NextSession.Form.anything.accepts(nil), "none")
        },
    ])

    typealias Cancel = RunCancellation

    static let cancellation = TestSuite("Runs: who stopped them (run-cancellation.test.ts)", [
        // theirs: server/src/services/run-cancellation.test.ts › cancellation provenance › preserves operator intent over adapter completion metadata
        TestCase(":8 preserves operator intent over adapter completion metadata") { t in
            let asked = Cancel.requested(by: .user, id: "board", reason: "Stop", at: t0)
            t.expectEqual(Cancel.settle(previous: asked, .init(detail: "Cancelled", providerCancelled: true), at: at(5)), asked)
            t.expect(!Cancel.unexpected(asked, started: true), "asked for")
            t.expectEqual(asked, Cancel(source: .operator, expected: true, initiator: .user, by: "board", reason: "Stop", at: t0))
        },
        // theirs: server/src/services/run-cancellation.test.ts › cancellation provenance › records queue interruption and shutdown as expected system actions
        TestCase(":15 records queue interruption and shutdown as expected system actions") { t in
            let queue = Cancel.requested(by: .user, id: "board", message: true, reason: "Send messages", at: t0)
            t.expectEqual([queue.source, queue.initiator].map { "\($0)" }, ["queuedMessage", "user"]); t.expect(queue.expected, "expected"); t.expectEqual(queue.by, "board")
            let shutdown = Cancel.settle(previous: nil, .init(errorCode: Cancel.shutdownCode), at: t0)
            t.expectEqual(shutdown.source, .shutdown); t.expect(shutdown.expected, "expected"); t.expectEqual(shutdown.initiator, .system)
        },
        // theirs: server/src/services/run-cancellation.test.ts › cancellation provenance › records an unstarted $runtimeMode $source dependency cancellation without authorizing a continuation
        TestCase(":23 records an unstarted dependency cancellation without authorizing a continuation") { t in
            let wait = Cancel.settle(previous: nil, .init(errorCode: Cancel.dependencyCode, started: false, queueGate: true), at: t0)
            t.expectEqual(wait.source, .controlPlane); t.expect(wait.expected, "a wait")
            // One that had started, or that no gate of the queue ended, is not a wait.
            t.expect(!Cancel.settle(previous: nil, .init(errorCode: Cancel.dependencyCode, started: true, queueGate: true), at: t0).expected, "it started")
            t.expect(!Cancel.settle(previous: nil, .init(errorCode: Cancel.dependencyCode, started: false), at: t0).expected, "no gate")
        },
        // theirs: server/src/services/run-cancellation.test.ts › cancellation provenance › attributes a host lease loss instead of reporting an unknown stop
        TestCase(":37 attributes a host lease loss instead of reporting an unknown stop") { t in
            let lost = Cancel.settle(previous: nil, brought: .leaseLost("renewal_deadline", at: t0), .init(detail: "Cancelled"), at: at(1))
            t.expectEqual(lost.source, .controllerLease); t.expect(!lost.expected, "nobody asked"); t.expectEqual(lost.initiator, .system)
            t.expect(Cancel.unexpected(lost, started: true), "unexpected")
        },
        // theirs: server/src/services/run-cancellation.test.ts › cancellation provenance › keeps a recorded stop request over a later lease loss
        TestCase(":48 keeps a recorded stop request over a later lease loss") { t in
            let asked = Cancel.requested(by: nil, reason: "Stop", at: t0)
            t.expectEqual(Cancel.settle(previous: asked, brought: .leaseLost("renewal_rejected", at: at(3)), .init(), at: at(4)), asked)
            t.expectEqual(asked.source, .controlPlane, "a rule's")
            // One that was not asked for gives way to what the end brought.
            let guess = Cancel(source: .unknown, expected: false, initiator: .system, reason: "?", at: t0)
            t.expectEqual(Cancel.settle(previous: guess, brought: .leaseLost("x", at: at(3)), .init(), at: at(4)).source, .controllerLease)
            t.expectEqual(Cancel.settle(previous: guess, .init(), at: at(4)), guess)
        },
        TestCase("what ended it with nobody asking: the provider, the connection, or nothing known") { t in
            t.expectEqual(Cancel.settle(previous: nil, .init(detail: "Cancelled.", providerCancelled: true), at: t0),
                          Cancel(source: .provider, expected: false, initiator: .provider, reason: "The provider cancelled it", at: t0))
            t.expectEqual(Cancel.settle(previous: nil, .init(errorCode: Cancel.transportCode, detail: "pipe gone", providerCancelled: true), at: t0),
                          Cancel(source: .transport, expected: false, initiator: .system, reason: "The connection to the provider was lost: pipe gone", at: t0))
            t.expectEqual(Cancel.settle(previous: nil, .init(), at: t0).source, .unknown)
            t.expectEqual(Cancel(source: .unknown, expected: false, initiator: .system, reason: String(repeating: "x", count: 600), at: t0).reason.count, 512)
            t.expect(Cancel.unexpected(nil, started: true), "nothing known")
            t.expect(!Cancel.unexpected(nil, started: false), "it never started"); t.expect(!Cancel.unexpected(nil, started: true, workNeverStarted: true), "its work never did")
        },
        TestCase("the person's stop: theirs alone, and it counts from the moment it was asked (userStopBoundaryAt)") { t in
            let stop = Cancel.requested(by: .user, reason: "Stop", at: at(10))
            t.expect(stop.isPersonStop, "theirs")
            t.expect(Cancel.requested(by: .user, message: true, reason: "m", at: t0).isPersonStop, "their words")
            t.expect(!Cancel.requested(by: .agent, reason: "m", at: t0).isPersonStop, "an agent's"); t.expect(!Cancel.requested(by: nil, reason: "m", at: t0).isPersonStop, "a rule's")
            t.expectEqual(Cancel.boundary(stop, endedAt: at(30)), at(10))
            t.expectEqual(Cancel.boundary(stop, endedAt: at(5)), at(5), "it had ended before")
            t.expectEqual(Cancel.boundary(.requested(by: nil, reason: "r", at: at(10)), endedAt: at(30)), at(30))
            t.expectNil(Cancel.boundary(stop, endedAt: nil))
        },
    ])

    static func link(_ lane: Engine.RetryLane?, _ attempt: Int = 1, _ seconds: Double = 0) -> RetryPlan.Link { .init(lane: lane, attempt: attempt, at: at(seconds)) }
    static func plan(_ ending: RetryPlan.Ending, _ chain: [RetryPlan.Link] = [link(nil)], now: Double = 0, sample: Double = 0.5, notBefore: Date? = nil,
                     maxTurns: Int = RetryPlan.maxTurnsDefault) -> RetryPlan.Verdict {
        RetryPlan.after(ending, chain: chain, now: at(now), sample: sample, notBefore: notBefore, maxTurns: maxTurns)
    }

    static let retries = TestSuite("Runs: whether one is tried again, and the switch", [
        TestCase("two tries after 30 s and 60 s, each within a fifth of it, then exhausted (retries.ts:150, :435)") { t in
            t.expectEqual(plan(.transient), .retry(lane: .transient, attempt: 1, max: 2, at: at(30)))
            t.expectEqual(plan(.transient, sample: 0), .retry(lane: .transient, attempt: 1, max: 2, at: at(24)))
            t.expectEqual(plan(.transient, sample: 1), .retry(lane: .transient, attempt: 1, max: 2, at: at(36)))
            let second = [link(nil), link(.transient, 1)]
            t.expectEqual(plan(.transient, second, now: 100), .retry(lane: .transient, attempt: 2, max: 2, at: at(160)))
            t.expectEqual(plan(.transient, second, now: 100, sample: 0), .retry(lane: .transient, attempt: 2, max: 2, at: at(148)))
            t.expectEqual(plan(.transient, second, now: 100, sample: 1), .retry(lane: .transient, attempt: 2, max: 2, at: at(172)))
            t.expectEqual(plan(.transient, second + [link(.transient, 2)]), .exhausted(lane: .transient, attempts: 2, max: 2))
            for n in [0, -1, 3] { t.expectNil(RetryPlan.transientDelay(n, sample: 0.5), "attempt \(n)") }
            t.expectEqual(RetryPlan.transientDelay(1, sample: 7), 36, "a dice out of range is in range"); t.expectEqual(RetryPlan.transientDelay(2, sample: -7), 48)
            t.expectEqual(RetryPlan.transientDelay(1, sample: .nan), 30)
        },
        TestCase("never before the moment the provider named, and never later than it was due for a moment already passed") { t in
            t.expectEqual(plan(.transient, notBefore: at(300)), .retry(lane: .transient, attempt: 1, max: 2, at: at(300)))
            t.expectEqual(plan(.transient, notBefore: at(10)), .retry(lane: .transient, attempt: 1, max: 2, at: at(30)))
        },
        TestCase("the budget is the chain's: failing, waiting, failing, waiting spends it after two failures (execution-recovery-attempt.ts)") { t in
            var chain = [link(nil)]
            for (lane, attempt) in [(Engine.RetryLane.transient, 1), (.workspaceBusy, 1), (.transient, 2), (.workspaceBusy, 2)] {
                t.expect(plan(.transient, chain).retries, "\(chain)"); chain.append(link(lane, attempt))
                if attempt == 2, lane == .transient { break }
            }
            chain.append(link(.workspaceBusy, 2))
            t.expectEqual(plan(.transient, chain), .exhausted(lane: .transient, attempts: 2, max: 2), "a wait resets nothing")
            t.expectEqual(plan(.workspaceBusy, chain), .retry(lane: .workspaceBusy, attempt: 3, max: .max, at: at(90)), "and spends nothing")
            t.expectEqual(plan(.workspaceBusy, sample: 0), .retry(lane: .workspaceBusy, attempt: 1, max: .max, at: at(60)))
            t.expectEqual(plan(.workspaceBusy, sample: 1), .retry(lane: .workspaceBusy, attempt: 1, max: .max, at: at(120)))
        },
        TestCase("a turn limit: twice, a second later; none for a role with none; never more than ten") { t in
            t.expectEqual(plan(.maxTurns), .retry(lane: .maxTurns, attempt: 1, max: 2, at: at(1)))
            t.expectEqual(plan(.maxTurns, [link(nil), link(.maxTurns, 2)]), .exhausted(lane: .maxTurns, attempts: 2, max: 2))
            t.expectEqual(plan(.maxTurns, [link(nil), link(.transient, 2)]), .retry(lane: .maxTurns, attempt: 1, max: 2, at: at(1)), "failures are another budget")
            t.expectEqual(plan(.maxTurns, maxTurns: 0), .exhausted(lane: .maxTurns, attempts: 0, max: 0))
            t.expectEqual(plan(.maxTurns, [link(.maxTurns, 9)], maxTurns: 99), .retry(lane: .maxTurns, attempt: 10, max: 10, at: at(1)))
            t.expectEqual(plan(.maxTurns, [link(.maxTurns, 10)], maxTurns: 99), .exhausted(lane: .maxTurns, attempts: 10, max: 10))
        },
        TestCase("a start that never was: at once, then slower; it does not revive a chain whose failures are spent") { t in
            t.expectEqual(plan(.neverStarted), .retry(lane: .preparation, attempt: 1, max: 12, at: t0))
            t.expectEqual(plan(.neverStarted, [link(.preparation, 1)]), .retry(lane: .preparation, attempt: 2, max: 12, at: at(30)))
            t.expectEqual(plan(.neverStarted, [link(.preparation, 2)]), .retry(lane: .preparation, attempt: 3, max: 12, at: at(60)))
            t.expectEqual(plan(.neverStarted, [link(.preparation, 7)]), .retry(lane: .preparation, attempt: 8, max: 12, at: at(60)))
            t.expectEqual(plan(.neverStarted, [link(.preparation, 12)]), .exhausted(lane: .preparation, attempts: 12, max: 12))
            t.expectEqual(plan(.neverStarted, [link(.transient, 2)]), .exhausted(lane: .preparation, attempts: 0, max: 12))
            t.expect(plan(.neverStarted, [link(.transient, 1)]).retries, "one failure of two")
        },
        TestCase("a machine that restarted: at once the first time, six in an hour, and an hour later from one again") { t in
            t.expectEqual(plan(.processLost), .retry(lane: .restart, attempt: 1, max: 6, at: t0))
            t.expectEqual(plan(.processLost, [link(.restart, 1)]), .retry(lane: .restart, attempt: 2, max: 6, at: at(30)))
            let six = (1...6).map { link(.restart, $0, Double($0)) }
            t.expectEqual(plan(.processLost, six, now: 3600), .exhausted(lane: .restart, attempts: 6, max: 6))
            t.expectEqual(plan(.processLost, six, now: 3600.9), .exhausted(lane: .restart, attempts: 6, max: 6))
            t.expectEqual(plan(.processLost, six, now: 3601), .retry(lane: .restart, attempt: 1, max: 6, at: at(3601)), "the window opened with its first")
            t.expectEqual(plan(.processLost, [link(.transient, 2)]), .retry(lane: .restart, attempt: 1, max: 6, at: t0), "a restart is no failure")
            let again = six + [link(.restart, 1, 4000)]
            t.expectEqual(plan(.processLost, again, now: 4100), .retry(lane: .restart, attempt: 2, max: 6, at: at(4130)), "a new window counts from its own first")
        },
        TestCase("a limit: at its reset, three in a row, eight days at most, and not at all when no reset was said") { t in
            t.expectEqual(plan(.quota(resetsAt: at(900))), .retry(lane: .quota, attempt: 1, max: 3, at: at(900)))
            t.expectEqual(plan(.quota(resetsAt: at(-5))), .retry(lane: .quota, attempt: 1, max: 3, at: t0), "passed already")
            t.expectEqual(plan(.quota(resetsAt: at(900)), [link(.quota, 3)]), .exhausted(lane: .quota, attempts: 3, max: 3))
            t.expect(plan(.quota(resetsAt: at(8 * 86_400))).retries, "eight days")
            t.expect(!plan(.quota(resetsAt: at(8 * 86_400 + 1))).retries, "and a second")
            t.expect(!plan(.quota(resetsAt: nil)).retries, "no reset")
        },
        TestCase("never: what somebody stopped, what wants a hand, what is not understood (retries.ts:515-563)") { t in
            t.expectEqual(plan(.stopped), .never("somebody stopped it"))
            t.expectEqual(plan(.needsAction("sign in")), .never("sign in"))
            t.expectEqual(plan(.other("?")), .never("?"))
        },
        TestCase("THE SWITCH: nothing is tried again by itself unless the store says so AND every brake is built; this lampd has not every brake") { t in
            // D410: the five brakes are in; the person's word turns it on, and nothing else does.
            t.expect(RetrySwitch.isOn(word: RetrySwitch.on), "the person's word, with every brake built")
            t.expect(!RetrySwitch.isOn(word: nil), "off by default")
            t.expect(!RetrySwitch.isOn(word: RetrySwitch.on, built: []), "the word alone, with no brake, is not")
            t.expectEqual(RetrySwitch.built, Set(RetrySwitch.Brake.allCases), "changed on purpose, with the release that ships them (D410)")
            let all = Set(RetrySwitch.Brake.allCases)
            t.expect(RetrySwitch.isOn(word: "on", built: all), "the word, and all of them")
            for word in [nil, "", "off", "On", "true", "1"] { t.expect(!RetrySwitch.isOn(word: word, built: all), "«\(word ?? "nothing")»") }
            for brake in all { t.expect(!RetrySwitch.isOn(word: "on", built: all.subtracting([brake])), "without \(brake.rawValue)") }
            t.expectEqual(Set(all.map(\.rawValue)), ["itemCap", "machine", "concurrency", "budget", "stop"])
        },
    ])

    static let suites = [sessions, cancellation, retries]
}
