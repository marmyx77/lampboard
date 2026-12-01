// The verbs of the menu to close, who may be withdrawn in bulk and why a card is here are
// ported from Paperclip (github.com/paperclipai/paperclip), ui/src/lib/attention-close.ts
// (attentionCanWithdraw, planStaleWithdraw) and ui/src/lib/attention-views.ts (attentionWhyMe)
// at dadbc495. MIT, Copyright (c) 2025 Paperclip AI. Changed: one person; agents where
// theirs are people; what cannot be withdrawn says what to do instead. See
// Ported/PAPERCLIP.md.
import Foundation

/// The menu to close an item (A-A10): what can be done with it, each with what it does.
public struct InboxClose: Sendable, Equatable {

    public typealias Row = RegistroInboxJSON.RowPayload

    public enum Entry: Sendable, Equatable {
        case archive, snooze, give, withdraw
        /// Cannot be withdrawn: what to do instead.
        case noWithdraw(String)
        case more(ItemButton)
        case line

        public var title: String {
            switch self {
            case .archive: return "Archive until it changes"
            case .snooze: return "Not now…"
            case .give: return "Give to an agent…"
            case .withdraw: return "Withdraw…"
            case .noWithdraw: return "Withdraw"
            case .more(let button): return button.title
            case .line: return ""
            }
        }
    }

    public let entries: [Entry]

    /// - Parameter item: the item as its page is drawn.
    public init(_ item: InboxItem) {
        func has(_ verb: RegistroAction.Verb) -> Bool { item.new(verb, Self.word) }
        guard item.isOpen, item.here.can.contains(Self.word) else {
            entries = []
            return
        }
        var out: [Entry] = []
        if has(.archive) { out.append(.archive) }
        if item.view == .todo, item.has(.snooze), item.row.deadline == nil { out.append(.snooze) }
        if !item.give.isEmpty { out.append(.give) }
        // What the page has under «More», in its own order: nothing of it is lost here.
        let more = item.more.filter { $0.act != .popGive }
        if !more.isEmpty {
            out.append(.line)
            out += more.map(Entry.more)
        }
        if has(.withdraw) { out += [.line, .withdraw] }
        else if let why = item.row.facts?.noWithdraw, item.row.ask != .know { out += [.line, .noWithdraw(why)] }
        entries = out
    }

    /// What a machine that takes any of it says in `can`.
    public static let word = "archive"

    /// «Withdraw it. Closed for everyone, coder is told.»
    public static func withdrawTitle(_ item: InboxItem) -> String {
        "Withdraw it. Closed for everyone, \(item.row.facts?.route?.kind == ItemRoute.State.none ? "nobody" : item.name) is told."
    }

    // MARK: - Why it is here

    /// One line beside the button (A-A07).
    public static func why(_ row: Row) -> String? {
        guard row.view == .todo || row.group == .later, let facts = row.facts else { return nil }
        if facts.cameBackAt != nil { return "It changed, so it is back." }
        if row.stale == .unowned { return "Nobody took it in 7 days, so it came to you." }
        if let why = facts.why { return why }
        // Moved up to the person because nobody answered: lampd's sentence of why (A-A06).
        if facts.givenTo == "you", let moved = facts.thread?.last(where: { $0.message.what == "escalated" })?.message.text { return moved }
        if facts.givenTo == "you" { return "You took it." }
        // Who it is in front of, first match (A-A07): the cap's owner first, then each kind's own word.
        let reason = facts.whyYou.flatMap(ItemAudience.Reason.init(rawValue:))
        if reason == .budgetOwner { return "You own budget escalation: only you raise the cap." }
        switch row.kind.flatMap(ItemKind.init(rawValue:)) {
        case .roleProposal?: return "New roles are always yours."
        case .onlyYou?: return "Only you can do it."
        case .blocked?: return row.directorUnseen ? "Its manager has not seen it." : "Only you can end it."
        case .quotaExhausted?: return "Your account."
        case .problem?: return row.ask == .know ? "Nobody is responsible for it." : "It asks a hand."
        default: return reason.flatMap { $0 == .escalationOwner ? nil : $0.text }.map { $0 + "." } ?? "Sent to you."
        }
    }

    /// «Who may answer», under the why (A-U05): lampd's words of a request's rule, and what narrowed it.
    public static func mayAnswer(_ row: Row) -> String? {
        guard let said = row.facts?.request?.mayAnswer, row.facts?.request?.state == RequestState.pending.rawValue else { return nil }
        return [said.summary, said.note].compactMap { $0 }.joined(separator: " ")
    }

    // MARK: - Those with nothing new

    /// «Withdraw all of these»: what leaves and what stays, listed before it is done.
    public struct Plan: Sendable, Equatable {
        public var withdraws: [Row]
        /// They need the person's answer, or have none to withdraw.
        public var stays: [Row]
        public var title: String { "Withdraw \(withdraws.count) of \(withdraws.count + stays.count)" }

        public static let goes = "Closed for everyone, its agent is told", stay = "Stays: it needs your answer"

        /// «2 withdrawn, 1 closed by somebody first, 1 left: it needs your answer».
        public static func said(withdrawn: Int, first: Int, left: Int) -> String {
            var parts = ["\(withdrawn) withdrawn"]
            if first > 0 { parts.append("\(first) closed by somebody first") }
            if left > 0 { parts.append("\(left) left: \(left == 1 ? "it needs" : "they need") your answer") }
            return parts.joined(separator: ", ")
        }
    }

    /// A required answer never leaves in bulk.
    public static func plan(_ rows: [Row], can: (Row) -> Bool) -> Plan {
        let goes = rows.filter { can($0) && $0.facts?.verbs.contains(RegistroAction.Verb.withdraw.rawValue) == true && $0.stale != .expiring }
        let ids = Set(goes.map(\.id))
        return Plan(withdraws: goes, stays: rows.filter { !ids.contains($0.id) })
    }
}

/// By when the person wants to decide it, as the page offers it (A-A28).
public struct InboxWhen: Sendable, Equatable {
    /// `today`, `this_week`, `whenever`, a day.
    public var chosen: String
    /// «events said this week, you changed it»; nil when the person never was told.
    public var said: String?

    public static let choices = ItemTriage.words

    public init(_ row: RegistroInboxJSON.RowPayload, calendar: Calendar = .current) {
        chosen = row.facts?.decideBy?.by ?? "whenever"
        func who(_ triage: ItemTriage) -> String { ItemWords.device(triage.who) }
        if let agents = row.facts?.agentSaid {
            said = "\(who(agents)) said \(ItemTriage.label(agents.by, calendar: calendar).lowercased()), you changed it"
        } else if let triage = row.facts?.decideBy, !triage.isPersons {
            said = "\(who(triage)) set it: \(ItemTriage.label(triage.by, calendar: calendar).lowercased())"
        }
    }

    /// The day of one set to a day, for its field.
    public func day(calendar: Calendar) -> Date? { ItemTriage.day(chosen, calendar: calendar) }

    public static func text(_ day: Date, calendar: Calendar) -> String {
        let c = calendar.dateComponents([.year, .month, .day], from: day)
        return String(format: "%04d-%02d-%02d", c.year ?? 0, c.month ?? 0, c.day ?? 0)
    }
}
