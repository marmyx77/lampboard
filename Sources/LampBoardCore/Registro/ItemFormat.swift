import Foundation

/// What an item must carry for the person to act on it, per kind, and what it
/// lacks. A warning first: an item is accepted, marked and reported, so that no
/// alarm is lost the day the rule arrives; enforced, it is refused with the reasons.
public enum ItemFormat {

    public enum Mode: String, Codable, Sendable { case warn, enforce }

    public static let titleWords = 10

    /// What it lacks, each as a sentence that says what to write. Empty for what
    /// is not for the person to act on, and for what the net or a rule wrote.
    /// - Parameter form: it asks with a form, which holds its own choices.
    public static func lacks(_ item: RegistroItem, form: Bool = false) -> [String] {
        guard ["lampd item", "ask_person", "cli"].contains(item.source.via) else { return [] }
        var out: [String] = []
        let words = item.title.split(whereSeparator: \.isWhitespace).count
        if words > titleWords { out.append("The title has \(words) words; at most \(titleWords). The rest goes in --detail.") }
        for (name, text) in shown(item) {
            if let found = machineTime(text) { out.append("\(name) says \"\(found)\": write the time as a person reads it, like \"yesterday at 13:40\".") }
            if let found = machineId(text) { out.append("\(name) holds an id (\"\(found)\"): name the thing instead.") }
        }
        switch ItemAsk.of(item) {
        case .decide:
            if item.options.isEmpty, !form, item.kind != .roleProposal { out.append("No options: give each choice with --option id=label.") }
        case .do:
            if (item.steps ?? []).isEmpty, (item.slots ?? []).isEmpty, item.step == nil, item.link == nil {
                out.append("No steps: say what to do with --do, in order, or ask for pictures with --ask-file.")
            }
        case .know:
            break
        }
        if [.decide, .do].contains(ItemAsk.of(item)) || item.kind == .problem, item.ifNothing == nil {
            out.append("No --if-nothing: say what happens if it is left.")
        }
        return out
    }

    /// The text the person reads, by the option that writes it.
    static func shown(_ item: RegistroItem) -> [(String, String)] {
        var out = [("The title", item.title)]
        if let detail = item.detail { out.append(("--detail", detail)) }
        if let words = item.ifNothing { out.append(("--if-nothing", words)) }
        if let why = item.why { out.append(("--why", why)) }
        for step in item.steps ?? [] { out.append(("A step", step.text)) }
        for option in item.options { out.append(("An option", option.label)) }
        return out
    }

