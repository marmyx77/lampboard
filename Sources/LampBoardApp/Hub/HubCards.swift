import Combine
import Foundation
import LampBoardCore

/// What is marked on the requests' cards and not sent, what their machines refused, and the
/// forms too long for their row (D345). A card redraws for a letter; the list does not.
@MainActor
final class HubCardDesk: ObservableObject {
    /// What a machine did not take, until something is pressed again.
    @Published var refused: [String: ItemRefusal] = [:]
    /// What was sent of a list, until its machine shows it.
    @Published var going: [String: Engine.JSON] = [:]
    /// A word about what was just pressed.
    @Published var said: [String: String] = [:]
    /// The person's word on tidying sent to a machine, shown until the machine says it (D420).
    var tidySent: [String: InboxTidy.Policy] = [:]
    /// The cards ticked on a proposal to put them away, by its row, once the person touched one.
    @Published var tidyChosen: [String: Set<String>] = [:]
    @Published private(set) var wholes: [String: RequestFacts] = [:]
    /// The question to scroll to, each time it changes.
    @Published var jump: (id: String, count: Int)?

    /// A row's few words, worked out once for what it carries and what is marked on it.
    private var summaries: [String: (key: Int, words: String?)] = [:]
    /// The cards themselves, the same way: a form is read once, not at every redraw (verifier 5: 482 ms).
    private var made: [String: (key: Int, card: RequestCard)] = [:]
    /// The items' titles of each machine, by their own id, for the words of a choice.
    private var titles: (rows: Int, byHost: [String: [String: String]])?

    func card(_ row: RegistroInboxJSON.RowPayload, draft: CardDraft?, can: Set<String>, titles all: () -> [String: String], name: String) -> RequestCard? {
        var hasher = Hasher()
        // What a card reads of its row: its facts, title, place and close.
        hasher.combine(row.facts)
        hasher.combine(row.title)
        hasher.combine(row.place)
        hasher.combine(row.closeReason)
        hasher.combine(draft)
        hasher.combine(wholes[row.id])
        hasher.combine(can)
        // Its words of time ("ends 18:00", "as of 08:32") move with the minute.
        hasher.combine(Int(Date().timeIntervalSince1970 / 60))
        let key = hasher.finalize()
        if let known = made[row.id], known.key == key { return known.card }
        guard let card = RequestCard(row, whole: wholes[row.id], draft: draft ?? CardDraft(), here: .init(can: can, name: name, titles: all(), now: Date())) else { return nil }
        made[row.id] = (key, card)
        return card
    }

    func titles(_ host: String, rows: [RegistroInboxJSON.RowPayload]) -> [String: String] {
        if titles?.rows != rows.count { titles = (rows.count, [:]) }
        if let known = titles?.byHost[host] { return known }
        var out: [String: String] = [:]
        for row in rows where row.id.hasPrefix(host + "/") { out[String(row.id.dropFirst(host.count + 1))] = row.title }
        titles?.byHost[host] = out
        return out
    }

    private let link: HubInboxLink
    private var coming: [String: Data] = [:]
    private var asked: [String: Int] = [:]
    private var watch: AnyCancellable?
    /// A form is at most what its answer may weigh, several times over.
    private static let most = 8 * 1024 * 1024

    init(link: HubInboxLink) {
        self.link = link
        watch = link.pieces.receive(on: RunLoop.main).sink { [weak self] host, piece in self?.arrived(host, piece) }
    }

    /// A form asked for whole, once for what its row carries.
    func need(_ row: RegistroInboxJSON.RowPayload) {
        guard let (host, item) = HubInboxFeed.split(row.id), let facts = row.facts?.request, facts.cut == true else { return }
        let key = facts.hashValue
        guard asked[row.id] != key, link.isConnected(host) else { return }
        asked[row.id] = key
        coming[row.id] = Data()
        if !link.send(MacToNode(request: ItemRequestFetch(item: item), at: Date()), host) { asked[row.id] = nil }
    }

    private func arrived(_ host: String, _ piece: ItemPiece) {
        let id = "\(host)/\(piece.item)"
        guard piece.id == nil, piece.file == nil, var data = coming[id] else { return }
        guard let offset = piece.offset, offset == data.count, let bytes = piece.data.flatMap({ Data(base64Encoded: $0) }), data.count + bytes.count <= Self.most else {
            coming[id] = nil
            return
        }
        data.append(bytes)
        coming[id] = piece.last == true ? nil : data
        if piece.last == true {
            wholes[id] = try? JSONDecoder().decode(RequestFacts.self, from: data)
        } else if !link.send(MacToNode(request: ItemRequestFetch(item: piece.item, offset: data.count), at: Date()), host) {
            coming[id] = nil
            asked[id] = nil
        }
    }

    func summary(_ row: RegistroInboxJSON.RowPayload, _ draft: CardDraft?, _ work: () -> String?) -> String? {
        var hasher = Hasher()
        hasher.combine(row.facts?.request)
        hasher.combine(draft)
        hasher.combine(wholes[row.id] != nil)
        let key = hasher.finalize()
        if let known = summaries[row.id], known.key == key { return known.words }
        let words = work()
        summaries[row.id] = (key, words)
        return words
    }

