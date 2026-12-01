import Foundation
import LampBoardCore
import Observation
import UIKit

/// What the Inbox reaches outside itself: the machines, the clock, what can be
/// opened from this phone.
@MainActor
struct InboxReach {
    var source: (String) -> (any LightsSource)? = { _ in nil }
    /// The machine's name when it does not answer now.
    var offline: (String) -> String? = { _ in nil }
    var now: () -> Date = Date.init
    /// Whether a held answer leaves when its seconds are over (a test may wait for «Send now» instead).
    var leaves: () -> Bool = { true }
    /// Every machine's Inbox read again, after what is asked.
    var reload: () async -> Void = {}
    /// Whether a conversation has a row here, or can be taken up from here.
    var opens: (RegistroInboxJSON.RowPayload, _ source: String) -> Bool = { _, _ in false }
    var starts: (_ source: String) -> Bool = { _ in false }
    /// Time asked of iOS to finish what is leaving; what it gives back ends it.
    var background: (_ expired: @escaping @MainActor () -> Void) -> (@MainActor () -> Void) = InboxBackground.ask
}

/// iOS's own grace for what was pressed just before the app left the screen.
@MainActor
enum InboxBackground {
    static func ask(_ expired: @escaping @MainActor () -> Void) -> (@MainActor () -> Void) {
        var id = UIBackgroundTaskIdentifier.invalid
        func end() {
            guard id != .invalid else { return }
            UIApplication.shared.endBackgroundTask(id)
            id = .invalid
        }
        id = UIApplication.shared.beginBackgroundTask(withName: "inbox") {
            MainActor.assumeIsolated {
                expired()
                end()
            }
        }
        return { end() }
    }
}

/// The Inbox on the phone (D203): every machine's as one, what the person is
/// writing, and what they pressed and has not left. What it lists and what an item
/// offers are the Core's (`InboxList`, `InboxItem`).
@MainActor
@Observable
final class InboxDesk {

    typealias Payload = RegistroInboxJSON.Payload
    typealias Row = RegistroInboxJSON.RowPayload

    struct Said: Equatable {
        var text: String
        var bad: Bool
    }

    /// Every machine's Inbox, as each last said it, by its source's id.
    private(set) var machines: [String: Payload] = [:]
    /// Every machine's, as one (the person sees everything, Q9).
    private(set) var payload: Payload?
    /// The machines that keep an Inbox and did not answer the last time.
    private(set) var silent: Set<String> = []
    /// Whether the machines have been asked at least once.
    private(set) var loadedOnce = false
    /// What was last done on an item, or why it was not.
    private(set) var said: [String: Said] = [:]
    /// What became of an item nobody is looking at.
    private(set) var notice: String?
    /// «Done, check it» pressed here, until the machine says it is checking.
    private(set) var checking: Set<String> = []
    /// Verbs on their way, by item.
    private(set) var busy: [String: RegistroAction.Verb] = [:]
    /// Moves once a quarter of a second while something is held: the seconds on screen.
    private(set) var beatAt = Date()
    /// The fields whose words were changed by something other than the keyboard.
    private(set) var fields: [String: Int] = [:]
    /// The items on screen, one for each window that shows one.
    var shown: [String: Int] = [:]

    private(set) var draftsVersion = 0
    @ObservationIgnored private var kept: InboxDrafts
    /// What is said here and not heard back, and what is kept beside it.
    var drafts: InboxDrafts {
        _ = draftsVersion
        return kept
    }

    let store: InboxDraftStore
    let pictures: InboxPictureDesk
    let pages: InboxPages
    @ObservationIgnored var reach: InboxReach {
        didSet {
            pictures.reach = reach
            pages.reach = reach
        }
    }
    /// The rows as they were when their words left, for a machine that keeps no trip.
    @ObservationIgnored private var atSend: [String: Row] = [:]
    @ObservationIgnored private var ticker: Task<Void, Never>?
    @ObservationIgnored private var prepared: [String: Task<Void, Error>] = [:]
    @ObservationIgnored private var leaving: Set<String> = []
    @ObservationIgnored private var isRetired = false
    @ObservationIgnored private var endBackground: (@MainActor () -> Void)?

