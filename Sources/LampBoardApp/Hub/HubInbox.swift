import AppKit
import Combine
import Foundation
import LampBoardCore
import SwiftUI

/// The Registro's Inbox in the Hub (ADR-69, D191, D201): one row at the top of the
/// column, and one page at the centre in three views. What it lists and what an
/// item offers are the Core's (`InboxList`, `InboxItem`); this keeps what the person
/// looks at, what they are writing, and what they pressed and has not left.
@MainActor
final class HubInboxFeed: ObservableObject {

    /// A choice opened under an item's buttons.
    enum Opened: String { case give, snooze, more, join }

    /// Every machine's Inbox, as one (the person sees everything, Q9).
    @Published private(set) var inbox: RegistroInboxJSON.Payload?
    /// Its notifications (A-U19), kept while the feed lives.
    var toasts: HubInboxToasts?
    @Published var looking = InboxList.Looking() { didSet { if looking != oldValue { refresh() } } }
    @Published private(set) var list = InboxList(rows: [], looking: .init(), now: Date())
    @Published var opened: Opened?
    /// The View panel, open.
    @Published var picking = false
    /// What is put away or taken back here and not heard back; and what was done to those
    /// with nothing new.
    @Published var hides = InboxHides()
    @Published var bulk: Bulk?
    /// «Withdraw all of these», listed and not done.
    @Published var bulkOpen = false
    /// The menu to close, and the withdrawal it opens.
    @Published var closing = false
    @Published var withdrawing = false
    @Published var withdrawWords = ""
    /// The order held while the person has their hand on the list.
    var pin: OrderPin?
    /// The pointer is over the list: what arrives waits under «N new» until it leaves (item 54).
    private(set) var pointerOnList = false
    /// «N new» pressed: what waits comes in at once, the pointer still on the list.
    private var lettingIn = false
    var attention = OrderAttention(view: "", now: Date())
    /// The step whose Copy was just pressed.
    @Published var copied: Int?
    /// Shown, and their machine not reached when they were: told seen once it is (A-U19).
    private var unsentSeen: Set<String> = []
    private var retryingSeen = false
    /// The day of «Not now…»'s own field.
    @Published var snoozeDay = Date().addingTimeInterval(2 * 86400)
    /// What was last done at once on the item shown, or why it was not.
    @Published var said: String?
    @Published var saidBad = false
    /// The item a «Starting …» was said about, and those words: they go once it runs (98).
    var startingSaid: (item: String, words: String)?
    /// A refusal of an item that is not the one shown any more.
    @Published var notice: String?
    /// «Done, check it» pressed here, until the machine says it is checking.
    @Published var checking: String?
    @Published var detailsOpen = false
    /// Counts the keys' moves: the list scrolls to the row then.
    @Published private(set) var moved = 0
    /// Moves the keys into the composer, each time it changes.
    @Published var writing = 0
    /// What is said here and not heard back, and what is kept beside it.
    /// Published by hand: a letter written redraws nothing.
    var drafts: InboxDrafts

    /// Counts the six seconds, and nothing else: a page's other words do not redraw for it.
    let clock = HubInboxClock()
    let files: HubInboxFiles
    /// The products' thumbnails and tables, through their machines (A-W13).
    let previews: HubProductPreviews
    /// The products' card of the item shown, open; it opens by itself when something new is made on it.
    @Published var productsOpen = false
    var arrival = ProductArrival()
    /// What «Made» shows (A-W11).
    @Published var made = HubMadeLook()
    let done: HubInboxDone
    let store: HubInboxStore
    /// The requests' cards: what is marked, refused, asked for whole.
    let cards: HubCardDesk
    /// What a button does outside the Registro; set once the Hub is built.
    var hands = HubInboxHands()

    let link: HubInboxLink
    var machines: [String: RegistroInboxJSON.Payload] = [:]
    /// The rows as they were when their words left: until one changes, «sent» is this Mac's word.
    var atSend: [String: RegistroInboxJSON.RowPayload] = [:]
    private var watches: Set<AnyCancellable> = []
    var ticker: Timer?
    /// For the tests' report.
    var pressed: [RegistroAction] = []
    var went: [String] = []
    /// The conversations started from a card, by `host/project`, and when: one at a time, so
    /// that pressing again while it starts makes no second one.
    var starting: [String: Date] = [:]
    /// The cards a conversation was started from, by id, with their `host/project`: what was
    /// kept on them goes once their machine names somebody to write to.
    var startedFrom: [String: String] = [:]

