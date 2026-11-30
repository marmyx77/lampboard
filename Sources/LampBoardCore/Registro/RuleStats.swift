import Foundation

/// How the person took what the agents proposed, by kind of work and by agent: the
/// numbers an agent's autonomy on that kind of work is judged by.
///
/// Follows Paperclip's `server/src/services/decisions.ts`, `stats` (MIT,
/// Ported/PAPERCLIP.md): the person's «no» and a thing left to expire are two counts.
public struct RuleStats: Codable, Sendable, Equatable {

    public struct Counts: Codable, Sendable, Equatable {
        public var proposed = 0
        public var accepted = 0
        public var rejected = 0
        public var expired = 0
        /// Undone, or answered against the proposal: what lowers autonomy.
        public var reversed = 0

        public init(proposed: Int = 0, accepted: Int = 0, rejected: Int = 0, expired: Int = 0, reversed: Int = 0) {
            self.proposed = proposed
            self.accepted = accepted
            self.rejected = rejected
            self.expired = expired
            self.reversed = reversed
        }

        mutating func add(_ outcome: Outcome?, reversed back: Bool) {
            proposed += 1
            switch outcome {
            case .accepted?: accepted += 1
            case .rejected?: rejected += 1
            case .expired?: expired += 1
            case nil: break
            }
            if back { reversed += 1 }
        }
    }

    public enum Outcome: String, Codable, Sendable { case accepted, rejected, expired }

    public struct Choice: Codable, Sendable, Equatable {
        public var option: String
        public var count: Int
        public init(option: String, count: Int) { self.option = option; self.count = count }
    }

    public struct Group: Codable, Sendable, Equatable {
        /// The kind of work; nil for what named none, last.
        public var rule: String?
        public var counts: Counts
        public var choices: [Choice]
        public init(rule: String?, counts: Counts, choices: [Choice]) { self.rule = rule; self.counts = counts; self.choices = choices }
    }

    public var filter: ItemStats.Filter
    public var total: Counts
    public var groups: [Group]

    /// What an agent may propose: a choice, a step, a decision taken, a role.
    public static let kinds: Set<ItemKind> = [.question, .onlyYou, .decided, .roleProposal]

    public static func make(_ state: RegistroState, filter: ItemStats.Filter = .init()) -> RuleStats {
        var total = Counts()
        var counts: [String?: Counts] = [:]
        var choices: [String?: [String: Int]] = [:]
        for entry in state.all where takes(entry, filter) {
            let outcome = outcome(entry), back = reversed(entry), rule = entry.item.rule
            total.add(outcome, reversed: back)
            counts[rule, default: Counts()].add(outcome, reversed: back)
            if outcome == .accepted, let option = chosen(entry) { choices[rule, default: [:]][option, default: 0] += 1 }
        }
        let groups = counts.map { rule, counts in
            Group(rule: rule, counts: counts, choices: (choices[rule] ?? [:]).map { Choice(option: $0.key, count: $0.value) }
                .sorted { $0.count != $1.count ? $0.count > $1.count : $0.option < $1.option })
        }
        return RuleStats(filter: filter, total: total, groups: groups.sorted { a, b in
            guard let left = a.rule else { return false }
            return b.rule.map { left < $0 } ?? true
        })
    }

    private static func takes(_ entry: RegistroState.Entry, _ filter: ItemStats.Filter) -> Bool {
        kinds.contains(entry.item.kind) && (filter.project == nil || entry.item.owner.project == filter.project)
            && (filter.role == nil || entry.item.owner.role == filter.role) && filter.since.map { entry.item.createdAt >= $0 } ?? true
    }

    private static func chosen(_ entry: RegistroState.Entry) -> String? {
        guard entry.closed?.reason == .answered else { return nil }
        return entry.item.options.first { $0.id == entry.answer }?.id
    }

    /// Nil while it is open, and for what left with no word of the person's: taken
    /// back by its agent, settled in the conversation, given to somebody.
    public static func outcome(_ entry: RegistroState.Entry) -> Outcome? {
        guard let reason = entry.closed?.reason else { return nil }
        let actor = ItemAudit.actor(entry.closedBy ?? "")
        switch reason {
        case .answered, .verified, .recovered: return .accepted
        case .expiredExecuted, .expiredHeld, .taskClosed, .staleTarget, .lapsed: return .expired
        case .undone: return actor == .person ? .rejected : nil
        case .acceptedUnverified: return actor == .person ? .accepted : nil
        case .notNow, .archived, .done:
            // Put away by a rule is expired; by an agent, no word of the person's.
            guard actor == .person else { return actor == .rule ? .expired : nil }
            return accepts(entry.item.kind, reason) ? .accepted : .rejected
        case .resolved, .superseded, .seenInConversation, .given, .withdrawn: return nil
        }
    }

    /// Whether the person's putting away is a yes: a decision read and cleared stands, a
    /// step done is done; «Done» on a question closes it without an answer.
    private static func accepts(_ kind: ItemKind, _ reason: CloseReason) -> Bool {
        switch reason {
        case .archived: return kind == .decided
        case .done: return kind == .onlyYou || kind == .decided
        default: return false
        }
    }

    /// The person went against it: undone, or another choice than the one proposed.
    static func reversed(_ entry: RegistroState.Entry) -> Bool {
        if entry.closed?.reason == .undone { return ItemAudit.actor(entry.closedBy ?? "") == .person }
        guard entry.closed?.reason == .answered, let proposed = entry.item.recommended else { return false }
        return entry.answer != proposed.id
    }
}

/// The name of a kind of work, as an agent writes it: `routing.assign`.
public enum ItemRule {
    public static let maxLength = 120

    public static func problem(_ name: String) -> String? {
        let fine = !name.isEmpty && name.count <= maxLength && name.range(of: #"^[a-z0-9][a-z0-9._-]*$"#, options: .regularExpression) != nil
        return fine ? nil : "a kind of work is lower-case letters, digits, dots, dashes and underscores, at most \(maxLength)"
    }
}