    init(store: InboxDraftStore, reach: InboxReach? = nil) {
        let reach = reach ?? InboxReach()
        self.store = store
        self.reach = reach
        kept = store.load()
        pictures = InboxPictureDesk(store: store)
        pages = InboxPages()
        pictures.reach = reach
        pages.reach = reach
        store.prune(kept.kept)
    }

    /// The merged id is `source/item`.
    nonisolated static func split(_ id: String) -> (source: String, item: String)? {
        guard let slash = id.firstIndex(of: "/") else { return nil }
        return (String(id[..<slash]), String(id[id.index(after: slash)...]))
    }

    // MARK: - What the machines say

    /// A read of the machines, asked at `askedAt`. One that kept an Inbox and did
    /// not answer keeps the rows it last said, and the page says it cannot check.
    func arrived(_ found: [String: Payload], of sources: [String], askedAt: Date) {
        loadedOnce = true
        var next = machines.filter { sources.contains($0.key) }
        for (id, inbox) in found { next[id] = inbox }
        silent = Set(next.keys.filter { found[$0] == nil })
        if next != machines { machines = next }
        var merged = RegistroInboxJSON.merge(next)
        if !silent.isEmpty { merged?.cantCheck = true }
        if merged != payload { payload = merged }
        for row in rows { heardOf(row, askedAt: askedAt) }
        if kept.seen.count > 300 {
            let here = Set(rows.map(\.id))
            kept.seen = kept.seen.filter { here.contains($0.key) }
        }
    }

    /// What its machine says of an item this phone has words about.
    private func heardOf(_ row: Row, askedAt: Date) {
        if checking.contains(row.id), row.facts?.check?.asked != nil || busy[row.id] == nil { checking.remove(row.id) }
        guard let local = kept.local[row.id] else { return }
        switch local.stage {
        case .held, .uploading:
            // What they were written for is not what it asks now: they do not leave (D200).
            if local.say.changed(row) {
                takeBack(row.id, Self.questionChanged)
            } else if local.answeredElsewhere(in: row) {
                takeBack(row.id, "You answered it from another device meanwhile: nothing was sent. Your words are back in the field.")
            }
        case .kept:
            guard local.maybe == true else { return }
            if local.heard(in: row) {
                forget(row.id)
                tell(row.id, "It had arrived.")
            } else if let at = local.at, askedAt.timeIntervalSince(at) >= Self.settleAfter {
                change { $0.local[row.id] = InboxLocal(local.say, .kept, at: at, known: local.known) }
            }
        case .sent:
            guard let at = local.at else { return }
            if local.heard(in: row) { return forget(row.id) }
            if local.answeredElsewhere(in: row) {
                return takeBack(row.id, "It had been answered from another device already: yours was not taken. Your words are back in the field.")
            }
            // A machine that keeps no conversation: any change of its row is its word.
            if !can(row.id).contains("trip"), atSend[row.id] != row, askedAt > at { forget(row.id) }
        }
    }

    static let questionChanged = "The question changed after you read it: nothing was sent. Your words are back in the field."

    /// How long a command may still be running on a machine whose link went.
    static let settleAfter: TimeInterval = 5
    /// How long «sent» is this phone's word alone.
    static let sentShown: TimeInterval = 20

    var rows: [Row] { InboxList.rows(payload) }

    func find(_ id: String) -> Row? { rows.first { $0.id == id } ?? pages.rows.first { $0.id == id } }

    /// What the machine that keeps an item takes: never only what every machine does.
    func can(_ id: String) -> Set<String> { Set(Self.split(id).flatMap { machines[$0.source]?.can } ?? []) }

    /// Whether this phone may act on the item: its machine has the action key paired.
    func takes(_ id: String) -> Bool { Self.split(id).flatMap { reach.source($0.source) }?.takesItemActions ?? false }

