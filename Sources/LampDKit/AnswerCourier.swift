import Foundation
import LampBoardCore
#if canImport(Glibc)
import Glibc
#elseif canImport(Musl)
import Musl
#elseif canImport(Darwin)
import Darwin
#endif

/// The person's answer carried into the conversation of the agent that asked
/// (§7): one message into the live session's box, Claude Code's own (D81), the
/// same two lines the Mac's panel writes (`PeerBox`).
///
/// Once: each trip is a row (`DeliveryDesk`), claimed before the message goes; a box
/// that took it whole is not written to again while that conversation lives, and a
/// claim left by a process that died is settled by the conversation's own transcript.
/// It is delivered when the transcript has it. A session that is not running gets
/// nothing and nothing is written; the next round tries again, and so the answer
/// arrives when the session next starts. Which session is `ItemReach.route`'s
/// answer at that moment, the one the item's page shows. A box that refuses is a failure
/// on the item, tried again on the next round, at most `maxFailures` times. The
/// answer itself is already in the Registro: nothing here can hold it back.
///
/// An undo goes the same way to the agent that decided, and an item the person
/// gave to an agent goes to that agent's conversation, with a claim of its own
/// (`handed`): the item leaves the list when the conversation has it.
public struct AnswerCourier: Sendable {

    public static let maxFailures = RegistroState.AnswerDelivery.maxFailures
    /// An answer older than this is not carried any more: the question asked
    /// again within it gets the same answer (`RegistroState.answerWindow`).
    public static let window = RegistroState.answerWindow
    /// Who the message is from, in the transcript's `origin.from`.
    public static let sender = "lampboard-registro"

    public let paths: LampDPaths
    let boxes: SessionBoxes

    public init(paths: LampDPaths) {
        self.paths = paths
        boxes = SessionBoxes(directory: paths.claudeDirectory + "/sessions")
    }

    /// One pass: each due answer and gift whose session has a box now goes,
    /// under a lock of its own so that two processes never both send it.
    @discardableResult
    public func run(now: Date, only: Set<String>? = nil) -> [RegistroEvent] {
        let store = RegistroStore(paths: paths)
        let state = store.state()
        let desk = DeliveryDesk(paths: paths)
        // The words already in somebody's box, or left by a process that died.
        if Store.exists(paths) { desk.prove(boxes: boxes, now: now) }
        let rows = Store.exists(paths) ? desk.rows() : [:]
        let open: Open? = rows.map { rows in { DeliveryDesk.isOpen($0, rows, way: $1) } }
        func trips(_ state: RegistroState) -> [Trip] {
            answers(state, now: now, only: only, open: open) + messageTrips(state, now: now, only: only, open: open) + giftTrips(state, now: now, only: only, open: open)
        }
        // Nothing reachable, nothing touched: not even the lock file.
        guard trips(state).contains(where: { boxes.find($0.session) != nil })
                || nudges(state, now: now, only: only).contains(where: { boxes.find($0.session) != nil }) else { return [] }
        return (try? FileLock.with(store.path + ".deliver.lock") { () -> [RegistroEvent] in
            var out: [RegistroEvent] = []
            for trip in trips(store.state()) { out += carry(trip, in: store, desk: open == nil ? nil : desk, now: now) }
            for nudge in nudges(store.state(), now: now, only: only) {
                // Once: written before it goes, whatever comes of it.
                guard let box = boxes.find(nudge.session), let wire = PeerBox.wire(token: box.token, content: nudge.message, from: Self.sender) else { continue }
                let event = RegistroEvent(at: now, .nudged(item: nudge.item, session: nudge.session))
                guard (try? store.append(event)) != nil else { continue }
                _ = SessionBoxes.write(wire, to: box.socketPath)
                out.append(event)
            }
            return out
        }) ?? []
    }

    /// One message into one box: the row claimed, the Registro's own claim, the send,
    /// the result. With no store, the Registro's claim is the only one.
    private func carry(_ trip: Trip, in store: RegistroStore, desk: DeliveryDesk?, now: Date) -> [RegistroEvent] {
        guard let box = boxes.find(trip.session),
              let wire = PeerBox.wire(token: box.token, content: trip.message, from: Self.sender) else { return [] }
        let row = desk?.claim(trip.word, session: trip.session, now: now)
        if desk != nil, row == nil { return [] }
        WorkFault.reach(.courierClaimed)
        let said = row ?? trip.word.row(at: now)
        let work = said.kind == .gift && DeliveryDesk(paths: paths).isWork(said.item)
        func event(_ outcome: DeliveryOutcome, _ detail: String?) -> RegistroEvent {
            RegistroEvent(at: now, DeliveryDesk.event(said, session: trip.session, outcome, detail, work: work))
        }
        let claim = event(.sending, nil)
        guard (try? store.append(claim)) != nil else {
            if let row { desk?.refused(row, code: "registro", now: now) }
            return []
        }
        WorkFault.reach(.courierSaid)
        let result: RegistroEvent
        switch SessionBoxes.write(wire, to: box.socketPath) {
        case .success:
            WorkFault.reach(.courierWritten)
            if let row { desk?.written(row, now: now) }
            result = event(.delivered, nil)
        case .failure(let refusal):
            if let row { desk?.refused(row, code: "box", now: now) }
            let why = refusal.reason
            let count = (DeliveryDesk.way(said, store.state())?.failures ?? 0) + 1
            result = event(.failed, count >= Self.maxFailures ? "Not delivered after \(count) tries (\(why)): \(Self.gaveUp(said.kind))"
                : "Not delivered yet (\(why)): tried again on the next round.")
        }
        WorkFault.reach(.courierNoted)
        // Unwritten, the claim stands: unknown, and settled by the conversation's transcript.
        return (try? store.append(result)) != nil ? [claim, result] : [claim]
    }

    private static func gaveUp(_ kind: Engine.AnswerDelivery.Kind) -> String {
        switch kind {
        case .answer, .undo: return "the agent reads it with lampd item show."
        case .message: return "send it again, or say it there."
        case .gift: return "give it to another agent."
        }
    }
}
