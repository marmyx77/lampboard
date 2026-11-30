import Combine
import Foundation
import LampBoardCore

/// Done, past what the Inbox carries: each machine's history, a page at a time,
/// searched where it is kept. A machine that keeps none by the page has what it
/// carried searched here.
@MainActor
final class HubInboxDone: ObservableObject {

    /// The rows the machines answered with, for what is being looked at.
    @Published private(set) var rows: [RegistroInboxJSON.RowPayload] = []
    /// Waiting rows past those carried, and somebody's work that is stopped.
    private var waiting: [String: [RegistroInboxJSON.RowPayload]] = [:]

    private let link: HubInboxLink
    private var watch: AnyCancellable?
    /// What each machine was asked and has not answered, in order: a link answers in
    /// the order it was asked.
    private var asked: [String: [(query: DoneQuery, round: Int)]] = [:]
    /// Where each machine's next page starts.
    private var next: [String: String] = [:]
    private var found: [String: [RegistroInboxJSON.RowPayload]] = [:]
    private var round = 0
    private var later: DispatchWorkItem?
    private var query = DoneQuery()
    static let page = 50

    init(link: HubInboxLink) {
        self.link = link
        watch = link.pages.receive(on: RunLoop.main).sink { [weak self] host, page in self?.arrived(host, page) }
    }

    /// Asked again, from the start, for what the person looks at.
    func ask(_ looking: InboxList.Looking, _ machines: [String: RegistroInboxJSON.Payload], soon: Bool = false) {
        later?.cancel()
        let work = DispatchWorkItem { [weak self] in MainActor.assumeIsolated { self?.start(looking, machines) } }
        later = work
        DispatchQueue.main.asyncAfter(deadline: .now() + (soon ? 0.25 : 0), execute: work)
    }

    private func start(_ looking: InboxList.Looking, _ machines: [String: RegistroInboxJSON.Payload]) {
        round += 1
        found = [:]
        next = [:]
        let words = looking.query.trimmingCharacters(in: .whitespacesAndNewlines)
        query = DoneQuery(query: words.isEmpty ? nil : String(words.prefix(200)), by: looking.by,
                          project: looking.desk.project, limit: Self.page)
        if looking.place == .archived || looking.place == .expired {
            query.view = looking.place.rawValue
            query.by = nil
        }
        if let outcome = looking.desk.outcome { query.outcome = outcome.rawValue }
        if let source = looking.desk.source { query.source = source.rawValue }
        if looking.desk.today { query.since = Calendar.current.startOfDay(for: Date()) }
        if looking.place == .runs {
            query = DoneQuery(project: looking.desk.project, limit: Self.page, view: RunLines.view)
        }
        // A page of another place than Done is a later lampd's.
        let word = query.view == "archived" ? "archive" : query.view == RunLines.view ? RunLines.word : "done"
        for (host, machine) in machines where (machine.can ?? []).contains(word) { send(query, host) }
    }

    /// The next page of each machine that has one.
    func more() {
        for (host, cursor) in next where asked[host]?.isEmpty ?? true {
            var query = query
            query.before = cursor
            next[host] = nil
            send(query, host)
        }
    }

    var hasMore: Bool { !next.isEmpty }

    /// The folded waiting rows the Inbox does not carry.
    func askWaiting(_ machines: [String: RegistroInboxJSON.Payload]) {
        for (host, machine) in machines where (machine.can ?? []).contains("done") {
            send(DoneQuery(limit: DoneQuery.maxLimit, view: "waiting"), host)
        }
    }

    /// Somebody's work that is stopped, and is with somebody.
    func askBlocked(_ machines: [String: RegistroInboxJSON.Payload]) {
        for (host, machine) in machines where (machine.can ?? []).contains("archive") {
            send(DoneQuery(limit: DoneQuery.maxLimit, view: "blocked"), host)
        }
    }

    private func send(_ query: DoneQuery, _ host: String) {
        guard query.problem == nil, link.send(MacToNode(done: query, at: Date()), host) else { return }
        asked[host, default: []].append((query, round))
        // A line lost with its link answers nothing: what comes after would be read as its answer.
        let mark = round
        DispatchQueue.main.asyncAfter(deadline: .now() + 20) { [weak self] in
            MainActor.assumeIsolated { self?.asked[host]?.removeAll { $0.round == mark && $0.query == query } }
        }
    }

    private func arrived(_ host: String, _ page: DonePage) {
        guard var waits = asked[host], !waits.isEmpty else { return }
        let (query, asking) = waits.removeFirst()
        asked[host] = waits
        let got = page.rows.map { row -> RegistroInboxJSON.RowPayload in
            var row = row
            row.id = "\(host)/\(row.id)"
            let related = row.facts?.related?.map { "\(host)/\($0)" }
            let visit = row.facts?.visit
            row.facts?.related = related
            row.facts?.visit = visit.map { Dictionary($0.map { ("\(host)/\($0.key)", $0.value) }) { first, _ in first } }
            return row
        }
        if let view = query.view, view == "waiting" || view == "blocked" {
            waiting[view] = (waiting[view] ?? []).filter { !$0.id.hasPrefix(host + "/") } + got
        } else {
            guard asking == round else { return }
            found[host, default: []] += got
            next[host] = page.next
        }
        rows = found.keys.sorted().flatMap { found[$0] ?? [] } + waiting.keys.sorted().flatMap { waiting[$0] ?? [] }
    }
}
