import Foundation
import LampBoardCore

/// What is still to carry.
extension AnswerCourier {

    /// The messages still to carry: the person's words and what takes an answer back.
    public static func messages(_ state: RegistroState, now: Date, only: Set<String>? = nil) -> [(entry: RegistroState.Entry, word: RegistroState.Word)] {
        state.all.filter { only?.contains($0.item.id) ?? true }.flatMap { entry in
            entry.thread.filter { word in
                word.message.by == "you" && (word.message.what == nil || word.message.what == "takeback")
                    && now.timeIntervalSince(max(word.message.at, word.way.from ?? word.message.at)) <= window
                    && !word.way.delivered && !word.way.unknown && word.way.failures < maxFailures
            }.map { (entry, $0) }
        }
    }

    /// The gifts still to carry: given, not delivered, not left unknown, under
    /// the cap. A problem that came back, or an item closed meanwhile, is not.
    public static func gifts(_ state: RegistroState, now: Date, only: Set<String>? = nil) -> [RegistroState.Entry] {
        state.all.filter { entry in
            only?.contains(entry.item.id) ?? true && entry.isOpen && entry.givenTo != nil && entry.givenTo != "you"
                && !entry.gift.delivered && !entry.gift.unknown && entry.gift.failures < maxFailures
                && now.timeIntervalSince(entry.givenAt ?? now) <= window
        }
    }

    /// The answers and undos still to carry, and the questions about a thing that changed: never delivered, never
    /// left unknown, under the cap, recent, and not put away.
    public static func due(_ state: RegistroState, now: Date, only: Set<String>? = nil) -> [RegistroState.Entry] {
        state.all.filter { entry in
            guard only?.contains(entry.item.id) ?? true,
                  let closed = entry.closed, [.answered, .undone, .staleTarget].contains(closed.reason) else { return false }
            return now.timeIntervalSince(max(closed.at, entry.delivery.from ?? closed.at)) <= window && !entry.delivery.delivered && !entry.delivery.unknown
                && !entry.delivery.dropped && entry.delivery.failures < maxFailures && message(entry) != nil
        }
    }
}
