// The states, the lease, the fence and the budget follow Paperclip
// (github.com/paperclipai/paperclip), server/src/services/question-response-delivery.ts
// at dadbc495. MIT, Copyright (c) 2025 Paperclip AI. Changed: the row is derived from the
// Registro's own event, which is the durable cause; a conversation's transcript and its
// process are the proof in place of a provider's receipt. See Ported/PAPERCLIP.md.
#if canImport(CryptoKit)
import CryptoKit
#else
import Crypto
#endif
import Foundation
import LampBoardCore

/// The trip of each of the person's words (A-I24): a row for each, claimed under a
/// lease, fenced by its generation, called delivered when there is proof that its
/// agent has it. One answer is never written twice into a conversation that may have it.
// theirs: server/src/services/question-response-delivery.ts#questionResponseDeliveryService at dadbc495
struct DeliveryDesk {

    static let lease: TimeInterval = 30
    static let maxErrors = AnswerCourier.maxFailures
    /// A conversation at rest takes a message at once: one it has not taken by then
    /// was never written to its box.
    static let restProof: TimeInterval = 60

    let paths: LampDPaths
    let owner: String

    init(paths: LampDPaths, owner: String = "courier-\(getpid())") {
        self.paths = paths
        self.owner = owner
    }

    /// One of the person's words on its way.
    struct Word: Equatable, Sendable {
        var kind: Engine.AnswerDelivery.Kind
        var item: String
        var subject: String
        /// What the agent's message says, without what changes with the hour it is said at.
        var mark: String

        var id: String { "\(kind.rawValue):\(item):\(subject)" }
        func row(at: Date) -> Engine.AnswerDelivery {
            Engine.AnswerDelivery(id: id, item: item, kind: kind, subject: subject, correlation: mark + "\u{1F}" + id,
                                  payloadSha256: SHA256.hash(data: Data(mark.utf8)).map { String(format: "%02x", $0) }.joined(), at: at)
        }
    }

    static func stamp(_ date: Date?) -> String { date.map { String(Int(($0.timeIntervalSince1970 * 1000).rounded())) } ?? "?" }

    /// The answer, or the undo, that stands on an item.
    static func answer(_ entry: RegistroState.Entry) -> Word? {
        guard let closed = entry.closed else { return nil }
        if closed.reason == .undone {
            return Word(kind: .undo, item: entry.item.id, subject: stamp(closed.at), mark: "Undo from the person on \(entry.item.id) «\(AnswerCourier.title(entry))»")
        }
        guard closed.reason == .answered, let answer = entry.answer?.trimmed, !answer.isEmpty else { return nil }
        let said = entry.item.options.first { $0.id == answer }.map { "\($0.label) (option \($0.id))" } ?? answer
        // Sent again by the person, it is another trip of the same words.
        return Word(kind: .answer, item: entry.item.id, subject: stamp(closed.at) + (entry.delivery.from.map { "@" + stamp($0) } ?? ""),
                    mark: "Answer from the person on \(entry.item.id) «\(AnswerCourier.title(entry))»: \(said)")
    }

    static func message(_ message: ItemMessage, _ way: RegistroState.AnswerDelivery, _ entry: RegistroState.Entry) -> Word {
        Word(kind: .message, item: entry.item.id, subject: message.id + (way.from.map { "@" + stamp($0) } ?? ""),
             mark: message.what == "takeback" ? "The person took their answer back on \(entry.item.id)" : "Message from the person on \(entry.item.id) «\(AnswerCourier.title(entry))»: \(message.text)")
    }

    static func gift(_ entry: RegistroState.Entry) -> Word {
        Word(kind: .gift, item: entry.item.id, subject: stamp(entry.givenAt) + ">" + (entry.givenTo ?? "?"), mark: "given to you: \(entry.item.id) «")
    }

    // MARK: the rows

    /// The rows there are, or nil when the store is not there or not to be opened: then
    /// the Registro's own claim is the only one, as before.
    func rows() -> [String: Engine.AnswerDelivery]? {
        guard let store = try? Store.open(paths), let all = try? store.read({ try $0.all(Engine.AnswerDelivery.self) }) else { return nil }
        return Dictionary(all.map { ($0.id, $0) }, uniquingKeysWith: { a, _ in a })
    }

    /// Whether the word is still to be written into a conversation: nobody has it, or
    /// it was given back. One that the Registro says is on its way and that has no row
    /// is from before the rows: it is checked by the person, as it always was.
    static func isOpen(_ word: Word, _ rows: [String: Engine.AnswerDelivery]?, way: RegistroState.AnswerDelivery) -> Bool {
        guard !way.dropped, way.failures < maxErrors else { return false }
        guard let row = rows?[word.id] else { return !way.delivered && !way.unknown }
        return row.state == .pending
    }

