import Foundation
import LampBoardCore

/// A machine that keeps a Registro, played by the test run: it keeps the events, says
/// its Inbox to the app as `lampd` says it, takes what the app sends, and does what a
/// courier, an agent or a check would do when the test says so.
final class InboxMachine {
    private(set) var events: [RegistroEvent] = []
    private(set) var taken = 0
    /// Where the words of an item go, by its project.
    var routes: [String: ItemRoute] = [:]
    var targets: [String: [GiveTarget]] = [:]
    var can = RegistroInboxJSON.can
    /// The forms of its items, as it keeps them.
    var requests: [String: RequestFacts] = [:]
    var app: AppUnderTest
    /// How far its clock is ahead of the wall's: time that passed for its courier, as a test says it.
    var clock: TimeInterval = 0
    var now: Date { Date().addingTimeInterval(clock) }

    init(_ app: AppUnderTest) { self.app = app }

    var state: RegistroState { RegistroState(events: events) }

    private var inbox: RegistroInbox {
        RegistroInbox(state: state, context: .init(now: now, heartbeat: now, route: { [routes] in routes[$0.item.owner.project] },
                                                   targets: { [targets] in targets[$0] ?? [] }, request: { [requests] in requests[$0.item.id] },
                                                   // It stands for lampd, whose seal it does not keep: a step it is given is sealed.
                                                   proven: { _ in true }))
    }

    /// What it says now, as the app's test file keeps it.
    var payload: [String: Any] {
        var payload = RegistroInboxJSON.payload(inbox)
        payload.can = can
        let encoder = JSONEncoder()
        encoder.dateEncodingStrategy = .iso8601
        guard let data = try? encoder.encode(payload) else { return [:] }
        return (try? JSONSerialization.jsonObject(with: data) as? [String: Any]) ?? [:]
    }

    @discardableResult
    func wish(_ object: [String: Any]) -> Int {
        let body = (try? JSONSerialization.data(withJSONObject: object)).map { String(decoding: $0, as: UTF8.self) } ?? "{}"
        return app.raw(method: "POST", path: AppConfig.hubFilesPath, body: body).status
    }

    @discardableResult
    func press(_ wish: [String: Any]) -> Int { self.wish(["inbox": wish]) }

    func report() -> [String: Any] {
        let body = app.raw(method: "GET", path: AppConfig.hubPath).body
        return (try? JSONSerialization.jsonObject(with: Data(body.utf8)) as? [String: Any]) ?? [:]
    }

    var page: [String: Any] { report()["inboxPage"] as? [String: Any] ?? [:] }
    func text(_ key: String) -> String { page[key] as? String ?? "" }
    func list(_ key: String) -> [String] { page[key] as? [String] ?? [] }

    /// Says its Inbox.
    func say() { press(["payload": payload, "pages": pages]) }

    /// What it keeps past its Inbox: put away, expired, stopped.
    var pages: [Any] {
        let context = RegistroInbox.Context(now: now, heartbeat: now, route: { [routes] in routes[$0.item.owner.project] })
        let rows = ["archived", "expired", "blocked"].flatMap { DonePage.of(DoneQuery(view: $0), state: state, context: context).rows }
        let encoder = JSONEncoder()
        encoder.dateEncodingStrategy = .iso8601
        return (try? encoder.encode(rows)).flatMap { try? JSONSerialization.jsonObject(with: $0) as? [Any] } ?? []
    }

    func happen(_ change: RegistroEvent.Change, quietly: Bool = false) {
        events.append(RegistroEvent(at: Date(), change))
        if !quietly { say() }
    }

    func reset() {
        events = []
        clock = 0
        taken = 0
        requests = [:]
        can = RegistroInboxJSON.can
    }

    func append(_ event: RegistroEvent) { events.append(event) }

    func add(_ item: RegistroItem, at: Date = Date()) { events.append(RegistroEvent(at: at, .created(item))) }