    init(link: HubInboxLink, store kept: HubInboxStore? = nil) {
        let store = kept ?? HubInboxStore()
        self.link = link
        self.store = store
        drafts = store.load()
        files = HubInboxFiles(link: link, store: store)
        previews = HubProductPreviews(link: link)
        done = HubInboxDone(link: link)
        cards = HubCardDesk(link: link)
        store.prune(drafts.kept)
        looking.desk = store.loadView()
        link.inboxes.receive(on: RunLoop.main).sink { [weak self] in self?.arrived($0) }.store(in: &watches)
        link.refusals.receive(on: RunLoop.main).sink { [weak self] host, refused in self?.refused(host: host, refused) }.store(in: &watches)
        done.$rows.dropFirst().receive(on: RunLoop.main).sink { [weak self] _ in self?.refresh() }.store(in: &watches)
        files.objectWillChange.receive(on: RunLoop.main).sink { [weak self] _ in self?.objectWillChange.send() }.store(in: &watches)
        // Ages and times move with the clock.
        Timer.publish(every: 30, on: .main, in: .common).autoconnect().sink { [weak self] _ in self?.refresh() }.store(in: &watches)
    }

    /// For the project page with no machine: a fixed Inbox.
    init(fixed: RegistroInboxJSON.Payload?) {
        link = HubInboxLink(inboxes: Empty().eraseToAnyPublisher())
        store = HubInboxStore(folder: URL(fileURLWithPath: NSTemporaryDirectory()).appendingPathComponent("lampboard-no-inbox"))
        drafts = InboxDrafts()
        files = HubInboxFiles(link: link, store: store)
        previews = HubProductPreviews(link: link)
        done = HubInboxDone(link: link)
        cards = HubCardDesk(link: link)
        inbox = fixed
    }

    /// The merged id is `host/id`: the machine, then its own id.
    nonisolated static func split(_ id: String) -> (host: String, item: String)? {
        guard let slash = id.firstIndex(of: "/") else { return nil }
        return (String(id[..<slash]), String(id[id.index(after: slash)...]))
    }

    // MARK: - What the machines say

    private func arrived(_ inboxes: [String: RegistroInboxJSON.Payload]) {
        machines = inboxes
        inbox = RegistroInboxJSON.merge(inboxes)
        for row in rows { heardOf(row) }
        deliverStarted()
        settleCards()
        hides.heard(rows, now: Date())
        // What its machine is done with lets go at its time, whether or not another payload comes.
        if let at = hides.nextRelease {
            DispatchQueue.main.asyncAfter(deadline: .now() + max(0.1, at.timeIntervalSinceNow + 0.1)) { [weak self] in
                MainActor.assumeIsolated { self?.refresh() }
            }
        }
        if drafts.seen.count > 300 {
            let here = Set(rows.map(\.id))
            drafts.seen = drafts.seen.filter { here.contains($0.key) }
        }
        refresh()
        settle()
    }

    /// What its machine says of an item this Mac has words about.
    private func heardOf(_ row: RegistroInboxJSON.RowPayload) {
        if checking == row.id { checking = nil }
        guard let local = drafts.local[row.id] else { return }
        switch local.stage {
        case .held, .uploading:
            // What they were written for is not what it asks now: they do not leave (D200).
            guard local.say.changed(row) else { return }
            takeBack(row.id, "The question changed after you read it: nothing was sent. " + (local.say.kind.isCard ? "What you marked is kept." : "Your words are back in the field."))
        case .kept: break
        case .sent:
            guard atSend[row.id].map({ $0 != row }) ?? true else { return }
            forget(row.id)
        }
    }

    func clearSaid() {
        said = nil
        saidBad = false
    }

    var rows: [RegistroInboxJSON.RowPayload] { InboxList.rows(inbox) }