    /// The claim: this process's, for a lease. Nil when it is another's, has arrived, or a
    /// run is reading it. A wake that waited to carry it is let go in the same transaction.
    func claim(_ word: Word, session: String, now: Date) -> Engine.AnswerDelivery? {
        guard let store = try? Store.open(paths, now: { now }) else { return nil }
        return try? store.write { tx -> Engine.AnswerDelivery? in
            _ = try tx.insertOnce(word.row(at: now), unique: ["item", "kind", "subject"], same: ["payloadSha256"])
            guard let row = try tx.get(Engine.AnswerDelivery.self, word.id), row.state == .pending else { return nil }
            for wake in try tx.all(Engine.Wake.self, where: "item = ? AND reason = 'person_answered' AND state NOT IN ('delivered', 'skipped', 'cancelled', 'coalesced')", [.text(word.item)])
            where word.kind == .answer || word.kind == .undo {
                guard wake.role.hasPrefix(WakeDesk.Scope.taskPrefix) || row.wake == wake.id else { continue }
                // A run is reading it: it is theirs.
                if wake.state == .claimed { return nil }
                try WakeDesk.cancel(tx, wake, "carried into its live conversation")
            }
            return try tx.move(Engine.AnswerDelivery.self, word.id, seen: .pending, event: .claim, by: owner) {
                $0.generation += 1
                $0.leaseOwner = owner
                $0.leaseUntil = now.addingTimeInterval(Self.lease)
                $0.lastAttemptAt = now
                $0.targetSession = session
                $0.mode = nil
                $0.wake = nil
                $0.targetRun = nil
            }.won
        } ?? nil
    }

    /// The box took it whole: from here it is never written again while that
    /// conversation's process lives.
    func written(_ row: Engine.AnswerDelivery, now: Date) {
        _ = try? Store.open(paths, now: { now }).write { tx in
            try Self.fenced(tx, row) { try tx.query("UPDATE answerDeliveries SET mode = 'steered', leaseUntil = NULL, version = version + 1, updatedAt = ? WHERE id = ?",
                                                    [.text(EngineRowCodec.stamp(now)), .text(row.id)]) }
        }
    }

    /// Nothing was written: given back, with the error counted; at the last of them, left.
    func refused(_ row: Engine.AnswerDelivery, code: String, now: Date) {
        _ = try? Store.open(paths, now: { now }).write { tx in
            let errors = row.errors + 1
            try Self.fenced(tx, row) {
                _ = try tx.move(Engine.AnswerDelivery.self, row.id, seen: .delivering, event: errors >= Self.maxErrors ? .fail : .release, by: owner) {
                    $0.errors = errors
                    $0.errorCode = code
                    $0.leaseOwner = nil
                    $0.leaseUntil = nil
                }
            }
        }
    }

    /// A writer whose lease passed and whose claim is another's writes nothing.
    private static func fenced(_ tx: StoreTransaction, _ row: Engine.AnswerDelivery, _ body: () throws -> Void) throws {
        guard let now = try tx.get(Engine.AnswerDelivery.self, row.id), now.generation == row.generation, now.state == .delivering else { return }
        try body()
    }

    // MARK: proof

    /// The words claimed and not yet proven: arrived when their conversation's
    /// transcript has them; given back only when they can never arrive there.
    func prove(boxes: SessionBoxes, now: Date) {
        guard let store = try? Store.open(paths, now: { now }),
              let open = try? store.read({ try $0.all(Engine.AnswerDelivery.self, where: "state = 'delivering'", order: "createdAt, id") }), !open.isEmpty else { return }
        let state = RegistroStore(paths: paths).state()
        for row in open {
            guard let session = row.targetSession, let attempt = row.lastAttemptAt, let word = Self.word(row, state) else { continue }
            // The words as they went, whatever the item says now.
            let mark = row.correlation.components(separatedBy: "\u{1F}").first ?? word.mark
            let transcript = ItemPickup(paths: paths).transcript(session)
            if let at = transcript.flatMap({ ItemPickup.received($0, mark, since: attempt) }) {
                deliver(row, word, at: at, state: state, store: store)
                continue
            }
            // Its writer may be at work.
            if let until = row.leaseUntil, until > now { continue }
            if let box = boxes.find(session) {
                // In its box, or never written: one that is at rest and has not taken it never had it.
                guard row.mode == nil, !box.busy, now.timeIntervalSince(attempt) >= Self.restProof, transcript != nil else { continue }
                giveBack(row, word, "nothing of it reached its conversation", store: store)
            } else if transcript != nil {
                giveBack(row, word, "its conversation ended before taking it", store: store)
            }
        }
    }

