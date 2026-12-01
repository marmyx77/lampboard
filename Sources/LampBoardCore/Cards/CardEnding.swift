import Foundation

/// How a request ended without the answer it asked for: never drawn as done (A-I11 to A-I17,
/// A-D05, A-D09).
public struct RequestEnding: Sendable, Equatable {
    /// The chip's, and the box's title.
    public var word: String
    public var text: String
    /// What took its place.
    public var shows: String?
    /// Opened again it asks again; a choice whose effects ran is not asked again (A-D07).
    public var reopens: Bool

    public init(_ word: String, _ text: String, shows: String? = nil, reopens: Bool = true) {
        self.word = word
        self.text = text
        self.shows = shows
        self.reopens = reopens
    }

    /// Nil while it is pending, and where it was answered.
    /// - Parameter name: its agent.
    public init?(_ facts: RequestFacts?, name: String) {
        guard let facts, facts.v == RequestFacts.version, facts.state != RequestState.pending.rawValue else { return nil }
        if let execution = RequestCard.text(facts.result, "execution"), execution != DecisionState.succeeded.rawValue {
            let runs = RequestCard.list(facts.result, "effects")
            let done = runs.filter { RequestCard.text($0, "status") == "executed" }.count
            self.init(done == 0 ? "Not done" : "Partly done", "\(done) of \(runs.count) done. \(name) is told.", reopens: false)
            return
        }
        guard let outcome = RequestCard.text(facts.result, "outcome") else { return nil }
        let reason = RequestCard.text(facts.result, "reason")
        let said = reason.map { " \"\($0)\"" } ?? ""
        switch outcome {
        case "skipped": self.init("Skipped", "Skipped by you.\(said) \(name) decides, or drops it.")
        case "cancelled": self.init("Cancelled", "Cancelled: no answer is coming.\(said)")
        case "withdrawn": self.init("Withdrawn", "\(name) took it back before you answered.")
        case "superseded_by_newer_interaction", "superseded_by_newer_request":
            self.init("Replaced", "Replaced by a newer question from \(name).", shows: RequestCard.text(facts.result, "supersededBy"))
        case "superseded_by_comment": self.init("You spoke after it", "It closed on your words, not on an agent's.")
        case "task_closed": self.init("Closed with its task", "Its task ended, so nobody needs the answer.")
        case "stale_target": self.init("Changed under it", "What it is about changed before you answered. Nothing was approved. \(name) is told to ask again.")
        case "answered_in_words": self.init("Answered in words", reason.map { "You: \"\($0)\". No yes and no no: \(name) reads your words." } ?? "\(name) reads your words.")
        case "dismissed" where facts.kind == Engine.RequestKind.decision.rawValue: self.init("None of these", "Nothing of it was done.\(said) \(name) is told.")
        case "expired":
            switch reason {
            case "target_gone": self.init("Expired", "What it was about is gone. Nothing happened.")
            case "target_completed": self.init("Expired", "What it was about was already done, so it closed by itself. Nothing happened.")
            default: self.init("Expired", "Nobody chose in time. Nothing happened.")
            }
        default: return nil
        }
    }
}

/// Why an answer was not taken, as its card says it (A-I34).
public struct CardNote: Sendable, Equatable {
    public enum Tone: String, Sendable { case plain, bad, warn, good }
    public enum Icon: Sendable { case know, wait, moon, check }
    public var tone: Tone
    public var icon: Icon
    public var title: String
    public var text: String
    public var button: (title: String, act: CardAct)?

    public init(_ tone: Tone, _ icon: Icon, _ title: String, _ text: String = "", button: (title: String, act: CardAct)? = nil) {
        self.tone = tone
        self.icon = icon
        self.title = title
        self.text = text
        self.button = button
    }

    public static func == (a: CardNote, b: CardNote) -> Bool {
        a.tone == b.tone && a.icon == b.icon && a.title == b.title && a.text == b.text && a.button?.title == b.button?.title && a.button?.act == b.button?.act
    }
}

