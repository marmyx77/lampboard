import Foundation
import LampBoardCore

/// The Inbox's buttons and keys.
@MainActor
extension HubInboxFeed {

    // MARK: - Done at once

    @discardableResult
    func act(_ id: String, _ verb: RegistroAction.Verb, option: String? = nil, text: String? = nil, until: Date? = nil, to: String? = nil, step: Int? = nil,
             on: Bool? = nil) -> Bool {
        guard let (host, item) = Self.split(id) else { return false }
        let action = RegistroAction(item: item, verb: verb, option: option, text: text, until: until, to: to, step: step, on: on)
        // Refused here for the same reason it would be refused there, and said.
        if let problem = action.problem {
            tell("Not sent: \(problem).", bad: true)
            return false
        }
        let went = link.send(MacToNode(item: action, at: Date()), host)
        guard verb != .seen else { return went }
        notice = nil
        if went { pressed.append(action) }
        else { tell("Not sent: \(host) is not connected. Nothing changed there; try again when it is.", bad: true) }
        return went
    }

    // MARK: - The buttons

    /// One button of an item: the chosen one's, unless another is named.
    func press(_ button: ItemButton) {
        guard let row, button.enabled else { return }
        let id = row.id
        clearSaid()
        switch button.act {
        case .option(let option): choose(option: option, of: row, label: button.title)
        case .prior: say(row, .prior, item(row).priorWords)
        case .pictures:
            let slots = drafts.slots[id] ?? [:]
            say(row, .pictures, "Here they are.", files: slots.keys.sorted().compactMap { slots[$0] })
        case .give(let to): say(row, .give, "Please take this one.", choice: to)
        case .already: say(row, .already, "I already decided this. Find it and stop asking.")
        case .notMine: say(row, .notMine, "Not mine. Take it.")
        case .cancel:
            guard let local = drafts.local[id], local.stage == .held else { return }
            change { drafts in
                drafts.local[id] = nil
                if local.say.kind == .words { Self.giveBack(local.say, to: id, &drafts) }
            }
            looking.sticky = nil
        case .sendNow: leave(id)
        case .resend: resend(row)
        case .discard: forget(id)
        case .again(let words):
            change { $0.text[id] = words }
            writeHere()
        case .next: next()
        case .did: if act(id, .did) { checking = item(row).row.facts?.check?.command != nil ? id : nil }
        case .drop:
            let declines = item(row).cardStep?.dropLabel == "Decline"
            if act(id, .drop) { tell("Asked of \(Self.split(id)?.host ?? "its machine"). " + (declines ? "Declined: it does not run, and its agent is told." : "Dropped: nothing starts it again.")) }
        case .step:
            // Asked once: the card goes when its machine says a newer run started, or, for an action, when it ran (A-I30).
            let approves: Bool = { if case .approve? = item(row).cardStep { return true }; return false }()
            if act(id, .step) { tell("Asked of \(Self.split(id)?.host ?? "its machine"). " + (approves ? "It runs once; what came of it shows on the card." : "The card goes when a newer run starts.")) }
        case .tick(let step, let on): act(id, .tick, step: step, on: on)
        case .snooze(let until): snooze(until: until)
        case .wake: act(id, .wake)
        case .restore: restore(id)
        case .keep: if act(id, .keep) { tell("Kept. It is never put away by itself.") }
        case .reopen: if act(id, .reopen) { looking.view = .todo; looking.sticky = nil }
        case .undo: act(id, .undo)
        case .change:
            guard act(id, .change) else { break }
            if drafts.local[id]?.stage == .sent { forget(id) }
            looking.view = .todo
            looking.sticky = nil
        case .retry(let to): act(id, .retry, to: to)
        case .close: if act(id, item(row).takes(.close) ? .close : .done) { opened = nil }
        case .clear: act(id, .clear)
        case .putAway: act(id, .clear)
        case .accept: act(id, .acceptUnverified)
        case .approve: act(id, .approve)
        case .sendBack: act(id, .sendBack)
        case .askChanges:
            // The note is what the person wrote under the item: asked for when there is none.
            guard let note = drafts.text[id]?.trimmed, !note.isEmpty else {
                tell(InboxItem.changesNeedNote, bad: true)
                return writeHere()
            }
            if act(id, .requestChanges, text: note) { change { $0.text[id] = nil } }
        case .split: act(id, .split)
        case .run: act(id, .run)
        case .join(let other):
            opened = nil
            act(id, .join, to: Self.split(other)?.item)
        case .copy(let step): copy(step, of: row)
        case .popGive: opened = opened == .give ? nil : .give
        case .popSnooze: opened = opened == .snooze ? nil : .snooze
        case .popMore: opened = opened == .more ? nil : .more
        case .popJoin: opened = .join
        case .link(let url):
            went.append("link " + url.absoluteString)
            hands.open(url)
        case .conversation: conversation(row)
        case .start: start(row)
        case .resume: resume(row)
        case .show(let other): choose(other)
        }
    }