    func offline(_ id: String) -> String? {
        guard let (source, _) = Self.split(id) else { return nil }
        if let name = reach.offline(source) { return name }
        return silent.contains(source) ? reach.source(source)?.displayName ?? source : nil
    }

    func list(_ looking: InboxList.Looking) -> InboxList {
        InboxList(rows: rows, pages: pages.rows, uncarried: InboxList.uncarried(machines), local: drafts.local, looking: looking, now: reach.now())
    }

    /// An item as it is drawn now.
    func item(_ row: Row) -> InboxItem {
        let takes = takes(row.id), source = Self.split(row.id)?.source ?? ""
        var titles: [String: String] = [:]
        for other in rows where other.view == .todo { titles[other.id] = other.title }
        var row = row
        // Not paired to act: what it asks is read, and no verb is offered.
        if !takes { row.facts?.verbs = [] }
        return InboxItem(row, here: .init(
            now: reach.now(), can: takes ? can(row.id) : [], local: drafts.local[row.id], offline: offline(row.id), slots: drafts.slots[row.id] ?? [:],
            titles: titles, checking: checking.contains(row.id), startable: takes && reach.starts(source), opens: reach.opens(row, source), device: .phone))
    }

    var badge: InboxBadge? { InboxBadge.of(list(.init())) }

    func isFresh(_ row: Row) -> Bool { row.replyId.map { drafts.seen[row.id] != $0 } ?? false }

    // MARK: - Looking

    /// An item's page is on screen: its reply is no news any more, and its machine
    /// hears that it was seen, as on the Mac.
    func look(_ row: Row) {
        if let reply = row.replyId, kept.seen[row.id] != reply { change { $0.seen[row.id] = reply } }
        guard row.view != .done, takes(row.id), offline(row.id) == nil, let (source, item) = Self.split(row.id) else { return }
        Task { try? await reach.source(source)?.act(onItem: RegistroAction(item: item, verb: .seen)) }
    }

    /// How soon the machines are read again while the Inbox is in front.
    var pace: TimeInterval {
        if !checking.isEmpty || drafts.local.values.contains(where: \.travels) { return 1.5 }
        let now = reach.now()
        let moving = rows.contains { row in
            guard row.view == .waiting, row.stand.folded != true, let last = row.facts?.trip?.at.values.max() else { return false }
            return now.timeIntervalSince(last) < 300
        }
        return moving ? 2.5 : 8
    }

    // MARK: - Writing

    func text(_ id: String) -> String { kept.text[id] ?? "" }

    /// The words being written: kept, and nothing redrawn for a letter.
    func write(_ id: String, _ text: String) {
        guard self.text(id) != text else { return }
        kept.text[id] = text.isEmpty ? nil : text
        store.saveSoon { [weak self] in self?.kept ?? InboxDrafts() }
    }

    /// Changes the drafts, writes them down, and draws.
    func change(_ change: (inout InboxDrafts) -> Void) {
        var next = kept
        change(&next)
        guard next != kept else { return }
        for id in Set(next.text.keys).union(kept.text.keys) where next.text[id] != kept.text[id] { fields[id, default: 0] += 1 }
        kept = next
        draftsVersion += 1
        if !store.save(next), next.local.values.contains(where: { $0.stage == .held }) {
            // Not written down, the words would not outlive the app: said, and not held.
            for (id, local) in next.local where local.stage == .held {
                kept.local[id] = InboxLocal(local.say, .kept, why: "It could not be written down on this \(Self.device): nothing was sent.")
                tell(id, "It could not be written down on this \(Self.device): nothing was sent.", bad: true)
            }
            draftsVersion += 1
        }
    }

    static var device: String { UIDevice.current.userInterfaceIdiom == .pad ? "iPad" : "iPhone" }

