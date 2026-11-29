import Foundation
import LampBoardCore
import Observation

/// Done, past what the Inbox carries: each machine's history, a page at a time,
/// searched where it is kept. A machine that keeps none by the page has what it
/// carried searched here.
@MainActor
@Observable
final class InboxPages {

    /// The rows the machines answered with, for what is being looked at.
    private(set) var rows: [RegistroInboxJSON.RowPayload] = []
    /// A page is on its way.
    private(set) var reading = false
    /// The machines that did not answer for theirs, by name.
    private(set) var silent: [String] = []
    private(set) var hasMore = false

    @ObservationIgnored var reach = InboxReach()
    @ObservationIgnored private var waiting: [RegistroInboxJSON.RowPayload] = []
    /// Where each machine's next page starts.
    @ObservationIgnored private var next: [String: String] = [:]
    @ObservationIgnored private var found: [String: [RegistroInboxJSON.RowPayload]] = [:]
    @ObservationIgnored private var round = 0
    @ObservationIgnored private var later: Task<Void, Never>?
    @ObservationIgnored private var query = DoneQuery()
    static let page = 50

    /// Asked again, from the start, for what the person looks at.
    func ask(_ looking: InboxList.Looking, _ machines: [String: RegistroInboxJSON.Payload], soon: Bool = false) {
        later?.cancel()
        later = Task {
            if soon { try? await Task.sleep(nanoseconds: 250_000_000) }
            guard !Task.isCancelled else { return }
            round += 1
            found = [:]
            next = [:]
            let words = looking.query.trimmingCharacters(in: .whitespacesAndNewlines)
            query = DoneQuery(query: words.isEmpty ? nil : String(words.prefix(200)), by: looking.by, project: looking.project, limit: Self.page)
            let asked = machines.filter { ($0.value.can ?? []).contains("done") }.keys.sorted().map { ($0, query) }
            await read(asked, round: round)
        }
    }

    /// The next page of each machine that has one.
    func more() {
        guard !reading else { return }
        let asked = next.sorted { $0.key < $1.key }.map { id, cursor -> (String, DoneQuery) in
            var query = query
            query.before = cursor
            return (id, query)
        }
        guard !asked.isEmpty else { return }
        let round = round
        Task { await read(asked, round: round) }
    }

    /// The folded waiting rows the Inbox does not carry.
    func askWaiting(_ machines: [String: RegistroInboxJSON.Payload]) {
        for (id, machine) in machines where (machine.can ?? []).contains("done") {
            Task {
                guard let page = await reach.source(id)?.inboxPage(DoneQuery(limit: DoneQuery.maxLimit, view: "waiting")) else { return }
                waiting = waiting.filter { !$0.id.hasPrefix(id + "/") } + Self.hosted(page.rows, id)
                draw()
            }
        }
    }

    private func read(_ asked: [(String, DoneQuery)], round: Int) async {
        guard !asked.isEmpty else { return draw() }
        reading = true
        var quiet: [String] = []
        let reads = asked.map { id, query in (id, Task { @MainActor in await reach.source(id)?.inboxPage(query) }) }
        for (id, read) in reads {
            let page = await read.value
            guard round == self.round else { return }
            guard let page else {
                quiet.append(reach.source(id)?.displayName ?? id)
                continue
            }
            found[id, default: []] += Self.hosted(page.rows, id)
            next[id] = page.next
        }
        silent = quiet
        reading = false
        draw()
    }

    private func draw() {
        rows = found.keys.sorted().flatMap { found[$0] ?? [] } + waiting
        hasMore = !next.isEmpty
    }

    private static func hosted(_ rows: [RegistroInboxJSON.RowPayload], _ id: String) -> [RegistroInboxJSON.RowPayload] {
        rows.map { row in
            var row = row
            row.id = "\(id)/\(row.id)"
            let related = row.facts?.related?.map { "\(id)/\($0)" }
            row.facts?.related = related
            let visit = row.facts?.visit.map { Dictionary($0.map { ("\(id)/\($0.key)", $0.value) }) { first, _ in first } }
            row.facts?.visit = visit
            return row
        }
    }
}
