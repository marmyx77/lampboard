import Foundation
import LampBoardCore
import TestKit

/// Costs, pure: what a receipt is worth, what a run is charged from all its
/// receipts, what a report counts. The cases of Paperclip's are named.
enum CostSuite {

    static let anthropic = CostReceipt(complete: true, provider: "anthropic", biller: "anthropic", billing: .meteredApi, model: "claude-sonnet-5",
                                       tokens: TaskTokens(input: 12, cacheWrite: 22_450, cacheRead: 208_218, output: 2_450))
    static let openai = CostReceipt(complete: false, provider: "openai", biller: "openai", billing: .meteredApi, model: "gpt-6.1-sol",
                                    tokens: TaskTokens(input: 1000, cacheRead: 1000, output: 1000), cacheSaid: false)

    static func with(_ r: CostReceipt, _ change: (inout CostReceipt) -> Void) -> CostReceipt {
        var out = r
        change(&out)
        return out
    }

    static func date(_ s: String) -> Date { ISO8601DateFormatter().date(from: s)! }
    static let rome = TimeZone(identifier: "Europe/Rome")!
    static let utc = TimeZone(identifier: "UTC")!

    /// What is no card's to price, with the reason it stays as it was.
    static let unpriceable: [(String, (inout CostReceipt) -> Void)] = [
        ("not complete", { $0.complete = false }), ("unknown billing", { $0.billing = .unknown }), ("in a plan", { $0.billing = .subscriptionIncluded }),
        ("another provider", { $0.provider = "unknown" }), ("another biller", { $0.biller = "aws_bedrock" }),
        ("no such model", { $0.model = "claude-sonnet-latest" }), ("a property's name", { $0.model = "constructor" }), ("another", { $0.model = "__proto__" }),
        ("the session's counters", { $0.basis = .sessionCumulative }), ("no basis", { $0.basis = nil }),
        ("its own price", { $0.microUsd = 120_000 }), ("its own discounted price", { $0.billedMicroUsd = 120_000 }),
        ("another tier", { $0.serviceTier = "priority" }), ("a split", { $0.split = [.init(model: "other", tokens: TaskTokens(input: 1, output: 1), microUsd: 1)] }),
        ("no counters", { $0.tokens = nil }), ("the cache not said", { $0.cacheSaid = false }),
        ("a negative counter", { $0.tokens = TaskTokens(input: -1, cacheWrite: 2, output: 1) }),
    ]

    static func kept(_ id: String, _ seq: Int, _ usd: Double?, _ input: Int = 1, complete: Bool = true, source: String = "result", biller: String = "test",
                     billing: Engine.BillingType = .meteredApi) -> KeptReceipt {
        KeptReceipt(id: id, source: source, seq: seq, receipt: CostReceipt(complete: complete, provider: "test", biller: biller, billing: billing, model: "m",
                                                                          tokens: TaskTokens(input: input), microUsd: CostReceipt.micro(usd)))
    }