    /// Another desk takes over, with what is on disk: this one sends nothing more.
    func retire() {
        flush()
        isRetired = true
        ticker?.cancel()
        prepared.values.forEach { $0.cancel() }
        endBackground?()
        endBackground = nil
    }

    /// The app is going away: what is being written is written down now.
    func flush() { store.save(kept) }

    // MARK: - What is told

    func tell(_ id: String, _ text: String, bad: Bool = false) {
        said[id] = Said(text: text, bad: bad)
        if bad, shown[id, default: 0] == 0 { notice = "«\(find(id)?.title ?? id)»: \(text)" }
    }

    func clearSaid(_ id: String) { said[id] = nil }
    func clearNotice() { notice = nil }

    // MARK: - Said: six seconds, here

    func sendWords(_ row: Row) {
        let words = text(row.id).trimmingCharacters(in: .whitespacesAndNewlines), files = kept.files[row.id] ?? []
        guard !words.isEmpty || !files.isEmpty else { return }
        if !words.isEmpty, let problem = RegistroAction(item: "-", verb: .say, text: words).problem { return tell(row.id, "Not sent: \(problem).", bad: true) }
        say(row, .words, words, files: files)
    }

    func say(_ row: Row, _ kind: InboxSay.Kind, _ words: String, choice: String? = nil, files: [String] = []) {
        let item = self.item(row), id = row.id
        guard takes(id), InboxSay.verb(kind, on: row, can: item.here.can) != nil || item.goes.writes else { return }
        var words = words, files = files
        // One thing of theirs at a time: nothing pressed is put aside by the next.
        if let old = kept.local[id], old.stage != .sent || old.isLeaving {
            if old.stage != .kept { return tell(id, "Your last one is still leaving: undo it, or send it now.", bad: true) }
            if old.maybe == true { return tell(id, "Your last one may have arrived: send it again or discard it first.", bad: true) }
            if kind == .words, old.say.kind != .words { return tell(id, "A choice is kept here, not sent: send it or discard it first.", bad: true) }
            if old.say.kind == .words {
                if kind == .words {
                    words = [old.say.text, words].filter { !$0.isEmpty }.joined(separator: "\n")
                    files = Array((old.say.files + files).prefix(ItemFile.maxPerMessage))
                } else {
                    change { Self.giveBack(old.say, to: id, &$0) }
                }
            }
        }
        let to = kind == .give ? (item.give.first { $0.id == choice }?.name ?? GiveTarget.name(of: choice ?? "")) : item.name
        // The seconds are the device's own clock's: a demo that stands still holds too.
        let said = InboxSay(kind, text: words, choice: choice, files: files, pressed: reach.now(), to: to, version: row.facts?.version)
        let sends = kind == .give ? item.here.offline == nil : item.goes.sends
        clearSaid(id)
        change { drafts in
            drafts.local[id] = InboxLocal(said, sends ? .held : .kept, known: InboxLocal.messages(of: row))
            if kind == .words {
                drafts.text[id] = nil
                drafts.files[id] = nil
            }
        }
        guard kept.local[id]?.stage == .held, let source = Self.split(id).flatMap({ reach.source($0.source) }) else { return }
        // Face ID and the way there now, with the person here; and the question as it
        // is now, in case it changed since it was read.
        prepared[id]?.cancel()
        prepared[id] = Task { try await source.prepareToAct() }
        Task { [reach] in await reach.reload() }
        if endBackground == nil { endBackground = reach.background { [weak self] in self?.outOfTime() } }
        tick()
    }

    private func tick() {
        guard ticker == nil else { return }
        ticker = Task { [weak self] in
            while !Task.isCancelled {
                try? await Task.sleep(nanoseconds: 250_000_000)
                guard let self, !Task.isCancelled else { return }
                self.beat()
            }
        }
    }

