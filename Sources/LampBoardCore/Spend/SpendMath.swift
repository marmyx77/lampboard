import Foundation

/// Two machines' figures as one: what is added, and what is missing of it kept.
public enum SpendMath {

    public static func sum(_ all: [CostTotals]) -> CostTotals {
        all.reduce(into: CostTotals()) { out, t in
            out.events += t.events; out.input += t.input; out.cacheWrite += t.cacheWrite; out.cacheRead += t.cacheRead; out.output += t.output
            out.owedMicroUsd += t.owedMicroUsd; out.includedMicroUsd += t.includedMicroUsd; out.unpriced += t.unpriced; out.unvalued += t.unvalued
            out.estimated += t.estimated; out.unknownBilling += t.unknownBilling; out.partial += t.partial; out.unseen += t.unseen
        }
    }

    /// The same keys on two machines are one line.
    public static func rows(_ all: [[CostReport.Row]]) -> [CostReport.Row] {
        var order: [String] = [], found: [String: CostReport.Row] = [:]
        for row in all.flatMap({ $0 }) {
            let key = row.key + "\u{0}" + (row.model ?? "")
            if let known = found[key] { found[key] = .init(key: row.key, model: row.model, totals: sum([known.totals, row.totals])) } else { order.append(key); found[key] = row }
        }
        return order.compactMap { found[$0] }.sorted { ($0.totals.tokens, $1.key) > ($1.totals.tokens, $0.key) }
    }

    public static func usage(_ all: [SpendUsage]) -> SpendUsage? {
        guard let first = all.first else { return nil }
        var out = first
        out.report.total = sum(all.map(\.report.total))
        out.report.rows = rows(all.map(\.report.rows))
        out.report.waitingRuns = all.reduce(0) { $0 + $1.report.waitingRuns }
        out.report.debts = all.reduce(0) { $0 + $1.report.debts }
        out.runs = all.reduce(0) { $0 + $1.runs }
        out.seconds = all.reduce(0) { $0 + $1.seconds }
        out.runsBy = all.reduce(into: [:]) { out, one in out.merge(one.runsBy) { $0 + $1 } }
        out.days = first.days.map { day in .init(day: day.day, tokens: all.reduce(0) { $0 + ($1.days.first { $0.day == day.day }?.tokens ?? 0) }) }
        out.tasks = all.flatMap(\.tasks).sorted { $0.cost.totals.tokens > $1.cost.totals.tokens }
        out.projects = Set(all.flatMap(\.projects)).sorted()
        out.at = all.map(\.at).min() ?? first.at
        return out
    }
}
