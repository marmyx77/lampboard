// The sources and their order follow Paperclip (github.com/paperclipai/paperclip),
// ui/src/lib/attention.ts (SOURCE_META) and server/src/services/attention.ts at dadbc495.
// MIT, Copyright (c) 2025 Paperclip AI. Changed: worked out from what an item is, so that
// old items have one; a machine's own problem is a source, a join request is not. See
// Ported/PAPERCLIP.md.
import Foundation

/// Where an item comes from, as a list names it (A-A01).
public enum AttentionSource: String, Codable, Sendable, CaseIterable {
    case question = "req", approval = "appr", decision = "dec", review = "rev", failedRun = "run", blocker = "blk", cutShort = "rcv", cap = "bud",
         roleError = "err", limit = "lim", machine = "mch"

    public var label: String {
        switch self {
        case .question: return "Question"
        case .approval: return "Approval"
        case .decision: return "Decision"
        case .review: return "Review"
        case .failedRun: return "Failed run"
        case .blocker: return "Blocker"
        case .cutShort: return "Cut short"
        case .cap: return "Cap"
        case .roleError: return "Role error"
        case .limit: return "Account limit"
        case .machine: return "Machine"
        }
    }

    /// What the rest of the engine names its own items by: the identity's first word, with
    /// or without its project before it.
    static let identities: [String: AttentionSource] = [
        "executor": .failedRun, "failed-run": .failedRun, "cut-short": .cutShort, "recovery": .cutShort, "budget": .cap, "cap": .cap,
        "role-error": .roleError, "director-down": .roleError, "quota": .limit, "limit": .limit, "blocker": .blocker, "review": .review,
    ]

    public static func of(_ entry: RegistroState.Entry, request: String? = nil) -> AttentionSource {
        of(kind: entry.item.kind, identity: entry.item.identityKey, project: entry.item.owner.project, request: request,
           role: entry.item.owner.role)
    }

    static func of(kind: ItemKind, identity: String?, project: String, request: String? = nil, role: String? = nil) -> AttentionSource {
        if let identity {
            var own = identity.hasPrefix(project + ":") ? String(identity.dropFirst(project.count + 1)) : identity
            // lampd's own cards (lane 8): `attention:<what>:<item>`.
            if own.hasPrefix("attention:") { own.removeFirst("attention:".count) }
            if let word = own.split(separator: ":").first, let source = identities[String(word)] { return source }
        }
        switch request {
        case "decision"?: return .decision
        case "request_confirmation"?, "request_checkbox_confirmation"?, "suggest_tasks"?: return .approval
        case "request_item_verdicts"?: return .review
        default: break
        }
        switch kind {
        case .question, .onlyYou: return .question
        case .roleProposal: return .approval
        case .decided: return .decision
        case .delivered, .readyToTry: return .review
        case .blocked: return .blocker
        case .quotaExhausted: return .limit
        case .problem: return .machine
        }
    }
}

/// How urgent a row is, for its filter and its groups.
public enum AttentionLevel: Int, Sendable, CaseIterable, Comparable {
    case low = 1, normal, urgent
    public var label: String { ["Low", "Normal", "Urgent"][rawValue - 1] }
    public static func < (a: Self, b: Self) -> Bool { a.rawValue < b.rawValue }
}

extension RegistroInboxJSON.RowPayload {

    public var source: AttentionSource {
        facts?.source.flatMap(AttentionSource.init(rawValue:))
            ?? AttentionSource.of(kind: kind.flatMap(ItemKind.init(rawValue:)) ?? .question, identity: nil, project: project, request: facts?.request?.kind)
    }

    /// Who it is from, as a filter names it.
    public var agent: String { facts?.ownerName ?? project }

    /// By when: what was said of it, else its own deadline.
    public func due(calendar: Calendar) -> Date? {
        guard let said = facts?.decideBy else { return deadline }
        return said.due(calendar: calendar) ?? deadline
    }

    public func level(now: Date, calendar: Calendar) -> AttentionLevel {
        if mark == "red" || (due(calendar: calendar).map { $0.timeIntervalSince(now) < 86400 } ?? false) { return .urgent }
        return facts?.decideBy?.by == "whenever" ? .low : .normal
    }

    /// The last time anything that mattered happened to it.
    public var changed: Date { facts?.changedAt ?? facts?.openedAt ?? time }

    /// Nothing new in it.
    public var stale: ItemStale? { facts?.stale.flatMap(ItemStale.init(rawValue:)) }

    /// It goes on by itself, and asks nothing: an account waiting for its limit to end.
    public var goesOn: Bool { view == .todo && ask == .know && source == .limit }

    /// In To do and not asked of the person (D353): out of the badge.
    public var isQuiet: Bool { view == .todo && (stale != nil || goesOn) }

