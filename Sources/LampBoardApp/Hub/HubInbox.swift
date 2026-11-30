import AppKit
import Combine
import Foundation
import LampBoardCore
import LocalAuthentication
import SwiftUI

/// The Registro's Inbox in the Hub (ADR-69, D191): one row at the top of the
/// column, and one page at the centre — Broken, Needs you, FYI, History. The
/// rows of the sessions do not change: the Inbox sits above them, apart. The
/// list is `HubInboxList`, an item's page `HubInboxPage`.
@MainActor
final class HubInboxFeed: ObservableObject {

    /// A choice opened under an item's buttons.
    enum Opened: String { case give, snooze, reply }

    /// Every machine's Inbox, as one (the person sees everything, Q9).
    @Published private(set) var inbox: RegistroInboxJSON.Payload?
    @Published var chosen: String? {
        didSet {
            guard chosen != oldValue else { return }
            // A draft belongs to the item it was written for (finding 9), and
            // so does what was last said of one.
            reply = ""
            opened = nil
            sent = nil
            copied = false
            // An item of another project, opened from elsewhere, is not hidden by a filter.
            if let project, let row, row.project != project { self.project = nil }
            if let chosen { act(chosen, .seen) }
        }
    }
    @Published var historyShown = false
    /// Only this project's items are listed (the mock's filter), until «show all».
    @Published private(set) var project: String?

    func showOnly(_ name: String?) {
        project = name
        historyShown = false
        settle()
    }

    /// The rows the list is made of: every one, or the filtered project's.
    var rows: [RegistroInboxJSON.RowPayload] {
        (inbox?.rows ?? []).filter { project == nil || $0.project == project }
    }

    /// The projects of FYI folded open.
    @Published var groups: Set<String> = []
    /// The words being written as an answer, for the chosen item.
    @Published var reply = ""
    @Published var opened: Opened?
    /// The Step's Copy, just pressed.
    @Published var copied = false
    /// The day of Snooze…'s own field.
    @Published var snoozeDay = Date().addingTimeInterval(7 * 86400)
    /// What was last sent, or why it was not, under the buttons until the next Inbox comes.
    @Published private(set) var sent: String?
    /// A refusal of an item that is not the one shown any more.
    @Published private(set) var notice: String?
    private var watches: Set<AnyCancellable> = []
    /// Sends an action to the machine that keeps the item: its host, the action;
    /// false when no link to that machine is up and nothing went.
    private let send: (String, RegistroAction) -> Bool
    /// What a button does outside the Registro; set once the Hub is built.
    var hands = HubInboxHands()
    /// For the tests' report: what was sent, and what was opened.
    private(set) var pressed: [RegistroAction] = []
    private(set) var went: [String] = []

    init(inboxes: AnyPublisher<[String: RegistroInboxJSON.Payload], Never>,
         refusals: AnyPublisher<(host: String, refused: ItemRefusal), Never> = Empty().eraseToAnyPublisher(),
         send: @escaping (String, RegistroAction) -> Bool) {
        self.send = send
        inboxes.map(RegistroInboxJSON.merge).receive(on: RunLoop.main)
            .sink { [weak self] merged in
                guard let self else { return }
                // A refusal stays while its item does: the next beat, a moment
                // later, must not wipe the reason.
                if self.inbox != merged, self.refusal == nil || merged?.rows.contains(where: { $0.id == self.chosen }) == false {
                    self.sent = nil
                    self.refusal = nil
                }
                self.inbox = merged
                // The one number, on the Dock too (§4.1): what needs the person.
                NSApp?.dockTile.badgeLabel = HubInboxText.badge(merged)
            }
            .store(in: &watches)
        refusals.receive(on: RunLoop.main)
            .sink { [weak self] host, refused in self?.refused(host: host, refused) }
            .store(in: &watches)
    }

    /// The machine's reason, kept under the buttons of its item.
    private var refusal: ItemRefusal?

    func refused(host: String, _ refused: ItemRefusal) {
        refusal = refused
        let id = "\(host)/\(refused.item)"
        guard chosen == id else {
            // The person moved on: said at the top of the list, by its item.
            notice = "Not done on «\(inbox?.rows.first { $0.id == id }?.title ?? refused.item)»: \(refused.why)."
            return
        }
        sent = "Not done: \(refused.why)."
    }

