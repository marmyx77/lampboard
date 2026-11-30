import Foundation
import LampBoardCore
@testable import LampDKit
import TestKit

enum Verify4Pure {
    struct RNG { var s: UInt64
        init(_ s: UInt64) { self.s = s &* 0x9E37_79B9_7F4A_7C15 | 1 }
        mutating func next() -> UInt64 { s ^= s << 13; s ^= s >> 7; s ^= s << 17; return s }
        mutating func n(_ k: Int) -> Int { Int(next() % UInt64(k)) }
        mutating func pick<T>(_ a: [T]) -> T { a[n(a.count)] }
        mutating func yes(_ p: Int = 50) -> Bool { n(100) < p }
    }
    static let zones = ["UTC", "Europe/Rome", "America/New_York", "Australia/Lord_Howe", "Africa/Casablanca", "Asia/Beirut", "America/Santiago", "Africa/Cairo", "Pacific/Apia", "Asia/Kathmandu", "America/Asuncion", "Asia/Tehran"]

    // civil, from the offset alone
    static func day(_ t: Int, _ z: TimeZone) -> Int { Int((Double(t + z.secondsFromGMT(for: Date(timeIntervalSince1970: Double(t)))) / 86400).rounded(.down)) }
    /// the first second whose local day is >= d, looking from well before
    static func first(_ d: Int, _ z: TimeZone) -> Int {
        var lo = d * 86400 - 2 * 86400, hi = d * 86400 + 2 * 86400
        while lo + 1 < hi { let m = (lo + hi) / 2; if day(m, z) >= d { hi = m } else { lo = m } }
        return hi
    }
    static func civil(_ z0: Int) -> (Int, Int, Int) { // Hinnant
        let z = z0 + 719468, era = (z >= 0 ? z : z - 146096) / 146097, doe = z - era * 146097
        let yoe = (doe - doe / 1460 + doe / 36524 - doe / 146096) / 365, doy = doe - (365 * yoe + yoe / 4 - yoe / 100), mp = (5 * doy + 2) / 153
        let m = mp < 10 ? mp + 3 : mp - 9
        return (yoe + era * 400 + (m <= 2 ? 1 : 0), m, doy - (153 * mp + 2) / 5 + 1)
    }
    static func days(_ y0: Int, _ m: Int, _ d: Int) -> Int {
        let y = m <= 2 ? y0 - 1 : y0, era = (y >= 0 ? y : y - 399) / 400, yoe = y - era * 400, doy = (153 * (m > 2 ? m - 3 : m + 9) + 2) / 5 + d - 1
        return era * 146097 + yoe * 365 + yoe / 4 - yoe / 100 + doy - 719468
    }

    static func tok(_ r: inout RNG, _ max: Int = 50) -> TaskTokens { TaskTokens(input: r.n(max), cacheWrite: r.n(max), cacheRead: r.n(max), output: r.n(max)) }