    func beat() {
        let now = reach.now()
        if reach.leaves() { for (id, local) in kept.local where local.isDue(now) { leave(id) } }
        // Sent, and its machine has said nothing of it for a while: what the row says stands.
        for (id, local) in kept.local where local.stage == .sent && local.at != nil && now.timeIntervalSince(local.at ?? now) > Self.sentShown { forget(id) }
        beatAt = now
        guard !kept.local.values.contains(where: \.travels) else { return }
        ticker?.cancel()
        ticker = nil
        endBackground?()
        endBackground = nil
    }

    /// iOS takes the time back: what is still held stays here, and is said to.
    private func outOfTime() {
        endBackground = nil
        for (id, local) in kept.local where local.stage == .held || local.stage == .uploading {
            keep(id, "LampBoard was closed before it left: nothing was sent.")
        }
        flush()
    }

    /// Its six seconds are over, or «Send now».
    func leave(_ id: String) {
        guard kept.local[id]?.stage == .held, !leaving.contains(id), !isRetired else { return }
        leaving.insert(id)
        Task {
            await go(id)
            leaving.remove(id)
            prepared[id] = nil
        }
    }

    private func go(_ id: String) async {
        guard let (sourceId, item) = Self.split(id), let source = reach.source(sourceId) else { return keep(id, "Its machine is not paired any more: nothing was sent.") }
        do {
            if let prepared = prepared[id] { try await prepared.value } else { try await source.prepareToAct() }
        } catch {
            return keep(id, "Not sent: \(error.localizedDescription).")
        }
        // Undone, or stopped, while the way there was being looked at.
        guard var local = kept.local[id], local.stage == .held else { return }
        guard var row = find(id) else { return keep(id, "It is not in the Inbox any more: nothing was sent.") }
        if local.say.changed(row) { return takeBack(id, Self.questionChanged) }
        var files: [String] = []
        if !local.say.files.isEmpty {
            change { $0.local[id] = InboxLocal(local.say, .uploading, known: local.known) }
            for name in local.say.files {
                do {
                    files.append(try await pictures.put(name, item: item, source: source))
                } catch {
                    return keep(id, "Its pictures did not arrive: \(error.localizedDescription).")
                }
            }
            guard let still = kept.local[id], still.stage == .uploading, let now = find(id) else { return }
            local = still
            row = now
        }
        guard let action = local.say.action(item: item, on: row, can: can(id), files: files) else {
            return keep(id, "\(source.displayName) takes nothing more on this item: nothing was sent.")
        }
        if let problem = action.problem { return takeBack(id, "Not sent: \(problem).") }
        guard !isRetired else { return }
        atSend[id] = row
        // Written down as leaving before it leaves: a phone that dies now says that it may have gone.
        change { $0.local[id] = InboxLocal(local.say, .sent, known: local.known) }
        do {
            try await source.act(onItem: action)
            change { $0.local[id] = InboxLocal(local.say, .sent, at: reach.now(), known: local.known) }
        } catch {
            switch (error as? ItemFailure)?.kind {
            case .refused?:
                // Refused words go back to the field, never away.
                takeBack(id, "Not sent: \(error.localizedDescription).")
            case .unknown?:
                atSend[id] = nil
                change { $0.local[id] = InboxLocal(local.say, .kept, at: reach.now(), why: error.localizedDescription, known: local.known, maybe: true) }
                tell(id, "The connection was cut while it left: it may have arrived. Kept here until \(source.displayName) says.", bad: true)
            default:
                keep(id, "Not sent: \(error.localizedDescription).")
            }
        }
        await reach.reload()
    }

    /// It did not go: kept here, and said to be.
    func keep(_ id: String, _ why: String) {
        guard let local = kept.local[id] else { return }
        change { $0.local[id] = InboxLocal(local.say, .kept, why: why, known: local.known) }
        tell(id, why, bad: true)
    }

    /// The words back in the field, with the reason they did not go.
    func takeBack(_ id: String, _ why: String) {
        guard let local = kept.local[id] else { return }
        atSend[id] = nil
        change { drafts in
            drafts.local[id] = nil
            Self.giveBack(local.say, to: id, &drafts)
        }
        tell(id, why, bad: true)
    }

