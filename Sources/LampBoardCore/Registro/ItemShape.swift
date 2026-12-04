import Foundation

/// One step of what the person is asked to do, in order.
public struct ItemStep: Codable, Sendable, Hashable {
    public var text: String
    public var note: String?
    public var command: String?
    public var link: ItemLink?
    /// `person`, or `agent`: the agent does this one.
    public var who: String?

    public init(text: String, note: String? = nil, command: String? = nil, link: ItemLink? = nil, who: String? = nil) {
        self.text = text
        self.note = note
        self.command = command
        self.link = link
        self.who = who
    }

    /// Why it is not a step, or nil.
    public var problem: String? {
        if text.trimmed.isEmpty || text.count > 200 { return "a step says what to do, in at most 200 characters" }
        if (note ?? "").count > 300 { return "a step's note is at most 300 characters" }
        if let command, command.trimmed.isEmpty || command.count > 2000 { return "a step's command is at most 2000 characters" }
        if let who, who != "person", who != "agent" { return "a step is done by person or agent" }
        if let link, link.address == nil { return "a step's link is a web address" }
        return nil
    }
}

/// Hours in which the person should not be doing it.
public struct ItemWindow: Codable, Sendable, Hashable {
    public var from: String
    public var to: String
    /// The zone its hours are in; without one, the person's.
    public var zone: String?
    /// What it is, in a few words: «after the final».
    public var label: String?

    /// `15:00-22:00`, and what comes after it is its label; or nil.
    public init?(_ text: String, zone: String? = nil) {
        let words = text.trimmed.split(maxSplits: 1, whereSeparator: \.isWhitespace).map(String.init)
        guard let hours = words.first else { return nil }
        let label = words.count > 1 ? words[1].trimmed : nil
        guard (label ?? "").count <= 40 else { return nil }
        let parts = hours.split(whereSeparator: { $0 == "-" || $0 == "–" }).map { $0.trimmingCharacters(in: .whitespaces) }
        guard parts.count == 2, parts.allSatisfy(Self.isClock), parts[0] != parts[1] else { return nil }
        from = parts[0]
        to = parts[1]
        self.zone = zone
        self.label = label
    }

    /// The next moment the window ends after `now`: across midnight, and across a
    /// change of the clocks. An hour the clocks skip is the moment after it; one
    /// that comes twice is the second, when the window is over for sure.
    public func nextEnd(after now: Date, calendar: Calendar) -> Date? {
        var calendar = calendar
        if let zone = zone.flatMap(TimeZone.init(identifier:)) { calendar.timeZone = zone }
        let clock = to.split(separator: ":").compactMap { Int($0) }
        guard clock.count == 2 else { return nil }
        return calendar.nextDate(after: now, matching: DateComponents(hour: clock[0], minute: clock[1], second: 0),
                                 matchingPolicy: .nextTime, repeatedTimePolicy: .last)
    }

    static func isClock(_ text: String) -> Bool {
        let parts = text.split(separator: ":", omittingEmptySubsequences: false)
        guard parts.count == 2, parts.allSatisfy({ $0.count == 2 }), let h = Int(parts[0]), let m = Int(parts[1]) else { return false }
        return (0..<24).contains(h) && (0..<60).contains(m)
    }
}

/// A decision already taken that may settle this one.
public struct ItemPrior: Codable, Sendable, Hashable {
    public var item: String
    public var text: String
    public var at: Date
    public init(item: String, text: String, at: Date) {
        self.item = item
        self.text = text
        self.at = at
    }
}

/// Another sign of the same cause: an item of its own that was joined to this one.
public struct ItemSignal: Codable, Sendable, Hashable {
    public var identity: String
    public var title: String
    public var count: Int
    public var last: Date
    public init(identity: String, title: String, count: Int = 1, last: Date) {
        self.identity = identity
        self.title = title
        self.count = count
        self.last = last
    }
}

/// What an item asks of the person. Derived from its kind and from what it
/// carries, for every kind there is: nothing is stored, so old items have one.
public enum ItemAsk: String, Codable, Sendable, CaseIterable {
    case decide, `do`, know

    public static func of(_ item: RegistroItem) -> ItemAsk {
        let acts = !(item.steps ?? []).isEmpty || !(item.slots ?? []).isEmpty
        switch item.kind {
        // A team's chat asks a reply, nothing to decide (row 53).
        case .question: return (acts || item.id.hasPrefix(PersonsWords.chatItem)) && item.options.isEmpty ? .do : .decide
        case .roleProposal: return .decide
        case .onlyYou, .blocked: return item.options.isEmpty ? .do : .decide
        case .problem, .quotaExhausted: return item.asksAHand || acts ? .do : .know
        case .decided, .delivered, .readyToTry: return .know
        }
    }
}

/// What an item asks, put in the form two writings of it are compared in: its
/// question, options, steps and pictures, with case, spaces and punctuation left
/// out. What a writing does not say it leaves as it was.
public struct ItemAsked: Sendable, Hashable {
    public var question: String
    public var options: [String]?
    public var steps: [String]?
    public var slots: [String]?

    public init(_ item: RegistroItem) {
        question = Self.plain(item.title)
        options = item.options.isEmpty ? nil : item.options.map { Self.join([$0.agentId, Self.plain($0.label), $0.onlyYou ? "only" : ""]) }.sorted()
        let said = item.steps ?? item.step.map { [ItemStep(text: "", command: $0)] }
        steps = said.map { $0.map { Self.join([Self.plain($0.text), $0.command?.trimmed ?? "", $0.link?.url ?? "", $0.who ?? "person"]) } }
        slots = item.slots.map { $0.map(Self.plain) }
    }