    /// A time a machine writes: `2026-11-28T12:40Z`, `12:40Z`.
    static func machineTime(_ text: String) -> String? {
        match(#"\b\d{4}-\d{2}-\d{2}T\d{2}:\d{2}[0-9:.]*(Z|[+-]\d{2}:?\d{2})?|\b\d{2}:\d{2}(:\d{2})?Z\b"#, text)
    }

    /// A UUID, a long run of hex with digits in it, or an item's own id.
    static func machineId(_ text: String) -> String? {
        match(#"\b[0-9a-f]{8}-[0-9a-f]{4}-[0-9a-f]{4}-[0-9a-f]{4}-[0-9a-f]{12}\b|\b(?=[0-9a-f]*\d)(?=[0-9a-f]*[a-f])[0-9a-f]{8,40}\b|\b[a-z][a-z0-9-]*-\d{10}-\d{1,5}\b"#, text)
    }

    private static func match(_ pattern: String, _ text: String) -> String? {
        text.range(of: pattern, options: .regularExpression).map { String(text[$0]) }
    }

    /// What `lampd item new --help` teaches: one example per kind.
    public static let examples = """
    Decide (--kind question): a choice, with your proposal and what each one does
      lampd item new --kind question --project shop --title "Pay for the live feed?" --detail "It expired on 17 November." \\
        --option drop="Drop it" --option-detail drop="Scores stay on the backup" --option pay="Pay 20 $ a month" \\
        --recommended drop --deadline +1d --estimate 1 --if-nothing "The alarm stays red."
    Do (--kind only_you): steps, in order, and the check that closes it
      lampd item new --kind only_you --project shop --title "Replace the hosting token" --why "It needs your login." \\
        --do '{"text":"Create a token","link":{"url":"https://example.com/tokens","title":"the tokens"}}' \\
        --do '{"text":"Save it","command":"gh secret set TOKEN","note":"It asks for it hidden"}' \\
        --check "test -f deployed" --closes-when "a deploy goes through" --estimate 5 --not-between "15:00-22:00 after the final" \\
        --if-nothing "Whoever saw the old one can act on the site."
      pictures instead of steps: --ask-file "Indexing, Pages" --ask-file "Crawl stats"
    Know (--kind problem): a state with its check, and who could take it
      lampd item new --kind problem --project shop --identity disk --every 3600 --title "The node's disk is nearly full" \\
        --detail "25 GB are left." --suggest shop/keeper --if-nothing "Builds stop writing."
    """
}

/// Decisions already taken, found by their words.
public enum ItemPriors {

    /// Words of more than three letters: short ones join sentences, in any language.
    static func words(_ text: String) -> Set<String> {
        let plain = text.lowercased().unicodeScalars.map { CharacterSet.alphanumerics.contains($0) ? Character($0) : " " }
        return Set(String(plain).split(separator: " ").map(String.init).filter { $0.count > 3 })
    }

    /// The decided, answered and settled items of a project whose words match,
    /// best first; `strong` is enough to show one beside a new question.
    public static func find(_ text: String, project: String, in state: RegistroState, except id: String? = nil)
        -> [(prior: ItemPrior, strong: Bool)] {
        let wanted = words(text)
        guard !wanted.isEmpty else { return [] }
        return state.all.compactMap { entry -> (ItemPrior, Double, Int)? in
            guard entry.item.owner.project == project, entry.item.id != id, let said = decision(entry) else { return nil }
            let own = words([entry.item.title, entry.item.detail ?? ""].joined(separator: " "))
            let common = wanted.intersection(own).count
            guard common > 0 else { return nil }
            let at = entry.closed?.at ?? entry.openedAt
            return (ItemPrior(item: entry.item.id, text: said, at: at), Double(common) / Double(wanted.count), common)
        }
        .sorted { $0.1 != $1.1 ? $0.1 > $1.1 : $0.0.at > $1.0.at }
        .prefix(10).map { ($0.0, $0.1 >= 0.6 && $0.2 >= 3) }
    }

    /// What was decided, in words, or nil when nothing was.
    static func decision(_ entry: RegistroState.Entry) -> String? {
        if entry.item.kind == .decided, entry.closed?.reason != .undone { return entry.item.title }
        switch entry.closed?.reason {
        case .answered?: return entry.answer.map { "\(entry.item.title) \(ItemLog.label($0, entry))" }
        case .resolved?, .done?, .notNow?: return entry.result.map { "\(entry.item.title) \($0)" } ?? entry.item.title
        default: return nil
        }
    }
}

/// The done items, kept for good, a page at a time.
public struct DoneQuery: Codable, Sendable, Equatable {
    public var query: String?
    /// `all`, `you`, `others`.
    public var by: String?
    public var project: String?
    /// The cursor a page gave.
    public var before: String?
    public var limit: Int?
    /// `done`, or `waiting`: what is folded past what the Inbox carries; `archived`,
    /// `expired`, `blocked`.
    public var view: String?
    /// Of Done: the reason it closed for (`DoneOutcome`), the agent it was with, where it
    /// came from, and no earlier than.
    public var outcome: String?
    public var agent: String?
    public var source: String?
    public var since: Date?

    public init(query: String? = nil, by: String? = nil, project: String? = nil, before: String? = nil, limit: Int? = nil, view: String? = nil,
                outcome: String? = nil, agent: String? = nil, source: String? = nil, since: Date? = nil) {
        self.outcome = outcome
        self.agent = agent
        self.source = source
        self.since = since
        self.query = query
        self.by = by
        self.project = project
        self.before = before
        self.limit = limit
        self.view = view
    }

    public static let maxLimit = 100

    public var problem: String? {
        if (query ?? "").count > 200 { return "a search is at most 200 characters" }
        if let by, !["all", "you", "others"].contains(by) { return "by is all, you or others" }
        if let view, !["done", "waiting", "expired", "archived", "blocked", RunLines.view].contains(view) { return "view is done, waiting, expired, archived, blocked or runs" }
        if let outcome, DoneOutcome(rawValue: outcome) == nil { return "outcome is " + DoneOutcome.allCases.map(\.rawValue).joined(separator: ", ") }
        if let source, AttentionSource(rawValue: source) == nil { return "not a place items come from: \(source)" }
        if (agent ?? "").count > 200 { return "not an agent's name" }
        if let before, DonePage.cursor(before) == nil { return "not a cursor" }
        return nil
    }
}

public struct DonePage: Codable, Sendable, Equatable {
    public var rows: [RegistroInboxJSON.RowPayload]
    public var next: String?
    public var total: Int

    public init(rows: [RegistroInboxJSON.RowPayload], next: String?, total: Int) {
        self.rows = rows
        self.next = next
        self.total = total
    }

    /// A moment and an id: where the page before ended.
    static func cursor(_ text: String) -> (at: Double, id: String)? {
        guard let bar = text.firstIndex(of: "|"), let at = Double(text[..<bar]) else { return nil }
        return (at, String(text[text.index(after: bar)...]))
    }

    public static func of(_ ask: DoneQuery, state: RegistroState, context: RegistroInbox.Context) -> DonePage {
        let words = (ask.query ?? "").lowercased().split(whereSeparator: \.isWhitespace).map(String.init)
        func found(_ entry: RegistroState.Entry, _ ask: DoneQuery, _ context: RegistroInbox.Context) -> RegistroInbox.Row? {
            if ask.view == ItemPlace.View.blocked.rawValue { return RegistroInbox.blocked(entry, context: context) }
            // The route is asked only of what is on the page: here the place is enough.
            guard let row = RegistroInbox.row(entry, context: RegistroInbox.Context(now: context.now, heartbeat: context.heartbeat)),
                  row.place?.view == ask.view ?? ItemPlace.View.done.rawValue else { return nil }
            return row
        }
        let found = state.all.compactMap { entry -> (row: RegistroInbox.Row, at: Double)? in
            guard ask.project == nil || entry.item.owner.project == ask.project, matches(entry, words) else { return nil }
            guard let row = found(entry, ask, context) else { return nil }
            let person = isPerson(entry)
            if ask.by == "you", !person { return nil }
            if ask.by == "others", person { return nil }
            let at = entry.archive?.at ?? entry.settledAt ?? entry.closed?.at ?? entry.openedAt
            if let since = ask.since, at < since { return nil }
            if let outcome = ask.outcome, DoneOutcome.of(entry)?.rawValue != outcome { return nil }
            if let agent = ask.agent, agent != (entry.item.owner.role ?? entry.item.owner.project) { return nil }
            if let source = ask.source, row.facts?.source != source { return nil }
            return (row, at.timeIntervalSince1970)
        }.sorted { $0.at != $1.at ? $0.at > $1.at : $0.row.id > $1.row.id }
        var rest = found[...]
        if let before = ask.before.flatMap(cursor) {
            rest = found.drop { $0.at > before.at || ($0.at == before.at && $0.row.id >= before.id) }
        }
        let limit = min(DoneQuery.maxLimit, max(1, ask.limit ?? 50))
        let page = rest.prefix(limit)
        let next = rest.count > limit ? page.last.map { "\($0.at)|\($0.row.id)" } : nil
        let rows = page.compactMap { found in state[found.row.id].flatMap { entry in
            ask.view == ItemPlace.View.blocked.rawValue ? RegistroInbox.blocked(entry, context: context) : RegistroInbox.row(entry, context: context)
        } }
        return DonePage(rows: rows.map(RegistroInboxJSON.row), next: next, total: found.count)
    }

    static func matches(_ entry: RegistroState.Entry, _ words: [String]) -> Bool {
        guard !words.isEmpty else { return true }
        let parts = [entry.item.title, entry.item.detail ?? "", entry.item.owner.project, entry.item.owner.role ?? "",
                     entry.answer.map { ItemLog.label($0, entry) } ?? "", entry.result ?? ""] + entry.thread.map(\.message.text) + entry.signals.map(\.title)
        let text = parts.joined(separator: "\n").lowercased()
        return words.allSatisfy(text.contains)
    }

    /// Closed by the person: an answer, or a word from one of their devices.
    static func isPerson(_ entry: RegistroState.Entry) -> Bool {
        if entry.closed?.reason == .answered || entry.closed?.reason == .undone { return true }
        guard let by = entry.closedBy, entry.closed?.reason != .resolved, entry.closed?.reason != .superseded else { return false }
        if case .person = ItemActor(by) { return true }
        return false
    }
}
