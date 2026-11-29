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
/// Once: a claim is written before the message goes and the result after it,
/// so a restart never sends again, and a claim left without its result is never
/// retried — the conversation is checked instead. A session that is not running
/// gets nothing and nothing is written; the next round tries again, and so the
/// answer arrives when the session next starts. Which session is `ItemReach.route`'s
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
        // Nothing reachable, nothing touched: not even the lock file.
        let state = store.state()
        guard answerTrips(state, now: now, only: only).contains(where: { boxes.find($0.session) != nil })
                || giftTrips(state, now: now, only: only).contains(where: { boxes.find($0.session) != nil })
                || messageTrips(state, now: now, only: only).contains(where: { boxes.find($0.session) != nil })
                || nudges(state, now: now, only: only).contains(where: { boxes.find($0.session) != nil }) else { return [] }
        return (try? FileLock.with(store.path + ".deliver.lock") { () -> [RegistroEvent] in
            var out: [RegistroEvent] = []
            for due in answerTrips(store.state(), now: now, only: only) {
                out += carry(due.message, to: due.session, in: store, now: now,
                             tries: { $0[due.item]?.delivery.failures ?? 0 }) { outcome, detail in
                    .delivery(item: due.item, session: due.session, outcome: outcome, detail: detail)
                }
            }
            for trip in messageTrips(store.state(), now: now, only: only) {
                out += carry(trip.message, to: trip.session, in: store, now: now,
                             tries: { $0[trip.item]?.thread.first { $0.message.id == trip.id }?.way.failures ?? 0 },
                             gaveUp: "send it again, or say it there.") { outcome, detail in
                    .carried(item: trip.item, message: trip.id, session: trip.session, outcome: outcome, detail: detail)
                }
            }
            for nudge in nudges(store.state(), now: now, only: only) {
                // Once: written before it goes, whatever comes of it.
                guard let box = boxes.find(nudge.session), let wire = PeerBox.wire(token: box.token, content: nudge.message, from: Self.sender) else { continue }
                let event = RegistroEvent(at: now, .nudged(item: nudge.item, session: nudge.session))
                guard (try? store.append(event)) != nil else { continue }
                _ = SessionBoxes.write(wire, to: box.socketPath)
                out.append(event)
            }
            for trip in giftTrips(store.state(), now: now, only: only) {
                out += carry(trip.message, to: trip.session, in: store, now: now, tries: { $0[trip.item]?.gift.failures ?? 0 },
                             gaveUp: "give it to another agent.") { outcome, detail in
                    .handed(item: trip.item, session: trip.session, outcome: outcome, detail: detail)
                }
            }
            return out
        }) ?? []
    }

    /// One message into one box: the claim, the send, the result.
    private func carry(_ message: String, to session: String, in store: RegistroStore, now: Date,
                       tries: (RegistroState) -> Int, gaveUp: String = "the agent reads it with lampd item show.",
                       _ event: (DeliveryOutcome, String?) -> RegistroEvent.Change) -> [RegistroEvent] {
        guard let box = boxes.find(session),
              let wire = PeerBox.wire(token: box.token, content: message, from: Self.sender) else { return [] }
        let claim = RegistroEvent(at: now, event(.sending, nil))
        guard (try? store.append(claim)) != nil else { return [] }
        let result: RegistroEvent
        switch SessionBoxes.write(wire, to: box.socketPath) {
        case .success:
            result = RegistroEvent(at: now, event(.delivered, nil))
        case .failure(let refusal):
            let why = refusal.reason
            let count = tries(store.state()) + 1
            result = RegistroEvent(at: now, event(.failed, count >= Self.maxFailures
                ? "Not delivered after \(count) tries (\(why)): \(gaveUp)"
                : "Not delivered yet (\(why)): tried again on the next round."))
        }
        // Unwritten, the claim stands: unknown, and never sent again.
        return (try? store.append(result)) != nil ? [claim, result] : [claim]
    }
}