    func choose(option: String, of row: RegistroInboxJSON.RowPayload, label: String) {
        guard row.options?.first(where: { $0.id == option })?.onlyYou == true else { return say(row, .option, label, choice: option) }
        // A step only the person can take: the Mac asks who it is first (I1).
        hands.confirm("\(label) — \(row.title)") { [weak self] yes in
            guard let self else { return }
            if yes { self.say(row, .option, label, choice: option) }
            else { self.tell("Not sent: it is yours to confirm, and it was not confirmed.", bad: true) }
        }
    }

    func snooze(until: Date) {
        guard let chosen else { return }
        opened = nil
        if act(chosen, .snooze, until: until) { looking.sticky = chosen }
    }

    func copy(_ step: Int, of row: RegistroInboxJSON.RowPayload) {
        guard let command = item(row).steps.first(where: { $0.index == step })?.command else { return }
        hands.copy(command)
        copied = step
        DispatchQueue.main.asyncAfter(deadline: .now() + 1.6) { [weak self] in if self?.copied == step { self?.copied = nil } }
    }

    func conversation(_ row: RegistroInboxJSON.RowPayload) {
        guard let session = row.facts?.session, let (host, _) = Self.split(row.id) else { return }
        went.append("open " + session.id)
        // What did not arrive goes with the person, to be pasted there: copied, and said so. Not
        // typed into the conversation: a line the app put there is not theirs (D199).
        let copied = item(row).sayThere.map { words -> String in
            hands.copy(words)
            went.append("copy " + words)
            return Self.copiedThere
        }
        if hands.show(row, session.id) {
            if let copied { tell(copied) }
            return
        }
        guard !session.live, let folder = session.folder else {
            return tell("This Mac does not see that conversation now: it runs on \(host)." + (copied.map { " " + $0 } ?? ""), bad: true)
        }
        went.append("resume \(session.id) in \(folder)")
        hands.resume(session.id, folder, host, row, nil)
        if let copied { tell(copied) }
    }

    /// Said when «Say it there» put what did not arrive on the pasteboard.
    static let copiedThere = "Copied what did not arrive: paste it in the conversation (⌘V) and send it there."

    func resume(_ row: RegistroInboxJSON.RowPayload) {
        guard let session = row.facts?.session, let folder = session.folder else { return }
        // Claude Code will ask whether to trust the folder first (row 41): started in sight, to be answered.
        let asks = row.facts?.route?.asksTrust == true
        // Named after whom it starts (the route's role), as lampd names it: its row and its terminal (row 69).
        let name = NewSession.sessionName(row.facts?.route?.name)
        went.append("resume \(session.id) in \(folder)" + (name.map { " as " + $0 } ?? "") + (asks ? ", in sight" : ""))
        hands.resume(session.id, folder, Self.split(row.id)?.host, asks ? row : nil, name)
        let note = asks ? "Starting \(item(row).name): answer Claude Code's question in its terminal, «Yes, I trust this folder»."
                        : "Starting \(item(row).name)…"
        tell(note)
        // Said until the start it tells of has come (item 81): then it goes.
        startNote = (row.id, note)
    }

    /// What was kept here on an item, said again: it leaves as anything said does.
    func resend(_ row: RegistroInboxJSON.RowPayload) {
        guard let local = drafts.local[row.id], local.stage == .kept else { return }
        change { $0.local[row.id] = nil }
        say(row, local.say.kind, local.say.text, choice: local.say.choice, files: local.say.files, response: local.say.response)
    }

    /// How long a conversation started from a card is waited for before another may be started.
    static let startPatience: TimeInterval = 120