    /// For the tests and the demo: a fixed Inbox.
    init(fixed: RegistroInboxJSON.Payload?) {
        inbox = fixed
        send = { _, _ in false }
    }

    /// The merged id is `host/id`: the machine, then its own id.
    static func split(_ id: String) -> (host: String, item: String)? {
        guard let slash = id.firstIndex(of: "/") else { return nil }
        return (String(id[..<slash]), String(id[id.index(after: slash)...]))
    }

    @discardableResult
    func act(_ id: String, _ verb: RegistroAction.Verb, option: String? = nil, text: String? = nil, until: Date? = nil,
             to: String? = nil) -> Bool {
        guard let (host, item) = Self.split(id) else { return false }
        let action = RegistroAction(item: item, verb: verb, option: option, text: text, until: until, to: to)
        // Refused here for the same reason it would be refused there, and said.
        if let problem = action.problem {
            sent = "Not sent: \(problem)."
            return false
        }
        let went = send(host, action)
        guard verb != .seen else { return went }
        pressed.append(action)
        refusal = nil
        notice = nil
        sent = went ? "Sent to \(host): \(Self.word(verb, to: to))."
                    : "Not sent: \(host) is not connected. Nothing changed there; try again when it is."
        return went
    }

    /// What was sent, in words.
    static func word(_ verb: RegistroAction.Verb, to: String?) -> String {
        switch verb {
        case .answer: return "your answer"
        case .give: return "given to \(to.map(GiveTarget.name) ?? "an agent")"
        case .did: return "you did it"
        case .snooze: return "put off"
        case .undo: return "undo"
        case .run: return "run it now"
        case .split: return "split"
        case .clear: return "cleared"
        case .acceptUnverified: return "accepted unverified"
        case .done: return "done"
        case .seen: return "seen"
        case .say: return "your words"
        case .tick: return "the step ticked"
        case .wake: return "woken"
        case .reopen: return "reopened"
        case .change: return "your change"
        case .retry: return "tried again"
        case .join: return "joined"
        case .close: return "closed"
        case .spoke: return "your words in its conversation"
        }
    }

    var row: RegistroInboxJSON.RowPayload? {
        guard let chosen else { return nil }
        return inbox?.rows.first { $0.id == chosen }
    }

    // MARK: - The list, in its order

    /// The sections' rows as the list draws them: by account, the person's own
    /// first; FYI by project; the History when it is the page.
    var listed: [RegistroInboxJSON.RowPayload] {
        guard inbox != nil else { return [] }
        if historyShown { return rows.filter { $0.section == "history" } }
        let open = ["broken", "needsYou"].flatMap { section in
            HubInboxText.byAccount(rows.filter { $0.section == section }).flatMap(\.rows)
        }
        return open + HubInboxText.groups(rows).filter { groups.contains($0.project) }.flatMap(\.rows)
    }

    /// The item shown: the first one when the chosen one left the list.
    func settle() {
        let rows = listed
        guard !rows.contains(where: { $0.id == chosen }) else { return }
        chosen = rows.first?.id
    }

    func move(_ step: Int) {
        let rows = listed
        guard !rows.isEmpty else { return }
        let at = rows.firstIndex { $0.id == chosen } ?? (step > 0 ? -1 : rows.count)
        chosen = rows[min(max(at + step, 0), rows.count - 1)].id
    }

    // MARK: - The buttons

    var page: ItemPage? { row.map { ItemPage($0, now: Date()) } }

