import Foundation

/// Choices that come together and go together (A-D11): the open ones of one visit, on the page
/// of any of them.
public struct CardBundle: Sendable, Equatable {

    public struct Member: Sendable, Equatable, Identifiable {
        public var id: String
        public var title: String
        public var options: [RequestCard.Option]
        public var picked: String?
        /// What the marked one does, or that none is.
        public var detail: String
    }

    public var title: String?
    public var summary: String?
    public var members: [Member]
    /// Each is marked here and all are sent at once: none writes words or stops work.
    public var isTogether: Bool

    /// Nil when there is nobody to be together with.
    /// - Parameter cards: the cards of the same machine, the shown one with them.
    public init?(of card: RequestCard, among cards: [RequestCard]) {
        guard let id = RequestCard.text(card.facts.bundle, "id"), card.isPending else { return nil }
        let here = cards.filter { $0.isPending && $0.isOpen && RequestCard.text($0.facts.bundle, "id") == id }
        guard here.count > 1, here.contains(where: { $0.row.id == card.row.id }) else { return nil }
        title = RequestCard.text(card.facts.bundle, "title")
        summary = RequestCard.text(card.facts.bundle, "summary")
        isTogether = here.allSatisfy(\.isPlainChoice)
        members = here.map { one in
            let options = one.options, picked = options.first { $0.id == one.draft.option && $0.off == nil }
            let does = picked.map { $0.effects.isEmpty ? "Does nothing" : $0.effects.map(\.text).joined(separator: ", ") }
            return Member(id: one.row.id, title: one.row.title, options: options, picked: picked?.id, detail: does ?? "Not chosen")
        }
    }

    public var chosen: Int { members.filter { $0.picked != nil }.count }
    public var isReady: Bool { isTogether && chosen == members.count }
    public var line: String { "\(chosen) of \(members.count)" }

    /// Each with its answer, when all are marked.
    public func answers(_ cards: [RequestCard]) -> [(row: RegistroInboxJSON.RowPayload, text: String, response: Engine.JSON)] {
        guard isReady else { return [] }
        return members.compactMap { member in
            guard let card = cards.first(where: { $0.row.id == member.id }), let option = member.picked,
                  case .say(.respond, let text, let response?)? = card.press(.option(option)) else { return nil }
            return (card.row, text, response)
        }
    }

    /// The proposal of each that has one.
    public var proposals: [(id: String, option: String)] {
        members.compactMap { member in member.options.first { $0.proposed && $0.off == nil }.map { (member.id, $0.id) } }
    }
}

extension RequestCard {
    /// Chosen by one press: nothing to write, nothing stopped.
    var isPlainChoice: Bool {
        guard case .decision(let decision) = body else { return false }
        return decision.options.count <= 4 && decision.options.allSatisfy { !opens($0, decision) }
    }
}