    static func giveBack(_ say: InboxSay, to id: String, _ drafts: inout InboxDrafts) {
        // A gift and a set of pictures are not words: they are pressed again.
        guard say.kind != .give, say.kind != .pictures else { return }
        drafts.text[id] = [say.text, drafts.text[id] ?? ""].filter { !$0.isEmpty }.joined(separator: "\n")
        if !say.files.isEmpty { drafts.files[id] = say.files }
    }

    func forget(_ id: String) {
        atSend[id] = nil
        change { $0.local[id] = nil }
        store.prune(kept.kept)
    }

    /// «Undo»: what is held goes nowhere, and words are back in their field.
    func cancel(_ id: String) {
        guard let local = kept.local[id], local.stage == .held else { return }
        prepared[id]?.cancel()
        prepared[id] = nil
        change { drafts in
            drafts.local[id] = nil
            if local.say.kind == .words { Self.giveBack(local.say, to: id, &drafts) }
        }
    }

    /// What is kept, sent by a press. One that may have arrived is looked for first.
    func resend(_ id: String) {
        guard let local = kept.local[id], local.stage == .kept, let row = find(id) else { return }
        guard local.maybe == true else {
            change { $0.local[id] = nil }
            return say(row, local.say.kind, local.say.text, choice: local.say.choice, files: local.say.files)
        }
        Task {
            await reach.reload()
            guard let still = kept.local[id], still == local || still.stage == .kept, offline(id) == nil, let row = find(id) else { return }
            change { $0.local[id] = nil }
            say(row, still.say.kind, still.say.text, choice: still.say.choice, files: still.say.files)
        }
    }

    // MARK: - Done at once

    @discardableResult
    func act(_ row: Row, _ verb: RegistroAction.Verb, text: String? = nil, until: Date? = nil, to: String? = nil, step: Int? = nil, on: Bool? = nil) async -> Bool {
        let id = row.id
        guard busy[id] == nil, let (sourceId, item) = Self.split(id) else { return false }
        guard let source = reach.source(sourceId), source.takesItemActions else {
            tell(id, "This machine takes answers only with its action key paired.", bad: true)
            return false
        }
        let action = RegistroAction(item: item, verb: verb, text: text, until: until, to: to, step: step, on: on)
        // Refused here for the same reason it would be refused there, and said.
        if let problem = action.problem {
            tell(id, "Not done: \(problem).", bad: true)
            return false
        }
        clearSaid(id)
        busy[id] = verb
        defer { busy[id] = nil }
        do {
            try await source.prepareToAct()
            try await source.act(onItem: action)
        } catch {
            checking.remove(id)
            switch (error as? ItemFailure)?.kind {
            case .unknown?:
                tell(id, "The connection was cut: it may have been done. Look again before pressing it a second time.", bad: true)
                await reach.reload()
            case .refused?:
                tell(id, "Not done: \(error.localizedDescription).", bad: true)
                await reach.reload()
            default: tell(id, "Not done: \(error.localizedDescription). Nothing changed there.", bad: true)
            }
            return false
        }
        await reach.reload()
        return true
    }

    /// The line the person sent in the conversation opened from an item (D199).
    func spoke(_ id: String) {
        guard can(id).contains("spoke"), takes(id), let row = find(id), let (source, item) = Self.split(id), row.view != .done else { return }
        Task { try? await reach.source(source)?.act(onItem: RegistroAction(item: item, verb: .spoke)) }
    }

