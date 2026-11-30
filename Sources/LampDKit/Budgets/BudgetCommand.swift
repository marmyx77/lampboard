import Foundation
import LampBoardCore

/// `lampd budget`: the caps, seen by anyone and changed by the person alone.
public enum BudgetCommand {
    typealias Output = CostsCommand.Output

    public static func isBudget(_ item: String) -> Bool { BudgetItems.isBudget(item) }

    /// What a screen shows of the caps (T-B17's payload).
    public struct Overview: Codable, Equatable, Sendable {
        public struct Card: Codable, Equatable, Sendable {
            public var policy: BudgetPolicy
            public var observed: BudgetObserved
            /// `ok`, `warning`, `reached`, `off`, `closed`, `unknown`.
            public var state: String
            /// Null when it is not known, never zero.
            public var left: Int?
            public var percent: Int?
            public var words: String
            /// What a raise would offer.
            public var suggested: Int
            /// Work it stopped that waits for the person.
            public var stopped: Int
        }
        public var cards: [Card]
        public var incidents: [BudgetIncident]
        /// Scopes held now: the roles and the projects, for the marker.
        public var heldRoles: Int
        public var heldProjects: Int
        public var waiting: Int
    }

    static func overview(_ book: BudgetBook) throws -> Overview {
        let cards = try book.policies().map { policy -> Overview.Card in
            let observed = try book.observe(policy)
            let state = policy.closed ? "closed" : !policy.isActive || policy.amount == 0 ? "off" : !observed.known ? "unknown"
                : policy.reached(observed) ? "reached" : observed.total >= policy.warnAt ? "warning" : "ok"
            let stopped = try book.stops("policy = ? AND claim = 'none' AND state != 'void'", [.text(policy.id)]).count
            let seen = observed.known && !(observed.total == 0 && observed.liveUnpriced > 0)
            return .init(policy: policy, observed: observed, state: state, left: seen ? max(0, policy.amount - observed.total) : nil,
                         percent: seen && policy.amount > 0 ? observed.total * 100 / policy.amount : nil, words: policy.words, suggested: policy.suggested(observed), stopped: stopped)
        }
        let open = try book.incidents(open: true)
        func held(_ kind: BudgetScope.Kind) -> Int { Set(cards.filter { $0.state == "reached" && $0.policy.scope.kind == kind }.map(\.policy.scope)).count }
        return Overview(cards: cards, incidents: open, heldRoles: held(.role), heldProjects: held(.project), waiting: open.filter { $0.threshold == .hard }.count)
    }

    /// - Parameter person: why this caller is not the person; nil for the person.
    public static func run(_ words: [String], _ options: [String: String], flags: Set<String>, paths: LampDPaths, zone: TimeZone, notPerson: (String) -> String?,
                           windows: BudgetBook.Windows? = nil, now: @escaping () -> Date = Date.init) -> CostsCommand.Output {
        let verb = words.first ?? ""
        if verb != "list", verb != "log", let why = notPerson("change a cap") { return Output(why, code: 1) }
        do {
            let store = try Store.open(paths, now: now)
            let windows = windows ?? BudgetWindows.cached(paths, now: now)
            let out: Output
            switch verb {
            case "list":
                let seen = try store.read { try overview(BudgetBook($0, windows: windows)) }
                return Output(flags.contains("json") ? CostsCommand.json(seen) : lines(seen).joined(separator: "\n"))
            case "log":
                let rows = try store.read { try $0.query("SELECT at, by, action, policy, details FROM budgetLog ORDER BY id DESC LIMIT 100") }
                return Output(rows.isEmpty ? "nothing was done yet" : rows.map { r in ["at", "by", "action", "policy", "details"].compactMap { r[$0]?.text }.joined(separator: "  ") }.joined(separator: "\n"))
            case "set":
                out = try set(options, store: store, paths: paths, zone: zone, windows: windows)
            case "raise":
                guard let id = options["incident"], let text = options["amount"] else { return Output("budget raise --incident id --amount n", code: 2) }
                out = try store.write { tx in
                    let book = BudgetBook(tx, windows: windows)
                    let (incident, policy) = try found(id, book)
                    guard let amount = amount(text, policy.metric) else { throw BudgetBook.Refusal("\(text) is no amount of \(policy.metric.rawValue)") }
                    let raised = try book.raise(incident, to: amount, by: "person", note: options["note"])
                    let going = try book.stops("incident = ? AND claim = 'pending'", [.text(id)]).count
                    let when = LampDConfig.load(paths.configFile).config.executor ? "at the next round" : "when the executor is on (it is off: nothing starts)"
                    return Output("\(raised.words); \(going) task\(going == 1 ? "" : "s") it stopped go\(going == 1 ? "es" : "") on \(when)")
                }
            case "keep":
                guard let id = options["incident"] else { return Output("budget keep --incident id", code: 2) }
                out = try store.write { tx in
                    let book = BudgetBook(tx, windows: windows)
                    try book.keep(try found(id, book).0, by: "person", note: options["note"])
                    return Output("kept stopped")
                }
            case "close":
                guard let scope = options["scope"].flatMap(BudgetScope.init) else { return Output("budget close --scope role:p/r|project:p|account:a|machine", code: 2) }
                try store.write { try BudgetBook($0, windows: windows).close(scope, by: "person") }
                out = Output("the caps of \(scope.words) are over nothing now, and stay to be read")
            default:
                return Output("budget list | set | raise | keep | close | log", code: 2)
            }
            try store.flush()
            return out
        } catch let refusal as BudgetBook.Refusal {
            return Output(refusal.description, code: 1)
        } catch {
            return Output("\(error)", code: 1)
        }
    }