    /// Told «it changed, so it is back» until it is looked at; else new today.
    public func isNew(now: Date, calendar: Calendar) -> Bool {
        guard view == .todo, facts != nil else { return false }
        if facts?.unread == true { return true }
        let since = facts?.cameBackAt ?? facts?.openedAt ?? time
        guard calendar.isDate(since, inSameDayAs: now) else { return false }
        return facts?.seenAt.map { $0 < since } ?? true
    }
}

/// How an item ended, as Done's filter names it (A-U11): withdrawn, expired and closed
/// with its task are three things.
public enum DoneOutcome: String, Codable, Sendable, CaseIterable {
    case answered, approved, declined, withdrawn, expired, without, done

    public var label: String {
        switch self {
        case .answered: return "Answered"
        case .approved: return "Approved"
        case .declined: return "Declined"
        case .withdrawn: return "Withdrawn"
        case .expired: return "Expired"
        case .without: return "Handled without you"
        case .done: return "Done"
        }
    }

    public static func of(_ entry: RegistroState.Entry) -> DoneOutcome? {
        guard let reason = entry.closed?.reason else { return nil }
        let chosen = entry.item.options.first { $0.id == entry.answer }
        return of(reason: reason, by: entry.closedBy, choice: chosen?.id, label: chosen?.label, proposal: entry.item.kind == .roleProposal)
    }

    /// Of a row, as it came.
    public static func of(_ row: RegistroInboxJSON.RowPayload) -> DoneOutcome? {
        guard let reason = row.closeReason.flatMap(CloseReason.init(rawValue:)) else { return nil }
        let chosen = row.options?.first { $0.label == row.facts?.answer }
        return of(reason: reason, by: row.facts?.closedBy, choice: chosen?.id, label: chosen?.label ?? row.facts?.answer,
                  proposal: row.kind == ItemKind.roleProposal.rawValue)
    }

    static func of(reason: CloseReason, by: String?, choice: String?, label: String?, proposal: Bool) -> DoneOutcome {
        switch reason {
        case .answered:
            let words = [choice, label].compactMap { $0?.lowercased() }
            if words.contains(where: { ["no", "not_now", "reject", "decline"].contains($0) }) { return .declined }
            if words.contains(where: { ["yes", "y", "approve", "accept", "add"].contains($0) }) || proposal { return .approved }
            return .answered
        case .withdrawn, .superseded: return .withdrawn
        case .undone: return .declined
        case .taskClosed, .staleTarget, .lapsed, .expiredHeld, .expiredExecuted, .notNow: return .expired
        case .resolved, .seenInConversation, .recovered, .verified: return .without
        case .done, .archived, .acceptedUnverified, .given:
            switch ItemActor(by ?? "") { case .person, .commandLine: return .done; case .agent, .rule: return .without }
        }
    }
}

extension RegistroInbox {
    /// Somebody's work that is stopped and is with somebody (A-U13): in no section, asked by the page.
    public static func blocked(_ entry: RegistroState.Entry, context: Context) -> Row? {
        guard isBlocked(entry, context) else { return nil }
        let route = context.route(entry)
        let item = entry.item
        var row = Row(id: item.id, section: .history, mark: .grey, title: PlainText.line(item.title), project: item.owner.project, account: item.account,
                      count: entry.count, phase: nil, deadline: item.deadline, directorUnseen: false, directorNote: entry.directorNote,
                      ownerGoneTo: entry.ownerGoneTo, time: entry.openedAt, closeReason: nil, detail: PersonsWords.body(item), options: [], actClass: nil, actParts: [],
                      via: item.source.via, kind: item.kind, verified: false)
        // Dressed as a card in To do is: its words, its pictures, who has it now (A-A26).
        dress(&row, entry, context, route: route)
        row.section = .history
        row.place = ItemPlace(ItemAsk.of(item), .blocked, .blocked)
        return row
    }

    /// Somebody's work that is stopped and listed by Waiting's page, not by a section.
    static func isBlocked(_ entry: RegistroState.Entry, _ context: Context) -> Bool {
        entry.isOpen && entry.item.kind == .blocked && entry.archive == nil
            && (row(entry, context, route: nil) == nil || entry.item.waiting != nil && !entry.item.gesture)
    }
}

extension ItemRefusal {
    /// Closed by somebody before the person could: who, when, and what was answered.
    public static func settledFirst(_ entry: RegistroState.Entry) -> ItemRefusal? {
        guard let closed = entry.closed else { return nil }
        let who = entry.closedBy.map(ItemWords.device)
        let answer = closed.reason == .answered ? entry.answer?.nilIfEmpty.map { ItemLog.label($0, entry) } : nil
        return ItemRefusal(item: entry.item.id, why: "closed" + (who.map { " by \($0)" } ?? "") + " first", code: .closed, by: who, at: closed.at, answer: answer)
    }
}
