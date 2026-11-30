import Combine
import Foundation
import LampBoardCore

/// What the person writes and presses to be sent: kept here as it is pressed, held
/// six seconds, then gone — or kept, or given back, with the reason said.
@MainActor
extension HubInboxFeed {

    // MARK: - Writing

    /// The words being written: kept, and nothing redrawn for a letter.
    func text(_ id: String) -> String { drafts.text[id] ?? "" }

    func write(_ id: String, _ text: String) {
        guard self.text(id) != text else { return }
        drafts.text[id] = text.isEmpty ? nil : text
        store.saveSoon { [weak self] in self?.drafts ?? InboxDrafts() }
    }

    /// Changes the drafts, writes them down, and draws.
    func change(_ change: (inout InboxDrafts) -> Void) {
        var next = drafts
        change(&next)
        guard next != drafts else { return }
        objectWillChange.send()
        drafts = next
        store.save(next)
        refresh()
    }

    /// Pictures beside the words being written, or in one of its slots.
    func attach(_ pictures: [Data], to id: String, slot: Int? = nil) {
        for (offset, data) in pictures.enumerated() {
            switch store.keep(data) {
            case .failure(let problem): tell(problem.why, bad: true)
            case .success(let name):
                let slots = find(id)?.facts?.slots?.count ?? 0
                change { drafts in
                    if let slot, slot + offset < slots {
                        drafts.slots[id, default: [:]][slot + offset] = name
                    } else if (drafts.files[id] ?? []).count < ItemFile.maxPerMessage {
                        drafts.files[id, default: []].append(name)
                    }
                }
            }
        }
        store.prune(drafts.kept)
    }

    func dropFiles(_ id: String) {
        change { $0.files[id] = nil }
        store.prune(drafts.kept)
    }

    func writeHere() { writing += 1 }

    // MARK: - Said: six seconds, here

    func sendWords() {
        guard let row else { return }
        let words = text(row.id).trimmingCharacters(in: .whitespacesAndNewlines)
        let pictures = drafts.files[row.id] ?? []
        guard !words.isEmpty || !pictures.isEmpty else { return }
        if let action = Optional(RegistroAction(item: "-", verb: .say, text: words)), !words.isEmpty, let problem = action.problem {
            return tell("Not sent: \(problem).", bad: true)
        }
        say(row, .words, words, files: pictures)
    }

