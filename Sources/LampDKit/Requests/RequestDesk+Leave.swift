import Foundation
import LampBoardCore

/// A request left without an answer: skipped, cancelled, set aside by the person, or
/// closed with its item by any other road.
extension RequestDesk {

    public enum Leave: String, Sendable {
        /// Any kind; what was resolved of it stays (A-I16).
        case skip = "skipped"
        /// Questions only: no answer is coming.
        case cancel = "cancelled"
        /// Out of the way and still answerable, its agent told once (A-I17).
        case dismiss = "dismissed"
    }

    public func leave(_ item: String, _ how: Leave, reason: String?, device: String, now: Date) throws -> Answered {
        guard let (store, row, request) = try load(item) else { return .refused("\(item) asks nothing with a form") }
        if request.kind == .decision, how != .dismiss, RegistroStore(paths: paths).state()[item]?.isOpen == true { return try DecisionDesk(paths: paths).dismiss(item, reason: reason, device: device, now: now) }
        guard row.state == .pending else { return .refused("\(item) is \(row.state.rawValue) already") }
        guard RegistroStore(paths: paths).state()[item]?.isOpen == true else { return .refused("\(item) is closed already") }
        if how == .cancel, request.kind != .askUserQuestions { return .refused("only questions are cancelled: skip it") }
        if how == .dismiss, Self.outcome(row.result) == Leave.dismiss.rawValue { return .already }
        let words = RequestWords.left(how.rawValue, reason: reason?.trimmed.nilIfEmpty)
        let result = Self.result(how, reason: reason, earlier: row.result, device: device, now: now)
        let won = try store.write { tx -> Bool in
            if how == .dismiss {
                guard try tx.claim(Engine.Request.self, item, column: "version", seen: .int(Int64(row.version)),
                                   set: ["result": .text(try Self.text(result))], by: "item dismiss") else { return false }
                try tx.post(Self.said(item, words, what: nil, device: device, now: now))
                return true
            }
            guard let moved = try tx.move(Engine.Request.self, item, seen: .pending, version: row.version, event: .cancel, by: "item \(how)", change: {
                $0.result = result
                $0.resolvedBy = device
                $0.resolvedAt = now
            }).won else { return false }
            // Told as an answer is, so that it arrives, and is not asked again.
            try tx.post(RegistroEvent(at: now, .answered(item: item, option: nil, text: words, seq: nil, device: device)))
            try RequestWakes.settled(tx, moved, entry: RegistroStore(paths: paths).state()[item], by: device)
            return true
        }
        _ = try? store.flush([.registro])
        return won ? .taken(words: words, resolved: [], complete: how != .dismiss) : .refused("\(item) was answered a moment ago from elsewhere")
    }

    static func outcome(_ result: Engine.JSON?) -> String? {
        guard case .object(let fields)? = result, case .string(let outcome)? = fields["outcome"] else { return nil }
        return outcome
    }

    /// The outcome over what there was: the verdicts already given are kept.
    static func result(_ how: Leave, reason: String?, earlier: Engine.JSON?, device: String, now: Date) -> Engine.JSON {
        var fields: [String: Engine.JSON] = ["outcome": .string(how.rawValue)]
        if let reason = reason?.trimmed.nilIfEmpty { fields["reason"] = .string(reason) }
        if how == .dismiss {
            fields["by"] = .string(device)
            fields["at"] = .string(ISO8601DateFormatter().string(from: now))
        }
        return closing(over: earlier, fields)
    }

    static func closing(over earlier: Engine.JSON?, _ fields: [String: Engine.JSON]) -> Engine.JSON {
        var out: [String: Engine.JSON] = ["version": .number(1)]
        if case .object(let before)? = earlier, let items = before["items"] {
            out["items"] = items
            out["complete"] = .bool(false)
        }
        return .object(out.merging(fields) { _, new in new })
    }

    // MARK: by another road

    /// The rows whose item was closed by a road that knows no forms — an older phone's
    /// button, a word in reply, its agent's withdrawal, a rule — brought to what the
    /// Registro says. Run again, it changes nothing; one row it cannot read stops no other.
    /// - Returns: the items it settled.
    @discardableResult
    public func reconcile(_ state: RegistroState, now: Date) throws -> [String] {
        guard Store.exists(paths) else { return [] }
        let store = try Store.open(paths)
        let pending = try store.read { try $0.all(Engine.Request.self, where: "state = 'pending'", order: "createdAt, item") }
        var out: [String] = []
        for row in pending {
            guard let entry = state[row.item], let closed = entry.closed else { continue }
            let (event, result) = Self.read(entry, closed.reason, row)
            let desk = DecisionDesk(paths: paths)
            let barred = row.kind == .decision ? try desk.refusal(row.item, now: now) : nil
            let moved = try? store.write { tx in
                if row.kind == .decision {
                    // Pressed on a plain page: the same choice, unless nothing of it may be done.
                    if event == .answer, let choice = Self.choice(result), barred == nil {
                        guard try desk.chosen(row.item, choice, device: entry.closedBy ?? "lampd", tx, now: now) else { throw DecisionDesk.Lost() }
                    } else { try desk.cancelled(row.item, reason: closed.reason.rawValue, tx, now: now) }
                }
                guard let moved = try tx.move(Engine.Request.self, row.item, seen: .pending, version: row.version, event: event, by: "reconcile", change: {
                    $0.result = result
                    $0.resolvedBy = entry.closedBy ?? entry.settledBy
                    $0.resolvedAt = closed.at
                }).won else { return false }
                // Closed by the person on a plain page: their answer; its own agent's road wakes nobody.
                if let by = entry.closedBy { try RequestWakes.settled(tx, moved, entry: entry, by: by) }
                return true
            }
            if moved == true {
                out.append(row.item)
                if row.kind == .decision { _ = try? desk.run(row.item, now: now) }
            }
        }
        return out
    }

    /// What the Registro's closing says of a request, in its own words.
    static func read(_ entry: RegistroState.Entry, _ reason: CloseReason, _ row: Engine.Request) -> (RequestState.Event, Engine.JSON) {
        func closed(_ outcome: String, _ event: RequestState.Event, _ more: [String: Engine.JSON] = [:]) -> (RequestState.Event, Engine.JSON) {
            (event, closing(over: row.result, ["outcome": .string(outcome)].merging(more) { _, new in new }))
        }
        switch reason {
        case .answered:
            guard let answer = entry.answer, let request = request(row) else { return closed("skipped", .cancel) }
            if let taken = request.plainAnswer(option: entry.item.options.contains { $0.id == answer } ? answer : nil, text: answer,
                                               by: entry.closedBy ?? "", at: entry.closed?.at ?? entry.openedAt, earlier: row.result) {
                return taken
            }
            // Words where a form was asked: no yes and no no. Its agent reads them.
            return closed("answered_in_words", .cancel, ["reason": .string(answer)])
        case .superseded: return closed("withdrawn", .cancel)
        case .expiredHeld, .expiredExecuted: return closed("expired", .expire)
        case .taskClosed: return closed(closedOutcome, .expire)
        case .staleTarget: return closed(staleOutcome, .expire)
        case .lapsed: return closed("expired", .expire)
        default:
            // Put away by the person, settled by its agent, seen in its conversation.
            return ItemAudit.actor(entry.closedBy ?? "") == .rule ? closed("expired", .expire) : closed("skipped", .cancel)
        }
    }
}