    private static func found(_ id: String, _ book: BudgetBook) throws -> (BudgetIncident, BudgetPolicy) {
        guard let incident = try book.incident(id), let policy = try book.policy(incident.policy) else { throw BudgetBook.Refusal("no incident \(id)") }
        return (incident, policy)
    }

    private static func set(_ o: [String: String], store: Store, paths: LampDPaths, zone: TimeZone, windows: @escaping BudgetBook.Windows) throws -> CostsCommand.Output {
        guard let scope = o["scope"].flatMap(BudgetScope.init) else { return Output("--scope takes role:p/r, project:p, account:a or machine", code: 2) }
        guard let metric = BudgetPolicy.Metric(rawValue: o["metric"] ?? "tokens") else { return Output("--metric takes tokens, owed, worth or percent", code: 2) }
        guard let window = CostWindow(rawValue: o["window"] ?? (scope.kind == .project ? "lifetime" : "month")) else { return Output("--window takes 5h, 7d, week, month or lifetime", code: 2) }
        var change = BudgetBook.Change()
        func whole(_ key: String) throws -> Int? {
            guard let text = o[key] else { return nil }
            guard let n = Int(text) else { throw BudgetBook.Refusal("--\(key) takes a whole number") }
            return n
        }
        func flag(_ key: String) throws -> Bool? {
            guard let text = o[key] else { return nil }
            guard text == "on" || text == "off" else { throw BudgetBook.Refusal("--\(key) takes on or off") }
            return text == "on"
        }
        func money(_ key: String) throws -> Int? {
            guard let text = o[key] else { return nil }
            guard let n = amount(text, metric) else { throw BudgetBook.Refusal("\(text) is no amount of \(metric.rawValue)") }
            return n
        }
        change.amount = try money("amount")
        change.reservation = try money("reserve")
        change.warnPercent = try whole("warn")
        change.hardStop = try flag("hard")
        change.notify = try flag("notify")
        change.isActive = try flag("active")
        if let text = o["unpriced"] {
            guard let rule = BudgetPolicy.Unpriced(rawValue: text) else { throw BudgetBook.Refusal("--unpriced takes block or allow") }
            change.unpriced = rule
        }
        change.zone = o["zone"]
        let asked = change
        let policy = try store.write { tx in
            if let why = try BudgetScopes.refusal(scope, tx, paths: paths) { throw BudgetBook.Refusal(why) }
            return try BudgetBook(tx, windows: windows).set(scope, metric, window, zone: o["zone"] ?? zone.identifier, asked, by: "person")
        }
        return Output(policy.amount == 0 || !policy.isActive ? "off: \(policy.words)" : policy.words)
    }

    /// Dollars as a person writes them («12.50») in a money cap; a whole number elsewhere.
    static func amount(_ text: String, _ metric: BudgetPolicy.Metric) -> Int? {
        // Digits as a person writes them: no sign, no space, nothing else.
        if metric == .tokens || metric == .percent { return text.allSatisfy({ $0.isASCII && $0.isNumber }) ? Int(text) : nil }
        let parts = text.split(separator: ".", omittingEmptySubsequences: false)
        guard (1...2).contains(parts.count), parts.allSatisfy({ !$0.isEmpty && $0.allSatisfy { $0.isASCII && $0.isNumber } }), parts[0].count <= 9,
              parts.count == 1 || parts[1].count <= 6, let whole = Int(parts[0]) else { return nil }
        let cents = parts.count == 2 ? Int(parts[1].padding(toLength: 6, withPad: "0", startingAt: 0)) ?? 0 : 0
        return whole * 1_000_000 + cents
    }

    static func lines(_ o: Overview) -> [String] {
        guard !o.cards.isEmpty else { return ["no caps"] }
        var out = o.cards.map { card -> String in
            let p = card.policy
            let o = card.observed
            let figure = card.percent.map { "\(p.said(o.total)) (\($0)%)" } ?? (o.known ? "not known" : "its window cannot be read")
            let seen = figure + (o.live > 0 ? ", \(p.said(o.live)) of it going on" : "")
                + (o.liveUnpriced > 0 ? ", \(o.liveUnpriced) going on at a price nobody knows" : "")
                + (o.unpriced > 0 ? ", \(o.unpriced) with no price" : "")
                + (o.uncounted > 0 ? ", \(o.uncounted) runs not counted" : "")
                + (card.stopped > 0 ? ", \(card.stopped) stopped and waiting for you" : "")
            return "\(card.state)  \(p.words): \(seen)"
        }
        out += o.incidents.map { "\($0.threshold == .hard ? "asks" : "warned")  \($0.policy)  \($0.id)" }
        return out
    }
}