    func say(_ row: RegistroInboxJSON.RowPayload, _ kind: InboxSay.Kind, _ words: String, choice: String? = nil, files: [String] = [], response: Engine.JSON? = nil) {
        let item = self.item(row), id = row.id
        guard InboxSay.verb(kind, on: row, can: item.here.can) != nil || item.goes.writes else { return }
        var words = words, files = files
        // One thing of theirs at a time: nothing pressed is put aside by the next.
        if let old = drafts.local[id], old.stage != .sent {
            if old.stage != .kept { return tell("Your last one is still leaving: undo it, or send it now.", bad: true) }
            if kind == .words, old.say.kind != .words { return tell("A choice is kept here, not sent: send it or discard it first.", bad: true) }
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
        let said = InboxSay(kind, text: words, choice: choice, files: files, pressed: Date(), to: to, version: row.facts?.version, response: response)
        // A gift and a card's answer are the machine's to take, whoever is there to read them.
        let sends = kind == .give || kind.isCard ? item.here.offline == nil : item.goes.sends
        clearSaid()
        opened = nil
        change { drafts in
            drafts.local[id] = InboxLocal(said, sends ? .held : .kept)
            if kind == .words {
                drafts.text[id] = nil
                drafts.files[id] = nil
            }
        }
        guard sends else { return }
        looking.sticky = id
        tick()
    }

    func tick() {
        guard ticker == nil else { return }
        let timer = Timer(timeInterval: 0.25, repeats: true) { [weak self] _ in MainActor.assumeIsolated { self?.beat() } }
        RunLoop.main.add(timer, forMode: .common)
        ticker = timer
    }

    func beat() {
        let now = Date()
        for (id, local) in drafts.local where local.isDue(now) { leave(id) }
        // Sent, and its machine has said nothing of it for a while: what the row says stands.
        for (id, local) in drafts.local where local.stage == .sent && now.timeIntervalSince(local.at ?? now) > 20 { forget(id) }
        clock.now = now
        guard !drafts.local.values.contains(where: \.travels) else { return }
        ticker?.invalidate()
        ticker = nil
    }

    /// Its six seconds are over, or «Send now».
    func leave(_ id: String) {
        guard let local = drafts.local[id], local.stage == .held, let (host, item) = Self.split(id) else { return }
        guard let row = find(id) else { return keep(id, "It is not in the Inbox any more: nothing was sent.") }
        guard !local.say.files.isEmpty else { return dispatch(id, host, item, row, files: []) }
        change { $0.local[id] = InboxLocal(local.say, .uploading) }
        files.send(local.say.files, item: item, host: host) { [weak self] result in
            guard let self, self.drafts.local[id]?.stage == .uploading else { return }
            switch result {
            case .failure(let problem): self.keep(id, "Its pictures did not arrive: \(problem.why).")
            case .success(let ids): self.dispatch(id, host, item, self.find(id) ?? row, files: ids)
            }
        }
    }

    func dispatch(_ id: String, _ host: String, _ item: String, _ row: RegistroInboxJSON.RowPayload, files ids: [String]) {
        guard let local = drafts.local[id] else { return }
        guard let action = local.say.action(item: item, on: row, can: can(host), files: ids) else {
            return keep(id, "\(host) takes nothing more on this item: nothing was sent.")
        }
        // A proposed role is added where the team is, as its column does.
        if row.kind == ItemKind.roleProposal.rawValue, local.say.kind == .option,
           hands.proposal(host, item, local.say.choice.map { $0.split(separator: "@").first.map(String.init) ?? $0 } == RoleProposal.add) {
            pressed.append(action)
            atSend[id] = row
            return change { $0.local[id] = InboxLocal(local.say, .sent, at: Date()) }
        }
        if let problem = action.problem { return takeBack(id, "Not sent: \(problem).") }
        guard link.send(MacToNode(item: action, at: Date()), host) else {
            return keep(id, "\(host) is not connected: nothing was sent.")
        }
        pressed.append(action)
        atSend[id] = row
        change { $0.local[id] = InboxLocal(local.say, .sent, at: Date()) }
    }

    /// It did not go: kept here, and said to be.
    func keep(_ id: String, _ why: String) {
        guard let local = drafts.local[id] else { return }
        change { $0.local[id] = InboxLocal(local.say, .kept, why: why) }
        if looking.sticky == id { looking.sticky = nil }
        if chosen == id { tell(why, bad: true) } else { notice = "Not sent on «\(find(id)?.title ?? id)»: \(why)" }
    }

    /// The words back in the field, with the reason they did not go.
    func takeBack(_ id: String, _ why: String) {
        guard let local = drafts.local[id] else { return }
        change { drafts in
            drafts.local[id] = nil
            Self.giveBack(local.say, to: id, &drafts)
        }
        if looking.sticky == id { looking.sticky = nil }
        if chosen == id { tell(why, bad: true) } else { notice = "Not sent on «\(find(id)?.title ?? id)»: \(why)" }
    }

    static func giveBack(_ say: InboxSay, to id: String, _ drafts: inout InboxDrafts) {
        // A gift and a set of pictures are not words: they are pressed again.
        guard say.kind != .give, !say.kind.isCard else { return }
        if say.kind != .pictures {
            drafts.text[id] = [say.text, drafts.text[id] ?? ""].filter { !$0.isEmpty }.joined(separator: "\n")
            if !say.files.isEmpty { drafts.files[id] = say.files }
        }
    }

    func forget(_ id: String) {
        atSend[id] = nil
        change { $0.local[id] = nil }
        store.prune(drafts.kept)
    }

    func refused(host: String, _ refused: ItemRefusal) {
        let id = "\(host)/\(refused.item)"
        if refusedHide(id, refused) { return }
        if checking == id { checking = nil }
        if drafts.local[id]?.stage == .sent {
            // Refused words go back to the field, never away.
            atSend[id] = nil
            if drafts.local[id]?.say.kind.isCard == true { return refusedCard(id, refused) }
            return takeBack(id, "Not sent: \(refused.why).")
        }
        if cards.going[id] != nil { return refusedCard(id, refused) }
        guard chosen == id else {
            notice = "Not done on «\(find(id)?.title ?? refused.item)»: \(refused.why)."
            return
        }
        tell("Not done: \(refused.why).", bad: true)
    }

    /// What was marked stays; why it was not taken is said over it, and read aloud.
    func refusedCard(_ id: String, _ refused: ItemRefusal) {
        cards.going[id] = nil
        cards.said[id] = nil
        cards.refused[id] = refused
        if drafts.local[id] != nil { change { $0.local[id] = nil } }
        if looking.sticky == id { looking.sticky = nil }
        guard let row = find(id) else { return }
        let words = card(row).map { $0.note(refused) }.map { "\($0.title). \($0.text)" } ?? refused.why
        hands.announce(words)
        if chosen != id { notice = "Not sent on «\(row.title)»: \(refused.why)." }
    }

    func tell(_ text: String, bad: Bool = false) {
        said = text
        saidBad = bad
    }
}
