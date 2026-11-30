import Foundation

extension RegistroInboxJSON.RowPayload {

    /// Where the row stands in the three views: what its machine says, or, from a
    /// `lampd` that does not say, what its section amounts to. A word this reader
    /// does not know is the same as none.
    public var stand: ItemPlace {
        if let place, ItemPlace.View(rawValue: place.view) != nil, ItemAsk(rawValue: place.kind) != nil { return place }
        return derivedStand
    }

    public var view: ItemPlace.View { ItemPlace.View(rawValue: stand.view) ?? .todo }
    public var ask: ItemAsk { ItemAsk(rawValue: stand.kind) ?? .know }
    public var group: ItemPlace.Group? { ItemPlace.Group(rawValue: stand.group) }

    private var derivedStand: ItemPlace {
        let ask = derivedAsk
        let told: Set<String> = [ItemKind.decided.rawValue, ItemKind.delivered.rawValue, ItemKind.readyToTry.rawValue]
        func todo() -> ItemPlace {
            switch ask {
            case .decide: return ItemPlace(ask, .todo, .decide)
            case .do: return ItemPlace(ask, .todo, .do)
            case .know: return ItemPlace(ask, .todo, .know)
            }
        }
        switch section {
        case "needsYou":
            return facts?.delivery?.kind == .stuck ? ItemPlace(ask, .waiting, .stuck) : todo()
        case "broken":
            return ask == .know && ItemPage.isInHand(facts) ? ItemPlace(ask, .waiting, .agent) : todo()
        case "fyi":
            return kind == ItemKind.delivered.rawValue && verified != true ? ItemPlace(ask, .waiting, .check) : ItemPlace(ask, .done, .told)
        default:
            let person = closeReason == CloseReason.answered.rawValue || closeReason == CloseReason.undone.rawValue
            if person, facts?.delivery?.kind == .waiting { return ItemPlace(ask, .waiting, .agent) }
            if told.contains(kind ?? ""), !person { return ItemPlace(ask, .done, .told) }
            return ItemPlace(ask, .done, person ? .answered : .closed)
        }
    }

    private var derivedAsk: ItemAsk {
        switch kind.flatMap(ItemKind.init(rawValue:)) {
        case .question?, .roleProposal?: return .decide
        case .onlyYou?, .blocked?: return (options ?? []).isEmpty ? .do : .decide
        case .problem?, .quotaExhausted?: return facts?.hand == true || facts?.step != nil ? .do : .know
        case .decided?, .delivered?, .readyToTry?: return .know
        case nil: return section == "needsYou" ? ((options ?? []).isEmpty ? .do : .decide) : .know
        }
    }

    /// The account, where it is not the person's own.
    public var otherAccount: String? { ["default", "personal", "", "-"].contains(account) ? nil : account }

    /// The last thing the person said on it, as the row quotes it.
    public var lastWords: String? {
        if let word = facts?.thread?.last(where: { $0.message.by == "you" && $0.message.what != "spoke" && $0.message.what != "takeback" && $0.message.what != "stale" }) {
            return word.message.text.isEmpty ? ((word.message.files ?? []).isEmpty ? nil : "screenshots") : word.message.text
        }
        return facts?.answer
    }

    /// The moment a snooze ends, when it is one.
    public var backAt: Date? { facts?.timeline?.last { $0.until != nil }?.until }

    /// An agent wrote back after the person did: the message's id.
    public var replyId: String? { reply?.id }

    /// An agent wrote back after the person did.
    public var reply: ItemMessage? {
        guard view == .todo, let thread = facts?.thread, let last = thread.last?.message, last.by == "agent", last.read != true, last.what != "asked",
              thread.contains(where: { $0.message.by == "you" }) else { return nil }
        return last
    }
}
