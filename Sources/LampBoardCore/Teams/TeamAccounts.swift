import Foundation

/// The Claude accounts a machine's lampd knows by name (T-H15, J3): `lampd team account
/// --json`, read over the ssh the Hub already opens, so the person chooses the account a
/// team runs on from what is registered there, and is told plainly when the one chosen
/// is not, or when its week is spent.
public struct TeamAccounts: Codable, Equatable, Sendable {

    public struct Week: Codable, Equatable, Sendable {
        public var percent: Int
        public var resetsAt: Date?
        public init(percent: Int, resetsAt: Date? = nil) {
            self.percent = percent
            self.resetsAt = resetsAt
        }
    }

    public struct Account: Codable, Equatable, Sendable {
        public var name: String
        /// Where it signs in; nil for the default, the machine's own sign-in.
        public var folder: String?
        /// Its week as last read on the machine; nil when it never was.
        public var week: Week?
        public init(name: String, folder: String? = nil, week: Week? = nil) {
            self.name = name
            self.folder = folder
            self.week = week
        }
    }

    /// The default first, then the others by name.
    public var accounts: [Account]

    public init(accounts: [Account]) { self.accounts = accounts }

    public var names: [String] { accounts.map(\.name) }

    /// What the Hub runs on the machine: its last line is lampd's exit.
    public static let script = NewSession.posix("L=\"$HOME/.local/bin/lampd\"; [ -x \"$L\" ] || { echo 'lampd is not on this machine'; echo 'exit 127'; exit 0; }; "
                                                + "\"$L\" team account --json 2>&1; echo \"exit $?\"")

    public static var coder: (JSONEncoder, JSONDecoder) {
        let encoder = JSONEncoder(), decoder = JSONDecoder()
        encoder.outputFormatting = [.sortedKeys, .withoutEscapingSlashes]
        encoder.dateEncodingStrategy = .iso8601
        decoder.dateDecodingStrategy = .iso8601
        return (encoder, decoder)
    }

    /// The list, from what the script printed; nil when the machine said no list.
    public static func read(_ out: String?) -> TeamAccounts? {
        guard let out else { return nil }
        let json = out.split(separator: "\n").first { $0.hasPrefix("{") }
        return json.flatMap { try? coder.1.decode(TeamAccounts.self, from: Data($0.utf8)) }
    }

    public var json: String { (try? Self.coder.0.encode(self)).map { String(decoding: $0, as: UTF8.self) } ?? "{}" }

    /// What is said under the choice; `bad` when its runs would not go as chosen.
    public func status(_ name: String, host: String, zone: TimeZone = .current) -> (text: String, bad: Bool) {
        guard let account = accounts.first(where: { $0.name == name }) else {
            return ("\(name) is not registered on \(host): its runs would use the default account. "
                    + "Register it there: lampd team account --name \(name) --folder <its Claude folder>.", true)
        }
        let place = account.folder.map { "signs in from \($0)" } ?? "the machine's own sign-in"
        if let week = account.week, week.percent >= 100 {
            let until = week.resetsAt.map { " until \(Self.day($0, zone: zone))" } ?? " until it starts again"
            return ("\(name)'s week is spent: its runs wait\(until).", true)
        }
        return ("\(name): \(place)" + (account.week.map { ", \($0.percent)% of its week used" } ?? "") + ".", false)
    }

    /// Whether an account's week is used up, as last read.
    public func isFull(_ name: String) -> Bool { (accounts.first { $0.name == name }?.week?.percent ?? 0) >= 100 }

    /// The account to start on in place of `current` when its week is used up and another's
    /// is not (J3, the owner's run of 3 December: «default» was spent and the field kept it);
    /// nil when `current` has credit, or no other one does.
    public func preferred(over current: String) -> String? {
        guard isFull(current) else { return nil }
        return accounts.first { $0.name != current && !isFull($0.name) }?.name
    }

    /// The accounts whose week is used up, said by name; nil when none is.
    public func full(zone: TimeZone = .current) -> String? {
        let spent = accounts.filter { isFull($0.name) }
        guard !spent.isEmpty else { return nil }
        return "Week used up: " + spent.map { a in a.name + (a.week?.resetsAt.map { " (until \(Self.day($0, zone: zone)))" } ?? "") }.joined(separator: ", ") + "."
    }

    /// An account as the project page lists it: its name and its week, full or how much is used.
    public func label(_ name: String, zone: TimeZone = .current) -> String {
        guard let a = accounts.first(where: { $0.name == name }) else { return "\(name) · not registered" }
        guard let week = a.week else { return "\(name) · week not read yet" }
        if week.percent >= 100 { return "\(name) · full" + (week.resetsAt.map { " until \(Self.day($0, zone: zone))" } ?? "") }
        return "\(name) · \(week.percent)% of its week used"
    }

    /// What the Hub runs on the machine to put an existing project on another account (J7): lampd
    /// writes the team's `account:` as team apply does, and what the old one's quota held goes on.
    /// Nil when a name is not one.
    public static func use(project: String, account: String) -> String? {
        guard TeamAction.isName(project), account.range(of: #"^[A-Za-z0-9][A-Za-z0-9._@+-]*\z"#, options: .regularExpression) != nil else { return nil }
        return NewSession.posix("L=\"$HOME/.local/bin/lampd\"; [ -x \"$L\" ] || { echo 'lampd is not on this machine'; echo 'exit 127'; exit 0; }; "
                                + "\"$L\" team account --project \(NewSession.shellQuoted(project)) --use \(NewSession.shellQuoted(account)) 2>&1; echo \"exit $?\"")
    }

    static func day(_ date: Date, zone: TimeZone) -> String {
        let f = DateFormatter()
        f.locale = Locale(identifier: "en_US_POSIX")
        f.timeZone = zone
        f.dateFormat = "EEEE HH:mm"
        return f.string(from: date)
    }
}
