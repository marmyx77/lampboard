// Ported from Paperclip (github.com/paperclipai/paperclip) at dadbc495: the rules of
// server/src/modules/wake-queue/application/queued-comment-use-cases.ts and of
// server/src/modules/wake-queue/domain/policy.ts (292-372). MIT, Copyright (c) 2025 Paperclip
// AI. Changed: a message is a wake of its own, so there is no batch to rewrite; the person is
// the one author; what is steered into a running turn is not (no such road here). See
// Ported/PAPERCLIP.md.

import Foundation
import LampBoardCore

/// What the person said to a role, waiting behind a run (E-W23): read, changed, put in
/// another order, taken back, or sent now, until a run has read it.
extension WakeDesk {

    enum MessageFault: Error, Equatable {
        case notFound
        /// It is not the person's, or not a message.
        case notTheirs
        /// A run has read it.
        case started
        /// It was changed meanwhile: what it is now.
        case changed(version: Int)
        case order
        case empty

        var code: String {
            switch self {
            case .notFound: return "message_not_found"
            case .notTheirs: return "message_not_yours"
            case .started: return "message_already_started"
            case .changed: return "message_changed"
            case .order: return "message_order_mismatch"
            case .empty: return "message_empty"
            }
        }
        var words: String {
            switch self {
            case .notFound: return "no such message"
            case .notTheirs: return "not a message of yours"
            case .started: return "already started: a run has read it"
            case .changed(let version): return "it was changed meanwhile (it is at \(version) now): read it again"
            case .order: return "the order must name each message that waits, once"
            case .empty: return "a message has words"
            }
        }
    }

    static let messageStates: [WakeState] = waiting + [.queued]

    /// Those of a role, in the order they go.
    static func messages(_ tx: StoreTransaction, _ scope: Scope) throws -> [Engine.Wake] {
        try inOrder(tx, wakes(tx, scope, messageStates).filter { isPersons($0) && words($0) != nil })
    }

    /// The person's order, and the order they came in for the rest.
    static func inOrder(_ tx: StoreTransaction, _ list: [Engine.Wake]) throws -> [Engine.Wake] {
        guard list.count > 1 else { return list }
        let places = Dictionary(try tx.query("SELECT wake, place FROM wakeOrder").compactMap { row in row["wake"]?.text.flatMap { w in row["place"]?.int.map { (w, $0) } } }, uniquingKeysWith: { a, _ in a })
        return list.enumerated().sorted { a, b in
            let l = places[a.element.id] ?? Int.max, r = places[b.element.id] ?? Int.max
            return (l, a.offset) < (r, b.offset)
        }.map(\.element)
    }

    /// One that may still be touched.
    private static func message(_ tx: StoreTransaction, _ id: String, version: Int?) throws -> Engine.Wake {
        guard let wake = try tx.get(Engine.Wake.self, id) else { throw MessageFault.notFound }
        guard isPersons(wake), words(wake) != nil else { throw MessageFault.notTheirs }
        guard messageStates.contains(wake.state) else { throw MessageFault.started }
        if let run = try wake.run.flatMap({ try tx.get(Engine.Run.self, $0) }), wake.state == .queued, run.state != .queued, run.state != .scheduled, !run.state.isEnded, run.startedAt != nil { throw MessageFault.started }
        if let version, version != wake.version { throw MessageFault.changed(version: wake.version) }
        return wake
    }

    @discardableResult
    static func edit(_ tx: StoreTransaction, _ id: String, text: String, version: Int) throws -> Engine.Wake {
        guard let text = text.trimmed.nilIfEmpty else { throw MessageFault.empty }
        let wake = try message(tx, id, version: version)
        let payload = SessionFingerprint.text(.object(["text": .string(text)]))
        guard try tx.claim(Engine.Wake.self, id, column: "version", seen: .int(Int64(version)), set: ["payload": .text(payload)], by: "you"), let now = try tx.get(Engine.Wake.self, id) else {
            throw MessageFault.changed(version: wake.version)
        }
        return now
    }

    /// Taken back; a run that was only for it is taken back with it.
    static func discard(_ tx: StoreTransaction, _ id: String, version: Int? = nil) throws {
        let wake = try message(tx, id, version: version)
        guard try tx.move(Engine.Wake.self, id, seen: wake.state, version: wake.version, event: .cancel, by: "you", change: {
            $0.error = "taken back by you"
            $0.endedAt = tx.at
        }).won != nil else { throw MessageFault.started }
        try tx.query("DELETE FROM wakeOrder WHERE wake = ?", [.text(id)])
        guard let run = try wake.run.flatMap({ try tx.get(Engine.Run.self, $0) }), run.state == .queued || run.state == .scheduled, try wakes(tx, of: run.id, [.queued]).isEmpty else { return }
        guard try tx.move(Engine.Run.self, run.id, seen: run.state, event: .cancel, by: "you", change: {
            $0.errorCode = "discarded"
            $0.detail = "what it was for was taken back"
            $0.workStarted = false
            $0.endedAt = tx.at
        }).won != nil else { throw MessageFault.started }
        guard var record = try tx.record(run.execution) else { return }
        record.status = .done
        record.reason = "what it was for was taken back"
        record.at = tx.at
        try tx.put(record)
    }

    /// All that wait, each once, in the order they are to go.
    static func reorder(_ tx: StoreTransaction, _ scope: Scope, _ ids: [String]) throws {
        let known = try messages(tx, scope).map(\.id)
        guard ids.count == known.count, Set(ids) == Set(known) else { throw MessageFault.order }
        for (i, id) in ids.enumerated() {
            try tx.query("INSERT INTO wakeOrder (wake, place) VALUES (?, ?) ON CONFLICT (wake) DO UPDATE SET place = excluded.place", [.text(id), .int(Int64(i))])
        }
    }

    /// Put before the others, for the run that is stopped for it to be followed by it.
    static func first(_ tx: StoreTransaction, _ id: String) throws -> Engine.Wake {
        let wake = try message(tx, id, version: nil)
        let scope = Scope(project: wake.project, role: wake.role)
        try reorder(tx, scope, [id] + messages(tx, scope).map(\.id).filter { $0 != id })
        return wake
    }
}