extension RequestCard {

    /// What its machine refused, in words that say what to do.
    public func note(_ refused: ItemRefusal) -> CardNote {
        let text = refused.why.split(separator: "\n").map(String.init).joined(separator: " ")
        let whole = (text.first.map { $0.uppercased() + text.dropFirst() } ?? "") + (text.hasSuffix(".") ? "" : ".")
        switch refused.code {
        case .alreadyAnswered?:
            let mine = refused.by.map { ["iPhone", "iPad", "Mac"].contains($0) } ?? false
            let from = refused.by.map { mine ? " from your \($0)" : " from \($0)" } ?? "", at = refused.at.map { " at \(words.when($0))" } ?? ""
            let said = refused.answer?.nilIfEmpty.map { (mine ? "The \(refused.by ?? "") said" : "It was answered") + " \"\($0)\". " } ?? ""
            return CardNote(.plain, .know, "Already answered\(from)\(at)", said + "That one counts. What you marked is kept here, not sent.",
                            button: isPending ? nil : ("See that answer", .show(row.id)))
        case .closed? where row.closeReason == CloseReason.staleTarget.rawValue:
            return CardNote(.warn, .know, "What it is about changed", whole)
        case .closed? where row.closeReason == CloseReason.taskClosed.rawValue:
            return CardNote(.plain, .know, "Its task has ended", "The answer would change nothing, so it was not recorded.")
        case .closed?, .stale?: return CardNote(.warn, .know, "It is closed", whole)
        default: return CardNote(.bad, .know, "Not recorded", whole)
        }
    }

    /// What is said over the card, in order.
    public var notes: [CardNote] {
        guard isPending else { return [] }
        let name = here.name
        var out: [CardNote] = []
        if isSetAside, draft.answering != true {
            return [CardNote(.plain, .moon, "You can still answer", "It asks for nothing and reminds you of nothing.", button: isOpen ? ("Answer it", .answerIt) : nil)]
        }
        if body == .unreadable { return [] }
        if isSentBack {
            let words = Self.text(facts.result, "reason").map { "\"\($0)\". " } ?? ""
            out.append(CardNote(.plain, .wait, "You asked for changes", "\(words)\(name) has your words. You can still say yes or no to it as it is."))
        }
        if isPreparing { out.append(CardNote(.plain, .wait, "Preparing…", "\(name) is still saving its work. Yes opens when it has finished; no works now.")) }
        if isStale {
            out.append(CardNote(.warn, .know, "\(about?.name ?? "It") changed after this question", "Nothing was approved, and a yes to it is off. Ask \(name) on what is there now.",
                                button: ("Ask \(name) again", .askAgain)))
        }
        // A proposal to put cards away says it in its own words, above its cards (D420).
        if let first = movedItems.first, !isTidy {
            let off = options.filter { $0.off != nil }.count
            out.append(CardNote(.warn, .know, "\(title(first)) changed after this was proposed",
                                off == 0 ? "No choice depends on it as it was." : "\(off == 1 ? "One choice is" : "\(off) choices are") off until \(name) proposes again.",
                                button: ("Ask \(name) to propose again", .askAgain)))
        }
        return out
    }
}

extension RequestCard {
    /// Beside the item's own details: what its agent will read, and what was written where it
    /// cannot be read.
    public var details: [InboxItem.Detail] {
        var out: [InboxItem.Detail] = []
        if case .questions(let set) = body { out.append(.init("Size", "\(set.questions.count) asked, 64 at most in one card")) }
        if let reads { out.append(.init("What \(here.name) reads", reads, code: true)) }
        if body == .unreadable, let payload = facts.payload {
            let encoder = JSONEncoder()
            encoder.outputFormatting = [.prettyPrinted, .sortedKeys, .withoutEscapingSlashes]
            if let data = try? encoder.encode(payload) { out.append(.init("What was written", String(decoding: data.prefix(8000), as: UTF8.self), code: true)) }
        }
        return out
    }
}
