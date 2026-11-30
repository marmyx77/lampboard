import Foundation
import LampBoardCore

/// The accounts the person registered: how each is billed, its plan and its fee
/// (T-K06, T-K12). What is not registered is unknown, never guessed from use; a
/// fee that was is kept beside the one that is.
public enum CostAccounts {

    /// An account's name: its folder's, and, for a folder that is not in the home,
    /// where it is: two folders of one name are two accounts.
    static func claude(_ configDir: String?, home: String = NSHomeDirectory()) -> String {
        guard let configDir, !configDir.isEmpty else { return "claude:default" }
        let path = (configDir as NSString).standardizingPath
        let name = (path as NSString).lastPathComponent
        let here = [home, ProcessInfo.processInfo.environment[AppConfig.homeOverrideVariable] ?? home].map { ($0 as NSString).standardizingPath }
        return "claude:" + (here.contains((path as NSString).deletingLastPathComponent) ? name : "\(name)@\(mark(path))")
    }

    static func mark(_ text: String) -> String {
        var h: UInt64 = 0xcbf2_9ce4_8422_2325
        for byte in text.utf8 { h = (h ^ UInt64(byte)) &* 0x100_0000_01b3 }
        return String(h, radix: 16)
    }

    static func billing(_ tx: StoreTransaction, account: String) throws -> Engine.BillingType? {
        try tx.query("SELECT billing FROM costAccounts WHERE account = ?", [.text(account)]).first?["billing"]?.text.flatMap(Engine.BillingType.init)
    }

    public struct Account: Codable, Equatable, Sendable {
        public var account: String
        public var provider: String
        public var billing: Engine.BillingType
        public var plan: String?
        public var currency: String
        /// Millionths of its currency a month; nil is not known, and is not zero.
        public var monthlyMicro: Int?
        public var revision: Int
        public var closed: Bool

        public var fee: String {
            guard let monthlyMicro else { return "its fee is not known" }
            return String(format: "%.2f", Double(monthlyMicro) / 1_000_000) + " \(currency) a month"
        }
    }

    /// An account beside what went through it in a range.
    public struct Card: Codable, Equatable, Sendable {
        public var account: Account
        public var totals: CostTotals
        public var revisions: Int
    }

    static func read(_ row: [String: SQLValue]) -> Account? {
        guard let account = row["account"]?.text, let provider = row["provider"]?.text, let billing = row["billing"]?.text.flatMap(Engine.BillingType.init),
              let currency = row["currency"]?.text, let revision = row["revision"]?.int else { return nil }
        return Account(account: account, provider: provider, billing: billing, plan: row["plan"]?.text, currency: currency, monthlyMicro: row["monthlyMicro"]?.int,
                       revision: revision, closed: row["closedAt"]?.text != nil)
    }

    static func all(_ tx: StoreTransaction) throws -> [Account] { try tx.query("SELECT * FROM costAccounts ORDER BY account").compactMap(read) }

    struct Refusal: Error, CustomStringConvertible, Equatable { var description: String }

