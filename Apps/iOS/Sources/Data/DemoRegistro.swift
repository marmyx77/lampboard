import Foundation
import LampBoardCore

/// The demo's Registro: a real one, in memory, folded and shown by the Core as a
/// machine's `lampd` would, with agents that do what the person would see them do.
/// No network, ever; a new one at each launch.
@MainActor
final class DemoRegistro {

    private(set) var events: [RegistroEvent]
    var routes: [String: ItemRoute]
    private let targets: [String: [GiveTarget]]
    private let how: Set<String>
    private let now: @MainActor () -> Date
    /// How many times faster than in life the agents move: the tests wait for them.
    private let speed: Double
    private var pictures: [String: Data] = [:]
    private var scripted = false

    init(start: Date, now: @escaping @MainActor () -> Date, how: Set<String> = [], speed: Double = 1) {
        events = DemoInbox.events(start: start) + (how.contains("lane8") ? DemoInbox.lampdCards(start: start) : [])
        routes = DemoInbox.routes
        targets = DemoInbox.targets
        self.how = how
        self.now = now
        self.speed = speed
    }

    var state: RegistroState { RegistroState(events: events) }

    private func inbox(_ at: Date) -> RegistroInbox {
        let routes = routes, targets = targets
        return RegistroInbox(state: state, context: .init(now: at, heartbeat: at, route: { routes[$0.item.owner.project] }, targets: { targets[$0] ?? [] }))
    }

    var payload: RegistroInboxJSON.Payload? {
        var payload = RegistroInboxJSON.payload(inbox(now()))
        if how.contains("older") { Self.age(&payload) }
        // As it would have come: what does not travel is not here either.
        let encoder = JSONEncoder(), decoder = JSONDecoder()
        encoder.dateEncodingStrategy = .iso8601
        decoder.dateDecodingStrategy = .iso8601
        return (try? encoder.encode(payload)).flatMap { try? decoder.decode(RegistroInboxJSON.Payload.self, from: $0) }
    }

    /// What a `lampd` of 2.6 sends: sections, the page's first facts, nothing else.
    private static func age(_ payload: inout RegistroInboxJSON.Payload) {
        payload.more = nil
        payload.counts = nil
        payload.can = nil
        payload.language = nil
        let old: Set<String> = ["seen", "answer", "snooze", "done", "give", "clear", "accept_unverified", "did", "undo", "run", "split"]
        payload.rows = payload.rows.map { row in
            var row = row
            row.place = nil
            row.facts?.thread = nil
            row.facts?.trip = nil
            row.facts?.steps = nil
            row.facts?.slots = nil
            row.facts?.prior = nil
            row.facts?.estimate = nil
            row.facts?.notBetween = nil
            row.facts?.related = nil
            row.facts?.version = nil
            let verbs = row.facts?.verbs.filter(old.contains) ?? []
            row.facts?.verbs = verbs
            return row
        }
    }

    // MARK: - What the person does

    /// The way to the machine, looked at when something is pressed: where the tests'
    /// scripted turns happen, under a held answer.
    func prepare() {
        guard !scripted else { return }
        if how.contains("anew") {
            scripted = true
            after(0.5) { $0.askAnew("spend") }
        }
        if how.contains("elsewhere") {
            scripted = true
            after(0.5) { $0.write(.answered(item: "spend", option: "ok", text: nil, seq: nil, device: "mac")) }
        }
    }

    func act(_ action: RegistroAction) throws {
        guard action.verb != .seen else { return }
        guard let entry = state[action.item] else { throw ItemFailure(.refused, "no such item: \(action.item)") }
        if action.verb == .answer, let why = entry.stale(option: action.option, version: action.version) {
            if let event = action.event(at: now(), device: "phone") { events.append(event) }
            throw ItemFailure(.refused, why)
        }
        let at = now()
        if action.verb == .give, let words = action.text {
            events.append(RegistroEvent(at: at, .said(item: action.item, message: ItemMessage(
                id: "m-\(events.count)", by: "you", text: words, at: at, device: "phone", what: ItemMessage.gift), back: nil)))
        }
        let files = action.files?.map { ItemFile(id: $0, name: $0, type: "image/jpeg", bytes: pictures[$0]?.count ?? 0) }
        if action.verb == .say || (action.verb == .answer && files != nil) {
            let message = ItemMessage(id: "m-\(events.count)", by: "you", text: action.verb == .say ? action.text ?? "" : "", at: now(), device: "phone", files: files,
                                      what: action.verb == .say ? nil : "files")
            events.append(RegistroEvent(at: now(), .said(item: action.item, message: message, back: nil)))
        }
        if action.verb == .undo, entry.canReopen {
            events.append(RegistroEvent(at: now(), .reopened(item: action.item, by: "phone")))
        } else if action.verb != .say, let event = action.event(at: at, device: "phone") {
            events.append(event)
        }
        if how.contains("cut") {
            // It arrived, and the phone did not hear so.
            throw ItemFailure(.unknown, "the connection closed")
        }
        guard !how.contains("quiet") else { return }
        switch action.verb {
        case .answer, .say, .give, .retry: carry(action.item, action)
        case .did where entry.item.check != nil:
            let ok = !how.contains("fails")
            after(1.2) { $0.write(.checked(item: action.item, ok: ok)) }
        default: break
        }
    }

