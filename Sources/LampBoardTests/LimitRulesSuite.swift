import Foundation
import LampBoardCore
import TestKit

/// An account's limit, from the machine's own words (E-L1 to E-L5). Paperclip's cases at
/// dadbc495 beside LampBoard's own; `provider-limit-resume.ts` has none of theirs.
enum LimitRulesSuite {

    static let now = Date(timeIntervalSince1970: 1_800_000_000)
    static func at(_ seconds: Double) -> Date { now.addingTimeInterval(seconds) }
    static let hour = 3600.0, day = 86_400.0

    static func failure(_ code: RunErrorClass?, _ detail: String, resets: Date? = nil, category: TaskFailure.Category = .quotaExhausted) -> TaskFailure {
        var f = TaskFailure(category: category, detail: detail, resetsAt: resets)
        f.code = code
        return f
    }
    static func end(_ run: String, _ ago: Double, _ failure: TaskFailure? = nil, model: String? = nil) -> AccountLimit.End {
        .init(run: run, startedAt: at(-ago - 60), endedAt: at(-ago), succeeded: failure == nil, failure: failure, model: model)
    }
    static func weekly(_ reset: Date) -> TaskFailure { failure(.quota, "the account's quota is spent: You've hit your weekly limit", resets: reset) }
    static func limit(_ ends: [AccountLimit.End], model: String? = nil, released: Date? = nil) -> AccountLimit.Limit? {
        AccountLimit.limit(ends, model: model, releasedAt: released, now: now)
    }
    static let credits = failure(.quotaAction, "the account's quota is spent, and only credits or billing bring it back: Fable 5.2 requires usage credits.")

    static func hold(_ run: String = "run-1", account: String? = "account-1", reset: Date? = at(hour), estimated: Bool = false,
                     automatic: Bool = true, requested: Bool = false) -> LimitCard.Limit {
        LimitCard.of(.init(run: run, account: account, resetsAt: reset, estimated: estimated, automatic: automatic, requested: requested))
    }