    /// One button of the chosen item's page.
    func press(_ action: ItemPage.Action) {
        guard let row else { return }
        let id = row.id
        switch action.kind {
        case .option(let option):
            guard action.onlyYou else { return answer(row, option) }
            // A step only the person can take: the Mac asks who it is first (I1).
            hands.confirm("\(action.title) — \(row.title)") { [weak self] yes in
                guard let self else { return }
                if yes { self.answer(row, option) } else { self.sent = "Not sent: it is yours to confirm, and it was not confirmed." }
            }
        case .reply: opened = opened == .reply ? nil : .reply
        case .give: opened = opened == .give ? nil : .give
        case .snooze: opened = opened == .snooze ? nil : .snooze
        case .did: act(id, .did)
        case .done: act(id, .done)
        case .undo: act(id, .undo)
        case .split: act(id, .split)
        case .run: act(id, .run)
        case .clear: act(id, .clear)
        case .acceptUnverified: act(id, .acceptUnverified)
        case .link(let url):
            went.append("link " + url.absoluteString)
            hands.open(url)
        case .open(let session):
            went.append("open " + session)
            if !hands.show(session) { sent = "This Mac does not see that conversation now: it runs on \(Self.split(id)?.host ?? "another machine")." }
        case .resume(let session, let folder):
            went.append("resume \(session) in \(folder)")
            hands.resume(session, folder, Self.split(id)?.host)
            sent = "Taking the conversation up again…"
        }
    }

    private func answer(_ row: RegistroInboxJSON.RowPayload, _ option: String) {
        // A proposed role is added where the team is, as its column does.
        if row.kind == ItemKind.roleProposal.rawValue, let (host, item) = Self.split(row.id), hands.proposal(host, item, option == RoleProposal.add) {
            pressed.append(RegistroAction(item: item, verb: .answer, option: option))
            sent = option == RoleProposal.add ? "Adding the role…" : "Not now."
            return
        }
        act(row.id, .answer, option: option)
    }

    func give(_ target: GiveTarget) {
        guard let chosen else { return }
        opened = nil
        act(chosen, .give, to: target.id)
    }

    func snooze(until: Date) {
        guard let chosen else { return }
        opened = nil
        act(chosen, .snooze, until: until)
    }

    func sendReply() {
        let words = reply.trimmingCharacters(in: .whitespacesAndNewlines)
        guard let chosen, !words.isEmpty else { return }
        // Kept when it did not go: the person's words are not lost to a link down.
        guard act(chosen, .answer, text: words) else { return }
        reply = ""
        opened = nil
    }

    func copy(_ command: String) {
        hands.copy(command)
        copied = true
    }

    /// The mock's keys: j k move, 1–9 answer, e done, h snooze, r reply.
    func key(_ key: String) -> Bool {
        let actions = page?.actions ?? []
        func named(_ id: String) -> ItemPage.Action? { actions.first { $0.id == id } }
        switch key {
        case "j": move(1)
        case "k": move(-1)
        case "e":
            guard let action = named("did") ?? named("done") ?? named("clear") else { return false }
            press(action)
        case "h":
            guard let action = named("snooze") else { return false }
            press(action)
        case "r":
            guard named("reply") != nil else { return false }
            opened = .reply
        default:
            guard let action = actions.first(where: { $0.key == key }) else { return false }
            press(action)
        }
        return true
    }

    /// What the Inbox shows, for the tests (fake home only).
    var report: [String: Any] {
        var out: [String: Any] = ["chosen": chosen ?? NSNull(), "list": listed.map(\.id), "only": project ?? NSNull(), "opened": opened?.rawValue ?? NSNull(),
                                  "sent": sent ?? NSNull(), "notice": notice ?? NSNull(), "copied": copied, "went": went, "history": historyShown,
                                  "pressed": pressed.map { "\($0.verb.rawValue) \($0.item)" + [$0.option, $0.text, $0.to].compactMap { $0 }.map { " " + $0 }.joined() }]
        if let page {
            out["kind"] = page.kind
            out["title"] = page.title
            out["actions"] = page.actions.map { $0.title + ($0.small.map { " (\($0))" } ?? "") }
            out["give"] = page.give.map(\.name)
            out["status"] = page.status ?? NSNull()
            out["nothingToDo"] = page.nothingToDo
            out["timeline"] = page.timeline.map(\.text)
            out["provenance"] = page.provenance
            out["closed"] = page.closed ?? NSNull()
        }
        return out
    }