    func put(_ data: Data) -> String {
        let id = String(UUID().uuidString.lowercased().filter { $0 != "-" }) + "." + (ItemFile.kind(data.prefix(16))?.ext ?? "jpg")
        pictures[id] = data
        return id
    }

    func picture(_ id: String) -> Data? { pictures[id] }

    func page(_ query: DoneQuery) -> DonePage {
        let rows = InboxList.rows(payload).filter {
            $0.view.rawValue == query.view ?? "done" && (query.project == nil || $0.project == query.project)
                && InboxList.matches($0, query: query.query ?? "", by: query.by ?? "all")
        }.sorted { InboxList.doneAt($0) > InboxList.doneAt($1) }
        return DonePage(rows: rows, next: nil, total: rows.count)
    }

    /// A conversation started from the Inbox: what waited for it goes.
    func start(_ project: String) {
        guard let route = routes[project], route.kind != .live else { return }
        routes[project] = ItemRoute(.live, name: route.name, session: route.session ?? DemoInbox.conversation, folder: route.folder ?? "~/work/\(project)")
        for entry in state.all where entry.item.owner.project == project && entry.isPending { carry(entry.item.id, nil) }
    }

    // MARK: - What the agents do

    func write(_ change: RegistroEvent.Change) { events.append(RegistroEvent(at: now(), change)) }

    private func after(_ seconds: Double, _ run: @escaping @MainActor (DemoRegistro) -> Void) {
        Task { [weak self, speed] in
            try? await Task.sleep(nanoseconds: UInt64(seconds / speed * 1_000_000_000))
            if let self { run(self) }
        }
    }

    private func carry(_ id: String, _ action: RegistroAction?) {
        guard let project = state[id]?.item.owner.project, routes[project]?.kind == .live || action?.verb == .give || action?.to != nil else { return }
        after(1.5) { $0.arrive(id) }
        after(4) { $0.write(.picked(item: id, session: "s")) }
        after(8.2) { $0.finish(id, action) }
    }

    private func arrive(_ id: String) {
        guard let entry = state[id] else { return }
        for outcome in [DeliveryOutcome.sending, .delivered] {
            if entry.givenAt != nil, entry.closed == nil, entry.lastWord == nil || entry.lastWord?.message.what == ItemMessage.gift {
                write(.handed(item: id, session: "s", outcome: outcome, detail: nil))
            } else if let word = entry.lastWord, word.message.what != "answer" {
                write(.carried(item: id, message: word.message.id, session: "s", outcome: outcome, detail: nil))
            } else {
                write(.delivery(item: id, session: "s", outcome: outcome, detail: nil))
            }
        }
    }

    private func finish(_ id: String, _ action: RegistroAction?) {
        guard let entry = state[id], entry.isOpen || entry.isPending else { return }
        let name = entry.givenTo.map(GiveTarget.name) ?? routes[entry.item.owner.project]?.name ?? entry.item.owner.project
        let asked = action?.text?.trimmingCharacters(in: .whitespaces).hasSuffix("?") == true
        func said(_ text: String, back: Bool) {
            write(.said(item: id, message: ItemMessage(id: "a-\(events.count)", by: "agent", name: name, text: text, at: now()), back: back))
        }
        if action?.verb == .give, let words = DemoInbox.given[id] { return said(words, back: true) }
        if asked { return said("I am looking and will answer here. The item stays open.", back: true) }
        let option = (action?.option ?? entry.answer).map { $0.split(separator: "@").first.map(String.init) ?? $0 }
        let result = option.flatMap { DemoInbox.results[id]?[$0] } ?? DemoInbox.words[id] ?? "Got it, going ahead. I am closing the item."
        said(result, back: false)
        write(.resolved(item: id, by: name, result: result))
    }

    /// The question changes while an answer to it is held (D200).
    private func askAnew(_ id: String) {
        guard var item = state[id]?.item else { return }
        item.id = id + "-2"
        item.title = "Hosting: cap at 80 $ or accept 130 $?"
        item.options = [ItemOption(id: "cap", label: "Cap at 80 $", recommended: true), ItemOption(id: "ok", label: "Accept 130 $")]
        write(.created(item))
    }
}
