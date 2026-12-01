import Foundation
import LampBoardCore

/// What the Usage page of the Hub asks of this machine, answered (D293): the caps'
/// book and the ledger, read; a cap, a fee, a count again, by the engine's own verbs
/// and the person's hand alone.
public struct SpendDesk {
    public let paths: LampDPaths
    var caller: Caller
    var now: () -> Date

    public init(paths: LampDPaths, caller: Caller? = nil, now: @escaping () -> Date = Date.init) {
        self.paths = paths
        self.caller = caller ?? .current()
        self.now = now
    }

    static let daysShown = 14
    static let tasksShown = 50

    public func answer(_ ask: SpendAsk) -> SpendAnswer {
        if let problem = ask.problem { return no(ask, problem) }
        if !ask.verb.isRead, let why = PersonOnly.refusal(caller, to: "change what is spent here") { return no(ask, why) }
        do {
            var out = SpendAnswer(id: ask.id, ok: true)
            switch ask.verb {
            case .caps: out.caps = try caps()
            case .usage: out.usage = try usage(ask)
            case .split: out.split = try split(ask)
            case .accounts: out.accounts = try accounts(ask)
            case .gaps: out.gaps = try gaps(ask)
            case .set, .raise, .keep: return budget(ask)
            case .fee: return fee(ask)
            case .lampmaster: return lampmaster(ask)
            case .countAgain:
                let said = CostsCommand.run([:], flags: ["count-again"], paths: paths, zone: zone(ask), now: now())
                return SpendAnswer(id: ask.id, ok: said.code == 0, words: said.code == 0 ? nil : said.text)
            }
            return out
        } catch let refusal as CostRange.Refusal { return no(ask, refusal.description) } catch { return no(ask, "\(error)") }
    }

    /// A LampMaster round's cost, written once as the system's (T-K16): its own account, no project.
    private func lampmaster(_ ask: SpendAsk) -> SpendAnswer {
        guard let r = ask.receipt else { return no(ask, "no round") }
        let receipt = RunCosts.valued(CostReceipt(complete: true, provider: "anthropic", biller: "anthropic", model: r.model,
                                                  tokens: TaskTokens(input: r.input, output: r.output), microUsd: r.costUSD.map { Int(($0 * 1_000_000).rounded()) }))
        do {
            let wrote = try Store.open(paths, now: now).write { tx -> Bool in
                let scope = CostLedger.Scope(account: "the Mac", kind: .lampmaster, source: "lampmaster")
                var any = false
                for (n, share) in receipt.shares.enumerated() {
                    let event = CostLedger.event(share, of: receipt, scope: scope, key: "lampmaster:\(r.round)/\(n)", supersedes: nil, occurredAt: r.at, at: tx.at)
                    if case .inserted = try CostLedger(tx: tx).insert(event, receipt: receipt, scope: scope) { any = true }
                }
                return any
            }
            return SpendAnswer(id: ask.id, ok: true, words: wrote ? "kept" : "already kept")
        } catch { return no(ask, "\(error)") }
    }

    private func no(_ ask: SpendAsk, _ why: String) -> SpendAnswer { SpendAnswer(id: ask.id, ok: false, words: why) }
    private func zone(_ ask: SpendAsk) -> TimeZone { ask.zone.flatMap(TimeZone.init(identifier:)) ?? .current }

    // MARK: the caps

    func caps() throws -> SpendCaps {
        let teams = TeamsConfig.load(paths.teamsFile)
        let windows = BudgetWindows.cached(paths, now: now)
        let state = RegistroStore(paths: paths).state()
        var scopes = teams.projects.keys.sorted().flatMap { project in ["project:\(project)"] + (teams.projects[project]?.roles ?? []).map { "role:\(project)/\($0)" } }
        guard Store.exists(paths) else { return SpendCaps(at: now(), cards: [], scopes: scopes) }
        return try Store.open(paths).read { tx in
            let book = BudgetBook(tx, windows: windows)
            let seen = try BudgetCommand.overview(book)
            let every = try book.incidents(open: false)
            scopes += try tx.query("SELECT account FROM costAccounts WHERE closedAt IS NULL UNION SELECT DISTINCT account FROM costEvents").compactMap { $0["account"]?.text }.sorted().map { "account:\($0)" }
            let cards = try seen.cards.map { card -> SpendCaps.Card in
                var out = SpendCaps.Card(policy: card.policy, observed: card.observed, state: card.state, suggested: card.suggested)
                let mine = every.filter { $0.policy == card.policy.id }
                func here(_ i: BudgetIncident) -> Bool { card.policy.window.rolls ? i.windowEnd > now() : i.windowStart == card.observed.windowStart }
                out.incident = mine.first { $0.threshold == .hard && $0.state == .open }?.id
                if let kept = mine.last(where: { $0.threshold == .hard && $0.state == .dismissed && here($0) && $0.amountLimit == card.policy.amount }), out.incident == nil {
                    out.kept = card.state == "reached"
                    out.incident = out.kept ? kept.id : nil
                    out.keptUntil = card.policy.window.rolls ? kept.windowEnd : card.observed.windowEnd
                }
                out.warned = mine.contains { $0.threshold == .soft && $0.state != .dismissed && here($0) }
                out.stopped = try book.stops("policy = ? AND claim = 'none' AND state != 'void' ORDER BY createdAt LIMIT 10", [.text(card.policy.id)]).map { try title($0.execution, tx, state) }
                if card.policy.scope.kind == .role {
                    out.pausedByYou = try EngineRoleStore.read(tx, "\(card.policy.scope.project)/\(card.policy.scope.role)")?.holds.contains(.manual) ?? false
                }
                return out
            }
            return SpendCaps(at: now(), cards: cards, scopes: scopes)
        }
    }

