import Foundation
@testable import LampBoardCore
import TestKit

/// A run that writes nothing, and what it is doing while it writes (E-M1, E-M2,
/// E-M3, E-Q18): Paperclip's cases of
/// server/src/modules/active-run-watchdog/domain/policy.test.ts and
/// application/use-cases.test.ts, and of
/// server/src/services/heartbeat-run-runtime-status.test.ts, at dadbc495. Their
/// thresholds are one hour and four; ours five minutes and fifteen.
enum RunSilenceSuite {

    static let t0 = Date(timeIntervalSince1970: 1_800_000_000)
    static func at(_ seconds: Double) -> Date { t0 + seconds }

    static func entry(_ kind: RunLogEntry.Kind, _ text: String, tool: String? = nil, seq: Int = 1, at: Date = t0) -> RunLogEntry {
        RunLogEntry(seq: seq, at: at, kind: kind, text: text, tool: tool)
    }

    static let suite = TestSuite("Run silence", [

        TestCase("policy.test.ts:16, :61 — where a silence began: the last output, else the process, else the run, else its row") { t in
            typealias M = RunSilence.Moments
            t.expectEqual(M(lastOutput: at(600), processStarted: at(300), started: at(240), created: at(0)).since, at(600))
            t.expectEqual(M(processStarted: at(300), started: at(240), created: at(0)).since, at(300))
            t.expectEqual(M(started: at(240), created: at(0)).since, at(240))
            t.expectEqual(M(created: at(0)).since, at(0))
            t.expectNil(M().since, ":61")
            t.expectEqual(M(lastOutput: at(1), processStarted: at(300)).since, at(1), "the output, however old")
        },

        TestCase("policy.test.ts:65, :77, :89 — how long it lasts; never less than nothing") { t in
            t.expectEqual(RunSilence.Moments(lastOutput: at(0)).age(at: at(3600)), 3600)
            t.expectEqual(RunSilence.Moments(lastOutput: at(3600)).age(at: at(0)), 0, ":77 — a clock that went back")
            t.expectNil(RunSilence.Moments().age(at: at(0)), ":89")
        },

        TestCase("policy.test.ts:114 — the levels, and where each begins") { t in
            func level(_ age: TimeInterval?, running: Bool = true, dismissed: Bool = false, snoozed: Bool = false) -> RunSilence.Level {
                RunSilence.level(running: running, age: age, dismissed: dismissed, snoozed: snoozed)
            }
            t.expectEqual(level(901, running: false), .notApplicable, "not running")
            t.expectEqual(level(901, dismissed: true), .notApplicable, "dismissed")
            t.expectEqual(level(901, snoozed: true), .snoozed)
            t.expectEqual(level(901, dismissed: true, snoozed: true), .notApplicable, "dismissed before snoozed")
            t.expectEqual(level(0), .ok)
            t.expectEqual(level(299.9), .ok)
            t.expectEqual(level(300), .suspicious)
            t.expectEqual(level(899.9), .suspicious)
            t.expectEqual(level(900), .critical)
            t.expectEqual(level(nil), .ok, "no age yet")
            t.expectEqual(RunSilence.level(running: true, age: 3600, suspicion: 3600, critical: 14_400), .suspicious, "theirs: one hour")
            t.expectEqual(RunSilence.level(running: true, age: 3599, suspicion: 3600, critical: 14_400), .ok)
            t.expectEqual(RunSilence.level(running: true, age: 14_400, suspicion: 3600, critical: 14_400), .critical, "theirs: four")
        },

        TestCase("policy.test.ts:156–192 — what keeps it from being looked into, in this order") { t in
            t.expectEqual(RunSilence.suppression(snoozed: true), .snoozed, ":156")
            t.expectNil(RunSilence.suppression(snoozed: false), ":163")
            t.expectEqual(RunSilence.suppression(dismissed: true), .dismissed, ":167")
            t.expectEqual(RunSilence.suppression(blocked: true), .blocked, ":174")
            t.expectEqual(RunSilence.suppression(recoveryOrigin: true), .recoveryOrigin, ":181")
            t.expectNil(RunSilence.suppression(), ":188")
            t.expectEqual(RunSilence.suppression(snoozed: true, recoveryOrigin: true, blocked: true, dismissed: true), .snoozed, ":192")
            t.expectEqual(RunSilence.suppression(snoozed: false, recoveryOrigin: true, blocked: true, dismissed: true), .recoveryOrigin)
            t.expectEqual(RunSilence.suppression(blocked: true, dismissed: true), .blocked)
            t.expectEqual(RunSilence.Suppression.allCases.map(\.rawValue), ["snoozed", "recovery_origin_source", "blocked_source", "dismissed_false_positive"])
        },

        TestCase("policy.test.ts:205, :218 — work that has ended, and work this very run ended") { t in
            for (state, ended) in [(WorkState.done, true), (.cancelled, true), (.inProgress, false), (.blocked, false), (.todo, false), (.backlog, false), (.inReview, false)] {
                t.expectEqual(RunSilence.isEnded(state), ended, state.rawValue)
            }
            t.expect(!RunSilence.isEnded(nil), "no work")
            t.expect(RunSilence.folds(work: .done, closedByThisRun: true), ":218")
            t.expect(!RunSilence.folds(work: .done, closedByThisRun: false), "somebody else closed it")
            t.expect(!RunSilence.folds(work: .inProgress, closedByThisRun: true), "it is not closed")
        },

        TestCase("use-cases.test.ts:65, :99, :147 — what is told of a run") { t in
            let told = RunSilence.summary(running: true, .init(lastOutput: at(0)), at: at(18_000))
            t.expectEqual(told, RunSilence.Summary(level: .critical, lastOutputAt: at(0), since: at(0), seconds: 18_000), ":65")
            t.expectEqual(told.suspicionSeconds, 300)
            t.expectEqual(told.criticalSeconds, 900)
            let waited = RunSilence.summary(running: true, .init(started: at(0)), standing: .init(snoozedUntil: at(21_600)), at: at(18_000))
            t.expectEqual(waited.level, .snoozed, ":99")
            t.expectEqual(waited.snoozedUntil, at(21_600))
            t.expectEqual(waited.seconds, 18_000, "its age is told all the same")
            t.expectNil(waited.lastOutputAt)
            let over = RunSilence.summary(running: false, .init(lastOutput: at(0)), at: at(18_000))
            t.expectEqual(over.level, .notApplicable, ":147")
            t.expectNil(over.seconds)
            let fine = RunSilence.summary(running: true, .init(lastOutput: at(0)), standing: .init(dismissed: true, snoozedUntil: at(21_600)), at: at(18_000))
            t.expectEqual(fine.level, .notApplicable)
            t.expectNil(fine.snoozedUntil, "dismissed leaves no wait to show")
            let blocked = RunSilence.summary(running: true, .init(lastOutput: at(0)), blocked: true, at: at(18_000))
            t.expectEqual(blocked.level, .notApplicable)
            t.expectEqual(blocked.held, "blocked_source", "and why")
            t.expectEqual(RunSilence.summary(running: true, .init(lastOutput: at(0)), recoveryOrigin: true, blocked: true, at: at(18_000)).held, "recovery_origin_source")
            t.expectEqual(RunSilence.summary(running: true, .init(), at: at(0)).level, .ok)
        },

        TestCase("use-cases.test.ts:291 — until when: a wait of one's own, the half hour, for good; a moment that has passed is refused (ours)") { t in
            func until(_ decision: RunSilence.Decision, _ asked: Date?) -> Result<Date?, RunSilence.Refusal> { RunSilence.until(decision, asked: asked, at: at(100)) }
            t.expectEqual(until(.snooze, at(160)), .success(at(160)))
            t.expectEqual(until(.snooze, at(100)), .failure(.untilPassed), "now is not later")
            t.expectEqual(until(.snooze, at(99)), .failure(.untilPassed))
            t.expectEqual(until(.snooze, nil), .failure(.untilPassed))
            t.expectEqual(until(.goOn, nil), .success(at(1900)), "thirty minutes")
            t.expectEqual(until(.goOn, at(99)), .success(at(1900)), "a moment that has passed is thirty minutes")
            t.expectEqual(until(.goOn, at(700)), .success(at(700)))
            t.expectEqual(until(.dismissed, at(700)), .success(nil))
        },

        TestCase("What was decided holds while it lasts: the last wait counts, dismissed is for good") { t in
            func d(_ decision: RunSilence.Decision, _ from: Double, _ until: Double? = nil) -> RunSilence.Decided {
                .init(decision: decision, at: at(from), until: until.map { at($0) }, by: "phone")
            }
            func standing(_ decided: [RunSilence.Decided], _ now: Double) -> RunSilence.Standing { RunSilence.standing(decided, at: at(now)) }
            t.expectEqual(standing([], 0), .init())
            t.expectEqual(standing([d(.goOn, 0, 1800)], 1799), .init(snoozedUntil: at(1800)))
            t.expectEqual(standing([d(.goOn, 0, 1800)], 1800), .init(), "then it is looked at again")
            t.expectEqual(standing([d(.snooze, 0, 7200), d(.goOn, 60, 1860)], 100), .init(snoozedUntil: at(1860)), "the last one, though the first is longer")
            t.expectEqual(standing([d(.snooze, 0, 7200), d(.goOn, 60, 1860)], 2000), .init(), "(theirs goes back to the first: the person took it back)")
            t.expectEqual(standing([d(.dismissed, 0), d(.goOn, 60, 1860)], 100), .init(dismissed: true, snoozedUntil: at(1860)))
            t.expectEqual(standing([d(.dismissed, 0), d(.goOn, 60, 1860)], 9000), .init(dismissed: true))
        },

        TestCase("What is said of a run is refused when it is not written as it must be") { t in
            t.expectNil(RunQuiet(run: "t#1", decision: .goOn).problem)
            t.expectNil(RunQuiet(run: "t#1", decision: .dismissed).problem)
            t.expectNotNil(RunQuiet(run: "t#1", decision: .snooze).problem)
            t.expectNotNil(RunQuiet(run: "t", decision: .goOn).problem)
            t.expectNotNil(RunsQuery(run: "../t#1").problem)
            t.expectNil(RunsQuery().problem)
        },

        // MARK: E-Q18

        TestCase("heartbeat-run-runtime-status.test.ts:18 — what a run does, in so many letters, for so long") { t in
            let long = String(repeating: "x", count: 300)
            let live = RunLive(run: "t#1", phase: .running, message: "Syncing \(long)", tool: "bash \(long)", words: "Reading \(long)", updatedAt: t0, lastEventAt: at(5))
            t.expectEqual(live.message.count, 180)
            t.expectEqual(live.tool?.count, 80)
            t.expectEqual(live.words?.count, 220)
            t.expect(live.message.hasSuffix("..."), "cut, and said")
            t.expectEqual(RunLive.short(String(repeating: "y", count: 180), 180).count, 180)
            t.expect(!RunLive.short(String(repeating: "y", count: 180), 180).hasSuffix("..."), "exactly the limit is whole")
            t.expectEqual(RunLive.short("a\n b\t\tc ", 180), "a b c", "one line")
            t.expect(!live.isExpired(at: at(90)), "ninety seconds")
            t.expect(live.isExpired(at: at(90.001)), "and no more")
        },

        TestCase("heartbeat-run-runtime-status.test.ts:75 — output keeps what is known and moves its moments, never back; the first is the beginning") { t in
            let known = RunLive(run: "t#1", phase: .running, message: "Using Bash", tool: "Bash", words: "Running the tests", updatedAt: t0, lastEventAt: t0, lastOutputAt: t0)
            let touched = known.touched(at: at(45))
            t.expectEqual(touched, RunLive(run: "t#1", phase: .running, message: "Using Bash", tool: "Bash", words: "Running the tests", updatedAt: at(45), lastEventAt: at(45), lastOutputAt: at(45)))
            t.expectEqual(touched.touched(at: at(30)), touched, "does not move timestamps backwards")
            let first = RunLive(run: "t#1", updatedAt: t0).touched(at: at(1))
            t.expectEqual(first.phase, .running, "touch creates a fallback status")
            t.expectEqual(first.message, "Working")
            t.expectEqual(first.lastOutputAt, at(1))
            t.expectNil(RunLive(run: "t#1", updatedAt: t0).lastOutputAt, "nothing was written yet")
        },

        TestCase("The log's entries tell what it does: the tool with its file, the words, the end") { t in
            var live = RunLive(run: "t#1", updatedAt: t0)
            t.expectEqual(live.phase, .preparing)
            for (n, file) in ["a.swift", "b.swift", "c.swift"].enumerated() {
                live = live.told(entry(.tool, file, tool: "Edit", seq: n + 1, at: at(Double(n))))
                t.expectEqual(live.tool, "Edit \(file)")
                t.expectEqual(live.message, "Using Edit")
                t.expectEqual(live.seq, n + 1)
                t.expectEqual(live.lastOutputAt, at(Double(n)))
            }
            live = live.told(entry(.output, "42 passed", seq: 4))
            t.expectEqual(live.message, "Working")
            t.expectEqual(live.tool, "Edit c.swift", "the last tool stays")
            live = live.told(entry(.say, "All green.", seq: 5))
            t.expectEqual(live.words, "All green.")
            live = live.told(entry(.thinking, "hm", seq: 6))
            t.expectEqual(live.words, "All green.", "its thinking is not its words")
            t.expectEqual(live.message, "Thinking")
            live = live.told(entry(.tool, "", tool: "Wait", seq: 7))
            t.expectEqual(live.tool, "Wait")
            live = live.told(entry(.result, "Done", seq: 8))
            t.expectEqual(live.phase, .ending)
            live = live.told(entry(.say, "More", seq: 9))
            t.expectEqual(live.phase, .running, "a turn after its last word")
            t.expectEqual(live.told(entry(.say, "old", seq: 2)).seq, 9, "numbers never go back")
        },

        TestCase("A log that cannot be written is what the run is doing, and not its output") { t in
            let live = RunLive(run: "t#1", updatedAt: t0).touched(at: at(1))
            let stuck = live.waits("Its log cannot be written: No space left on device", at: at(9))
            t.expectEqual(stuck.phase, .waiting)
            t.expectEqual(stuck.lastOutputAt, at(1), "its own silence goes on")
            t.expectEqual(stuck.goesOn(at: at(12)).phase, .running)
            t.expectEqual(RunLive(run: "t#1", updatedAt: t0).waits("x", at: at(1)).goesOn(at: at(2)).phase, .preparing, "before it began")
        },
    ])
}