    /// A test's press, as a click on the same button: `{"press": id}`, `{"give": name}`,
    /// `{"snooze": n}`, `{"reply": words}`, `{"copy": true}`, `{"key": k}`, `{"choose": id}`, `{"group": project}`,
    /// `{"only": project}` as «See in Inbox», `{"only": ""}` as «show all».
    func applyTest(_ wish: [String: Any]) -> Bool {
        if let id = wish["choose"] as? String { chosen = id }
        if let only = wish["only"] as? String { showOnly(only.isEmpty ? nil : only) }
        if let group = wish["group"] as? String { groups.formSymmetricDifference([group]) }
        // A machine's refusal, as its link would bring it.
        if let refusal = wish["refuse"] as? [String: String], let item = refusal["item"], let why = refusal["why"] {
            refused(host: "test", ItemRefusal(item: item, why: why))
        }
        if let history = wish["history"] as? Bool { historyShown = history; settle() }
        if let id = wish["press"] as? String {
            guard let action = page?.actions.first(where: { $0.id == id }) ?? page?.session.flatMap({ $0.id == id ? $0 : nil }) else { return false }
            press(action)
        }
        if let name = wish["give"] as? String {
            guard opened == .give, let target = page?.give.first(where: { $0.name == name }) else { return false }
            give(target)
        }
        if let n = wish["snooze"] as? Int { snooze(until: ItemPage.snoozes(now: Date())[n].until) }
        if let words = wish["reply"] as? String { reply = words; sendReply() }
        if wish["copy"] as? Bool == true, let step = row?.facts?.step { copy(step) }
        if let key = wish["key"] as? String { return self.key(key) }
        return true
    }
}

/// What a button does outside the Registro: a browser, a conversation, the
/// pasteboard, who the person is.
@MainActor
struct HubInboxHands {
    var open: (URL) -> Void = { _ in }
    /// The conversation shown at the centre; false when this Mac has no row for it.
    var show: (String) -> Bool = { _ in false }
    var resume: (_ session: String, _ folder: String, _ host: String?) -> Void = { _, _, _ in }
    var copy: (String) -> Void = { text in
        NSPasteboard.general.clearContents()
        NSPasteboard.general.setString(text, forType: .string)
    }
    /// Touch ID, or the account's password.
    var confirm: (_ reason: String, _ answer: @escaping @MainActor (Bool) -> Void) -> Void = { reason, answer in
        let context = LAContext()
        var problem: NSError?
        // A Mac with nothing to ask with still has its person in front of it.
        guard context.canEvaluatePolicy(.deviceOwnerAuthentication, error: &problem) else { return answer(true) }
        context.evaluatePolicy(.deviceOwnerAuthentication, localizedReason: reason) { yes, _ in
            Task { @MainActor in answer(yes) }
        }
    }
    /// A role proposal answered where its team is; false when no team here has it.
    var proposal: (_ host: String, _ item: String, _ add: Bool) -> Bool = { _, _, _ in false }
}

/// What the Inbox draws, worked out without SwiftUI so the tests read it.
enum HubInboxText {

    /// The Dock's badge: the Needs you count, or nothing at zero.
    static func badge(_ inbox: RegistroInboxJSON.Payload?) -> String? {
        DockTile.badge(needsYou: inbox?.needsYou)
    }

    /// The Inbox row's second line, as the mock says it: can't check, the first
    /// broken thing itself, the next deadline, how many need you, or nothing.
    static func columnLine(_ inbox: RegistroInboxJSON.Payload?, now: Date = Date()) -> (text: String, bad: Bool) {
        guard let inbox else { return ("No machine sends an Inbox yet", false) }
        if inbox.cantCheck { return (beat(inbox), true) }
        let broken = inbox.rows.filter { $0.section == "broken" && $0.phase != "back" }
        // The mock's line; with more than one, how many, as the headline said (W11).
        if let first = broken.first { return ((broken.count > 1 ? "\(broken.count) broken: " : "Broken: ") + first.title, true) }
        if let next = inbox.rows.filter({ $0.section == "needsYou" && $0.deadline != nil }).min(by: { $0.deadline! < $1.deadline! }),
           let deadline = next.deadline {
            return ("Next: \(next.title) by \(deadline.formatted(date: .omitted, time: .shortened))", false)
        }
        let n = inbox.needsYou
        return (n > 0 ? "\(n) need\(n == 1 ? "s" : "") you" : "Nothing needs you", false)
    }