    /// - Parameter expected: the revision the person saw: another since is refused.
    @discardableResult
    static func set(_ tx: StoreTransaction, account: String, billing: Engine.BillingType?, plan: String?, monthlyMicro: Int?, currency: String?, closed: Bool?,
                    expected: Int? = nil, by: String) throws -> Account {
        let known = try tx.query("SELECT * FROM costAccounts WHERE account = ?", [.text(account)]).first.flatMap(read)
        if let expected, expected != known?.revision ?? 0 { throw Refusal(description: "it was changed since: look again") }
        guard let billing = billing ?? known?.billing else { throw Refusal(description: "a new account needs how it is billed") }
        let next = Account(account: account, provider: known?.provider ?? "anthropic", billing: billing, plan: plan ?? known?.plan, currency: currency ?? known?.currency ?? "USD",
                           monthlyMicro: monthlyMicro ?? known?.monthlyMicro, revision: (known?.revision ?? 0) + 1, closed: closed ?? known?.closed ?? false)
        if currency != nil, currency != known?.currency, known?.monthlyMicro != nil, monthlyMicro == nil { throw Refusal(description: "another currency needs its amount") }
        guard next.currency.count == 3, next.currency.allSatisfy({ $0.isASCII && $0.isUppercase }) else { throw Refusal(description: "a currency is three letters, like USD") }
        let at = EngineRowCodec.stamp(tx.at)
        try tx.query("""
        INSERT INTO costAccounts (account, provider, billing, plan, currency, monthlyMicro, revision, closedAt, updatedBy, createdAt, updatedAt) VALUES (?, ?, ?, ?, ?, ?, ?, ?, ?, ?, ?)
        ON CONFLICT (account) DO UPDATE SET billing = excluded.billing, plan = excluded.plan, currency = excluded.currency, monthlyMicro = excluded.monthlyMicro,
            revision = excluded.revision, closedAt = excluded.closedAt, updatedBy = excluded.updatedBy, updatedAt = excluded.updatedAt
        """, [.text(account), .text(next.provider), .text(next.billing.rawValue), next.plan.map(SQLValue.text) ?? .null, .text(next.currency),
              next.monthlyMicro.map { .int(Int64($0)) } ?? .null, .int(Int64(next.revision)), next.closed ? .text(at) : .null, .text(by), .text(at), .text(at)])
        try tx.query("INSERT INTO costAccountRevisions (account, revision, billing, plan, currency, monthlyMicro, fromAt, by) VALUES (?, ?, ?, ?, ?, ?, ?, ?)",
                     [.text(account), .int(Int64(next.revision)), .text(next.billing.rawValue), next.plan.map(SQLValue.text) ?? .null, .text(next.currency),
                      next.monthlyMicro.map { .int(Int64($0)) } ?? .null, .text(at), .text(by)])
        return next
    }

    static func cards(_ tx: StoreTransaction, _ range: CostRange) throws -> [Card] {
        try all(tx).map { account in
            let n = try tx.query("SELECT count(*) AS n FROM costAccountRevisions WHERE account = ?", [.text(account.account)]).first?["n"]?.int ?? 0
            return Card(account: account, totals: try CostReports(tx).report(range, by: nil, .init(account: account.account), zone: .current).total, revisions: n)
        }
    }

    /// A fee as a person writes it, «100» or «1000 a year», in millionths a month.
    static func monthly(_ text: String, yearly: Bool) -> Int? {
        guard let micro = BudgetCommand.amount(text, .owed) else { return nil }
        return yearly ? (micro + 6) / 12 : micro
    }

    // MARK: the verb

    static func lines(_ cards: [Card]) -> [String] {
        guard !cards.isEmpty else { return ["no account is registered"] }
        return cards.map { c in
            let what = [c.account.billing.rawValue, c.account.plan, c.account.fee, c.account.closed ? "closed" : nil].compactMap { $0 }.joined(separator: ", ")
            return "\(c.account.account): \(what); \(CostsCommand.lines(c.totals))"
        }
    }

    public static func run(_ o: [String: String], flags: Set<String>, paths: LampDPaths, zone: TimeZone, notPerson: (String) -> String?, now: @escaping () -> Date = Date.init) -> CostsCommand.Output {
        do {
            let store = try Store.open(paths, now: now)
            if let name = o["set"] {
                if let why = notPerson("say how an account is billed") { return .init(why, code: 1) }
                var billing: Engine.BillingType?
                if let text = o["billing"] {
                    guard let found = Engine.BillingType(rawValue: text) else { return .init("--billing takes " + Engine.BillingType.allCases.map(\.rawValue).joined(separator: ", "), code: 2) }
                    billing = found
                }
                var fee: Int?
                if let text = o["price"] {
                    guard let found = monthly(text, yearly: flags.contains("yearly")) else { return .init("\(text) is no price", code: 2) }
                    fee = found
                }
                var closed: Bool?
                if let text = o["closed"] {
                    guard ["yes", "no"].contains(text) else { return .init("--closed takes yes or no", code: 2) }
                    closed = text == "yes"
                }
                let set = try store.write { try CostAccounts.set($0, account: name, billing: billing, plan: o["plan"], monthlyMicro: fee, currency: o["currency"], closed: closed,
                                                                 expected: o["revision"].flatMap(Int.init), by: "person") }
                return .init("\(set.account): \(set.billing.rawValue), \(set.fee)")
            }
            let range = CostRange.resolved(nil, zone: zone, now: now())
            let seen = try store.read { try cards($0, range) }
            return .init(flags.contains("json") ? CostsCommand.json(seen) : lines(seen).joined(separator: "\n"))
        } catch let refusal as Refusal {
            return .init(refusal.description, code: 1)
        } catch {
            return .init("\(error)", code: 1)
        }
    }
}
