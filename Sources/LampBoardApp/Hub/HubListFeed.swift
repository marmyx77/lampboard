import AppKit
import LampBoardCore
import SwiftUI

/// What the person does to the list: its groups, its filters, what is put away and back.
@MainActor
extension HubInboxFeed {

    /// «Withdraw all of these», done: what leaves, and what somebody closed first.
    struct Bulk: Equatable {
        var ids: Set<String>
        var first: Set<String> = []
        var left: Int
        /// Taken back while it could be.
        var undone = false
        var text: String { InboxClose.Plan.said(withdrawn: ids.count - first.count, first: first.count, left: left) }
    }

    /// Another list: another view, grouping or filter.
    var listKey: String {
        let desk = looking.desk
        return [looking.view.rawValue, looking.place.rawValue, looking.by, looking.query, desk.grouping.rawValue, desk.order.rawValue,
                desk.chips(looking.view).map(\.title).joined(separator: ",")].joined(separator: "|")
    }

    /// A machine is known and its first Inbox has not come.
    var isReading: Bool { inbox == nil && link.expects() }

    /// A machine's link is connecting — launched, or quiet a moment ago — and nothing says it
    /// can't check: the Inbox says it is connecting, never «has not answered» (item 45).
    var connecting: Bool { inbox?.cantCheck != true && !link.connecting().isEmpty }

    /// The line over the list: that it can't check, in red; that it is connecting; or nothing.
    var beatLine: (text: String?, bad: Bool) {
        if let inbox, inbox.cantCheck { return (ItemWords(now: Date()).beat(inbox, sessions: nil), true) }
        return connecting ? (HubInboxText.connecting, false) : (nil, false)
    }

    // MARK: - How it is looked at

    /// Changed, and remembered on this Mac.
    func look(_ change: (inout InboxView) -> Void) {
        var desk = looking.desk
        change(&desk)
        guard desk != looking.desk else { return }
        looking.desk = desk
        looking.limit = InboxList.page
        store.save(desk)
        if looking.view == .done { done.ask(looking, machines) }
        keepChosen()
    }

    func clearFilters() {
        looking.query = ""
        look { $0 = $0.clear }
        if looking.view == .done { done.ask(looking, machines) }
    }

    /// One place of Done.
    func show(_ place: InboxList.Place) {
        looking.place = place
        looking.by = "all"
        done.ask(looking, machines)
        keepChosen()
    }

    func showMore() { looking.limit += InboxList.page }

    /// A group folded or opened by its heading.
    func fold(_ id: String, _ folded: Bool? = nil) {
        attention.touched(now: Date())
        look { desk in
            if folded ?? !desk.folded.contains(id) { desk.folded.insert(id) } else { desk.folded.remove(id) }
        }
    }

    func unfoldStale() {
        looking.staleOpen.toggle()
        if !looking.staleOpen { bulkOpen = false }
    }

    func putReceipt(_ id: String) { look { $0.told.insert(id) } }

    /// The item shown is one of those listed, when it was and is no more.
    private func keepChosen() {
        if !list.listed.contains(where: { $0.id == looking.chosen }) { choose(list.listed.first?.id) }
    }

    /// The group of the chosen row, folded or opened with the arrows.
    func foldChosen(_ folded: Bool) -> Bool {
        let section = list.sections.first { $0.collapses && $0.rows.contains { $0.id == chosen } }
        guard let section, section.open == folded else { return false }
        fold(section.id, folded)
        return true
    }

    // MARK: - Put away

    /// Whether the machine that keeps an item takes a verb of the menu to close on it.
    func takes(_ verb: RegistroAction.Verb, _ id: String?) -> Bool {
        guard let id, let row = find(id), let (host, _) = Self.split(id) else { return false }
        return can(host).contains(InboxClose.word) && row.facts?.verbs.contains(verb.rawValue) == true
    }

    /// Gone from its place at once, with Undo in it; it leaves after its seconds.
    func hide(_ id: String, _ act: InboxHides.Act, text: String? = nil) {
        guard takes(act == .archive ? .archive : .withdraw, id) else { return }
        attention.touched(now: Date())
        let after = following(id)
        hides.put(id, act, text: text, now: Date())
        closing = false
        withdrawing = false
        withdrawWords = ""
        refresh()
        if chosen == id { choose(after) }
        wait(InboxHides.hold)
    }

    /// The row after one, else before it, as they are listed.
    private func following(_ id: String) -> String? {
        let rows = list.listed
        guard let at = rows.firstIndex(where: { $0.id == id }) else { return rows.first?.id }
        return at + 1 < rows.count ? rows[at + 1].id : at > 0 ? rows[at - 1].id : nil
    }

    func undoHide(_ id: String) {
        guard hides.undo(id) else { return }
        attention.touched(now: Date())
        refresh()
        choose(id)
    }

    private func wait(_ seconds: TimeInterval) {
        DispatchQueue.main.asyncAfter(deadline: .now() + seconds + 0.05) { [weak self] in MainActor.assumeIsolated { self?.settleHides() } }
    }

    /// What its seconds are over for leaves; one that cannot is back, and says why.
    func settleHides() {
        let now = Date()
        for (id, hide) in hides.due(now) {
            guard let (host, item) = Self.split(id) else { continue }
            let action = RegistroAction(item: item, verb: hide.act == .archive ? .archive : .withdraw, text: hide.text?.isEmpty == false ? hide.text : nil)
            if link.send(MacToNode(item: action, at: now), host) {
                hides.left(id, now: now)
                pressed.append(action)
            } else {
                hides.fail(id, "\(host) did not answer. It is back in its place.")
            }
        }
        hides.tick(now)
        refresh()
    }

    /// Refused where it is kept: that one is back, alone.
    /// - Returns: whether it was one of these.
    func refusedHide(_ id: String, _ refused: ItemRefusal) -> Bool {
        guard hides.all[id] != nil else { return false }
        if var bulk, bulk.ids.contains(id), refused.code == .closed || refused.code == .alreadyAnswered {
            bulk.first.insert(id)
            self.bulk = bulk
        }
        hides.fail(id, refused.why.prefix(1).uppercased() + refused.why.dropFirst() + ".")
        refresh()
        return true
    }

    func restore(_ id: String) {
        guard act(id, .restore) else { return }
        hides.put(id, .restore, now: Date())
        looking.view = .todo
        looking.place = .kept
        refresh()
    }

    // MARK: - Those with nothing new

    var stalePlan: InboxClose.Plan {
        InboxClose.plan(list.sections.first(where: \.isStale)?.rows ?? []) { [weak self] row in self?.takes(.withdraw, row.id) == true }
    }

    func withdrawStale() {
        let plan = stalePlan
        guard !plan.withdraws.isEmpty else { return }
        bulk = Bulk(ids: Set(plan.withdraws.map(\.id)), left: plan.stays.count)
        bulkOpen = false
        for row in plan.withdraws { hides.put(row.id, .withdraw, now: Date()) }
        refresh()
        keepChosen()
        wait(InboxHides.hold)
    }

    /// In their seconds nothing has left; after them, each is opened again.
    func undoStale() {
        guard var bulk, !bulk.undone else { return }
        for id in bulk.ids where !hides.undo(id) && !bulk.first.contains(id) { act(id, .reopen) }
        bulk.undone = true
        self.bulk = nil
        refresh()
    }

    // MARK: - By when, not read

    func decide(by when: String, _ id: String) { act(id, .decideBy, to: when) }

    func markUnread(_ id: String) {
        guard takes(.unread, id) else { return }
        if act(id, .unread) { tell("Unread") }
    }
}