    func refresh() {
        let now = Date()
        // A hide whose machine is done with it lets go after its grace, payload or not.
        if !hides.isEmpty { hides.tick(now) }
        // Another list, or nobody's hand on this one for a while: it takes its new order.
        if attention.show(listKey, now: now) != nil || attention.tick(now: now) != nil { pin = nil }
        var list = InboxList(rows: rows, pages: done.rows, uncarried: InboxList.uncarried(machines), blocked: InboxList.blocked(machines), local: drafts.local, hides: hides, looking: looking,
                             now: now, pin: pin, steady: pointerOnList && !lettingIn && pin != nil)
        // From the cards' own cache: a form is read again only when it, or what is marked on it, changed.
        var words: [String: String] = [:]
        for row in rows where row.facts?.request?.state == RequestState.pending.rawValue { words[row.id] = summary(row) }
        list.summary = { [words] in words[$0.id] }
        self.list = list
        pin = list.pin
        if let note = startingSaid, ItemRoute.startIsOver(rows.first { $0.id == note.item }?.facts?.route) {
            startingSaid = nil
            if said == note.words { clearSaid() }
        }
        // A product new on the item shown opens its card (A-W13); a revision, a removal or the same list again do not.
        if arrival.look(item: looking.chosen, products: row?.facts?.review?.products), !productsOpen { productsOpen = true }
        // The one number, on the Dock too (§4.1): all of To do.
        let badge = DockTile.badge(needsYou: list.todoCount)
        if let tile = NSApp?.dockTile, tile.badgeLabel != badge { tile.badgeLabel = badge }
    }

    /// The pointer came over the list, or left it: leaving, what waited comes in (item 54).
    func pointer(onList: Bool) {
        guard onList != pointerOnList else { return }
        pointerOnList = onList
        if !onList, !list.arrived.isEmpty { refresh() }
    }

    /// «N new»: what waited comes in now, where its order puts it.
    func letIn() {
        lettingIn = true
        refresh()
        lettingIn = false
    }

    /// The item shown: the first listed when there is none, or it is nowhere.
    func settle() {
        guard looking.chosen == nil || find(looking.chosen) == nil else { return }
        looking.chosen = list.listed.first?.id
        // Shown is seen, as Paperclip's issue page sends its read receipt when shown (A-U19).
        if let id = looking.chosen { seen(id) }
    }

    func find(_ id: String?) -> RegistroInboxJSON.RowPayload? {
        guard let id else { return nil }
        return rows.first { $0.id == id } ?? done.rows.first { $0.id == id }
    }

    var row: RegistroInboxJSON.RowPayload? { find(looking.chosen) }

    /// The chosen item as it is drawn now.
    var item: InboxItem? { row.map(item) }

    func item(_ row: RegistroInboxJSON.RowPayload) -> InboxItem {
        let host = Self.split(row.id)?.host ?? ""
        var titles: [String: String] = [:]
        for other in rows where other.view == .todo { titles[other.id] = other.title }
        return InboxItem(row, here: .init(
            now: Date(), can: can(host), local: drafts.local[row.id], offline: link.isConnected(host) ? nil : host,
            slots: drafts.slots[row.id] ?? [:], titles: titles, checking: checking == row.id))
    }

    /// What the machine that keeps an item takes: never only what every machine does.
    func can(_ host: String) -> Set<String> { Set(machines[host]?.can ?? []) }

    // MARK: - Looking

    var chosen: String? {
        get { looking.chosen }
        set { choose(newValue) }
    }

    /// Opens a first conversation's page, by its machine and task (J2); set by the Hub.
    var openInterview: ((String, String) -> Void)?

    /// A click on a row: a first conversation waiting on the person opens at the centre, where they
    /// answer (J2); any other is chosen.
    func press(_ id: String) {
        if let row = find(id), let task = row.opensInterview, let host = Self.split(row.id)?.host, let open = openInterview {
            open(host, task)
            return
        }
        choose(id)
    }

    func choose(_ id: String?) {
        attention.touched(now: Date())
        var next = looking
        next.chosen = id
        if next.sticky != id { next.sticky = nil }
        if let row = find(id) {
            // An item of another project, opened from elsewhere, is not hidden by a filter.
            if let project = next.desk.project, row.project != project { next.desk.project = nil }
            if list.view(row) == .todo, !row.goesOn { next.view = .todo }
        }
        if id != looking.chosen {
            clearSaid()
            detailsOpen = false
            copied = nil
            hides.forgetRefusal(looking.chosen ?? "")
        }
        opened = nil
        closing = false
        withdrawing = false
        looking = next
        if let id { seen(id) }
    }

