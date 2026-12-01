import Foundation

/// What the Inbox says of one obligation (A-A22, D363): the lead and the cards that come with it.
public struct ItemObligation: Codable, Sendable, Hashable {
    /// The id of the row that leads it.
    public var lead: String
    /// On the lead: the rows that come with it, in order, each with what it is to the lead.
    public var evidence: [Evidence]

    public struct Evidence: Codable, Sendable, Hashable {
        public var id: String
        /// «Blocked by this run», «Also failed»…
        public var label: String
        public var title: String
        public var detail: String?
    }
}

/// The Inbox's rows as obligations: which of lampd's cards are one (A-A22).
public enum AttentionInbox {

    /// A failure card of a role, and the blocked work of the same role: one obligation, led by the run.
    /// Paperclip ties a failed run to the issues its own issue blocks; lampd's runs belong to a role,
    /// so the tie here is the project and role the blocked work answers to.
    static let failed = "executor:failed:"
    static let blocker = "attention:blocker:"
    /// `BudgetItems`' cards are written through this road.
    static let budget = "budget"

    static func cardOf(_ row: RegistroInbox.Row, _ entry: RegistroState.Entry) -> (AttentionCard, AttentionObligation.Hint)? {
        let item = entry.item
        let owner = "\(item.owner.project)/\(item.owner.role ?? "-")"
        var card: AttentionCard
        let hint: AttentionObligation.Hint
        // An approval and the review of the same task's work, both asked by its runs: one obligation, led
        // by the approval (Paperclip: the approval and the issue it gates).
        if let request = row.facts?.request, request.state == RequestState.pending.rawValue, let task = request.task,
           let source = [AttentionSource.approval: AttentionCard.Source.approval, .review: .review][AttentionSource.of(entry, request: request.kind)] {
            card = AttentionCard(id: row.id, source: source, dedupKey: "\(source.rawValue):" + row.id, audience: .person("you", reason: "owner"), activityAt: row.time)
            hint = .init(key: "task:" + task, anchor: source == .approval)
            card.required = source == .approval
            card.title = row.title
            card.detail = row.detail
            return (card, hint)
        }
        // A role's cap reached, and what it stopped: its failed run, the work it holds (budget stop + what it answers).
        if item.source.via == Self.budget, item.kind == .onlyYou, item.waiting == .budget, item.owner.role != nil {
            card = AttentionCard(id: row.id, source: .budget, dedupKey: "budget:" + row.id, audience: .person("you", reason: "owner"), activityAt: row.time)
            card.required = true
            card.title = row.title
            card.detail = row.detail
            return (card, .init(key: "blocked:" + owner, anchor: true))
        }
        // Only lampd's own cards: an agent's item never joins, nor leads, an obligation.
        guard item.source.via == ItemSource.executor, let key = item.identityKey else { return nil }
        if key.hasPrefix(failed) {
            card = AttentionCard(id: row.id, source: .failedRun, dedupKey: "run:" + row.id, audience: .person("you", reason: "owner"), activityAt: row.time)
            hint = .init(key: "blocked:" + String(key.dropFirst(failed.count)), anchor: false)
        } else if key.hasPrefix(blocker) {
            card = AttentionCard(id: row.id, source: .blocker, dedupKey: "blocker:" + row.id, audience: .person("you", reason: "owner"), activityAt: row.time)
            hint = .init(key: "blocked:" + owner, anchor: true)
        } else {
            return nil
        }
        card.title = row.title
        card.detail = row.detail
        return (card, hint)
    }

    public static func join(_ rows: [RegistroInbox.Row], state: RegistroState) -> [RegistroInbox.Row] {
        var cards: [AttentionCard] = []
        var hints: [String: AttentionObligation.Hint] = [:]
        for row in rows {
            guard let entry = state[row.id], let pair = cardOf(row, entry) else { continue }
            cards.append(pair.0)
            hints[pair.0.dedupKey] = pair.1
        }
        guard cards.count >= 2 else { return rows }
        let joined = AttentionObligation.assign(cards, hints: hints)
        let byId = Dictionary(uniqueKeysWithValues: joined.map { ($0.id, $0) })
        let ordered = AttentionObligation.together(joined.sorted(by: AttentionCard.before))
        return rows.map { row in
            guard let card = byId[row.id], let lead = card.obligationLeadId else { return row }
            var row = row
            let evidence = card.id == lead ? ordered.filter { $0.obligationLeadId == lead && $0.id != lead }.map { other -> ItemObligation.Evidence in
                let said = AttentionObligation.text(other)
                return .init(id: other.id, label: AttentionObligation.label(lead: card, evidence: other), title: said.title, detail: said.detail)
            } : []
            row.facts?.obligation = ItemObligation(lead: lead, evidence: evidence)
            return row
        }
    }
}
