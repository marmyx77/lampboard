import Foundation
import LampBoardCore

/// Where each of them goes.
extension AnswerCourier {

    /// Each answer and the conversation it goes to, when this machine knows one:
    /// the route its page shows.
    public func answerTrips(_ state: RegistroState, now: Date, only: Set<String>? = nil) -> [(item: String, session: String, message: String)] {
        answers(state, now: now, only: only, open: nil).map { ($0.word.item, $0.session, $0.message) }
    }

    typealias Open = (DeliveryDesk.Word, RegistroState.AnswerDelivery) -> Bool
    typealias Trip = (word: DeliveryDesk.Word, session: String, message: String)

    func answers(_ state: RegistroState, now: Date, only: Set<String>?, open: Open?) -> [Trip] {
        let due = Self.due(state, now: now, only: only, open: open)
        guard !due.isEmpty else { return [] }
        let reach = ItemReach(paths: paths, state: state)
        return due.compactMap { entry in
            let route = reach.route(entry)
            guard let session = route.session, let word = DeliveryDesk.answer(entry),
                  let message = Self.message(entry, now: now, pictures: pictures(entry)) else { return nil }
            return (word, session, message)
        }
    }

    /// The pictures sent with the answer that stands.
    func pictures(_ entry: RegistroState.Entry) -> [String] {
        guard let at = entry.closed?.at else { return [] }
        let files = ItemFiles(paths: paths)
        return entry.thread.filter { $0.message.what == "files" && $0.message.at == at }.flatMap { $0.message.files ?? [] }
            .compactMap { files.path(item: entry.item.id, file: $0.id) }
    }

    /// Each message and the conversation it goes to.
    func messageTrips(_ state: RegistroState, now: Date, only: Set<String>?, open: Open?) -> [Trip] {
        let due = Self.messages(state, now: now, only: only, open: open)
        guard !due.isEmpty else { return [] }
        let reach = ItemReach(paths: paths, state: state)
        return due.compactMap { entry, word in
            let route = reach.route(entry)
            guard let session = route.session else { return nil }
            return (DeliveryDesk.message(word.message, word.way, entry), session, Self.note(word.message, in: entry, paths: paths))
        }
    }

    /// The agents to remind, once: words picked up, nothing said since, its
    /// conversation running.
    func nudges(_ state: RegistroState, now: Date, only: Set<String>? = nil) -> [(item: String, session: String, message: String)] {
        let due = state.all.filter { entry in
            guard only?.contains(entry.item.id) ?? true, entry.isWithAgent, let way = entry.way, way.nudged == nil,
                  let picked = way.picked else { return false }
            return now.timeIntervalSince(picked) >= ItemTrip.nudgeAfter && now.timeIntervalSince(picked) <= Self.window
        }
        guard !due.isEmpty else { return [] }
        let reach = ItemReach(paths: paths, state: state)
        return due.compactMap { entry in
            let route = reach.route(entry)
            guard route.kind == .live, let session = route.session else { return nil }
            return (entry.item.id, session, "The person is still waiting on \(entry.item.id) «\(Self.title(entry))»: you took their words up and nothing has settled it."
                + Self.closing(entry.item.id))
        }
    }

    /// Each gift and the conversation it goes to, when this machine knows one.
    func giftTrips(_ state: RegistroState, now: Date, only: Set<String>?, open: Open?) -> [Trip] {
        let gifts = Self.gifts(state, now: now, only: only, open: open)
        guard !gifts.isEmpty else { return [] }
        let reach = ItemReach(paths: paths, state: state)
        return gifts.compactMap { entry in
            guard let to = entry.givenTo, let session = reach.conversation(of: to, project: entry.item.owner.project) else { return nil }
            return (DeliveryDesk.gift(entry), session, Self.gift(entry))
        }
    }
}