    static let suite = TestSuite("VERIFY4 pure", [
        TestCase("P1 the person's week and month, 1200 instants in twelve zones, DST both ways") { t in
            var r = RNG(11); var bad = 0
            for k in 0..<1200 {
                let z = TimeZone(identifier: zones[k % zones.count])!
                // half of them near a change of the offset
                var at = 1_577_836_800 + r.n(11 * 365 * 86400)
                if k % 2 == 0, let next = z.nextDaylightSavingTimeTransition(after: Date(timeIntervalSince1970: Double(at))) { at = Int(next.timeIntervalSince1970) + r.n(8 * 86400) - 4 * 86400 }
                let d = day(at, z)
                let dow = ((d + 3) % 7 + 7) % 7 // Monday 0 (1970-01-01 a Thursday)
                let w = CostWindow.week.span(at: Date(timeIntervalSince1970: Double(at)), zone: z)
                let ws = first(d - dow, z), we = first(d - dow + 7, z)
                let (y, m, _) = civil(d)
                let mo = CostWindow.month.span(at: Date(timeIntervalSince1970: Double(at)), zone: z)
                let ms = first(days(y, m, 1), z), me = first(m == 12 ? days(y + 1, 1, 1) : days(y, m + 1, 1), z)
                if Int(w.start.timeIntervalSince1970) != ws || Int(w.end.timeIntervalSince1970) != we { bad += 1; if bad < 6 { print("P1 week", z.identifier, at, Int(w.start.timeIntervalSince1970) - ws, Int(w.end.timeIntervalSince1970) - we) } }
                if Int(mo.start.timeIntervalSince1970) != ms || Int(mo.end.timeIntervalSince1970) != me { bad += 1; if bad < 6 { print("P1 month", z.identifier, at, Int(mo.start.timeIntervalSince1970) - ms, Int(mo.end.timeIntervalSince1970) - me) } }
            }
            t.expectEqual(bad, 0)
        },
        TestCase("P2 a day given as a date, 600 in twelve zones; wrong ones refused") { t in
            var r = RNG(5); var bad = 0
            for k in 0..<600 {
                let z = TimeZone(identifier: zones[k % zones.count])!
                let y = 2020 + r.n(10), m = r.n(14), d = r.n(33)
                let text = String(format: "%04d-%02d-%02d", y, m, d)
                let leap = (y % 4 == 0 && y % 100 != 0) || y % 400 == 0
                let real = m >= 1 && m <= 12 && d >= 1 && d <= [31, leap ? 29 : 28, 31, 30, 31, 30, 31, 31, 30, 31, 30, 31][max(0, min(11, m - 1))]
                let got = try? CostRange.parse(from: text, to: text, zone: z, now: Date())
                let want = real ? (first(days(y, m, d), z), first(days(y, m, d) + 1, z)) : nil
                let has = got.flatMap { $0 }.map { (Int($0.from!.timeIntervalSince1970.rounded()), Int(($0.to!.timeIntervalSince1970 + 0.001).rounded())) }
                if has?.0 != want?.0 || has?.1 != want?.1 { bad += 1; if bad < 6 { print("P2", z.identifier, text, has as Any, want as Any) } }
            }
            t.expectEqual(bad, 0)
        },
        TestCase("P3 receipts: any order after the first whole one charges the same; 3000 lists against the rule") { t in
            var r = RNG(77); var order = 0, rule = 0, lost = 0
            for _ in 0..<3000 {
                var list: [KeptReceipt] = []
                for i in 0..<(1 + r.n(6)) {
                    let complete = r.yes(60)
                    let source = r.pick(["result", "result", "result", "checkpoint", "transcript"])
                    let billing: Engine.BillingType = r.yes(85) ? .meteredApi : .subscriptionIncluded
                    list.append(KeptReceipt(id: "r\(i)", source: source, seq: r.n(6), receipt: CostReceipt(complete: complete, billing: billing, model: "m", tokens: tok(&r, 4), microUsd: r.n(5))))
                }
                var seen: Set<String> = []; list = list.filter { seen.insert("\($0.source)\($0.seq)").inserted }
                let got = RunAccount.read(list)
                // the rule, by hand
                func ge(_ a: TaskTokens, _ b: TaskTokens) -> Bool { b.input >= a.input && b.cacheWrite >= a.cacheWrite && b.cacheRead >= a.cacheRead && b.output >= a.output }
                var want: String?
                if let f = list.firstIndex(where: { $0.receipt.complete }) {
                    var cur = list[f]
                    for next in list.filter({ $0.receipt.complete && $0.source == cur.source && $0.receipt.billing == cur.receipt.billing && $0.seq > list[f].seq }).sorted(by: { $0.seq < $1.seq }) where ge(cur.receipt.tokens!, next.receipt.tokens!) { cur = next }
                    want = cur.id
                } else {
                    var best = list[0]; for x in list.dropFirst() where x.receipt.tokens!.total >= best.receipt.tokens!.total { best = x }; want = best.id
                }
                if got.applied?.id != want { rule += 1; if rule < 4 { print("P3 rule", list.map { "\($0.id) \($0.source) \($0.seq) \($0.receipt.complete) \($0.receipt.billing) \($0.receipt.tokens!)" }, got.applied?.id ?? "-", want ?? "-") } }
                // every receipt is applied, covered or a debt
                let all = Set(got.covered + got.debts + [got.applied!.id])
                if all != Set(list.map(\.id)) || got.covered.contains(where: got.debts.contains) { lost += 1; if lost < 3 { print("P3 lost", list.map(\.id), got.covered, got.debts, got.applied!.id) } }
                if let f = list.firstIndex(where: { $0.receipt.complete }) {
                    var tail = Array(list[(f + 1)...]); for i in tail.indices.reversed() where i > 0 { tail.swapAt(i, r.n(i + 1)) }
                    let again = RunAccount.read(Array(list[...f]) + tail)
                    if again.applied?.id != got.applied?.id || Set(again.debts) != Set(got.debts) { order += 1; if order < 4 { print("P3 order", list.map { "\($0.id) \($0.source) \($0.seq) \($0.receipt.complete)" }) } }
                }
            }
            t.expectEqual([order, rule, lost], [0, 0, 0])
        },
        TestCase("P3b a partial that saw MORE than the first whole one: known spending is not lowered, or it is said") { t in
            let list = [KeptReceipt(id: "live", source: "live", seq: 1, receipt: CostReceipt(complete: false, model: "m", tokens: TaskTokens(input: 500))),
                        KeptReceipt(id: "res", source: "result", seq: 1, receipt: CostReceipt(complete: true, model: "m", tokens: TaskTokens(input: 100), microUsd: 1))]
            let got = RunAccount.read(list)
            print("P3b", got.applied!.id, got.covered, got.debts)
            t.expect(got.applied?.id == "live" || got.debts.contains("live"), "500 seen live, 100 said at the end: 400 vanish in silence")
        },
        TestCase("P4 live spending: 2000 random checkpoints against the rule") { t in
            var r = RNG(3); var bad = 0
            for _ in 0..<500 {
                var live = LiveSpend(); var money: [String: Int] = [:], toks: [String: Int] = [:]
                for _ in 0..<(1 + r.n(8)) {
                    let a = r.pick(["1", "2", "3"]), complete = r.yes(20), priced = r.yes(60)
                    let x = TaskTokens(input: r.n(1000), cacheWrite: r.n(1000), cacheRead: r.n(1000), output: r.n(1000)), m = r.n(1000)
                    let plan = r.yes(15)
                    live.observe(a, CostReceipt(complete: complete, billing: plan ? .subscriptionIncluded : .meteredApi, model: "nobody", tokens: x, microUsd: priced ? m : nil))
                    let said: Int? = plan ? 0 : priced ? m : nil
                    if let said { money[a] = complete ? said : max(money[a] ?? -1, said) }
                    toks[a] = complete ? x.total : max(toks[a] ?? 0, x.total)
                }
                if live.microUsd != (money.isEmpty ? nil : money.values.reduce(0, +)) || live.tokens != toks.values.reduce(0, +) { bad += 1 }
            }
            t.expectEqual(bad, 0)
        },
        TestCase("P5 a card's price, 1500 against a fraction") { t in
            var r = RNG(9); var bad = 0
            for _ in 0..<1500 {
                let card = r.pick(RateCard.anthropic + RateCard.openai)
                let x = TaskTokens(input: r.n(r.pick([10, 1_000_000_000])), cacheWrite: r.n(r.pick([10, 10_000_000])), cacheRead: r.n(r.pick([10, 100_000_000])), output: r.n(r.pick([10, 10_000_000])))
                var sum = Decimal(x.input) * Decimal(card.input) + Decimal(x.cacheRead) * Decimal(card.cacheRead)
                sum += Decimal(x.cacheWrite) * Decimal(card.cacheWrite) + Decimal(x.output) * Decimal(card.output)
                var q = sum / Decimal(1_000_000), out = Decimal(); NSDecimalRound(&out, &q, 0, .plain)
                if RateCard.listValue(model: card.model, tokens: x).map({ Decimal($0.microUsd) }) != out { bad += 1 }
            }
            t.expectEqual(bad, 0)
            print("P5 cards", RateCard.anthropic.map(\.model))
        },
        TestCase("P6 a cap's verdicts, 4000 against the rule") { t in
            var r = RNG(21); var bad = 0
            for _ in 0..<4000 {
                let metric = r.pick(BudgetPolicy.Metric.allCases)
                let amount = r.n(120), p = BudgetPolicy(id: "x", scope: metric == .percent ? .account("a") : .machine, metric: metric, window: .fiveHours, zone: "UTC", amount: amount, warnPercent: 1 + r.n(100),
                                                     hardStop: r.yes(80), notify: r.yes(80), unpriced: r.yes() ? .block : .allow, isActive: r.yes(90), closed: r.yes(10))
                let l = r.n(130), live = r.n(20), held = live + r.n(20), reserve = r.yes() ? 0 : r.n(30), adm = r.yes(30)
                let o = BudgetObserved(ledger: l, live: live, held: held, unpriced: r.yes(20) ? 1 : 0, known: r.yes(90), windowStart: Date(), windowEnd: Date())
                let on = p.isActive && !p.closed && amount > 0 && o.known
                let blocks = (metric == .owed || metric == .worth) && p.unpriced == .block && o.unpriced > 0
                let reached = on && p.hardStop && (l + live >= amount || blocks)
                // the first whole unit past the percent: smallest n with n*100 >= amount*percent
                var mark = 0; while mark * 100 < amount * p.warnPercent { mark += 1 }
                let warns = on && p.notify && l + live >= mark && !reached && (!p.hardStop || l + live < amount)
                let room = amount - l - held
                let refused = on && p.hardStop && (reached || (!adm && metric != .percent && (reserve > 0 ? reserve > room : room <= 0)))
                if p.reached(o) != reached || p.warns(o) != warns || (p.refusal(o, reserve: reserve, admitted: adm) != nil) != refused { bad += 1; if bad < 4 { print("P6", p, o, reserve, adm) } }
                if amount > 0, metric != .percent, p.suggested(o) <= max(amount, o.total) { bad += 1 }
                if metric == .percent, o.total >= 100 { } else if metric == .percent, p.suggested(o) <= o.total { bad += 1 }
            }
            t.expectEqual(bad, 0)
        },
        TestCase("P7 shares sum to the whole: tokens and dollars, 500") { t in
            var r = RNG(31); var tokens = 0, money = 0
            for _ in 0..<500 {
                let parts = (0..<(1 + r.n(4))).map { i in CostReceipt.Share(model: "m\(i)", tokens: tok(&r), microUsd: r.yes(80) ? r.n(1000) : nil) }
                let sum = parts.reduce(into: TaskTokens()) { $0.input += $1.tokens.input; $0.cacheWrite += $1.tokens.cacheWrite; $0.cacheRead += $1.tokens.cacheRead; $0.output += $1.tokens.output }
                let whole = r.n(2000)
                let c = CostReceipt(complete: true, model: "mixed", tokens: r.yes(70) ? sum : tok(&r), microUsd: whole, split: parts)
                if c.shares.reduce(0, { $0 + $1.tokens.total }) != c.tokens!.total { tokens += 1 }
                if c.shares.reduce(0, { $0 + ($1.microUsd ?? 0) }) != whole { money += 1 }
            }
            print("P7", tokens, money)
            t.expectEqual(tokens, 0); t.expectEqual(money, 0, "the provider's total is not the sum of what is charged")
        },
        TestCase("P8 an amount as written, 800") { t in
            var r = RNG(8); var bad = 0
            let letters = Array("0123456789.-+e, $١")
            for _ in 0..<800 {
                let s = String((0..<(1 + r.n(6))).map { _ in r.pick(letters) })
                let ok = s.range(of: #"^[0-9]{1,9}(\.[0-9]{1,6})?$"#, options: .regularExpression) != nil
                let got = BudgetCommand.amount(s, .owed)
                let want = ok ? NSDecimalNumber(decimal: Decimal(string: s, locale: Locale(identifier: "en_US_POSIX"))! * 1_000_000).intValue : nil
                if got != want { bad += 1; print("P8 $", s, got as Any, want as Any) }
                let g = BudgetCommand.amount(s, .tokens), w = s.range(of: #"^[0-9]+$"#, options: .regularExpression) != nil ? Int(s) : nil
                if g != w { bad += 1; print("P8 tokens", s, g as Any, w as Any) }
            }
            t.expectEqual(bad, 0)
        },
        TestCase("P9 messages: 400 transcripts, duplicated, shuffled in pieces, against the largest of each counter of each id") { t in
            var r = RNG(41); var bad = 0, meterBad = 0
            for _ in 0..<400 {
                var want: [String: [Int]] = [:]; var lines: [String] = []; var meter = LiveMeter()
                for _ in 0..<(1 + r.n(25)) {
                    let id = "m\(r.n(6))", u = [r.n(40), r.n(40), r.n(40), r.n(40)]
                    let l = CostLedgerSuite.line(id, at: BudgetBookSuite.t0, input: u[0], write: u[1], read: u[2], output: u[3], model: "claude-x")
                    lines.append(l); _ = meter.feed(l)
                    want[id] = zip(want[id] ?? [0, 0, 0, 0], u).map(max)
                }
                let got = TranscriptCosts.messages(Data((lines.joined(separator: "\n") + "\n").utf8), session: "s")
                let flat = Dictionary(uniqueKeysWithValues: got.map { ($0.id, [$0.tokens.input, $0.tokens.cacheWrite, $0.tokens.cacheRead, $0.tokens.output]) })
                if flat != want { bad += 1 }
                if meter.tokens.total != want.values.flatMap({ $0 }).reduce(0, +) { meterBad += 1 }
            }
            t.expectEqual([bad, meterBad], [0, 0])
        },
        TestCase("P10 a plan's actions, 500 walks: one open at most, opened once a window, never with nothing reached") { t in
            var r = RNG(91); var bad = 0
            for _ in 0..<500 {
                let window = r.pick([CostWindow.week, .month, .lifetime])
                var p = BudgetPolicy(id: "x", scope: .machine, metric: .tokens, window: window, zone: "UTC", amount: 100)
                var now = BudgetBookSuite.t0, spent = 0, span = window.span(at: now, zone: p.timeZone), list: [BudgetIncident] = [], n = 0
                var asked: Set<String> = []
                for _ in 0..<30 {
                    switch r.n(7) {
                    case 0, 1, 2: spent += r.n(50)
                    case 3: now = now.addingTimeInterval(Double(r.n(10 * 86400))); let s = window.span(at: now, zone: p.timeZone); if s.start != span.start { span = s; spent = 0 }
                    case 4: p.amount = max(1, spent + r.n(60) - 20)
                    case 5: if let i = list.lastIndex(where: { $0.state == .open && $0.threshold == .hard }) { list[i].state = .dismissed }
                    default: spent = max(0, spent - r.n(30))
                    }
                    let o = BudgetObserved(ledger: spent, windowStart: span.start, windowEnd: span.end)
                    for pass in 0..<2 {
                        let acts = BudgetIncident.plan(p, o, incidents: list, now: now)
                        if pass == 1, !acts.isEmpty { bad += 1; print("P10 twice is not as once", acts) }
                        for a in acts {
                            switch a {
                            case .resolve(let id): if let i = list.firstIndex(where: { $0.id == id }) { list[i].state = .resolved }
                            case .open(let th):
                                n += 1
                                list.append(BudgetIncident(id: "i\(n)", policy: "x", threshold: th, state: .open, amountLimit: p.amount, observed: spent, windowStart: span.start, windowEnd: span.end))
                                if th == .soft, !asked.insert("\(span.start) \(p.amount)").inserted { bad += 1; print("P10 warned twice") }
                            }
                        }
                    }
                    let hard = list.filter { $0.state == .open && $0.threshold == .hard }, soft = list.filter { $0.state == .open && $0.threshold == .soft }
                    let reached = spent >= p.amount
                    let kept = list.contains { $0.state == .dismissed && $0.threshold == .hard && $0.windowStart == span.start && $0.amountLimit == p.amount }
                    if hard.count > 1 || soft.count > 1 { bad += 1 }
                    if hard.isEmpty == false, !reached { bad += 1; print("P10 open and not reached") }
                    if reached, hard.isEmpty, !kept { bad += 1; print("P10 reached and nothing asks") }
                    if reached, !soft.isEmpty { bad += 1; print("P10 warning beside the stop") }
                }
            }
            t.expectEqual(bad, 0)
        },
        TestCase("P11 the ledger: 300 runs, their receipts late, twice, rewritten, settled at random: the sum is the rule's") { t in
            var r = RNG(123)
            BudgetBookSuite.with(t) { b in
                var want = 0, micro = 0; var bad = 0
                for k in 0..<300 {
                    let id = "r\(k)"
                    try CostLedgerSuite.seed(b.store, id, role: "role\(k % 5)")
                    let final = 10 + r.n(1000), cost = r.n(1000), complete = r.yes(80)
                    var steps: [() throws -> Void] = []
                    let part = r.n(final)
                    let models = r.yes() ? [("a", final, Double(cost) / 1e6)] : [("a", final / 2, Double(cost / 2) / 1e6), ("b", final - final / 2, Double(cost - cost / 2) / 1e6)]
                    steps.append { try CostLedgerSuite.checkpoint(b.p, id, tokens: part) }
                    if complete { steps.append { try CostLedgerSuite.result(b.p, id, models: models) } }
                    for _ in 0..<(1 + r.n(5)) { steps.insert({ _ = try RunCosts(paths: b.p).settle(run: id + "#1", store: b.store) }, at: r.n(steps.count + 1)) }
                    for s in steps { try s() }
                    _ = try RunCosts(paths: b.p).settle(run: id + "#1", store: b.store)
                    _ = try RunCosts(paths: b.p).settle(run: id + "#1", store: b.store)
                    let w = complete ? final : part, got = try CostLedgerSuite.total(b.store, .init(run: id + "#1"))
                    if got.tokens != w { bad += 1; if bad < 5 { print("P11", id, got.tokens, w, complete, try CostLedgerSuite.standing(b.store, id + "#1") ?? "-") } }
                    want += w; if complete { micro += models.reduce(0) { $0 + Int(($1.2 * 1e6).rounded()) } }
                }
                let all = try CostLedgerSuite.total(b.store)
                t.expectEqual(bad, 0); t.expectEqual(all.tokens, want); t.expectEqual(all.owedMicroUsd, micro)
                let by = try CostLedgerSuite.report(b.store, .role).values.reduce(0) { $0 + $1.tokens }, bm = try CostLedgerSuite.report(b.store, .model).values.reduce(0) { $0 + $1.tokens }
                t.expectEqual([by, bm], [want, want])
            }
        },
        TestCase("P12 admission: 400 random starts, ends and charges: what is in the ledger and held never passes the cap by a start") { t in
            var r = RNG(55)
            BudgetBookSuite.with(t) { b in
                try b.cap(role2, 1000, .tokens, .lifetime); try b.cap(.project("shop"), 1500, .tokens, .lifetime)
                var held: [String: Int] = [:], ledger = 0, bad = 0, admitted = 0
                for k in 0..<400 {
                    if r.yes(60) {
                        let want = 1 + r.n(200), id = "t\(k)"
                        let free = 1000 - ledger - held.values.reduce(0, +)
                        try b.run(id, .launching)
                        let block = try b.write { try $0.admit(BudgetBookSuite.ceo, run: id + "#1", budget: want) }
                        if block == nil { held[id] = want; admitted += 1 }
                        if (block == nil) != (want <= free && ledger < 1000) { bad += 1; print("P12", want, free, block?.reason ?? "admitted") }
                    } else if let id = held.keys.sorted().first {
                        let spend = min(held[id]!, r.n(60)); held[id] = nil; ledger += spend
                        try b.end(id, .succeeded)
                        try b.store.write { tx in
                            let c = CostReceipt(complete: true, billing: .meteredApi, model: "m", tokens: TaskTokens(input: spend), microUsd: 0)
                            let s = CostLedger.Scope(run: id + "#1", project: "shop", role: "ceo", account: "claude:default", source: "run")
                            _ = try CostLedger(tx: tx).charge(c, scope: s, prefix: "run:\(id)#1", occurredAt: b.clock.now)
                        }
                    }
                }
                print("P12 admitted", admitted, "ledger", ledger)
                t.expectEqual(bad, 0)
            }
        },
        TestCase("P13 fifty processes ask at once: what is admitted is within the cap") { t in
            BudgetBookSuite.with(t) { b in
                try b.cap(role2, 100, .tokens, .lifetime)
                for k in 0..<50 { try b.run("c\(k)", .launching) }
                let group = DispatchGroup(); let lock = NSLock(); nonisolated(unsafe) var said: [String] = []
                for k in 0..<50 {
                    DispatchQueue.global().async(group: group) {
                        let out = StoreChild.finish(StoreChild.spawn(["budget-admit", b.p.home, "c\(k)#1", "7"])).said
                        lock.lock(); said.append(out.joined(separator: " ")); lock.unlock()
                    }
                }
                group.wait()
                let yes = said.filter { $0.contains("admitted") }.count
                print("P13 admitted", yes, "refused", said.filter { $0.contains("refused") }.count, "other", said.filter { !$0.contains("admitted") && !$0.contains("refused") }.prefix(2))
                t.expectEqual(yes, 14)
            }
        },
        TestCase("P14 fifty processes with no budget of their own and no reservation") { t in
            BudgetBookSuite.with(t) { b in
                try b.cap(role2, 100, .tokens, .lifetime)
                var yes = 0
                for k in 0..<50 { try b.run("c\(k)", .launching); if try b.write({ try $0.admit(BudgetBookSuite.ceo, run: "c\(k)#1", budget: nil) }) == nil { yes += 1 } }
                print("P14 admitted with nothing held", yes)
                t.expect(yes < 50, "50 runs admitted into 100 tokens: nothing is held for them")
            }
        },
    ])
    static let role2 = BudgetScope.role("shop", "ceo")
    static func child(_ args: [String]) -> (String, Int32) {
        let p = Process(), out = Pipe()
        p.executableURL = URL(fileURLWithPath: CommandLine.arguments[0]); p.arguments = ["--store-child"] + args
        p.standardOutput = out; p.standardError = out
        guard (try? p.run()) != nil else { return ("not run", -1) }
        let d = out.fileHandleForReading.readDataToEndOfFile(); p.waitUntilExit()
        return (String(decoding: d, as: UTF8.self), p.terminationStatus)
    }
}