    private func deliver(_ row: Engine.AnswerDelivery, _ word: Word, at: Date, state: RegistroState, store: Store) {
        _ = try? store.write { tx in
            guard try tx.move(Engine.AnswerDelivery.self, row.id, seen: .delivering, version: row.version, event: .deliver, by: owner, change: {
                $0.acknowledgedAt = at
                $0.mode = .steered
                $0.leaseOwner = nil
                $0.leaseUntil = nil
            }).won != nil, let way = Self.way(row, state), !way.delivered else { return }
            // Written and killed before it was said.
            try tx.post(RegistroEvent(at: at, Self.event(row, session: row.targetSession ?? "?", .delivered, nil, work: tx.get(Engine.Work.self, row.item) != nil)))
        }
        _ = try? store.flush([.registro])
    }

    private func giveBack(_ row: Engine.AnswerDelivery, _ word: Word, _ why: String, store: Store) {
        _ = try? store.write { tx in
            guard try tx.move(Engine.AnswerDelivery.self, row.id, seen: .delivering, version: row.version, event: .release, by: owner, change: {
                $0.mode = nil
                $0.leaseOwner = nil
                $0.leaseUntil = nil
                $0.errorCode = "not_taken"
            }).won != nil else { return }
            try tx.post(RegistroEvent(at: tx.at, Self.event(row, session: row.targetSession ?? "?", .failed, "Not delivered (\(why)): it goes again.")))
        }
        _ = try? store.flush([.registro])
    }

    /// - Parameter work: the item is a piece of work: its gift carried, the work goes on (E-R16).
    static func event(_ row: Engine.AnswerDelivery, session: String, _ outcome: DeliveryOutcome, _ detail: String?, work: Bool = false) -> RegistroEvent.Change {
        switch row.kind {
        case .answer, .undo: return .delivery(item: row.item, session: session, outcome: outcome, detail: detail)
        case .message: return .carried(item: row.item, message: messageId(row), session: session, outcome: outcome, detail: detail)
        case .gift: return .handed(item: row.item, session: session, outcome: outcome, detail: detail, work: work ? true : nil)
        }
    }

    /// Whether an item is a piece of work: a gift of it carried does not end it (G3, E-R16).
    func isWork(_ item: String) -> Bool {
        Store.exists(paths) && ((try? Store.open(paths).read { try $0.get(Engine.Work.self, item) }) ?? nil) != nil
    }

    static func messageId(_ row: Engine.AnswerDelivery) -> String { row.subject.split(separator: "@", maxSplits: 1).first.map(String.init) ?? row.subject }

    /// The word a row is of, as the Registro has it now; nil when it is no longer said.
    static func word(_ row: Engine.AnswerDelivery, _ state: RegistroState) -> Word? {
        guard let entry = state[row.item] else { return nil }
        switch row.kind {
        case .answer, .undo: return answer(entry).flatMap { $0.id == row.id ? $0 : nil }
        case .message: return entry.thread.first { $0.message.id == messageId(row) }.map { message($0.message, $0.way, entry) }
        case .gift: return gift(entry).id == row.id ? gift(entry) : nil
        }
    }

    static func way(_ row: Engine.AnswerDelivery, _ state: RegistroState) -> RegistroState.AnswerDelivery? {
        guard let entry = state[row.item] else { return nil }
        switch row.kind {
        case .answer, .undo: return entry.delivery
        case .message: return entry.thread.first { $0.message.id == messageId(row) }?.way
        case .gift: return entry.gift
        }
    }

    // MARK: with a wake

    /// A wake takes the answer on: one that a conversation has, or may have, is not
    /// its to carry. True when it is.
    static func handOver(_ tx: StoreTransaction, _ wake: Engine.Wake, run: Engine.Run, entry: RegistroState.Entry) throws -> Bool {
        guard let word = answer(entry) else { return true }
        _ = try tx.insertOnce(word.row(at: tx.at), unique: ["item", "kind", "subject"], same: ["payloadSha256"])
        guard let row = try tx.get(Engine.AnswerDelivery.self, word.id) else { return true }
        guard row.state == .pending else { return row.state == .fallbackQueued && row.wake == wake.id }
        guard let claimed = try tx.move(Engine.AnswerDelivery.self, row.id, seen: .pending, event: .claim, by: "exec", change: {
            $0.generation += 1
            $0.lastAttemptAt = tx.at
        }).won else { return false }
        return try tx.move(Engine.AnswerDelivery.self, row.id, seen: .delivering, version: claimed.version, event: .fallBack, by: "exec") {
            $0.mode = .wakeFallback
            $0.wake = wake.id
            $0.targetRun = run.id
        }.won != nil
    }

    /// The trips a run's wakes carry, for its end.
    static func carried(_ tx: StoreTransaction, wakes: [String], well: Bool) throws -> [(id: String, seen: DeliveryState, event: DeliveryState.Event)] {
        try wakes.flatMap { wake in
            try tx.all(Engine.AnswerDelivery.self, where: "wake = ? AND state = 'fallback_queued'", [.text(wake)]).map {
                ($0.id, .fallbackQueued, well ? .deliver : .wakeReturned)
            }
        }
    }
}