    static let suite = TestSuite("costs", [

        // MARK: server/src/services/anthropic-pricing.test.ts

        TestCase("anthropic-pricing :9 Opus 5.5's cache writes are at the one-hour upper rate") { t in
            let p = RateCard.priced(with(anthropic) { $0.model = "claude-opus-5-5" })
            t.expectEqual(p.microUsd, 270_292, "theirs 0.270291600 dollars")
            t.expectEqual(p.price?.version, "anthropic-standard-2026-10-12")
            t.expectEqual(p.price?.rates, [4_000_000, 200_000, 8_000_000, 20_000_000])
            t.expectEqual(p.state, .estimated)
        },
        TestCase("anthropic-pricing :15 whole counters are priced conservatively, and it says it is an estimate") { t in
            let p = RateCard.priced(anthropic)
            t.expectEqual(p.microUsd, 155_968, "theirs 0.155967600 dollars")
            t.expectEqual(p.state, .estimated)
            t.expectEqual(p.price?.source, .rateCard)
            t.expectEqual(p.price?.version, "anthropic-standard-2026-10-07")
            t.expectEqual(p.price?.rates, [2_000_000, 200_000, 4_000_000, 10_000_000])
            t.expect(p.price?.evidence.contains("one-hour upper rate") == true, "the rate it used")
            t.expectEqual(p.tokens, anthropic.tokens)
            t.expectEqual(anthropic.state, .unpriced)
        },
        TestCase("anthropic-pricing :24 a producer's lower-bound note stays in the price's evidence") { t in
            let p = RateCard.priced(with(anthropic) { $0.price = .init(source: .producer, evidence: "observed usage is a lower bound") })
            t.expectEqual(p.price?.source, .rateCard)
            t.expect(p.price?.evidence.hasSuffix("one-hour upper rate used; not an invoice; observed usage is a lower bound") == true, p.price?.evidence ?? "")
        },
        TestCase("anthropic-pricing :29 incomplete, incompatible or priced receipts come back as they were") { t in
            for (name, change) in unpriceable {
                let original = with(anthropic, change)
                t.expectEqual(RateCard.priced(original), original, name)
            }
            for tier in ["standard", "default"] { t.expectEqual(RateCard.priced(with(anthropic) { $0.serviceTier = tier }).microUsd, 155_968, tier) }
        },
        TestCase("a card rounds half up and refuses a product too large; each counter has its own rate") { t in
            func cost(_ tokens: TaskTokens) -> Int? { RateCard.listValue(model: "claude-sonnet-5", tokens: tokens)?.microUsd }
            t.expectEqual(cost(TaskTokens(input: 1_000_000)), 2_000_000)
            t.expectEqual(cost(TaskTokens(cacheWrite: 1_000_000)), 4_000_000)
            t.expectEqual(cost(TaskTokens(cacheRead: 1_000_000)), 200_000)
            t.expectEqual(cost(TaskTokens(output: 1_000_000)), 10_000_000)
            t.expectEqual(cost(TaskTokens(cacheRead: 2)), 0, "0.4")
            t.expectEqual(cost(TaskTokens(cacheRead: 3)), 1, "0.6")
            t.expectEqual(RateCard.listValue(model: "gpt-6-luna", tokens: TaskTokens(cacheRead: 50))?.microUsd, 1, "0.5 goes up")
            t.expectNil(cost(TaskTokens(output: Int.max / 1_000_000)))
            t.expectNil(cost(TaskTokens(cacheRead: 23, output: Int.max / 10_000_000)), "room for the product and not for its rounding")
            t.expectNil(RateCard.listValue(model: "claude-opus-5-5[1m]", tokens: TaskTokens(input: 1)), "no card is no price, never another model's")
        },

        // MARK: server/src/services/budget-live-usage.test.ts

        TestCase("budget-live-usage :17 :24 a partial receipt is projected, and stays partial and with no price") { t in
            t.expectEqual(LiveSpend.microUsd(openai), 12_100)
            t.expectEqual(openai.state, .unpriced)
            let partial = with(anthropic) { $0.complete = false }
            t.expectEqual(LiveSpend.microUsd(partial), 155_968)
            t.expectEqual([partial.complete, partial.microUsd == nil], [false, true])
        },
        TestCase("budget-live-usage :29 the provider's own figure before an estimate, even when incomplete") { t in
            t.expectEqual(LiveSpend.microUsd(with(openai) { $0.microUsd = 0 }), 0)
            t.expectEqual(LiveSpend.microUsd(with(openai) { $0.microUsd = 5_000_000; $0.billedMicroUsd = 123_457 }), 123_457)
            t.expectEqual(LiveSpend.microUsd(with(openai) { $0.model = "unsupported"; $0.microUsd = 50_000 }), 50_000)
        },
        TestCase("budget-live-usage :36 OpenAI's tiers and contexts") { t in
            t.expectEqual(LiveSpend.microUsd(with(openai) { $0.serviceTier = "priority"; $0.contextTier = "long" }), 38_400)
            t.expectNil(LiveSpend.microUsd(with(openai) { $0.serviceTier = "unrecognized" }))
            t.expectEqual(LiveSpend.microUsd(with(openai) { $0.serviceTier = "flex" }), 6_050)
            t.expectEqual(LiveSpend.microUsd(with(openai) { $0.contextTier = "long" }), 19_200)
            t.expectEqual(LiveSpend.microUsd(with(openai) { $0.serviceTier = "fast" }), 24_200)
            let whole = RateCard.priced(with(openai) { $0.complete = true })
            t.expectEqual(whole.price?.evidence, "https://developers.openai.com/api/docs/pricing; standard processing assumed; short per-request context assumed; cache writes not separately reported")
        },
        TestCase("budget-live-usage :42 :51 nothing is invented for what no card prices") { t in
            for (name, change) in unpriceable where !["its own price", "its own discounted price", "in a plan", "not complete", "another tier", "the cache not said"].contains(name) {
                t.expectNil(LiveSpend.microUsd(with(openai, change)), "openai: \(name)")
                t.expectNil(LiveSpend.microUsd(with(with(anthropic) { $0.complete = false }, change)), "anthropic: \(name)")
            }
            t.expectNil(LiveSpend.microUsd(with(anthropic) { $0.complete = false; $0.serviceTier = "priority" }))
            t.expectNil(LiveSpend.microUsd(with(anthropic) { $0.complete = false; $0.cacheSaid = false }))
        },
        TestCase("budget-live-usage :59 :63 what a plan includes is not billed; the session's dollars are not this run's") { t in
            t.expectEqual(LiveSpend.microUsd(with(openai) { $0.billing = .subscriptionIncluded; $0.microUsd = 10_000_000 }), 0)
            t.expectNil(LiveSpend.microUsd(with(openai) { $0.basis = .sessionCumulative; $0.microUsd = 10_000_000 }))
            t.expectEqual(LiveSpend.microUsd(with(openai) { $0.billing = .subscriptionOverage; $0.microUsd = 10 }), 10, "past the plan is owed")
        },
        TestCase("budget-live-usage :69 :76 attempts are priced one by one and added") { t in
            var live = LiveSpend()
            live.observe("rejected", with(openai) { $0.complete = true; $0.microUsd = 0; $0.tokens = TaskTokens() })
            t.expectEqual(live.microUsd, 0)
            live.observe("retry", openai)
            t.expectEqual(live.microUsd, 12_100)
            var two = LiveSpend()
            two.observe("openai", openai)
            two.observe("anthropic", with(anthropic) { $0.complete = false })
            t.expectEqual(two.microUsd, 168_068)
            t.expectEqual(two.tokens, 3000 + 233_130)
        },
        TestCase("budget-live-usage :82 :90 a checkpoint that says less takes nothing back; a whole one is the truth") { t in
            var live = LiveSpend()
            func say(_ name: String, _ usd: Int?, complete: Bool = false, tokens: Int = 10) {
                live.observe(name, with(openai) { $0.model = "unsupported"; $0.microUsd = usd; $0.complete = complete; $0.tokens = TaskTokens(input: tokens) })
            }
            say("first", 800_000, tokens: 90); say("first", nil, tokens: 40); say("second", 600_000)
            t.expectEqual(live.microUsd, 1_400_000)
            say("second", 400_000)
            t.expectEqual([live.microUsd, live.tokens], [1_400_000, 100])
            say("first", 500_000, complete: true, tokens: 70)
            t.expectEqual([live.microUsd, live.tokens], [1_100_000, 80])
        },
        TestCase("budget-live-usage :97 :103 :108 kept across a restart; unknown stays unknown beside what is known") { t in
            var live = LiveSpend()
            live.observe("default", with(openai) { $0.microUsd = 1_400_000 })
            guard let again = try? JSONDecoder().decode(LiveSpend.self, from: JSONEncoder().encode(live)) else { return t.fail("not kept") }
            live = again
            live.observe("default", with(openai) { $0.model = "unsupported" })
            t.expectEqual(live.microUsd, 1_400_000)
            live.observe("next", with(openai) { $0.microUsd = 300_000 })
            t.expectEqual(live.microUsd, 1_700_000)
            var unknown = LiveSpend()
            unknown.observe("a", with(openai) { $0.basis = .sessionCumulative; $0.microUsd = 100_000_000 })
            t.expectNil(unknown.microUsd)
            t.expectEqual(unknown.tokens, 0, "the session's counters are not this run's either")
            unknown.observe("b", with(openai) { $0.microUsd = 100_000 })
            t.expectEqual(unknown.microUsd, 100_000)
            unknown.observe("c", with(anthropic) { $0.complete = false; $0.billing = .subscriptionIncluded; $0.microUsd = 100_000_000 })
            t.expectEqual(unknown.microUsd, 100_000)
        },

        // MARK: server/src/__tests__/heartbeat-cost-accounting.test.ts

        TestCase("heartbeat-cost-accounting :8 :20 :29 :38 a price is what was said, zero too; tokens with none are unpriced") { t in
            for bad in [Double.nan, .infinity, -1, nil] { t.expectNil(CostReceipt.micro(bad), "\(bad as Any)") }
            func state(_ micro: Int?, _ tokens: TaskTokens) -> CostState { with(openai) { $0.microUsd = micro; $0.tokens = tokens }.state }
            t.expectEqual(state(nil, TaskTokens()), .unpriced)
            t.expectEqual(state(0, TaskTokens()), .reported)
            t.expectEqual(state(nil, TaskTokens(input: 2_732_577, cacheRead: 2_632_998, output: 32_644)), .unpriced)
            t.expectEqual(state(CostReceipt.micro(1.25), TaskTokens(input: 2_090, cacheRead: 300_000, output: 77_000)), .reported)
            t.expectEqual(CostReceipt.micro(1.25), 1_250_000)
        },
        TestCase("heartbeat-cost-accounting :47 :54 :61 :68 :82 the discounted figure before the list one") { t in
            func known(_ list: Double?, _ billed: Double?) -> Int? {
                with(openai) { $0.microUsd = CostReceipt.micro(list); $0.billedMicroUsd = CostReceipt.micro(billed) }.knownMicroUsd
            }
            t.expectEqual(known(1.25, 0.92), 920_000)
            t.expectEqual(known(1.25, nil), 1_250_000)
            t.expectNil(known(nil, .nan))
            t.expectEqual(known(nil, 0.42), 420_000)
            t.expectEqual(with(openai) { $0.billedMicroUsd = 420_000 }.state, .reported)
            t.expectEqual(known(3.1, 1.5), 1_500_000)
        },

        // MARK: the split per model

        TestCase("a run of several models divides into them, all or none") { t in
            var r = with(anthropic) { $0.model = "mixed"; $0.microUsd = 30; $0.tokens = TaskTokens(input: 30) }
            r.split = [.init(model: "a", tokens: TaskTokens(input: 10), microUsd: 10), .init(model: "b", tokens: TaskTokens(input: 20), microUsd: 20)]
            t.expectEqual(r.shares.map(\.model), ["a", "b"])
            t.expectEqual(r.shares.compactMap(\.microUsd), [10, 20])
            r.split[1].tokens.input = 19
            t.expectEqual(r.shares.map(\.model), ["mixed"], "parts that do not add up are not used")
            r.split[1].tokens.input = 20; r.split[1].model = "a"
            t.expectEqual(r.shares.map(\.model), ["mixed"], "one model twice")
            r.split = []
            t.expectEqual(r.shares.first?.microUsd, 30)
        },
        TestCase("the kept files of a run: billing, models, what is missing is unknown") { t in
            let whole = #"{"id":"t","tokens":{"input":30,"cacheWrite":1,"cacheRead":2,"output":3,"calls":4},"costUsd":0.5,"run":{"model":"mixed","usageComplete":true,"billing":{"provider":"anthropic","biller":"anthropic","kind":"subscription"},"receipts":[{"model":"a","tokens":{"input":10,"cacheWrite":1,"cacheRead":2,"output":3},"costUsd":0.2},{"model":"b","tokens":{"input":20},"costUsd":0.3}]}}"#
            func read(_ json: String, _ account: Engine.BillingType? = nil) -> CostReceipt? { RunReceiptReading.result(Data(json.utf8), account: account) }
            guard let r = read(whole) else { return t.fail("not read") }
            t.expectEqual([r.complete, r.billing == .subscriptionIncluded], [true, true])
            t.expectEqual(r.shares.map(\.model), ["a", "b"])
            t.expectEqual(r.shares.map(\.microUsd), [200_000, 300_000])
            t.expectEqual(r.tokens, TaskTokens(input: 30, cacheWrite: 1, cacheRead: 2, output: 3, calls: 4))
            t.expectEqual(read(whole.replacingOccurrences(of: #""kind":"subscription""#, with: #""kind":"api""#))?.billing, .meteredApi)
            t.expectEqual(read(whole.replacingOccurrences(of: #""kind":"subscription""#, with: #""kind":"metered_api""#))?.billing, .meteredApi)
            t.expectEqual(read(whole.replacingOccurrences(of: #""usageComplete":true"#, with: #""usageComplete":false"#))?.complete, false)
            let old = #"{"id":"t","tokens":{"input":30,"cacheWrite":0,"cacheRead":0,"output":0,"calls":1},"costUsd":null,"failure":null}"#
            t.expectEqual(read(old)?.billing, .unknown)
            t.expectEqual(read(old)?.model, "unknown")
            t.expectNil(read(old)?.microUsd)
            t.expectEqual(read(old)?.complete, true)
            t.expectEqual(read(old, .subscriptionIncluded)?.billing, .subscriptionIncluded, "what the person registered")
            t.expectEqual(read(whole, .meteredApi)?.billing, .subscriptionIncluded, "what the run said comes first")
            t.expectEqual(read(old.replacingOccurrences(of: #""failure":null"#, with: #""failure":{"category":"other","detail":"x"}"#))?.complete, false)
            t.expectNil(read(old.replacingOccurrences(of: #""input":30"#, with: #""input":"30""#)), "a counter that is no number is not zero")
            t.expectNil(read(old.replacingOccurrences(of: #""input":30"#, with: #""input":-1"#)))
            let seen = #"{"tokens":{"input":5,"cacheWrite":0,"cacheRead":0,"output":1,"calls":1},"session":"s","model":"a","costUsd":1,"complete":false,"at":"2026-11-29T10:00:00Z"}"#
            let c = RunReceiptReading.checkpoint(Data(seen.utf8), account: nil)
            t.expectEqual([c?.receipt.complete, c?.receipt.microUsd == nil, c?.session == "s", c?.seq == 1_795_946_400_000], [false, true, true, true])
        },

        // MARK: server/src/services/run-cost-accounting.test.ts

        TestCase("run-cost-accounting :281 :496 a lower bound until the whole comes; the whole replaces it, once") { t in
            let a = kept("c1", 5, nil, 10, complete: false, source: "checkpoint"), b = kept("c2", 4, nil, 30, complete: false, source: "checkpoint")
            t.expectEqual(RunAccount.read([a, b]).applied?.id, "c2", "what saw the most, whatever its clock says")
            t.expectEqual(RunAccount.read([b, a]).applied?.id, "c2")
            let whole = kept("r", 1, 0.02, 25)
            for order in [[a, b, whole], [whole, a, b], [a, whole, b]] {
                let read = RunAccount.read(order)
                t.expectEqual(read.applied?.id, "r")
                t.expectEqual(read.debts, [])
                t.expectEqual(Set(read.covered), ["c1", "c2"])
            }
            t.expectNil(RunAccount.read([]).applied)
        },
        TestCase("run-cost-accounting :526 :576 growth and a corrected price: the latest whole one, whatever the order") { t in
            let one = kept("1", 1, 1, 100), two = kept("2", 2, 1.2, 120), three = kept("3", 3, 1.3, 120), four = kept("4", 4, 1.5, 140)
            t.expectEqual(RunAccount.read([one, two, three]).applied?.id, "3")
            t.expectEqual(RunAccount.read([one, two, three, four]).applied?.id, "4")
            let late = RunAccount.read([one, four, three, two])
            t.expectEqual(late.applied?.id, "4")
            t.expectEqual(late.debts, [])
            t.expectEqual(Set(late.covered), ["1", "2", "3"])
        },
        TestCase("run-cost-accounting :597 :678 :698 another billing, another biller, another source: a debt, never a correction") { t in
            let one = kept("1", 1, 1, 100), other = kept("x", 2, 1.2, 120, biller: "another"), three = kept("3", 3, 1.4, 140)
            let read = RunAccount.read([one, other, three])
            t.expectEqual(read.applied?.id, "3")
            t.expectEqual(read.debts, ["x"])
            t.expectEqual(RunAccount.read([one, kept("y", 2, 0.02, 100, billing: .subscriptionIncluded)]).debts, ["y"])
            let foreign = RunAccount.read([one, kept("z", 1, 0.09, 90, source: "other"), kept("2", 2, 1.1, 101)])
            t.expectEqual(foreign.applied?.id, "2")
            t.expectEqual(foreign.debts, ["z"])
        },
        TestCase("run-cost-accounting :614 :632 :659 the same tokens at another price: the later number, and an older one late rewinds nothing") { t in
            let one = kept("1", 1, 0.01), two = kept("2", 2, 0.02), three = kept("3", 3, 0.03)
            t.expectEqual(RunAccount.read([one, kept("l", 2, 0.025)]).applied?.receipt.microUsd, 25_000)
            for order in [[one, three, two], [one, two, three]] {
                let read = RunAccount.read(order)
                t.expectEqual(read.applied?.id, "3")
                t.expectEqual(read.debts, [])
            }
            let less = RunAccount.read([kept("1", 1, 1, 100), kept("2", 2, 0.5, 60)])
            t.expectEqual(less.applied?.id, "1", "a later one that counts less is no growth")
            t.expectEqual(less.debts, ["2"])
            for counter in 0..<4 {
                func r(_ id: String, _ seq: Int, _ n: Int) -> KeptReceipt {
                    var k = kept(id, seq, 1)
                    k.receipt.tokens = TaskTokens(input: counter == 0 ? n : 9, cacheWrite: counter == 1 ? n : 9, cacheRead: counter == 2 ? n : 9, output: counter == 3 ? n : 9)
                    return k
                }
                t.expectEqual(RunAccount.read([r("1", 1, 5), r("2", 2, 4)]).debts, ["2"], "counter \(counter)")
            }
        },

        // MARK: ranges

        TestCase("costs-service :213 :224 :239 :244 ranges: ISO dates, all only when asked, a wrong one refused") { t in
            let now = date("2026-03-15T12:00:00Z")
            func parse(_ from: String? = nil, _ to: String? = nil, _ period: String? = nil) throws -> CostRange? { try CostRange.parse(from: from, to: to, period: period, zone: utc, now: now) }
            t.expectEqual(try? parse("2026-01-01T00:00:00.000Z", "2026-01-31T23:59:59.999Z"),
                          CostRange(from: date("2026-01-01T00:00:00Z"), to: Date(timeIntervalSince1970: date("2026-01-31T23:59:59Z").timeIntervalSince1970 + 0.999)))
            t.expectNil((try? parse()) ?? nil)
            t.expectEqual(try? parse(nil, nil, "all"), CostRange(allTime: true))
            for (from, to, period) in [("2026-09-02", "2026-09-01", nil), ("2026-02-30", nil, nil), ("", nil, nil), ("09/01/2026", nil, nil), ("2026-09-01", nil, "all"),
                                       (nil, nil, "unknown"), (nil, nil, "lifetime"), ("2026-13-01", nil, nil), ("2026-02-30T10:00:00Z", nil, nil), ("2025-02-29", nil, nil)] as [(String?, String?, String?)] {
                let read = Result { try parse(from, to, period) }
                t.expect({ if case .failure = read { return true }; return false }(), "\(from as Any) \(to as Any) \(period as Any)")
            }
            
            t.expectThrows(CostRange.Refusal(description: "invalid 'from' date: not-a-date")) { _ = try parse("not-a-date") }
            t.expectThrows(CostRange.Refusal(description: "invalid 'to' date: banana")) { _ = try parse(nil, "banana") }
            let day = (try? CostRange.parse(from: "2026-10-25", to: "2026-10-25", period: nil, zone: rome, now: now)) ?? nil
            t.expectEqual(day?.from, date("2026-10-24T22:00:00Z"))
            t.expectEqual(day?.to.map { $0.timeIntervalSince1970 }, date("2026-10-25T23:00:00Z").timeIntervalSince1970 - 0.001, "the day of 25 hours, whole")
            t.expectEqual(CostRange.resolved(nil, zone: rome, now: now), CostRange(from: date("2026-02-28T23:00:00Z"), to: now), "the person's month so far")
            t.expectEqual(CostRange.resolved(CostRange(), zone: utc, now: now).from, date("2026-03-01T00:00:00Z"))
            t.expectEqual(CostRange.resolved(CostRange(allTime: true), zone: utc, now: now), CostRange(allTime: true))
            t.expectEqual(CostRange.resolved(CostRange(to: now), zone: utc, now: now), CostRange(to: now))
        },
        TestCase("the person's week, over the change of the clock and over the year; their month") { t in
            func span(_ w: CostWindow, _ at: String, _ zone: TimeZone = rome) -> [String] {
                let s = w.span(at: date(at), zone: zone)
                let iso = ISO8601DateFormatter()
                return [iso.string(from: s.start), iso.string(from: s.end)]
            }
            t.expectEqual(span(.week, "2026-10-28T12:00:00Z"), ["2026-10-25T23:00:00Z", "2026-11-01T23:00:00Z"])
            t.expectEqual(span(.week, "2026-10-25T10:00:00Z"), ["2026-10-18T22:00:00Z", "2026-10-25T23:00:00Z"], "the clock goes back on its Sunday: 169 hours")
            t.expectEqual(span(.week, "2026-03-29T10:00:00Z"), ["2026-03-22T23:00:00Z", "2026-03-29T22:00:00Z"], "167 hours")
            t.expectEqual(span(.week, "2026-10-25T22:59:59Z")[0], "2026-10-18T22:00:00Z", "the last second")
            t.expectEqual(span(.week, "2026-10-25T23:00:00Z")[0], "2026-10-25T23:00:00Z", "the first")
            t.expectEqual(span(.week, "2027-01-01T12:00:00Z"), ["2026-12-27T23:00:00Z", "2027-01-03T23:00:00Z"])
            t.expectEqual(span(.week, "2026-10-26T03:00:00Z", TimeZone(identifier: "America/Los_Angeles")!)[0], "2026-10-19T07:00:00Z", "still their Sunday")
            t.expectEqual(span(.month, "2026-10-31T23:30:00Z"), ["2026-10-31T23:00:00Z", "2026-11-30T23:00:00Z"])
            let now = date("2026-11-29T12:00:00Z")
            t.expectEqual(CostWindow.fiveHours.span(at: now, zone: rome).start, now.addingTimeInterval(-18_000))
            t.expectEqual(CostWindow.day.span(at: now, zone: rome).start, now.addingTimeInterval(-86_400))
            t.expectEqual(CostWindow.sevenDays.span(at: now, zone: rome).start, now.addingTimeInterval(-604_800))
            for w in CostWindow.allCases { t.expect(w.span(at: now, zone: rome).end > now, "\(w): now is in it") }
            t.expectEqual(CostWindow.lifetime.span(at: now, zone: rome).start, Date(timeIntervalSince1970: 0))
            t.expectEqual(CostWindow.allCases.filter(\.rolls), [.fiveHours, .day, .sevenDays])
        },

        // MARK: words

        TestCase("a figure with something missing never reads as a price, and nothing is never zero") { t in
            var totals = CostTotals()
            t.expectEqual(totals.owedWords, "$0.00")
            totals.unpriced = 2
            t.expectEqual(totals.owedWords, "not known (2 with no price)")
            totals.owedMicroUsd = 1_370_000
            t.expectEqual(totals.owedWords, "at least $1.37 (2 with no price)")
            t.expect(!totals.isPriced, "not the whole")
            totals.unpriced = 0; totals.unknownBilling = 1
            t.expect(!totals.isPriced, "not the whole")
            t.expectEqual(Engine.BillingType.allCases.filter { !$0.isOwed }, [.subscriptionIncluded, .fixed])
        },
        TestCase("cost-data-quality :36 billing, model and price gaps; plan, credits and fees are none") { t in
            func reason(_ b: Engine.BillingType, _ s: CostState, _ model: String = "m") -> CostQuality.Reason? { CostQuality.reason(billing: b, state: s, model: model) }
            t.expectEqual(reason(.unknown, .reported), .unknownBilling)
            t.expectEqual(reason(.meteredApi, .unpriced, "unknown"), .missingModel)
            t.expectEqual(reason(.meteredApi, .unpriced, ""), .missingModel)
            t.expectEqual(reason(.meteredApi, .unpriced), .missingPrice)
            t.expectNil(reason(.subscriptionIncluded, .unpriced))
            t.expectNil(reason(.fixed, .unpriced))
            t.expectNil(reason(.credits, .reported))
            t.expectNil(reason(.meteredApi, .estimated))
            t.expectEqual(reason(.credits, .unpriced), .missingPrice)
        },
        TestCase("costs-service :598 an item's tree: every one below it once, a loop ends, a sister's is not in it") { t in
            let parents = ["b": "a", "c": "b", "d": "a", "x": "y", "a": "c"]
            t.expectEqual(ItemCost.subtree("b", parents: ["b": "a", "c": "b", "d": "a"]), ["b", "c"])
            t.expectEqual(ItemCost.subtree("a", parents: parents), ["a", "b", "c", "d"])
            t.expectEqual(ItemCost.subtree("alone", parents: parents), ["alone"])
        },
        TestCase("the system's own cost has its own kinds (T-K16)") { t in
            t.expectEqual(CostKind.allCases.filter(\.isSystem), [.lampmaster, .hello, .interview])
        },
    ])
}