    /// A conversation of the card's project, started in its folder: once, however often it is
    /// pressed while it starts; what is kept on the card goes to it once it is up.
    func start(_ row: RegistroInboxJSON.RowPayload) {
        guard let host = Self.split(row.id)?.host else { return }
        let key = "\(host)/\(row.project)"
        if let since = starting[key], Date().timeIntervalSince(since) < Self.startPatience {
            startedFrom[row.id] = key
            went.append("already starting \(row.project)")
            return tell("A conversation of \(row.project) is already starting: what you wrote goes to it once it is up.")
        }
        went.append("start \(row.project)")
        let started = hands.start(row.project, row.facts?.route?.folder ?? row.facts?.session?.folder, host) { [weak self] reason in
            guard let self else { return }
            self.starting[key] = nil
            self.startedFrom = self.startedFrom.filter { $0.value != key }
            self.tell("The conversation of \(row.project) did not start: \(reason)", bad: true)
        }
        guard started else { return }
        starting[key] = Date()
        startedFrom[row.id] = key
        tell("Starting a conversation of \(row.project)…" + (drafts.local[row.id]?.stage == .kept ? " What you wrote goes to it once it is up." : ""))
    }

    /// The cards a conversation was started from whose machine now names somebody to write to:
    /// what was kept on them is said again, and its trip shows as any other's.
    func deliverStarted() {
        let now = Date()
        for (id, key) in startedFrom {
            guard let row = find(id) else {
                startedFrom[id] = nil
                continue
            }
            guard let route = row.facts?.route, route.kind != .none else {
                // Never up: the card may start one again.
                if starting[key].map({ now.timeIntervalSince($0) >= Self.startPatience }) ?? true {
                    startedFrom[id] = nil
                    starting[key] = nil
                }
                continue
            }
            startedFrom[id] = nil
            starting[key] = nil
            guard drafts.local[id]?.stage == .kept, item(row).goes.sends else { continue }
            went.append("deliver \(row.project)")
            resend(row)
        }
    }

    /// «Starting …» goes once its start has come (item 81), unless something else was said since.
    func settleStartNote() {
        guard let note = startNote else { return }
        guard said == note.text else { return startNote = nil }
        guard let row = find(note.id) else { return }
        if row.facts?.route?.started == true {
            said = nil
            startNote = nil
        }
    }

    /// The project named in the header: its page.
    func openProject(_ row: RegistroInboxJSON.RowPayload) {
        went.append("project \(row.project)")
        guard hands.project(row.project, row.facts?.route?.folder ?? row.facts?.session?.folder, Self.split(row.id)?.host) else {
            return tell("This Mac does not know where \(row.project) is.", bad: true)
        }
    }

    /// The keys: j k move, 1–9 choose, r write, d done, o open, n next, Esc.
    func key(_ key: String) -> Bool {
        let down = ["j", "\u{F701}"], up = ["k", "\u{F700}"]
        guard let item else { return (down + up).contains(key) ? { move(down.contains(key) ? 1 : -1); return true }() : false }
        func named(_ ids: String...) -> ItemButton? {
            let all = item.actions + item.boxes.flatMap(\.buttons)
            return ids.lazy.compactMap { id in all.first { $0.id == id && $0.enabled } }.first
        }
        switch key {
        case "j", "\u{F701}": move(1)
        case "k", "\u{F700}": move(-1)
        case "\u{F702}": return foldChosen(true)
        case "\u{F703}": return foldChosen(false)
        case "a", "y":
            guard let chosen, takes(.archive, chosen) else { return false }
            hide(chosen, .archive)
        case "u":
            guard let chosen, takes(.unread, chosen) else { return false }
            markUnread(chosen)
        case "n": next()
        case "r": writeHere()
        case "o":
            guard let button = item.conversation ?? item.goes.button else { return false }
            press(button)
        // Put away, where its machine can (the approved keys); else as it was.
        case "e" where takes(.archive, chosen): hide(chosen ?? "", .archive)
        case "d", "e":
            guard let button = named("did", "pictures", "acceptUnverified", "clear") else { return false }
            press(button)
        case "h":
            guard let button = named("snooze") ?? (takes(.archive, chosen) && item.takes(.snooze) ? ItemButton(.popSnooze, "") : nil) else { return false }
            press(button)
        case "paste":
            guard let row, item.takesFiles else { return false }
            let found = HubInboxPictures.read(.general)
            guard !found.isEmpty else { return false }
            attach(found, to: row.id)
        case "\u{1b}":
            guard opened != nil || picking || closing || withdrawing else { return false }
            opened = nil
            picking = false
            closing = false
            withdrawing = false
        default:
            if let card, isCardDrawn(item, card) {
                guard let act = card.act(key: key) else { return false }
                if let option = card.quick.first(where: { $0.key == key }) {
                    pressQuick(option)
                    return true
                }
                return press(card: act)
            }
            guard let option = item.options.first(where: { $0.key == key }) else { return false }
            press(option.button)
        }
        return true
    }
}