    /// A title as it is compared.
    static func words(_ title: String) -> String { plain(title) }

    /// Letters and digits, in lower case, one space between words: a number is part
    /// of what is asked.
    static func plain(_ text: String) -> String {
        String(text.lowercased().unicodeScalars.map { CharacterSet.alphanumerics.contains($0) ? Character($0) : " " })
            .split(separator: " ").joined(separator: " ")
    }

    private static func join(_ parts: [String]) -> String { parts.joined(separator: "\u{1F}") }

    /// The same item written again: what it says now, what it does not say kept.
    func told(_ item: RegistroItem) -> ItemAsked {
        var next = ItemAsked(item)
        next.options = next.options ?? options
        next.steps = next.steps ?? steps
        next.slots = next.slots ?? slots
        return next
    }

    func changed(by item: RegistroItem) -> Bool { told(item) != self }

    /// Other options, steps or pictures: another question, whatever its words.
    func shapeChanged(by item: RegistroItem) -> Bool {
        let next = told(item)
        return next.options != options || next.steps != steps || next.slots != slots
    }
}

extension RegistroItem {
    /// The same item told again with more: what is new, what is not said kept.
    mutating func take(_ again: RegistroItem) {
        steps = again.steps ?? steps
        slots = again.slots ?? slots
        estimate = again.estimate ?? estimate
        notBetween = again.notBetween ?? notBetween
        prior = again.prior ?? prior
        suggested = again.suggested ?? suggested
        related = again.related ?? related
        visit = again.visit ?? visit
        closesWhen = again.closesWhen ?? closesWhen
        links = again.links ?? links
        rule = again.rule ?? rule
        lacks = again.lacks
    }
}

/// Where a row stands in the new Inbox: the view, and its section there.
public struct ItemPlace: Codable, Sendable, Hashable {
    public enum View: String, Sendable { case todo, waiting, done, expired, archived, blocked, runs }
    public enum Group: String, Sendable { case decide, `do`, know, stuck, agent, check, later, answered, closed, told, expired, archived, blocked, runs }

    public var kind: String
    public var view: String
    public var group: String
    /// No word back: the apps fold it at the foot of its group.
    public var folded: Bool?

    public init(_ kind: ItemAsk, _ view: View, _ group: Group, folded: Bool? = nil) {
        self.kind = kind.rawValue
        self.view = view.rawValue
        self.group = group.rawValue
        self.folded = folded
    }

    /// Time moves nothing to done: only an agent's word, a check, or the person.
    /// - Parameters:
    ///   - inHand: somebody is on it: its conversation runs.
    ///   - historical: a question overtaken by a newer word of the person's (A-I18).
    ///   - withAgent: a request another agent answers first (A-I21).
    /// - Parameter held: the work on it was refused at its start (its folder gone, say): the
    ///   person's words wait on nobody who can read them, and it is theirs to do (item 55).
    public static func of(_ entry: RegistroState.Entry, trip: ItemTrip?, inHand: Bool, withAgent: Bool = false, historical: Bool = false, held: Bool = false,
                          now: Date) -> ItemPlace {
        let ask = ItemAsk.of(entry.item)
        let folded = trip?.state == ItemTrip.noWord ? true : nil
        if trip?.kind == .stuck { return ItemPlace(ask, .waiting, .stuck) }
        if let closed = entry.closed {
            let person = closed.reason == .answered || closed.reason == .undone
            if entry.isPending { return ItemPlace(ask, .waiting, .agent, folded: folded) }
            // Not Done: nothing of it was decided.
            if [.taskClosed, .staleTarget, .lapsed].contains(closed.reason) { return ItemPlace(ask, .expired, .expired) }
            if [.decided, .delivered, .readyToTry].contains(entry.item.kind), !person { return ItemPlace(ask, .done, .told) }
            return ItemPlace(ask, .done, person ? .answered : .closed)
        }
        // Put away: not answered and not done (D350).
        if entry.archive != nil { return ItemPlace(ask, .archived, .archived) }
        if let until = entry.snoozedUntil, until > now { return ItemPlace(ask, .waiting, .later) }
        switch entry.item.kind {
        case .delivered where !entry.item.verified: return ItemPlace(ask, .waiting, .check)
        case .decided, .delivered, .readyToTry: return ItemPlace(ask, .done, .told)
        default: break
        }
        if entry.isWithAgent || withAgent {
            // Nobody can take it while its work cannot start: the person's, to start it again or to fix what stops it.
            if held { return ItemPlace(.do, .todo, .do) }
            return ItemPlace(ask, .waiting, .agent, folded: folded)
        }
        // Its writer says the person acts: theirs to do, whatever conversation of its project runs.
        if entry.item.acts == ItemActs.person { return ItemPlace(.do, .todo, .do) }
        // Its agent answered the newer word, and asked nothing again.
        if historical { return ItemPlace(ask, .waiting, .agent, folded: true) }
        if ask == .know, inHand { return ItemPlace(ask, .waiting, .agent) }
        let group: Group = switch ask { case .decide: .decide; case .do: .do; case .know: .know }
        return ItemPlace(ask, .todo, group)
    }
}
