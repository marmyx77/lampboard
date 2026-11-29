import Foundation

/// The version of what an item asks (D200). Written again with a real change
/// (`ItemAsked`), an open item asks the new thing: its row and its page carry it,
/// what it asked before stays in the conversation, and an answer to the old one
/// is not an answer to the new one.
extension RegistroState.Entry {

    /// Why an answer read at `version` is not taken, or nil.
    public static let staleWhy = "the question changed after you read it: your words are kept here, not sent"

    /// Which version an answer was given to: what the app says; else what the
    /// option's id says (a row carries `a@2` for the option `a` of version 2, so
    /// that an app that knows nothing of versions says it all the same); else, for
    /// an option of an item that changed, the first. Words alone say nothing.
    public func read(option: String?, version: Int?) -> (option: String?, version: Int?) {
        guard let option else { return (nil, version) }
        if !item.options.contains(where: { $0.id == option }), let at = option.lastIndex(of: "@"),
           let said = Int(option[option.index(after: at)...]), said > 0 {
            return (String(option[..<at]), version ?? said)
        }
        return (option, version ?? (self.version > 1 ? 1 : nil))
    }

    /// Why this answer is not taken, or nil.
    public func stale(option: String?, version: Int?) -> String? {
        guard let said = read(option: option, version: version).version, said < self.version else { return nil }
        return Self.staleWhy
    }

    /// An option's id as the rows carry it.
    func rowId(_ option: ItemOption) -> String { version > 1 ? "\(option.id)@\(version)" : option.id }

    /// The words of an answer to an older version, kept and sent nowhere.
    func stale(option: String?, text: String?, version: Int?, at: Date, device: String) -> ItemMessage {
        let said = read(option: option, version: version)
        let label = said.option.map { id in
            before.last { $0.version == said.version }?.options.first { $0.id == id }?.label ?? id
        }
        let words = label ?? text ?? ""
        // The same words at the same version once, however often they are pressed.
        return ItemMessage(id: "stale-\(said.version ?? 0)-\(thread.filter { $0.message.what == "stale" }.firstIndex { $0.message.text == words && $0.message.version == said.version } ?? thread.count)",
                           by: "you", text: words, at: at, device: device, what: "stale", version: said.version)
    }

    /// The last this many versions with nothing said between them stay readable.
    static let askedKept = 5

    /// What it asked until now, as a message of its conversation.
    private var askedMessage: ItemMessage {
        var lines = [PlainText.line(item.title)]
        if !item.options.isEmpty { lines.append("Options: " + item.options.map(\.label).joined(separator: " / ")) }
        if let steps = item.steps, !steps.isEmpty { lines.append("Steps: " + steps.map(\.text).joined(separator: " / ")) }
        if let slots = item.slots, !slots.isEmpty { lines.append("Pictures: " + slots.joined(separator: " / ")) }
        return ItemMessage(id: "asked-\(version)", by: "agent", name: item.owner.role ?? item.author, text: lines.joined(separator: "\n"),
                           at: askedAt, what: "asked", version: version)
    }

    /// Written again by a `lampd` that counts versions, with a real change: asked
    /// anew. A problem asks nothing with options: its line is only the latest.
    mutating func ask(_ again: RegistroItem, at: Date) {
        if item.kind != .problem {
            thread.append(RegistroState.Word(askedMessage))
            let trailing = thread.reversed().prefix { $0.message.what == "asked" }.count
            if trailing > Self.askedKept { thread.remove(at: thread.count - trailing) }
            before = Array((before + [Asked(version: version, options: item.options)]).suffix(20))
            // Past any number 2.6.2 put in its options' ids (D206): a press on that page
            // must never read as this version's.
            version = max(version, item.options.compactMap(\.mark).max() ?? 0) + 1
            askedAt = at
            // It is the person's turn again: whatever was with the agent was about the question before.
            wroteBackAt = at
            // What would run, and by when, is the new question's, seen anew.
            item.act = again.act
            item.deadline = again.deadline
            deadlineOutcome = nil
            seenAt = nil
            item.seq = again.seq ?? item.seq
        }
        item.title = again.title
        item.detail = again.detail ?? item.detail
        if !again.options.isEmpty { item.options = again.options }
    }

    public struct Asked: Sendable, Hashable {
        public var version: Int
        public var options: [ItemOption]
    }

    /// Written again after it was answered, with other options, steps or pictures:
    /// another question, which the old answer does not answer. Other words or
    /// numbers alone are not: the answer stands, and says what it answered.
    public func askedAnew(by again: RegistroItem, at: Date) -> Bool {
        guard let closed, closed.reason == .answered, item.kind != .problem, again.edition != nil,
              at.timeIntervalSince(closed.at) <= RegistroState.answerWindow else { return false }
        return asked.shapeChanged(by: again)
    }

    /// «Answered on 28 Nov to: «…»», so that an agent can tell which question it
    /// was; nil while nothing is answered.
    public func answeredTo(_ now: Date = Date(), calendar: Calendar = .current) -> String? {
        guard let closed, closed.reason == .answered else { return nil }
        let f = DateFormatter()
        f.locale = Locale(identifier: "en_US_POSIX")
        f.calendar = calendar
        f.timeZone = calendar.timeZone
        f.dateFormat = calendar.isDate(closed.at, equalTo: now, toGranularity: .year) ? "d MMM" : "d MMM yyyy"
        return "Answered on \(f.string(from: closed.at)) to: «\(PlainText.line(item.title))»"
    }

    /// The answer that stood keeps its stage in the conversation when it stands no more.
    mutating func freezeAnswer() {
        guard closed?.reason == .answered, let i = thread.lastIndex(where: { $0.message.what == "answer" }) else { return }
        thread[i].way = delivery
        if !delivery.delivered { thread[i].way.dropped = true }
    }

    /// The words that went with a gift, as far as they got, before it is another's.
    mutating func freezeGift() {
        guard let i = giftWords else { return }
        thread[i].way = gift
        if !gift.delivered { thread[i].way.dropped = true }
    }

    /// The words of the gift that stands now.
    public var giftWords: Int? {
        guard let givenAt else { return nil }
        return thread.lastIndex { $0.message.what == ItemMessage.gift && $0.message.at == givenAt }
    }
}

extension RegistroInboxJSON {
    /// Whether an app holding words for a row must stop and say so: what they were
    /// written for is not what the row asks now.
    public static func changed(_ held: RegistroAction, _ row: RowPayload) -> Bool {
        guard let read = held.version, let now = row.facts?.version else { return false }
        return read < now
    }
}
