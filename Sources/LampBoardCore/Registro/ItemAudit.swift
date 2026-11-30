import Foundation

/// One line of the Registro's audit: an item asked, or how it left. Kinds, actors,
/// reasons and counts; never a title, a word, an id or an address (D235).
///
/// Follows Paperclip's `server/src/services/issue-thread-interactions.ts`,
/// `interactionCreatedDimensions` and `interactionResolvedDimensions` (MIT,
/// Ported/PAPERCLIP.md), read off the events instead of sent to a vendor.
public struct ItemAudit: Codable, Sendable, Hashable {

    public enum Step: String, Codable, Sendable, CaseIterable {
        /// A new item.
        case asked
        /// The same one written again while open: a counter, not a second question.
        case again
        /// Closed, and open again: the same identity back, the person's word, an answer taken back.
        case reopened
        case resolved
        /// Closed already, and undone by the person.
        case reversed
    }

    public enum Actor: String, Codable, Sendable { case person, agent, rule }

    public enum Status: String, Codable, Sendable, CaseIterable {
        case answered, settled, rejected, withdrawn, given, expired
    }

    public var at: Date
    public var step: Step
    public var kind: ItemKind
    public var project: String
    public var role: String?
    /// The kind of work, as the agent named it.
    public var rule: String?
    public var creator: Actor
    public var resolver: Actor?
    public var status: Status?
    public var reason: CloseReason?
    public var options: Int?
    public var selected: Int?
    /// The choice is the one proposed; nil when nothing was proposed.
    public var asProposed: Bool?
    public var steps: Int?
    public var ticked: Int?

    /// The audit of `events`, in their order.
    public static func lines(_ events: [RegistroEvent]) -> [ItemAudit] {
        var state = RegistroState()
        var out: [ItemAudit] = []
        for event in events {
            let touched = state.touched(by: event)
            let before = touched.map { state[$0] }
            state.apply(event)
            for (id, was) in zip(touched, before) {
                guard let now = state[id], let line = line(event, was: was, now: now) else { continue }
                out.append(line)
            }
        }
        return out
    }

    private static func line(_ event: RegistroEvent, was: RegistroState.Entry?, now: RegistroState.Entry) -> ItemAudit? {
        guard let was else { return base(event, .asked, now) }
        if was.isOpen, !now.isOpen { return resolved(event, .resolved, now) }
        if !was.isOpen, now.isOpen { return base(event, .reopened, now) }
        if !was.isOpen, now.closed?.reason == .undone, was.closed?.reason != .undone { return resolved(event, .reversed, now) }
        if case .created = event.change, now.count > was.count { return base(event, .again, now) }
        return nil
    }

    private static func base(_ event: RegistroEvent, _ step: Step, _ entry: RegistroState.Entry) -> ItemAudit {
        ItemAudit(at: event.at, step: step, kind: entry.item.kind, project: entry.item.owner.project, role: entry.item.owner.role,
                  rule: entry.item.rule, creator: entry.item.author == "lampd" ? .rule : .agent,
                  options: entry.item.options.isEmpty ? nil : entry.item.options.count, steps: entry.item.steps?.count)
    }

    private static func resolved(_ event: RegistroEvent, _ step: Step, _ entry: RegistroState.Entry) -> ItemAudit {
        var line = base(event, step, entry)
        guard let reason = entry.closed?.reason else { return line }
        line.reason = reason
        line.resolver = actor(event, entry)
        line.status = reading(reason, by: line.resolver ?? .rule)
        if !entry.item.options.isEmpty {
            let chosen = entry.item.options.first { $0.id == entry.answer }
            line.selected = chosen == nil ? 0 : 1
            if reason == .answered, let proposed = entry.item.recommended { line.asProposed = chosen?.id == proposed.id }
        }
        if entry.item.steps != nil { line.ticked = entry.ticks.count }
        return line
    }

    /// Who closed it, off what the event says.
    static func actor(_ event: RegistroEvent, _ entry: RegistroState.Entry) -> Actor {
        switch event.change {
        case .answered, .did, .settled, .ran: return .person
        case .resolved, .withdrawn: return .agent
        case .closed(_, _, let by), .joined(_, _, let by): return actor(by)
        default: return .rule
        }
    }

    public static func actor(_ by: String) -> Actor {
        switch ItemActor(by) {
        // As the item's own page reads a command line (`ItemFacts.settled`): what an
        // agent types there says it is an agent's.
        case .person, .commandLine: return .person
        case .agent: return .agent
        case .rule: return .rule
        }
    }

    /// Left by a rule without a word is never a «no» of the person's (D12).
    public static func reading(_ reason: CloseReason, by actor: Actor) -> Status {
        switch reason {
        case .answered: return .answered
        case .done, .resolved, .recovered, .acceptedUnverified, .verified: return .settled
        case .notNow, .archived:
            switch actor {
            case .person: return .rejected
            case .agent: return .withdrawn
            case .rule: return .expired
            }
        case .undone: return .rejected
        case .superseded, .seenInConversation, .withdrawn: return .withdrawn
        case .given: return .given
        case .expiredExecuted, .expiredHeld, .taskClosed, .staleTarget, .lapsed: return .expired
        }
    }
}
