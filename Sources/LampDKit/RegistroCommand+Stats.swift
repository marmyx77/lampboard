import Foundation
import LampBoardCore

/// `lampd item stats`: how many, of what, and how they left.
extension RegistroCommand {

    /// `-7d`, `-12h`, a day (`2026-11-01`, from its start here), or a moment in ISO 8601.
    static func past(_ text: String, now: Date, zone: TimeZone = .current) -> Date? {
        guard text.hasPrefix("-") else { return ISO8601DateFormatter().date(from: text) ?? day(text, zone) }
        return parseDate("+" + text.dropFirst(), now: now).map { now.addingTimeInterval(now.timeIntervalSince($0)) }
    }

    private static func day(_ text: String, _ zone: TimeZone) -> Date? {
        guard text.count == 10 else { return nil }
        let format = DateFormatter()
        format.locale = Locale(identifier: "en_US_POSIX")
        format.timeZone = zone
        format.isLenient = false
        format.dateFormat = "yyyy-MM-dd"
        return format.date(from: text)
    }

    /// What `item stats` prints, or why it cannot.
    public static func stats(_ args: [String], events: [RegistroEvent], now: Date) -> Result<String, LampDError> {
        let o = Options(args)
        var filter = ItemStats.Filter(project: o.value("project"), role: o.value("role"))
        if let text = o.value("since") {
            guard let since = past(text, now: now) else { return .failure(.invalid("item stats: --since is a day (2026-11-01), a moment (2026-11-01T08:00:00Z) or -<n>m|h|d")) }
            filter.since = since
        }
        if o.flag("rules") {
            let rules = RuleStats.make(RegistroState(events: events), filter: filter)
            return .success(o.flag("json") ? json(rules) : text(rules))
        }
        let stats = ItemStats.make(events, filter: filter)
        return .success(o.flag("json") ? json(stats) : text(stats))
    }

    private static func json<T: Encodable>(_ value: T) -> String {
        let encoder = JSONEncoder()
        encoder.dateEncodingStrategy = .iso8601
        encoder.outputFormatting = [.sortedKeys, .withoutEscapingSlashes]
        return (try? encoder.encode(value)).map { String(decoding: $0, as: UTF8.self) } ?? "{}"
    }

    static func text(_ stats: ItemStats) -> String {
        let head = ["", "asked", "again", "reopened", "answered", "settled", "rejected", "withdrawn", "given", "expired", "reversed", "overruled"]
        func row(_ name: String, _ c: ItemStats.Counts) -> [String] {
            [name] + [c.asked, c.again, c.reopened, c.answered, c.settled, c.rejected, c.withdrawn, c.given, c.expired, c.reversed, c.overruled].map(String.init)
        }
        return table([head, row("all", stats.total)] + stats.kinds.map { row($0.name, $0.counts) } + stats.agents.map { row($0.name, $0.counts) })
    }

    static func text(_ stats: RuleStats) -> String {
        func row(_ name: String, _ c: RuleStats.Counts, _ choices: [RuleStats.Choice]) -> [String] {
            [name] + [c.proposed, c.accepted, c.rejected, c.expired, c.reversed].map(String.init)
                + [choices.map { "\($0.option) \($0.count)" }.joined(separator: ", ")]
        }
        return table([["", "proposed", "accepted", "rejected", "expired", "reversed", "chosen"], row("all", stats.total, [])]
            + stats.groups.map { row($0.rule ?? "no kind named", $0.counts, $0.choices) })
    }

    private static func table(_ rows: [[String]]) -> String {
        let widths = (0..<(rows.first?.count ?? 0)).map { i in rows.map { $0[i].count }.max() ?? 0 }
        return rows.map { row in
            var line = ""
            for (i, cell) in row.enumerated() {
                let pad = String(repeating: " ", count: widths[i] - cell.count)
                line += (i == 0 ? "" : "  ") + (i == 0 || i == row.count - 1 && row.count == 7 ? cell + pad : pad + cell)
            }
            while line.last == " " { line.removeLast() }
            return line
        }.joined(separator: "\n")
    }
}
