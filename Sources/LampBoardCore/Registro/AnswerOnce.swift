import Foundation

/// One question from one turn is one item, and one answer is its answer (D206).
///
/// A question reaches the Registro by more than one road: the executor reads it
/// in a run's result, the net reads it again in the transcript, the agent may
/// also have written it with `lampd item`. A later reading of the same words is
/// not a second asking, and it takes no answer back. A second answer to what is
/// answered is refused, with the first one said, on every road.
extension RegistroState {

    /// Whether `item`, caught in a text at `at`, is the reading of words already
    /// in the Registro: the same conversation, said no later than the entry was
    /// closed, or before it opened. What was said after is asked anew.
    static func readAgain(_ entry: Entry, _ item: RegistroItem, at: Date) -> Bool {
        guard item.caught, item.kind != .problem, sameConversation(entry.item, item) else { return false }
        if let closed = entry.closed { return at <= closed.at }
        return at < entry.openedAt
    }

    /// Whether another conversation says the words of a question whose answer is
    /// still on its way to the one that asked: it is a question of its own, and
    /// that answer goes on.
    static func owedElsewhere(_ entry: Entry, _ item: RegistroItem) -> Bool {
        item.caught && !sameConversation(entry.item, item) && undelivered(entry) && !entry.delivery.dropped
    }

    /// What a conversation had asked properly (`lampd item new`) when it said its
    /// last words, and still had open then: whether anything, for the question the
    /// net would catch; which words, for a block that says them again. Asked of the
    /// moment they were said, not of the moment they are read: a question answered
    /// in between was asked all the same.
    public struct Asked: Sendable, Equatable {
        public var any = false
        public var words: Set<String> = []
        public init() {}
    }

    public static let askedWindow: TimeInterval = 30 * 60

    public func asked(by session: String, at: Date) -> Asked {
        var out = Asked()
        for entry in all where entry.item.source.via != "net" && entry.item.owner.chain.contains(session) {
            guard entry.item.kind == .question || entry.item.kind == .onlyYou || entry.item.waiting == .question || entry.item.waiting == .approval,
                  entry.closed.map({ at <= $0.at }) ?? true, at.timeIntervalSince(entry.item.createdAt) <= Self.askedWindow else { continue }
            out.any = true
            if !entry.item.caught { out.words.insert(TurnCapture.normal(entry.item.title)) }
        }
        return out
    }

    private static func sameConversation(_ a: RegistroItem, _ b: RegistroItem) -> Bool {
        let theirs = b.owner.chain + [b.source.session].compactMap { $0 }
        return (a.owner.chain + [a.source.session].compactMap { $0 }).contains { theirs.contains($0) }
    }

    /// An answer or an undo that has not arrived.
    static func undelivered(_ entry: Entry) -> Bool {
        (entry.closed?.reason == .answered || entry.closed?.reason == .undone) && !entry.delivery.delivered
    }
}

extension RegistroItem {
    /// Read in a text, by the net or the executor, and not written by its agent.
    var caught: Bool { source.via == "net" || source.via == "block" }

    /// What it asks, to tell the same write twice from another under its key: a
    /// retry says the same, whatever its dates.
    public var saying: String {
        ([kind.rawValue, title, step ?? ""] + options.map { "\($0.agentId)=\($0.label)" }).joined(separator: "\u{1F}")
    }

    /// This question again for a person who has the old one open, or put off: each
    /// option with an id of its own, so that a press on the old page, read before
    /// the change, is not an answer to this (`id@2`). Nil when it asks with the
    /// same options, or says none.
    public func askedAnew(over entry: RegistroState.Entry) -> RegistroItem? {
        func shape(_ options: [ItemOption]) -> Set<String> {
            Set(options.map { [$0.agentId, TurnCapture.normal($0.label), $0.onlyYou ? "only" : ""].joined(separator: "\u{1F}") })
        }
        guard entry.isOpen, !options.isEmpty, kind == .question || kind == .onlyYou, kind == entry.item.kind,
              shape(options) != shape(entry.item.options) else { return nil }
        var item = self
        item.options = options.map { option in
            var option = option
            option.id = "\(option.id)@\(entry.count + 1)"
            return option
        }
        return item
    }
}

extension ItemOption {
    /// The id its agent wrote: without what `askedAnew` added.
    public var agentId: String {
        guard let at = id.lastIndex(of: "@"), Int(id[id.index(after: at)...]) != nil else { return id }
        return String(id[..<at])
    }
}

extension RegistroState.Entry {

    /// Whether an answer given now is taken: open, or answered and not arrived in
    /// its time, which a newer answer replaces. A problem closes by its probe,
    /// never by an answer (§3.3); an answer to an older version of the item was
    /// read before the item last changed, and does not go (loopjacking, §7).
    func takesAnswer(seq: Int?, at: Date) -> Bool {
        guard item.kind != .problem else { return false }
        if let read = seq, let written = item.seq, read < written { return false }
        guard let closed else { return true }
        return RegistroState.undelivered(self) && at.timeIntervalSince(closed.at) >= ItemDelivery.patience
    }

    /// The answer as its agent knows it: an option's id as it wrote it, or words.
    public var agentAnswer: String? {
        answer.map { answer in item.options.first { $0.id == answer }?.agentId ?? answer }
    }

    /// The answer that stands, pressed again on the device that gave it: a retry.
    public func isRetry(option: String?, text: String?, device: String) -> Bool {
        closed?.reason == .answered && closedBy == device && answer == option ?? text
    }

    /// Why an answer is not taken, in the person's words, or nil.
    /// - Parameter stuck: the page says the answer it has did not arrive, and
    ///   offers to answer again.
    public func answerRefusal(option: String?, text: String?, seq: Int?, device: String, stuck: Bool, at: Date) -> String? {
        if isOpen, item.kind == .roleProposal, let why = RoleProposal.refusal(yes: option, from: device) { return why }
        if takesAnswer(seq: seq, at: at), isOpen || stuck {
            guard let option, !item.options.isEmpty, !item.options.contains(where: { $0.id == option }) else { return nil }
            return "that is not one of its options now: " + item.options.map { "\"\($0.label)\"" }.joined(separator: " or ")
        }
        if isRetry(option: option, text: text, device: device) { return nil }
        if item.kind == .problem { return "a problem closes when its check passes, not by an answer" }
        guard let closed else { return "it was written again after you read it" }
        guard closed.reason == .answered, let answer else { return "\(item.id) is closed already: \(CloseText.word(closed.reason).lowercased())" }
        return "already answered \"\(ItemLog.label(answer, self))\" from \(ItemWords.device(closedBy ?? "unknown")): that answer stands"
    }
}