    /// What the app sent and this has not taken yet, taken: written as `ItemDesk` writes it.
    @discardableResult
    func take() -> [RegistroAction] {
        let decoder = JSONDecoder()
        decoder.dateDecodingStrategy = .iso8601
        guard let raw = page["machine"], let data = try? JSONSerialization.data(withJSONObject: raw),
              let all = try? decoder.decode([RegistroAction].self, from: data) else { return [] }
        let new = Array(all.dropFirst(taken))
        taken = all.count
        for action in new {
            let now = Date()
            if action.verb == .give, let words = action.text {
                events.append(RegistroEvent(at: now, .said(item: action.item, message: ItemMessage(
                    id: "m-\(events.count)", by: "you", text: words, at: now, device: "mac", what: ItemMessage.gift), back: nil)))
            }
            if action.verb == .withdraw {
                events.append(RegistroEvent(at: now, .said(item: action.item, message: ItemMessage(
                    id: "m-\(events.count)", by: "you", text: action.text ?? "", at: now, device: "mac", what: ItemMessage.withdrawn), back: nil)))
            }
            let files = action.files?.map { ItemFile(id: $0, name: $0, type: "image/png", bytes: 100) }
            if action.verb == .say || (action.verb == .answer && files != nil) {
                let message = ItemMessage(id: "m-\(events.count)", by: "you", text: action.verb == .say ? action.text ?? "" : "", at: Date(), device: "mac", files: files,
                                          what: action.verb == .say ? nil : "files")
                events.append(RegistroEvent(at: Date(), .said(item: action.item, message: message, back: nil)))
            }
            request(action, now)
            if let event = action.event(at: now, device: "mac") { events.append(event) }
        }
        return new
    }

    /// A card's answer judged by the engine's own rule, and written beside its item.
    private func request(_ action: RegistroAction, _ now: Date) {
        guard var kept = requests[action.item], let payload = kept.payload else { return }
        let asked = ItemRequest.read(.object(["kind": .string(kept.kind), "payload": payload]), strict: false).request
        switch action.verb {
        case .respond:
            guard let response = action.response, case .taken(let outcome, _)? = asked?.take(response, by: "mac", at: now, earlier: kept.result) else {
                return wishes.append(action.item)
            }
            kept.result = outcome.result
            if let event = outcome.event { kept.state = RequestState.pending.after(event).state?.rawValue ?? kept.state }
            events.append(RegistroEvent(at: now, outcome.event == nil
                ? .said(item: action.item, message: ItemMessage(id: "m-\(events.count)", by: "you", text: outcome.words, at: now, device: "mac"), back: nil)
                : .answered(item: action.item, option: nil, text: outcome.words, seq: nil, device: "mac")))
        case .skip:
            kept.state = RequestState.cancelled.rawValue
            kept.result = ItemRequest.result("skipped")
            events.append(RegistroEvent(at: now, .answered(item: action.item, option: nil, text: "Skipped", seq: nil, device: "mac")))
        case .dismiss: kept.result = ItemRequest.result("dismissed")
        default: return
        }
        requests[action.item] = kept
    }

    /// What it could not take: a card that sends what the engine refuses.
    private(set) var wishes: [String] = []

    /// Waits for the app to send something, takes it, and says its Inbox.
    @discardableResult
    func receive(_ seconds: TimeInterval = 5) -> [RegistroAction] {
        let deadline = Date().addingTimeInterval(seconds)
        repeat {
            let got = take()
            if !got.isEmpty { say(); return got }
            Thread.sleep(forTimeInterval: 0.1)
        } while Date() < deadline
        return []
    }

    /// The person's last words on an item arrived where they go.
    func deliver(_ id: String, picked: Bool = false, quietly: Bool = false) {
        guard let entry = state[id] else { return }
        func arrived(_ outcome: DeliveryOutcome) -> RegistroEvent.Change {
            if let word = entry.lastWord { return .carried(item: id, message: word.message.id, session: "s", outcome: outcome, detail: nil) }
            if entry.givenAt != nil, entry.closed == nil { return .handed(item: id, session: "s", outcome: outcome, detail: nil) }
            return .delivery(item: id, session: "s", outcome: outcome, detail: nil)
        }
        for outcome in [DeliveryOutcome.sending, .delivered] { events.append(RegistroEvent(at: Date(), arrived(outcome))) }
        if picked { events.append(RegistroEvent(at: Date(), .picked(item: id, session: "s"))) }
        if !quietly { say() }
    }

    func reply(_ id: String, _ text: String, from name: String = "director", back: Bool) {
        happen(.said(item: id, message: ItemMessage(id: "a-\(events.count)", by: "agent", name: name, text: text, at: Date()), back: back))
    }

    func resolve(_ id: String, _ result: String, by: String = "director") { happen(.resolved(item: id, by: by, result: result)) }
}