    static let suite = TestSuite("Limits: what holds an account", [

        TestCase("E-L1: every one of the 78 real errors, as a run ends on it: held until its reset, or not held at all") { t in
            var held = 0, free = 0
            for row in RunErrorCorpus.rows {
                let when = RunErrorSuite.at(row.at)
                guard let failure = RunErrorSuite.run(RunErrorCorpus.stream(row), now: row.at).failure else { return t.fail(row.text) }
                let end = AccountLimit.End(run: "r", startedAt: when, endedAt: when, succeeded: false, failure: failure)
                let found = AccountLimit.limit([end], model: nil, now: when)
                if let reset = row.resets.map(RunErrorSuite.at) {
                    t.expectEqual(found?.resetsAt, min(reset, when.addingTimeInterval(day)), row.text)
                    t.expectEqual(found?.estimated, false, row.text)
                    t.expectNil(found?.model, "a window is the whole account's: \(row.text)")
                    held += row.count
                } else {
                    t.expectNil(found, row.text)
                    free += row.count
                }
            }
            t.expectEqual([held, free], [25, 53])
        },

        TestCase("E-L3: the same windows with no reset beside them come back: an hour, and said to be an estimate") { t in
            for words in ["You've hit your 5-hour limit", "You've hit your session limit", "You've hit your weekly limit", "5-hour limit reached", "Weekly limit reached ∙ try later"] {
                let failure = LimitRulesSuite.failure(.quotaAction, "the account's quota is spent, and only credits or billing bring it back: \(words)")
                t.expectEqual(AccountLimit.read(failure, observedAt: now), .resets(at(hour), estimated: true), words)
                let found = limit([end("r", 60, failure)])
                t.expectEqual(found?.resetsAt, at(hour - 60), words)
                t.expect(found.map(AccountLimit.words)?.contains("an estimate") == true, words)
            }
            for words in ["Fable 5.2 requires usage credits. /model to switch models.", "Your credit balance is too low", "You've hit your org's spend limit, weekly limit reached"] {
                t.expectEqual(AccountLimit.read(failure(.quotaAction, words), observedAt: now), .needsPerson, words)
            }
            t.expectEqual(AccountLimit.read(failure(.modelQuota, "You've reached your Fable limit."), observedAt: now), .needsPerson)
            t.expectEqual(AccountLimit.read(failure(.busy, "529 overloaded", category: .transient), observedAt: now), .nothing)
            t.expectEqual(AccountLimit.read(failure(nil, "out", resets: at(60)), observedAt: now), .resets(at(60), estimated: false), "another adapter's")
        },

        // theirs: server/src/services/native-runtime/native-provider-limit-cooldown.integration.test.ts › native provider limit cooldown › holds an agent until a dated weekly-limit reset instead of the one-hour default
        TestCase("holds an agent until a dated weekly-limit reset instead of the one-hour default") { t in
            let found = limit([end("r", 300, weekly(at(20 * hour)))])
            t.expectEqual(found, .init(resetsAt: at(20 * hour), estimated: false, run: "r", observedAt: at(-300)))
        },

        // theirs: server/src/services/native-runtime/native-provider-limit-cooldown.integration.test.ts › native provider limit cooldown › does not invent a reset for an account quota that needs billing action
        TestCase("does not invent a reset for an account quota that needs billing action") { t in
            t.expectNil(limit([end("old", 300, weekly(at(hour))), end("new", 10, credits)]))
            t.expect(limit([end("old", 10, weekly(at(hour))), end("new", 300, credits)]) != nil, "only a newer word is above it")
        },

        // theirs: server/src/services/native-runtime/native-provider-limit-cooldown.integration.test.ts › native provider limit cooldown › keeps the default cooldown for a rate limit without a reset
        TestCase("keeps the default cooldown for a rate limit without a reset: here, of a window (a bare 429 is a retry's)") { t in
            t.expectEqual(limit([end("r", 300, failure(.quotaAction, "You've hit your session limit"))])?.estimated, true)
            t.expectNil(limit([end("r", 300, failure(.busy, "API Error: 429 rate limited, try again later", category: .transient))]))
        },

        // theirs: server/src/services/native-runtime/native-provider-limit-cooldown.integration.test.ts › native provider limit cooldown › re-checks a dated reset days away within one day
        TestCase("re-checks a dated reset days away within one day") { t in
            t.expectEqual(limit([end("r", 300, weekly(at(3 * day)))])?.resetsAt, at(day))
        },

        // theirs: server/src/__tests__/antigravity-swarm-provider-limit.test.ts › quota-scoped provider limit holds for /swarm › lets ordinary work run after a swarm hit the CLI's quota
        // theirs: server/src/__tests__/antigravity-swarm-provider-limit.test.ts › quota-scoped provider limit holds for /swarm › holds the next swarm after a swarm hit the CLI's quota, in plain words
        // theirs: server/src/__tests__/antigravity-swarm-provider-limit.test.ts › quota-scoped provider limit holds for /swarm › does not hold a swarm for an ordinary-route limit, and old unscoped evidence still holds ordinary work
        TestCase("a model's own limit, dated, holds that model's work and no other; work of another model does not end it, work of its own does; the account's holds them all") { t in
            let opus = failure(.quota, "the account's quota is spent: You've hit your Opus weekly limit", resets: at(hour))
            let ends = [end("o", 300, opus, model: "opus")]
            t.expectNil(limit(ends, model: "sonnet")); t.expectNil(limit(ends), "a run of the account's own model, whichever that is, is not held by it")
            t.expectEqual(limit(ends, model: "opus")?.model, "opus")
            t.expect(limit(ends, model: "opus").map(AccountLimit.words)?.hasPrefix("opus's limit is spent") == true)
            t.expect(limit(ends + [end("s", 100, model: "sonnet")], model: "opus") != nil, "sonnet's work says nothing of opus")
            t.expectNil(limit(ends + [end("s", 100, model: "opus")], model: "opus"))
            // Theirs holds a swarm for no ordinary limit: a pool apart. A model here is in the account's window.
            t.expect(limit([end("a", 300, weekly(at(hour)), model: "sonnet")], model: "opus") != nil)
            t.expectNil(limit([end("a", 300, weekly(at(hour)), model: "sonnet"), end("s", 100, model: "sonnet")], model: "opus"), "the account was given work since")
        },

        TestCase("a success after it, a word that ends it, a reset gone by, a day of age: each ends it; a success before, a clock ahead, do not") { t in
            let spent = end("r", 300, weekly(at(hour)))
            t.expectNil(limit([spent, end("ok", 100)])); t.expect(limit([spent, end("ok", 400)]) != nil)
            t.expectNil(limit([spent], released: at(-100))); t.expect(limit([spent], released: at(-400)) != nil)
            t.expectNil(limit([end("r", 300, weekly(at(-1)))]), "gone by")
            t.expectNil(limit([.init(run: "r", startedAt: at(-day - 1), endedAt: at(-300), succeeded: false, failure: weekly(at(hour)))]), "older than a day")
            t.expectNil(limit([.init(run: "r", startedAt: at(-10), endedAt: at(60), succeeded: false, failure: weekly(at(hour)))]), "of a clock that went back")
            t.expectEqual(limit([end("a", 300, weekly(at(hour))), end("b", 200, weekly(at(2 * hour)))])?.resetsAt, at(2 * hour), "the later")
        },

        TestCase("E-L4: goes on at the reset, not before; and each of the reasons it does not, alone") { t in
            func facts(_ change: (inout LimitResume.Facts) -> Void = { _ in }) -> LimitResume.Facts {
                var f = LimitResume.Facts(resetsAt: now, observedAt: at(-hour))
                change(&f)
                return f
            }
            t.expectEqual(LimitResume.decide(facts(), now: now), .resume)
            t.expectEqual(LimitResume.decide(facts(), now: at(-1)), .wait(until: now))
            t.expectEqual(LimitResume.decide(facts { $0.resumes = 2 }, now: at(day)), .resume, "two before, and a day on the dot")
            t.expectEqual(LimitResume.decide(facts { $0.observedAt = at(-8 * day) }, now: now), .resume, "eight days on the dot")
            let reasons: [(LimitResume.Not, (inout LimitResume.Facts) -> Void)] = [
                (.sourceRunMismatch, { $0.endedOnLimit = false }), (.resetUnknown, { $0.resetsAt = nil }), (.resetUnknown, { $0.resetsAt = $0.observedAt }),
                (.taskChanged, { $0.taskStands = false }), (.nobodysWork, { $0.ownerStands = false }), (.budgetUsed, { $0.resumes = 3 }),
                (.stale, { $0.newerRun = true }), (.refused, { $0.refusal = "STOP is on" }), (.beyondWait, { $0.observedAt = at(-8 * day - 1) }),
            ]
            for (reason, change) in reasons { t.expectEqual(LimitResume.decide(facts(change), now: now), .no(reason), reason.rawValue) }
            t.expectEqual(LimitResume.decide(facts(), now: at(day + 1)), .no(.resetStale))
            t.expectEqual(Set(reasons.map(\.0)).union([.resetStale]), Set(LimitResume.Not.allCases), "every reason has its case")
            t.expectEqual(Set(LimitResume.Not.allCases.map(\.words)).count, LimitResume.Not.allCases.count)
        },

        TestCase("E-L3, E-L4: what the person reads promises only what happens") { t in
            let stamp = ISO8601DateFormatter().string(from: at(hour))
            t.expectEqual(LimitResume.nextAction(resetsAt: at(hour), estimated: false, automatic: true), "It resets at \(stamp). The work goes on by itself then; you may start it sooner")
            t.expect(!LimitResume.nextAction(resetsAt: at(hour), estimated: false, automatic: false).contains("by itself"))
            t.expect(LimitResume.nextAction(resetsAt: at(hour), estimated: true, automatic: false).contains("an estimate"))
            t.expect(!LimitResume.nextAction(resetsAt: nil, estimated: false, automatic: false).contains("by itself"))
        },

        // theirs: server/src/services/attention-provider-limits.test.ts › provider usage limits in the inbox › uses the same known account and reset across agents, keeping unverified or estimated windows separate
        TestCase(":10 uses the same known account and reset across agents, keeping unverified or estimated windows separate") { t in
            let episode = hold().episode
            t.expectEqual(hold("run-2").episode, episode)
            t.expect(hold("run-2", account: "account-2").episode != episode)
            t.expect(hold("run-2", estimated: true).episode != episode)
            t.expect(hold("run-2", account: nil).episode != episode)
            t.expect(hold("run-2", reset: at(6 * hour)).episode != episode, "another reset is another card")
            t.expectEqual(LimitCard.key("a", resetsAt: at(0.5)), LimitCard.key("a", resetsAt: at(-0.5)), "a window's reading and the provider's words, a second apart")
        },

        // theirs: server/src/services/attention-provider-limits.test.ts › provider usage limits in the inbox › labels a scheduled recheck independently of what the provider reported
        TestCase(":19 labels a scheduled recheck independently of what the provider reported") { t in
            let guess = hold(estimated: true)
            t.expectEqual(guess.grouping, .retryChain); t.expectNil(guess.resetsAt); t.expectEqual(guess.retryAt, at(hour)); t.expectEqual(guess.state, .scheduled)
            let unknown = hold(account: nil)
            t.expectEqual(unknown.grouping, .retryChain); t.expectEqual(unknown.resetsAt, at(hour)); t.expectEqual(unknown.state, .scheduled)
            t.expectEqual(hold().grouping, .accountWindow); t.expectEqual(hold().resetsAt, at(hour))
        },

        // theirs: server/src/services/attention-provider-limits.test.ts › provider usage limits in the inbox › keeps the dismissal stable across lead changes and isolates different recipients
        TestCase(":29 keeps the dismissal stable across lead changes (one person: no recipients to isolate)") { t in
            let first = hold("first"), manual = hold("second", automatic: false)
            t.expectEqual(LimitCard.leads([first]), [first.episode: "first"])
            t.expectEqual(LimitCard.leads([first, manual]), [first.episode: "second"], "the one that needs a hand leads")
            t.expectEqual(manual.episode, first.episode, "under the same key")
        },

        // theirs: server/src/services/attention-provider-limits.test.ts › provider usage limits in the inbox › keeps a queued retry waiting, and a known reset without an automatic retry actionable
        TestCase(":47 keeps a queued retry waiting, and a known reset without an automatic retry actionable") { t in
            t.expectEqual(hold(requested: true).state, .retryRequested)
            t.expectEqual(hold(automatic: false).state, .needsRetry); t.expectNil(hold(automatic: false).retryAt)
            t.expectEqual(hold().state, .scheduled)
        },

        TestCase("E-L5: a card's account is read from its key, whatever the account's name has in it") { t in
            for account in ["claude:default", "command:a/run", "claude:me@example.com"] { t.expectEqual(LimitCard.account(of: LimitCard.key(account, resetsAt: at(hour))), account) }
            t.expectNil(LimitCard.account(of: hold(estimated: true).episode)); t.expectNil(LimitCard.account(of: "executor:failed:x"))
        },

        TestCase("E-L5, D369: two readings of one reset that straddle a boundary are one card; a reset takes over a bare card; another reset is another") { t in
            let a = "claude:default"
            let first = LimitCard.key(a, resetsAt: at(140))
            t.expect(first != LimitCard.key(a, resetsAt: at(160)), "rounding alone splits them (the reviewer's 10:02:20 and 10:02:40)")
            t.expectEqual(LimitCard.resolve(a, resetsAt: at(160), open: [first]), first)
            t.expectEqual(LimitCard.resolve(a, resetsAt: at(140), open: [LimitCard.prefix + a]), LimitCard.prefix + a, "the bare one is taken over")
            t.expectEqual(LimitCard.resolve(a, resetsAt: nil, open: [first]), first, "a reading with no reset joins the card there is")
            t.expectEqual(LimitCard.resolve(a, resetsAt: at(6 * hour), open: [first]), LimitCard.key(a, resetsAt: at(6 * hour)))
            t.expectEqual(LimitCard.resolve(a, resetsAt: at(140), open: [LimitCard.key("claude:other", resetsAt: at(140))]), first, "another account's is not mine")
            t.expectEqual(LimitCard.resolve(a, resetsAt: nil, open: []), LimitCard.prefix + a)
        },
    ])
}