    /// The one time on the right of a row.
    static func time(_ row: RegistroInboxJSON.RowPayload, now: Date) -> String {
        let clock = row.time.formatted(date: .omitted, time: .shortened)
        switch (row.section, row.phase) {
        case ("broken", "back"?): return "back \(clock)"
        case ("broken", "cant_tell"?): return "no check since \(clock)"
        case ("broken", _): return RelativeTime.label(for: row.time, now: now)
        case ("needsYou", _): return row.deadline != nil ? "by \(clock)" : RelativeTime.label(for: row.time, now: now)
        default: return RelativeTime.label(for: row.time, now: now)
        }
    }

    /// The line under the headline: the last real check, or that it stopped.
    static func beat(_ inbox: RegistroInboxJSON.Payload) -> String {
        guard let beat = inbox.heartbeat else { return "Can't check: no machine has looked yet" }
        let clock = beat.formatted(date: .omitted, time: .shortened)
        return inbox.cantCheck ? "Can't check since \(clock)" : "Checked \(clock)"
    }

    /// A section's rows by account, the person's own first (I6).
    static func byAccount(_ rows: [RegistroInboxJSON.RowPayload]) -> [(account: String, rows: [RegistroInboxJSON.RowPayload])] {
        let own = ["default", "personal"]
        let accounts = rows.map(\.account).reduce(into: [String]()) { if !$0.contains($1) { $0.append($1) } }
        let ordered = accounts.filter(own.contains) + accounts.filter { !own.contains($0) }
        return ordered.map { account in (account, rows.filter { $0.account == account }) }
    }

    /// Whether an account's rows carry its name: when there is another, or it
    /// is not the person's own.
    static func labelled(_ groups: [(account: String, rows: [RegistroInboxJSON.RowPayload])], _ account: String) -> Bool {
        groups.count > 1 || !["default", "personal"].contains(account)
    }

    /// FYI by project, the newest project first, the person's own account before.
    static func groups(_ rows: [RegistroInboxJSON.RowPayload]) -> [(project: String, account: String, rows: [RegistroInboxJSON.RowPayload])] {
        let fyi = rows.filter { $0.section == "fyi" }
        let projects = fyi.map(\.project).reduce(into: [String]()) { if !$0.contains($1) { $0.append($1) } }
        let groups = projects.map { project -> (project: String, account: String, rows: [RegistroInboxJSON.RowPayload]) in
            let mine = fyi.filter { $0.project == project }
            return (project, mine[0].account, mine)
        }
        func own(_ account: String) -> Int { ["default", "personal"].contains(account) ? 0 : 1 }
        return groups.sorted { a, b in
            own(a.account) != own(b.account) ? own(a.account) < own(b.account)
                : (a.rows.map(\.time).max() ?? .distantPast) > (b.rows.map(\.time).max() ?? .distantPast)
        }
    }
}

/// The row above the sessions: the one number, and the headline.
struct HubInboxRow: View {
    @ObservedObject var feed: HubInboxFeed
    let selected: Bool
    let open: () -> Void

    var body: some View {
        let inbox = feed.inbox
        let line = HubInboxText.columnLine(inbox)
        Button(action: open) {
            // The mock's `.row.inboxrow`: the tray, «Inbox», the one number, and the
            // most urgent thing itself on the second line.
            MockColumnRow(selected: selected, title: "Inbox", line: line.text, bad: line.bad) {
                MockTray().foregroundStyle(HubPalette.accent).padding(.top, 1)
            } trailing: {
                if inbox?.cantCheck == true {
                    MockCount(text: "!", bad: true)
                } else if let count = inbox?.needsYou, count > 0 {
                    MockCount(text: "\(count)", bad: false)
                }
            }
        }
        .buttonStyle(.plain)
        .tooltip(inbox.map { $0.headline.isEmpty ? "Inbox" : $0.headline } ?? "Inbox")
        .accessibilityIdentifier("hub.inbox")
        // The whole headline, which the one line has no room for (W11).
        .help(inbox.map { $0.cantCheck ? "\(HubInboxText.beat($0)) · \($0.headline)" : $0.headline } ?? "No machine sends an Inbox yet")
        .accessibilityLabel("Inbox, \(inbox?.headline ?? "\(inbox?.needsYou ?? 0) need you")\(inbox?.cantCheck == true ? ", can't check" : "")")
    }
}