    func whole(_ row: RegistroInboxJSON.RowPayload) -> RequestFacts? { wholes[row.id] }

    /// What is not in the Inbox any more is let go.
    func keep(only ids: Set<String>) {
        wholes = wholes.filter { ids.contains($0.key) }
        refused = refused.filter { ids.contains($0.key) }
        going = going.filter { ids.contains($0.key) }
        asked = asked.filter { ids.contains($0.key) }
        summaries = summaries.filter { ids.contains($0.key) }
        made = made.filter { ids.contains($0.key) }
        titles = nil
    }
}

@MainActor
extension HubInboxFeed {

    /// The card of an item, with what is marked on it; nil where it asks with no form.
    func card(_ row: RegistroInboxJSON.RowPayload) -> RequestCard? {
        guard let request = row.facts?.request else { return nil }
        let host = Self.split(row.id)?.host ?? ""
        // A machine that takes no forms: the item as ever, its plain choices with it.
        if request.state == RequestState.pending.rawValue, !can(host).contains("request") { return nil }
        let rows = self.rows
        return cards.card(row, draft: drafts.cards?[row.id], can: can(host), titles: { [cards] in cards.titles(host, rows: rows) },
                          name: row.facts?.route?.name ?? row.facts?.ownerName ?? row.project)
    }

    /// What there is to do on a row's card, in a few words: the list's (A-I01).
    func summary(_ row: RegistroInboxJSON.RowPayload) -> String? {
        guard row.facts?.request != nil else { return nil }
        return cards.summary(row, drafts.cards?[row.id]) { card(row)?.summary }
    }

    /// The card shown.
    var card: RequestCard? { row.flatMap(card) }

    /// It is drawn, and not only its outcome.
    func isCardDrawn(_ item: InboxItem, _ card: RequestCard) -> Bool {
        card.isPending && item.here.local?.travels != true && item.view != .done && item.view != .expired
    }

    /// Kept as it is marked; the list hears of it when its few words change.
    func mark(_ id: String, _ draft: CardDraft) {
        let before = find(id).flatMap(summary)
        var all = drafts.cards ?? [:]
        all[id] = draft.isEmpty ? nil : draft
        drafts.cards = all.isEmpty ? nil : all
        cards.objectWillChange.send()
        store.saveSoon { [weak self] in self?.drafts ?? InboxDrafts() }
        if find(id).flatMap(summary) != before { refresh() }
    }

    func write(_ text: String, in field: CardField, of id: String) {
        let draft = drafts.cards?[id] ?? CardDraft()
        guard draft.text(field) != text else { return }
        mark(id, draft.writing(text, in: field))
    }

    @discardableResult
    func press(card act: CardAct) -> Bool {
        guard let row, let card, let result = card.press(act) else { return false }
        let id = row.id
        cards.refused[id] = nil
        cards.said[id] = nil
        switch result {
        case .draft(let draft, let said):
            mark(id, draft)
            cards.said[id] = said
        case .say(let kind, let text, let response): say(row, kind, text, response: response)
        case .now(let response, let said):
            guard cards.going[id] == nil, let (host, item) = Self.split(id) else { return false }
            let action = RegistroAction(item: item, verb: .respond, response: response)
            if let problem = action.problem { tell("Not sent: \(problem).", bad: true); return true }
            guard link.send(MacToNode(item: action, at: Date()), host) else {
                tell("Not sent: \(host) is not connected. What you marked is kept here.", bad: true)
                return true
            }
            pressed.append(action)
            cards.going[id] = row.facts?.request?.result ?? .null
            cards.said[id] = said
        case .words(let text): say(row, .words, text)
        case .show(let other):
            let host = Self.split(id)?.host ?? ""
            open(find(host + "/" + other) != nil ? host + "/" + other : other)
        case .link(let url):
            went.append("link " + url.absoluteString)
            hands.open(url)
        case .details: detailsOpen = true
        case .jump(let question): cards.jump = (question, (cards.jump?.count ?? 0) + 1)
        }
        return true
    }

    /// One of a short list; what is only the person's is asked of them first (I1).
    func pressQuick(_ option: InboxItem.Option) {
        guard let row, case .option(let id) = option.button.act, let card, case .questions(let set) = card.body, let question = set.questions.first?.id else { return }
        guard option.onlyYou else { _ = press(card: .pick(question, id)); return }
        hands.confirm("\(option.button.title) — \(row.title)") { [weak self] yes in
            if yes { _ = self?.press(card: .pick(question, id)) } else { self?.tell("Not sent: it is yours to confirm, and it was not confirmed.", bad: true) }
        }
    }

    /// What its machine says of it has come: what was going has gone.
    func settleCards() {
        for (id, before) in cards.going where (find(id)?.facts?.request?.result ?? .null) != before { cards.going[id] = nil }
        guard let kept = drafts.cards else { return }
        let over = kept.keys.filter { id in find(id).map { $0.facts?.request.map { $0.state != RequestState.pending.rawValue } ?? true } ?? false }
        if !over.isEmpty {
            let next = kept.filter { !over.contains($0.key) }
            drafts.cards = next.isEmpty ? nil : next
            store.saveSoon { [weak self] in self?.drafts ?? InboxDrafts() }
        }
        cards.keep(only: Set(rows.map(\.id)))
    }
}
