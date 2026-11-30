import Foundation
import LampBoardCore

/// What the command prints.
extension RegistroCommand {

    /// What `lampd item did` says it came to, from the item as it stands.
    public static func said(_ verb: RegistroAction.Verb, _ entry: RegistroState.Entry) -> String {
        switch verb {
        case .did:
            if entry.closed?.reason == .verified || entry.closed?.reason == .recovered { return "\(entry.item.id): done, its check says so" }
            if !entry.isOpen { return "\(entry.item.id): done, on your word" }
            if entry.notYet { return "\(entry.item.id): not yet, says its check" }
            if let note = entry.checkNote { return "\(entry.item.id): \(note)" }
            return entry.probe.downSince == nil ? "\(entry.item.id): the check passes, watching" : "\(entry.item.id): waiting for its check"
        case .give:
            return entry.gift.delivered ? "\(entry.item.id): given, its conversation has it"
                : "\(entry.item.id): given, \(entry.gift.note ?? "waiting for its session to run")"
        case .run:
            return entry.isOpen ? "\(entry.item.id): \(entry.checkNote ?? "nothing ran")" : "\(entry.item.id): ran"
        default:
            return entry.item.id
        }
    }

    /// `lampd item show`: what the agent that asked needs — open or closed, why,
    /// the answer and how far it got, the deadline's outcome.
    public static func showJSON(_ entry: RegistroState.Entry, route: ItemRoute? = nil, request: [String: Any]? = nil, products: [[String: Any]] = [],
                                now: Date = Date()) -> String {
        var object: [String: Any] = ["id": entry.item.id, "kind": entry.item.kind.rawValue, "title": entry.item.title,
                                     "open": entry.isOpen, "count": entry.count, "maybeAnswered": false]
        if let at = entry.messageAt { object["messageInConversation"] = ISO8601DateFormatter().string(from: at) }
        if let closed = entry.closed { object["closed"] = closed.reason.rawValue }
        if let answer = entry.agentAnswer { object["answer"] = answer }
        if let to = entry.answeredTo(now) { object["answered"] = to }
        if let outcome = entry.deadlineOutcome { object["deadline"] = outcome.rawValue }
        if let until = entry.snoozedUntil { object["snoozedUntil"] = ISO8601DateFormatter().string(from: until) }
        if let given = entry.givenTo {
            object["givenTo"] = given
            object["given"] = entry.gift.delivered ? "delivered to the conversation" : entry.gift.note ?? "waiting for the session to run"
        }
        if let delivery = ItemDelivery.of(entry, route: route, now: now) { object["delivery"] = deliveryText(delivery) }
        if !entry.thread.isEmpty {
            object["thread"] = entry.thread.suffix(20).map { word -> [String: Any] in
                ["id": word.message.id, "by": word.message.by == "you" ? "the person" : word.message.name ?? word.message.by,
                 "text": word.message.what == "spoke" ? "wrote in your conversation" : word.message.text,
                 "at": ISO8601DateFormatter().string(from: word.message.at)]
            }
        }
        if entry.version > 1 { object["version"] = entry.version }
        if let lacks = entry.item.lacks { object["lacks"] = lacks }
        if let request { object["request"] = request }
        if !products.isEmpty { object["products"] = products }
        guard let data = try? JSONSerialization.data(withJSONObject: object, options: [.sortedKeys]) else { return "{}" }
        return String(decoding: data, as: UTF8.self)
    }

    /// Where the answer's trip to the agent stands, in one line.
    static func deliveryText(_ delivery: ItemDelivery) -> String {
        if delivery.kind == .delivered { return "delivered to the conversation" }
        return "not delivered: " + (delivery.why ?? "where it goes is not known here")
    }

    /// The answer an agent has just read from the command line, written as
    /// delivered: it asked from the conversation the answer goes to.
    public static func read(_ entry: RegistroState.Entry?, by session: String?, route: ItemRoute?, now: Date) -> RegistroEvent? {
        guard let entry, let session, !entry.delivery.delivered, entry.closed?.reason == .answered || entry.closed?.reason == .undone,
              route?.session == session || entry.item.owner.chain.contains(session) else { return nil }
        return RegistroEvent(at: now, .delivery(item: entry.item.id, session: session, outcome: .delivered, detail: "read with lampd item"))
    }

    /// `lampd item list`: the director reads the `blocked` items its roles
    /// wrote (Q8), an agent its own questions; one JSON array, oldest first.
    public static func listJSON(_ state: RegistroState, project: String?, kind: ItemKind?, openOnly: Bool) -> String {
        let iso = ISO8601DateFormatter()
        let rows: [[String: Any]] = state.all.filter { entry in
            (project == nil || entry.item.owner.project == project) && (kind == nil || entry.item.kind == kind)
                && (!openOnly || entry.isOpen)
        }.map { entry in
            var row: [String: Any] = ["id": entry.item.id, "kind": entry.item.kind.rawValue, "title": entry.item.title,
                                      "project": entry.item.owner.project, "open": entry.isOpen, "count": entry.count,
                                      "openedAt": iso.string(from: entry.openedAt), "gesture": entry.item.gesture]
            if let role = entry.item.owner.role { row["role"] = role }
            if let detail = entry.item.detail { row["detail"] = detail }
            if let waiting = entry.item.waiting { row["waiting"] = waiting.rawValue }
            if let deadline = entry.item.deadline { row["deadline"] = iso.string(from: deadline) }
            if let note = entry.directorNote { row["directorNote"] = note }
            if let closed = entry.closed { row["closed"] = closed.reason.rawValue }
            return row
        }
        guard let data = try? JSONSerialization.data(withJSONObject: rows, options: [.sortedKeys]) else { return "[]" }
        return String(decoding: data, as: UTF8.self)
    }

    /// The Inbox as lines: the headline, the beat, then each section.
    public static func inboxText(_ inbox: RegistroInbox) -> String {
        var lines = [inbox.headline + (inbox.cantCheck ? " · can't check" : "")]
        for section in RegistroInbox.Section.allCases where section != .history {
            let rows = inbox.section(section)
            guard !rows.isEmpty else { continue }
            lines.append("")
            lines.append(section == .needsYou ? "NEEDS YOU" : section.rawValue.uppercased())
            for row in rows {
                var line = "  \(row.id)  \(row.title)  [\(row.project)]"
                if let phase = row.phase { line += "  \(phase.rawValue)" }
                if row.count > 1 { line += "  ×\(row.count)" }
                if row.delivery?.kind == .stuck { line += "  your answer did not arrive" }
                if row.directorUnseen { line += "  the director has not seen this" }
                lines.append(line)
            }
        }
        return lines.joined(separator: "\n")
    }
}
