import Foundation

/// What the person said on an item by one press, as the page shows it and as it
/// leaves. It waits six seconds where it was pressed (`HeldWords`), and until it
/// has left it is on this Mac and nowhere else: written down when it was pressed,
/// so that an app that dies in between has sent nothing and lost nothing.
public struct InboxSay: Codable, Sendable, Equatable {

    public enum Kind: String, Codable, Sendable {
        /// Their own words, from the field.
        case words
        /// One of its options.
        case option
        /// A decision already taken still stands.
        case prior
        /// The pictures it asked for.
        case pictures
        /// Given to an agent.
        case give
        /// «I already decided this», «Not mine».
        case already, notMine
        /// A request's card: its answer, or none to it (D345).
        case respond, skip, dismiss

        /// Pressed on a card, where what was marked stays marked.
        public var isCard: Bool { self == .respond || self == .skip || self == .dismiss }
    }

    public var kind: Kind
    /// The bubble's words.
    public var text: String
    /// The option's id, or the agent's.
    public var choice: String?
    /// Its pictures, by their names where this Mac keeps them.
    public var files: [String]
    public var pressed: Date
    /// Where it goes, as it was said when it was pressed.
    public var to: String
    /// The version of what it asks, as the person read it (D200).
    public var version: Int?
    /// A card's answer, in the form's own shape.
    public var response: Engine.JSON?

    public init(_ kind: Kind, text: String, choice: String? = nil, files: [String] = [], pressed: Date, to: String, version: Int? = nil, response: Engine.JSON? = nil) {
        self.version = version
        self.response = response
        self.kind = kind
        self.text = text
        self.choice = choice
        self.files = files
        self.pressed = pressed
        self.to = to
    }

    /// What it was pressed on, which decides the verb: an option answers, an agent
    /// is given it, and words are a message in the item's conversation, or an answer
    /// where that is all its machine takes. Nil: this machine takes no words on it.
    public static func verb(_ kind: Kind, on row: RegistroInboxJSON.RowPayload, can: Set<String>) -> RegistroAction.Verb? {
        let takes = Set(row.facts?.verbs ?? [])
        let says = can.contains("say") && takes.contains(RegistroAction.Verb.say.rawValue)
        // An older `lampd` says no verbs: it answers what needs the person.
        let answers = row.facts == nil ? row.section == "needsYou" : takes.contains(RegistroAction.Verb.answer.rawValue)
        switch kind {
        case .option: return answers ? .answer : nil
        case .give: return takes.contains(RegistroAction.Verb.give.rawValue) ? .give : nil
        case .respond, .skip, .dismiss:
            let verb: RegistroAction.Verb = kind == .respond ? .respond : kind == .skip ? .skip : .dismiss
            return can.contains("request") && takes.contains(verb.rawValue) ? verb : nil
        case .prior, .pictures: return answers ? .answer : says ? .say : nil
        case .words, .already, .notMine:
            return says ? .say : answers ? .answer : nil
        }
    }

    /// What leaves, with the pictures as its machine named them.
    public func action(item: String, on row: RegistroInboxJSON.RowPayload, can: Set<String>, files ids: [String]) -> RegistroAction? {
        guard let verb = Self.verb(kind, on: row, can: can) else { return nil }
        let files = ids.isEmpty ? nil : ids
        switch kind {
        case .option: return RegistroAction(item: item, verb: verb, option: choice, files: files, version: version)
        case .respond: return response.map { RegistroAction(item: item, verb: verb, response: $0) }
        case .skip, .dismiss: return RegistroAction(item: item, verb: verb)
        // An older machine keeps no words with a gift.
        case .give:
            // Who had it when it was read: the first gift stands (A-A09).
            return RegistroAction(item: item, verb: verb, text: can.contains("say") && !text.isEmpty ? text : nil, to: choice,
                                  holder: can.contains(InboxClose.word) ? row.facts?.holder ?? "" : nil)
        default: return RegistroAction(item: item, verb: verb, text: text.isEmpty ? nil : text, files: files, version: verb == .answer ? version : nil)
        }
    }

    /// What it was pressed on is not what the row asks now: it does not leave.
    public func changed(_ row: RegistroInboxJSON.RowPayload) -> Bool {
        RegistroInboxJSON.changed(RegistroAction(item: row.id, verb: .answer, version: version), row)
    }
}

/// What is said here and has not been heard back from its machine.
public struct InboxLocal: Codable, Sendable, Equatable {
    public enum Stage: String, Codable, Sendable {
        /// The six seconds.
        case held
        /// Nobody to send it to, or no link: the words are kept, and said to be.
        case kept
        /// Its pictures are on their way to the machine.
        case uploading
        /// Sent, and the machine has not said so yet. With no date it is still
        /// leaving: an app that dies then cannot say whether it went.
        case sent
    }

