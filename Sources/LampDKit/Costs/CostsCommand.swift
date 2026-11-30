import Foundation
import LampBoardCore

/// `lampd costs`: what was spent, said with what is missing of it.
public enum CostsCommand {

    public struct Output: Equatable, Sendable {
        public var text: String
        public var code: Int32
        public init(_ text: String, code: Int32 = 0) { self.text = text; self.code = code }
    }

    /// One look at everything the ledger is fed by: the runs that ended, the
    /// conversations of the teams. Called by the round; a person's «count again» too.
    @discardableResult
    public static func round(paths: LampDPaths, teams: TeamsConfig, now: Date, within: TimeInterval = 10) -> [String] {
        guard Store.exists(paths) else { return [] }
        var problems: [String] = []
        do { try TranscriptCosts(paths: paths).scan(teams: teams, now: now, within: within) } catch { problems.append("transcripts not counted: \(error)") }
        do { try RunCosts(paths: paths).settleAll() } catch { problems.append("runs not settled: \(error)") }
        return problems
    }

    public static func run(_ options: [String: String], flags: Set<String>, paths: LampDPaths, zone: TimeZone, now: Date) -> Output {
        do {
            guard Store.exists(paths) else { return Output("nothing has been counted on this machine yet") }
            let store = try Store.open(paths)
            if flags.contains("count-again") {
                let problems = round(paths: paths, teams: TeamsConfig.load(paths.teamsFile), now: now, within: .infinity)
                guard problems.isEmpty else { return Output(problems.joined(separator: "\n"), code: 1) }
            }
            let asked = try CostRange.parse(from: options["from"], to: options["to"], period: options["period"], zone: zone, now: now)
            let range = CostRange.resolved(asked, zone: zone, now: now)
            var by: CostGrouping?
            if let word = options["by"] {
                guard let found = CostGrouping(rawValue: word) else {
                    return Output("--by takes " + CostGrouping.allCases.map(\.rawValue).joined(separator: ", "), code: 2)
                }
                by = found
            }
            let filter = CostReports.Filter(project: options["project"], role: options["role"], account: options["account"],
                                            run: options["run"])
            if flags.contains("gaps") {
                let quality = try store.read { try CostReports($0).quality(range, filter, now: now) }
                return Output(flags.contains("json") ? json(quality) : lines(quality).joined(separator: "\n"))
            }
            if let item = options["item"] {
                let state = RegistroStore(paths: paths).state()
                // An item that is not there has no figure, not a zero.
                let ran = try store.read { try !$0.query("SELECT 1 FROM executions WHERE item = ? LIMIT 1", [.text(item)]).isEmpty }
                guard state[item] != nil || ran else {
                    return Output("no such item: \(item)", code: 2)
                }
                let parents = state.all.reduce(into: [String: String]()) { $0[$1.item.id] = $1.joinedTo }
                let cost = try store.read { try CostReports($0).item(item, parents: parents, now: now) }
                return Output(flags.contains("json") ? json(cost) : lines(cost, item: item).joined(separator: "\n"))
            }
            let report = try store.read { try CostReports($0).report(range, by: by, filter, zone: zone) }
            return Output(flags.contains("json") ? json(report) : lines(report).joined(separator: "\n"))
        } catch let refusal as CostRange.Refusal {
            return Output(refusal.description, code: 2)
        } catch {
            return Output("\(error)", code: 1)
        }
    }

    static func json<T: Encodable>(_ value: T) -> String {
        let encoder = JSONEncoder()
        encoder.outputFormatting = [.sortedKeys, .withoutEscapingSlashes]
        encoder.dateEncodingStrategy = .iso8601
        return (try? encoder.encode(value)).map { String(decoding: $0, as: UTF8.self) } ?? "{}"
    }

    // MARK: words

    static func lines(_ t: CostTotals) -> String {
        var out = t.unseen > 0 && t.events == 0 ? t.tokensWords
            : "\(t.tokensWords) (input \(t.input), cache written \(t.cacheWrite), cache read \(t.cacheRead), output \(t.output))"
        out += "; owed \(t.owedWords)"
        if t.includedMicroUsd > 0 || t.unvalued > 0 { out += "; in a plan, worth \(t.includedWords) at the list price and not owed" }
        return out
    }

    static func lines(_ r: CostReport) -> [String] {
        let iso = ISO8601DateFormatter()
        let span = r.range.allTime ? "all time" : "\(r.range.from.map(iso.string) ?? "the beginning") to \(r.range.to.map(iso.string) ?? "now") (\(r.zone))"
        var out = [span, lines(r.total)]
        for row in r.rows {
            let name = [row.key.isEmpty ? "(no name)" : row.key, row.model].compactMap { $0 }.joined(separator: "  ")
            out.append("  \(name): \(lines(row.totals))")
        }
        var missing: [String] = []
        if r.total.estimated > 0 { missing.append("\(r.total.estimated) priced from a list, not an invoice") }
        if r.total.unknownBilling > 0 { missing.append("\(r.total.unknownBilling) with no word of how they are billed") }
        if r.total.partial > 0 { missing.append("\(r.total.partial) a lower bound: the run left no receipt") }
        if r.waitingRuns > 0 { missing.append("\(r.waitingRuns) run\(r.waitingRuns == 1 ? "" : "s") with nothing counted") }
        if r.debts > 0 { missing.append("\(r.debts) run\(r.debts == 1 ? "" : "s") with a receipt that says something else") }
        return out + (missing.isEmpty ? [] : ["not the whole: " + missing.joined(separator: "; ") + " (lampd costs --gaps)"])
    }

    static func lines(_ q: CostQuality) -> [String] {
        let iso = ISO8601DateFormatter()
        func line(_ g: CostQuality.Gap) -> String {
            let whose = [g.project, g.role].compactMap { $0 }.joined(separator: "/")
            return "  \(iso.string(from: g.at))  \(whose.isEmpty ? "-" : whose)  \(g.run ?? g.id)  \(g.model ?? "")  \(g.reason.words)"
        }
        guard !q.events.isEmpty || !q.runs.isEmpty else { return ["nothing is missing"] }
        return q.runs.map(line) + (q.moreRuns ? ["  … and more runs"] : []) + q.events.map(line) + (q.moreEvents ? ["  … and more events"] : [])
    }

    static func lines(_ c: ItemCost, item: String) -> [String] {
        ["\(item) and what came of it: \(c.items) item\(c.items == 1 ? "" : "s"), \(c.runs) run\(c.runs == 1 ? "" : "s"), \(c.seconds) s", lines(c.totals)]
    }
}