    private func title(_ execution: String, _ tx: StoreTransaction, _ state: RegistroState) throws -> String {
        guard let found = try tx.get(Engine.Execution.self, execution) else { return execution }
        if let item = found.item, let entry = state[item] { return entry.item.title }
        return CrewRead.firstLine(found.spec.instructions)
    }

    // MARK: the figures

    private func range(_ ask: SpendAsk) throws -> CostRange {
        CostRange.resolved(try CostRange.parse(from: ask.from, to: ask.to, period: ask.period, zone: zone(ask), now: now()), zone: zone(ask), now: now())
    }

    private func usage(_ ask: SpendAsk) throws -> SpendUsage {
        let range = try range(ask), zone = zone(ask), filter = CostReports.Filter(project: ask.project)
        guard Store.exists(paths) else {
            return SpendUsage(at: now(), report: CostReport(range: range, zone: zone.identifier, by: ask.by, total: .init(), rows: [], waitingRuns: 0, debts: 0))
        }
        let state = RegistroStore(paths: paths).state()
        return try Store.open(paths).read { tx in
            let reports = CostReports(tx)
            var out = SpendUsage(at: now(), report: try reports.report(range, by: ask.by == .item ? nil : ask.by, filter, zone: zone))
            let runs = try self.runs(tx, range, ask.project, by: ask.by)
            out.runs = runs.count
            out.seconds = runs.seconds
            out.runsBy = runs.by
            out.days = try days(reports, filter, zone)
            out.projects = try tx.query("SELECT DISTINCT project FROM costEvents WHERE project IS NOT NULL ORDER BY project LIMIT 200").compactMap { $0["project"]?.text }
            out.ratesOf = (RateCard.anthropic + RateCard.openai).map { String($0.version.suffix(10)) }.max()
            if ask.by == .item { out.tasks = try tasks(reports, range, filter, zone, state, tx) }
            return out
        }
    }

    /// The runs of lampd's that began in the span: how many, how long, and on which line.
    private func runs(_ tx: StoreTransaction, _ range: CostRange, _ project: String?, by: CostGrouping?) throws -> (count: Int, seconds: Int, by: [String: Int]) {
        var parts = ["startedAt IS NOT NULL"], values: [SQLValue] = []
        if !range.allTime {
            if let from = range.from { parts.append("startedAt >= ?"); values.append(.text(EngineRowCodec.stamp(from))) }
            if let to = range.to { parts.append("startedAt <= ?"); values.append(.text(EngineRowCodec.stamp(to))) }
        }
        if let project { parts.append("project = ?"); values.append(.text(project)) }
        let key: String
        switch by {
        case .role?, .roleModel?: key = "CASE WHEN role IS NULL THEN coalesce(project, '') ELSE coalesce(project, '') || '/' || role END"
        case .project?: key = "coalesce(project, '')"
        case .account?: key = "account"
        case .kind?: key = "'work'"
        default: key = "''"
        }
        var count = 0, seconds = 0.0, out: [String: Int] = [:]
        for row in try tx.query("SELECT \(key) AS k, startedAt AS s, endedAt AS e FROM runs WHERE \(parts.joined(separator: " AND "))", values) {
            count += 1
            out[row["k"]?.text ?? "", default: 0] += 1
            guard let start = row["s"]?.text.flatMap(EngineRowCodec.date) else { continue }
            seconds += max(0, (row["e"]?.text.flatMap(EngineRowCodec.date) ?? now()).timeIntervalSince(start))
        }
        if by == .model {
            out = [:]
            for row in try tx.query("SELECT model AS k, count(DISTINCT run) AS n FROM costEvents WHERE run IS NOT NULL GROUP BY 1") { out[row["k"]?.text ?? ""] = row["n"]?.int ?? 0 }
        }
        return (count, Int(seconds.rounded()), out)
    }