    /// A button of an item that acts on it; false for one the page itself answers.
    @discardableResult
    func press(_ button: ItemButton, on row: Row) -> Bool {
        let id = row.id
        guard button.enabled else { return true }
        func at(_ verb: RegistroAction.Verb, until: Date? = nil, to: String? = nil, step: Int? = nil, on: Bool? = nil) -> Bool {
            Task { await act(row, verb, until: until, to: to, step: step, on: on) }
            return true
        }
        switch button.act {
        case .option(let option): say(row, .option, button.title, choice: option)
        case .prior: say(row, .prior, item(row).priorWords)
        case .pictures:
            let slots = kept.slots[id] ?? [:]
            say(row, .pictures, "Here they are.", files: slots.keys.sorted().compactMap { slots[$0] })
        case .give(let to): say(row, .give, "Please take this one.", choice: to)
        case .already: say(row, .already, "I already decided this. Find it and stop asking.")
        case .notMine: say(row, .notMine, "Not mine. Take it.")
        case .cancel: cancel(id)
        case .sendNow: leave(id)
        case .resend: resend(id)
        case .discard: forget(id)
        case .again(let words): change { $0.text[id] = words }
        case .did:
            if row.facts?.check?.command != nil { checking.insert(id) }
            return at(.did)
        // A card of lampd's own: its step, run there (D346).
        case .step: return at(.step)
        case .drop: return at(.drop)
        case .tick(let step, let on): return at(.tick, step: step, on: on)
        case .snooze(let until): return at(.snooze, until: until)
        case .wake: return at(.wake)
        case .restore: return at(.restore)
        case .keep: return at(.keep)
        case .reopen: return at(.reopen)
        case .undo: return at(.undo)
        case .change:
            Task {
                // Taken back: what was said here is its machine's to show.
                if await act(row, .change), kept.local[id]?.stage == .sent { forget(id) }
            }
        case .retry(let to): return at(.retry, to: to)
        case .close: return at(row.facts?.verbs.contains(RegistroAction.Verb.close.rawValue) == true ? .close : .done)
        case .clear, .putAway: return at(.clear)
        case .accept: return at(.acceptUnverified)
        case .approve: return at(.approve)
        case .sendBack: return at(.sendBack)
        case .askChanges:
            // The note is what the person wrote under the item.
            guard let note = kept.text[id]?.trimmed, !note.isEmpty else {
                tell(id, InboxItem.changesNeedNote, bad: true)
                return true
            }
            Task { if await act(row, .requestChanges, text: note) { change { $0.text[id] = nil } } }
        case .split: return at(.split)
        case .run: return at(.run)
        case .join(let other): return at(.join, to: Self.split(other)?.item)
        case .next, .copy, .popGive, .popSnooze, .popMore, .popJoin, .link, .conversation, .start, .resume, .show: return false
        }
        return true
    }

    // MARK: - Pictures

    /// Pictures beside the words being written, or in one of its slots; made ready
    /// first, and refused in words when they cannot be.
    func attach(_ found: [Data], to id: String, slot: Int? = nil) {
        for (offset, data) in found.enumerated() {
            let ready = InboxPictures.ready(data).flatMap { store.keep($0) }
            switch ready {
            case .failure(let problem): tell(id, problem.why, bad: true)
            case .success(let name):
                let slots = find(id)?.facts?.slots?.count ?? 0
                if let slot {
                    guard slot + offset < slots else { break }
                    change { $0.slots[id, default: [:]][slot + offset] = name }
                } else if (kept.files[id] ?? []).count < ItemFile.maxPerMessage {
                    change { $0.files[id, default: []].append(name) }
                } else {
                    tell(id, "At most \(ItemFile.maxPerMessage) pictures to a message.", bad: true)
                }
            }
        }
        store.prune(kept.kept)
    }

    func dropFiles(_ id: String) {
        change { $0.files[id] = nil }
        store.prune(kept.kept)
    }
}

/// The number on the Inbox tab: all of To do; red when something is broken with
/// nobody on it, or an answer of the person's did not arrive.
struct InboxBadge: Equatable {
    let count: Int
    let red: Bool

    static func of(_ list: InboxList) -> InboxBadge? {
        let stuck = list.stuckCount
        let broken = list.rows.contains { list.view($0) == .todo && $0.ask == .know }
        guard list.todoCount > 0 else { return nil }
        return InboxBadge(count: list.todoCount, red: stuck > 0 || broken)
    }
}
