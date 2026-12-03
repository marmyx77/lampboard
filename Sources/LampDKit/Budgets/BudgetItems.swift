import Foundation
import LampBoardCore

/// The items of the caps: one that asks, at the cap; one that tells, at the warning.
enum BudgetItems {
    static let keep = "keep"
    static let raisePrefix = "raise:"
    /// Budget items are the person's alone to answer: an agent's `item answer` is refused.
    static func isBudget(_ item: String) -> Bool { ItemReserved.isCard(item) }

    /// What of a card the person reads and presses: kept in the store with the
    /// incident, and compared before an answer is taken. A card that says something
    /// else than what `lampd` wrote is not the card that was answered.
    static func card(_ item: RegistroItem) throws -> String {
        let shown = Shown(title: item.title, detail: item.detail, kind: item.kind.rawValue, options: item.options, steps: item.steps?.count ?? 0,
                          step: item.step, why: item.why, ifNothing: item.ifNothing, link: item.link.map { "\($0)" })
        return String(decoding: try RunCosts.encoder.encode(shown), as: UTF8.self)
    }

    private struct Shown: Codable {
        var title: String, detail: String?, kind: String, options: [ItemOption], steps: Int
        var step: String?, why: String?, ifNothing: String?, link: String?
    }

    static func isWhole(_ entry: RegistroState.Entry, card: String?) -> Bool { card != nil && (try? Self.card(entry.item)) == card }

    /// What an answer asks; nil for one that is none of the card's.
    enum Answer: Equatable { case keep, raise(Int) }

    static func answer(_ entry: RegistroState.Entry, card: String?) -> Answer? {
        guard isWhole(entry, card: card), let said = entry.answer,
              entry.item.options.contains(where: { $0.id == said }) else { return nil }
        if said == keep { return .keep }
        return said.hasPrefix(raisePrefix) ? Int(said.dropFirst(raisePrefix.count)).map(Answer.raise) : nil
    }

    /// BudgetPolicy.refusal's own sentence of held room, as a sentence.
    static func heldWords(_ policy: BudgetPolicy) -> String {
        let said = "what is left of \(policy.scope.words)'s cap (\(policy.said(policy.amount))) is held by runs that go on"
        return said.prefix(1).uppercased() + said.dropFirst() + "."
    }

    static func item(id: String, threshold: BudgetIncident.Threshold, policy: BudgetPolicy, observed: BudgetObserved, reserve: Int = 0, at: Date) -> RegistroItem? {
        let project = policy.scope.project.isEmpty ? (policy.scope.kind == .account ? policy.scope.account : "machine") : policy.scope.project
        let owner = ItemOwner(project: project, role: policy.scope.role.isEmpty ? nil : policy.scope.role)
        let spent = policy.said(observed.total)
        let key = ItemReserved.key(id)
        // A role's cap says what it does not count, so its figure and the role's page agree (J6).
        let apart = policy.apartWords(observed).map { " " + $0 } ?? ""
        switch threshold {
        case .soft:
            return RegistroItem(id: id, kind: .decided, title: "\(policy.scope.words): \(spent) of \(policy.said(policy.amount)), past \(policy.warnPercent)%",
                                detail: "The cap is \(policy.words). Nothing was stopped." + apart, owner: owner, account: policy.scope.account.isEmpty ? "default" : policy.scope.account,
                                author: "lampd", source: ItemSource(text: policy.words, via: "budget"), createdAt: at, identityKey: key)
        case .hard:
            let to = policy.suggested(observed)
            // Under the cap, its room is held by runs at work (D258): the card says so, and nothing is stopped.
            let held = observed.total < policy.amount && observed.held > 0 && !policy.unpricedBlocks(observed)
            // G7: a run whose share does not fit in what is left waits for a raise, or for the window.
            let short = !held && reserve > 0 && observed.total < policy.amount && observed.ledger + reserve > policy.amount
            let raise = short ? max(to, policy.suggested(BudgetObserved(ledger: observed.ledger + reserve, windowStart: observed.windowStart, windowEnd: observed.windowEnd))) : to
            return RegistroItem(id: id, kind: .onlyYou,
                                title: held ? "what is left of \(policy.scope.words)'s cap is held by runs at work: \(spent) of \(policy.said(policy.amount)) spent"
                                    : short ? "held by its cap: a run of \(policy.scope.words) may spend \(policy.said(reserve)), and \(policy.said(policy.amount - observed.ledger)) is left"
                                    : "\(policy.scope.words) reached its cap: \(spent) of \(policy.said(policy.amount))",
                                detail: held ? Self.heldWords(policy) + " It frees when they write, end, or you stop one."
                                    : short ? "The cap is \(policy.words). The run waits, queued; raised, it goes; kept, it waits for the cap's next window." + apart
                                    : "The cap is \(policy.words). What runs under it is stopped and nothing new starts; raised, what was stopped goes on once." + apart,
                                owner: owner, account: policy.scope.account.isEmpty ? "default" : policy.scope.account, author: "lampd",
                                source: ItemSource(text: policy.words, via: "budget"), createdAt: at, identityKey: key,
                                options: [ItemOption(id: raisePrefix + "\(raise)", label: "Raise it to \(policy.said(raise)) and go on", onlyYou: true),
                                          ItemOption(id: keep, label: held || short ? "Keep it waiting" : "Keep it stopped", recommended: true)],
                                waiting: .budget, gesture: true)
        }
    }
}