    /// The last days, each the person's, whatever the span asked for.
    private func days(_ reports: CostReports, _ filter: CostReports.Filter, _ zone: TimeZone) throws -> [SpendUsage.Day] {
        var calendar = Calendar(identifier: .gregorian)
        calendar.timeZone = zone
        let today = calendar.startOfDay(for: now())
        let f = DateFormatter()
        f.locale = Locale(identifier: "en_US_POSIX")
        f.timeZone = zone
        f.dateFormat = "yyyy-MM-dd"
        return try (0..<Self.daysShown).reversed().compactMap { back in
            guard let start = calendar.date(byAdding: .day, value: -back, to: today), let end = calendar.date(byAdding: .day, value: 1, to: start) else { return nil }
            let totals = try reports.total(CostRange(from: start, to: end.addingTimeInterval(-0.001)), filter)
            return .init(day: f.string(from: start), tokens: totals.tokens)
        }
    }

    /// Each task with everything under it, once; what is of no task, apart.
    private func tasks(_ reports: CostReports, _ range: CostRange, _ filter: CostReports.Filter, _ zone: TimeZone, _ state: RegistroState, _ tx: StoreTransaction) throws -> [SpendUsage.Task] {
        let parents = state.all.reduce(into: [String: String]()) { $0[$1.item.id] = $1.joinedTo }
        func root(_ item: String) -> String {
            var seen: Set<String> = [item], at = item
            while let up = parents[at], seen.insert(up).inserted { at = up }
            return at
        }
        let rows = try reports.report(range, by: .item, filter, zone: zone).rows
        var mine: [String: [CostReport.Row]] = [:]
        var order: [String] = []
        for row in rows {
            let top = row.key.isEmpty ? "" : root(row.key)
            if mine[top] == nil { order.append(top) }
            mine[top, default: []].append(row)
        }
        func title(_ item: String) -> String { item.isEmpty ? "No task" : state[item]?.item.title ?? item }
        return try order.prefix(Self.tasksShown).map { top in
            let under = mine[top] ?? []
            var cost = top.isEmpty ? ItemCost(items: 0, runs: 0, seconds: 0, totals: .init()) : try reports.item(top, parents: parents, now: now())
            // The figures are the span's, as every other line's; the time is the whole task's.
            cost.totals = SpendMath.sum(under.map(\.totals))
            let parts = under.count < 2 ? [] : under.map { SpendUsage.Task.Part(title: $0.key == top ? "Its own runs" : title($0.key), tokens: $0.totals.tokens) }
            return SpendUsage.Task(item: top, title: title(top), cost: cost, parts: parts)
        }
    }

    private func split(_ ask: SpendAsk) throws -> [CostReport.Row] {
        guard Store.exists(paths) else { return [] }
        let range = try range(ask), zone = zone(ask)
        return try Store.open(paths).read { tx in
            try CostReports(tx).report(range, by: .model, .init(project: ask.project, role: ask.role, account: ask.account), zone: zone).rows
        }
    }

    private func accounts(_ ask: SpendAsk) throws -> [SpendAccount] {
        guard Store.exists(paths) else { return [] }
        let range = try range(ask), zone = zone(ask)
        return try Store.open(paths).read { tx in
            var out = try CostAccounts.cards(tx, range).map { card in
                SpendAccount(account: card.account.account, billing: card.account.billing, plan: card.account.plan, currency: card.account.currency,
                             monthlyMicro: card.account.monthlyMicro, revision: card.account.revision, closed: card.account.closed, totals: card.totals)
            }
            // Those that spent and that nobody said how they are billed.
            for row in try CostReports(tx).report(range, by: .account, zone: zone).rows where !row.key.isEmpty && !out.contains(where: { $0.account == row.key }) {
                out.append(SpendAccount(account: row.key, totals: row.totals))
            }
            return out
        }
    }

    private func gaps(_ ask: SpendAsk) throws -> CostQuality {
        guard Store.exists(paths) else { return CostQuality(events: [], runs: [], moreEvents: false, moreRuns: false) }
        let range = try range(ask)
        return try Store.open(paths).read { try CostReports($0).quality(range, .init(project: ask.project), now: now()) }
    }

    // MARK: the person's words

    private func budget(_ ask: SpendAsk) -> SpendAnswer {
        var options = ask.cap ?? [:]
        options["incident"] = ask.incident
        options["amount"] = ask.amount ?? options["amount"]
        if ask.verb == .set { options["zone"] = zone(ask).identifier }
        let caller = self.caller
        let said = BudgetCommand.run([ask.verb.rawValue], options, flags: [], paths: paths, zone: zone(ask), notPerson: { PersonOnly.refusal(caller, to: $0) }, now: now)
        return SpendAnswer(id: ask.id, ok: said.code == 0, words: said.text)
    }

    private func fee(_ ask: SpendAsk) -> SpendAnswer {
        var options = ["set": ask.account ?? "", "price": ask.amount ?? ""]
        options["revision"] = ask.revision.map(String.init)
        // One never registered, with a fee, is a plan's.
        if (ask.revision ?? 0) == 0 { options["billing"] = Engine.BillingType.subscriptionIncluded.rawValue }
        let caller = self.caller
        let said = CostAccounts.run(options, flags: [], paths: paths, zone: zone(ask), notPerson: { PersonOnly.refusal(caller, to: $0) }, now: now)
        return SpendAnswer(id: ask.id, ok: said.code == 0, words: said.text)
    }
}