    /// The item shown: its last answer read here, and its machine told; what is done is not seen again.
    private func seen(_ id: String) {
        guard let row = find(id) else { return }
        if let reply = row.replyId, drafts.seen[row.id] != reply { change { $0.seen[row.id] = reply } }
        guard ![.done, .expired, .blocked].contains(row.view) else { return }
        // Its machine not reached yet, as when the app starts: told once it is (A-U19).
        if !act(id, .seen) { unsentSeen.insert(id); retrySeen() }
    }

    /// The seen ones that could not go yet, tried again every two seconds until each went or is gone.
    private func retrySeen() {
        guard !unsentSeen.isEmpty, !retryingSeen else { return }
        retryingSeen = true
        DispatchQueue.main.asyncAfter(deadline: .now() + 2) { [weak self] in
            MainActor.assumeIsolated {
                guard let self else { return }
                self.retryingSeen = false
                for id in self.unsentSeen.sorted() where self.find(id) == nil || self.act(id, .seen) { self.unsentSeen.remove(id) }
                self.retrySeen()
            }
        }
    }

    /// Opened from elsewhere (the project page, a notification): its own view.
    func open(_ id: String) {
        if let row = find(id) {
            let view = list.view(row)
            looking.view = row.goesOn || view == .blocked ? .waiting : [.archived, .expired].contains(view) ? .done : view
            looking.place = view == .archived ? .archived : view == .expired ? .expired : .kept
            // What hides it is let go: it was asked for by name.
            if !looking.desk.shows(row, view: looking.view, now: Date(), calendar: .current) { look { $0 = $0.clear } }
            if row.stale != nil { looking.staleOpen = true }
            if looking.place != .kept { done.ask(looking, machines) }
        }
        choose(id)
    }

    func show(_ view: ItemPlace.View) {
        var next = looking
        // Each view keeps its own place (A-U08).
        next.leave()
        next.view = view
        next.sticky = nil
        looking = next
        opened = nil
        picking = false
        if view == .done { done.ask(looking, machines) }
        if view == .waiting { done.askBlocked(machines) }
        let back = looking.back(list.listed.map(\.id))
        if back != looking.chosen { choose(back) }
    }

    /// Only this project's items, until «All».
    func showOnly(_ name: String?) {
        look { $0.project = name }
        picking = false
    }

    func search(_ words: String) {
        guard words != looking.query else { return }
        looking.query = words
        if looking.view == .done { done.ask(looking, machines, soon: true) }
    }

    func searchBy(_ who: String) {
        looking.by = who
        looking.place = .kept
        done.ask(looking, machines)
    }

    /// «No word back», opened or folded: the first of them is the one shown.
    func unfold() {
        looking.foldOpen.toggle()
        guard looking.foldOpen, let first = list.sections.first(where: \.folds)?.rows.first else { return }
        choose(first.id)
        if list.uncarried > 0 { done.askWaiting(machines) }
    }

    func move(_ step: Int) {
        let rows = list.listed
        guard !rows.isEmpty else { return }
        let at = rows.firstIndex { $0.id == looking.chosen } ?? (step > 0 ? -1 : rows.count)
        choose(rows[min(max(at + step, 0), rows.count - 1)].id)
        moved += 1
        // At the foot of what is here with the keys, as with a scroll: the next page.
        if step > 0, looking.view == .done, looking.chosen == rows.last?.id { done.more() }
    }

    /// The chosen row as the list names it: its section, then itself.
    var rowId: String? {
        guard let chosen, let section = list.sections.first(where: { $0.open && $0.rows.contains { $0.id == chosen } }) else { return nil }
        return section.id + "/" + chosen
    }

    func next() {
        guard let row = list.next(after: looking.chosen) else { return choose(nil) }
        looking.view = .todo
        looking.sticky = nil
        choose(row.id)
    }

    func isFresh(_ row: RegistroInboxJSON.RowPayload) -> Bool { row.replyId.map { drafts.seen[row.id] != $0 } ?? false }
}

extension InboxItem {
    /// Whether its machine takes a verb on it now.
    func takes(_ verb: RegistroAction.Verb) -> Bool { row.facts?.verbs.contains(verb.rawValue) == true }
}

/// The seconds of a wait, apart from everything else that redraws.
@MainActor
final class HubInboxClock: ObservableObject {
    @Published var now = Date()
}