    public var say: InboxSay
    public var stage: Stage
    /// When it left, or why it did not.
    public var at: Date?
    public var why: String?
    /// The person's messages its machine already had when it left, by id: what is
    /// heard of after them is this one.
    public var known: [String]?
    /// Kept, and it may have arrived all the same: the link went while it left.
    public var maybe: Bool?

    public init(_ say: InboxSay, _ stage: Stage, at: Date? = nil, why: String? = nil, known: [String]? = nil, maybe: Bool? = nil) {
        self.say = say
        self.stage = stage
        self.at = at
        self.why = why
        self.known = known
        self.maybe = maybe
    }

    public typealias Row = RegistroInboxJSON.RowPayload

    /// On its way out, and nothing has answered yet.
    public var isLeaving: Bool { stage == .sent && at == nil }

    /// The person's messages a row shows, by id.
    public static func messages(of row: Row) -> [String] {
        (row.facts?.thread ?? []).filter { $0.message.by == "you" }.map(\.message.id)
    }

    /// The row shows what was said here: it arrived, whatever was heard of it.
    public func heard(in row: Row) -> Bool {
        if say.kind == .give { return row.facts?.givenTo == say.to }
        // Its words there are the engine's, not the button's.
        if say.kind.isCard { return row.facts?.request.map { $0.state != RequestState.pending.rawValue } ?? false || !new(in: row).isEmpty }
        return new(in: row).contains { Self.same($0.message.text, say.text) }
    }

    /// Another answer of the person's, from another device, came in its place.
    public func answeredElsewhere(in row: Row) -> Bool {
        say.kind != .give && !say.kind.isCard && !heard(in: row) && new(in: row).contains { $0.message.what == "answer" }
    }

    private func new(in row: Row) -> [ItemFacts.Message] {
        let known = Set(known ?? [])
        return (row.facts?.thread ?? []).filter { $0.message.by == "you" && $0.message.what != "spoke" && !known.contains($0.message.id) }
    }

    /// The same words, cut as a machine cuts them.
    private static func same(_ theirs: String, _ ours: String) -> Bool {
        let theirs = theirs.trimmed, ours = ours.trimmed
        return theirs == ours || (theirs.hasSuffix("…") && theirs.count > 100 && ours.hasPrefix(theirs.dropLast()))
    }

    /// The seconds left of the wait, at least one while it is held.
    public func left(_ now: Date) -> Int {
        let held = HeldWords(RegistroAction(item: "-", verb: .say), pressed: say.pressed)
        return max(1, held.left(now))
    }

    public func isDue(_ now: Date) -> Bool {
        stage == .held && now.timeIntervalSince(say.pressed) >= HeldWords.wait
    }

    /// On its way, as the list sees it: out of To do until the machine speaks.
    public var travels: Bool { stage != .kept }
}

/// What this Mac keeps of an item besides its machine's words: what is being
/// written, what was pressed and has not left, the reply already looked at.
public struct InboxDrafts: Codable, Sendable, Equatable {
    public var text: [String: String] = [:]
    /// The pictures beside the words being written, and those of its named slots.
    public var files: [String: [String]] = [:]
    public var slots: [String: [Int: String]] = [:]
    public var local: [String: InboxLocal] = [:]
    public var seen: [String: String] = [:]
    /// What is marked on a request's card, by item.
    public var cards: [String: CardDraft]?

    public init() {}

    /// What is read back after a crash or a quit: nothing leaves by itself. Words
    /// go back in the field; a choice is kept, and one press sends it.
    public func recovered() -> InboxDrafts {
        var out = self
        out.local = [:]
        for (item, held) in local {
            // Sent, as far as this Mac knows: its machine says the rest.
            if held.stage == .sent, held.at != nil { continue }
            // Leaving when the app died: kept, and said that it may have arrived.
            if held.isLeaving {
                out.local[item] = InboxLocal(held.say, .kept, known: held.known, maybe: true)
                continue
            }
            // Kept already, and not known to have stayed: it stays as it was.
            if held.stage == .kept, held.maybe == true {
                out.local[item] = held
                continue
            }
            if held.say.kind == .words {
                let written = [held.say.text, out.text[item] ?? ""].filter { !$0.isEmpty }.joined(separator: "\n")
                out.text[item] = written.isEmpty ? nil : written
                if !held.say.files.isEmpty { out.files[item] = held.say.files + (out.files[item] ?? []) }
            } else {
                out.local[item] = InboxLocal(held.say, .kept)
            }
        }
        return out
    }

    /// Every picture it still needs.
    public var kept: Set<String> {
        Set(files.values.flatMap { $0 } + slots.values.flatMap { $0.values } + local.values.flatMap(\.say.files))
    }

    public var isEmpty: Bool { text.isEmpty && files.isEmpty && slots.isEmpty && local.isEmpty && seen.isEmpty && (cards ?? [:]).isEmpty }
}
