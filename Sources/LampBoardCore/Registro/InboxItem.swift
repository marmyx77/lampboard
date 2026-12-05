import Foundation

/// One item as a conversation (docs/10): what it asks, what happens if it is left,
/// what can be done, where the person's words are and where the next ones would go.
/// Every screen draws this; what a machine does not send is said or left out, and
/// never a button that does nothing.
public struct InboxItem: Sendable {

    public typealias Row = RegistroInboxJSON.RowPayload

    /// What this device knows and the machine does not say.
    public struct Here: Sendable {
        public var now: Date
        public var calendar: Calendar
        public var can: Set<String>
        public var local: InboxLocal?
        /// The machine does not answer: its name, as its sentence says it.
        public var offline: String?
        /// The pictures chosen for its named slots, by place.
        public var slots: [Int: String]
        /// The other items of the Inbox, for «Same visit» and «Same as».
        public var titles: [String: String]
        /// A choice is being checked with «I did it», pressed here.
        public var checking: Bool
        /// A conversation can be started, or taken up again, from here.
        public var startable: Bool
        /// Its conversation can be opened from here.
        public var opens: Bool
        public var device: ItemPage.Device
        public init(now: Date, calendar: Calendar = .current, can: Set<String> = [], local: InboxLocal? = nil, offline: String? = nil,
                    slots: [Int: String] = [:], titles: [String: String] = [:], checking: Bool = false, startable: Bool = true, opens: Bool = true,
                    device: ItemPage.Device = .mac) {
            self.now = now
            self.calendar = calendar
            self.can = can
            self.local = local
            self.offline = offline
            self.slots = slots
            self.titles = titles
            self.checking = checking
            self.startable = startable
            self.opens = opens
            self.device = device
        }
    }

    public let row: Row
    public let here: Here
    let words: ItemWords
    let page: ItemPage
    let takes: Set<String>

    public init(_ row: Row, here: Here) {
        self.row = row
        self.here = here
        words = ItemWords(now: here.now, calendar: here.calendar)
        page = ItemPage(row, now: here.now, device: here.device, calendar: here.calendar)
        takes = Set(row.facts?.verbs ?? [])
    }

    var facts: ItemFacts? { row.facts }
    func has(_ verb: RegistroAction.Verb) -> Bool { takes.contains(verb.rawValue) }
    /// A verb of the new Inbox: the item takes it, and so does its machine.
    func new(_ verb: RegistroAction.Verb, _ word: String = "say") -> Bool { here.can.contains(word) && has(verb) }

    public var view: ItemPlace.View { here.local?.travels == true ? .waiting : row.view }
    public var isOpen: Bool { view == .todo || row.group == .later && here.local?.travels != true }

    // MARK: - The header

    /// Who it is with: the conversation's name, and its project beside it.
    public var who: (name: String, sub: String, conversation: Bool) {
        guard let facts else { return (row.project, "", false) }
        if facts.route?.kind == ItemRoute.State.none, facts.session == nil { return (row.project, "no conversation", false) }
        return (facts.ownerName, facts.ownerName == row.project ? "" : row.project, true)
    }

    /// Which word of the header is the project's, for a click that opens it.
    public enum HeaderPart: Sendable, Equatable { case name, sub }

    public var projectInHeader: HeaderPart? {
        let who = who
        if !who.sub.isEmpty, who.sub == row.project { return .sub }
        return who.name == row.project ? .name : nil
    }

    /// Who its words go to, by name.
    public var name: String { facts?.route?.name ?? facts?.ownerName ?? row.project }

    /// Its conversation, opened or started: nil when neither can be done from here.
    public var conversation: ItemButton? {
        if here.opens, let session = facts?.session {
            // A conversation whose folder went away is not taken up there: its terminal would only say
            // «There is no folder» (05/12, row 72). One running still is opened.
            let gone = facts?.route?.gone == true && !session.live
            if !gone, session.live || session.folder != nil { return ItemButton(.conversation, here.device == .phone ? "Conversation" : "Open conversation") }
        }
        guard facts?.route?.kind == ItemRoute.State.none, facts?.route?.gone != true else { return nil }
        if let open = openHere { return open }
        return here.startable ? ItemButton(.start, "Start one") : nil
    }

    /// With nobody to write to, a conversation of the project open all the same: given to, not
    /// another one started beside it.
    var openHere: ItemButton? {
        let project = row.project
        let open = give.contains { $0.live && ($0.id.hasPrefix(project + "/") || $0.id.hasPrefix(project + "#")) }
        return open ? ItemButton(.popGive, "Give to…") : nil
    }

    // MARK: - The head

    /// The chip that names it, and its tone: the kind's, `done`, or `check`.
    public var kind: (text: String, tone: String) {
        if let ending { return (ending.word, "closed") }
        if view == .waiting, facts?.request?.dismissed == true { return ("Set aside", "closed") }
        if view == .done { return ("Done", "done") }
        if view == .archived { return ("Archived", "grey") }
        if view == .expired { return ("Expired", "grey") }
        switch row.ask {
        case .decide: return ("Decide", "decide")
        case .do: return ("Do", "do")
        // Shipped and waiting for its check: nothing is wrong with it.
        case .know:
            if row.group == .check { return ("Check", "know") }
            // By its real kind: a delivery put off is still a delivery (Mac round, 02/12).
            switch row.kind.flatMap(ItemKind.init(rawValue:)) {
            case .delivered?: return ("Delivered", "know")
            case .readyToTry?: return ("Ready to try", "know")
            case .decided?: return ("Decided", "know")
            default: return ("Problem", "know")
            }
        }
    }

    /// How a request ended without its answer.
    public var ending: RequestEnding? { view == .done || view == .expired ? RequestEnding(facts?.request, name: facts?.ownerName ?? row.project) : nil }

    /// Where it comes from, beside its kind: Paperclip's «Watchdog» (A-M15).
    public var origin: String? { facts?.byWatchdog == true ? "Watchdog" : nil }

    /// The quiet words beside the kind.
    public var chips: [String] {
        guard view != .done, view != .expired else { return [] }
        var out: [String] = []
        if let minutes = facts?.estimate { out.append("about \(minutes) min") }
        if let window = facts?.notBetween { out.append("Not \(window.from)–\(window.to)") }
        if let deadline = row.deadline { out.append("by \(words.when(deadline))") }
        if row.section == "broken" {
            switch row.phase {
            case "cant_tell"?: out.append("no check since \(words.when(facts?.check?.last ?? row.time))")
            case "back"?: out.append("back, being watched")
            default: break
            }
            if facts?.intermittent == true, row.count >= 2 { out.append("intermittent, \(row.count)× this week") }
        }
        if facts?.outcome == DeadlineOutcome.toCheck.rawValue { out.append("to check") }
        if let age { out.append(age.chip) }
        if let by = facts?.watchedBy { out.append("watched by \(by)") }
        let age = words.age(facts?.openedAt ?? row.time)
        out.append(age == "now" ? "just now" : age + " ago")
        return out
    }

    public var title: String { row.title }
    public var say: String { row.detail ?? "" }

    /// Whether the agent's words carry markdown: drawn as markdown then, as the Hub draws
    /// the agents' replies; plain words keep their plain line (A-A26).
    public static func isMarkdown(_ words: String) -> Bool {
        let plain = words.replacingOccurrences(of: #"\s+"#, with: " ", options: .regularExpression).trimmingCharacters(in: .whitespacesAndNewlines)
        return AttentionExcerpt.strip(words) != plain
    }

    /// «If you leave it»: the agent's own words, and what the deadline would do.
    public var leave: String? {
        guard view != .done else { return nil }
        if let own = facts?.ifNothing, facts?.act == nil { return own + expiry }
        // What the frozen act would do is said by the machine's rules, in the page's own words.
        for block in page.blocks where block.heading == "If you do nothing" {
            if case .boxed(let text, let strong) = block.body { return (strong ?? "") + text }
        }
        return nil
    }

    private var expiry: String {
        facts?.expires.map { " On \(words.when($0)) it goes to \"Not now\" by itself." } ?? ""
    }

    /// The frozen act, whole, as it would run.
    public var act: (act: ItemFacts.Act, deadline: Date?, outcome: String?)? {
        guard view != .done, let act = facts?.act else { return nil }
        return (act, act.due ?? row.deadline, facts?.outcome)
    }

    public var proposal: ItemFacts.Proposal? { view == .done ? nil : facts?.proposal }

    /// Asked again, its owner gone, its manager's word.
    public var notes: [String] { view == .done ? [] : page.notes + (age?.why.map { [$0] } ?? []) }

    // MARK: - What is asked

    public struct Option: Sendable, Equatable, Identifiable {
        public var button: ItemButton
        public var key: String?
        public var detail: String?
        public var proposed: Bool
        public var onlyYou: Bool
        public var id: String { button.id }

        public init(button: ItemButton, key: String?, detail: String?, proposed: Bool, onlyYou: Bool) {
            self.button = button
            self.key = key
            self.detail = detail
            self.proposed = proposed
            self.onlyYou = onlyYou
        }
    }

    /// A decision already taken: its words, and the button that lets it stand.
    public var prior: (text: String, button: ItemButton?)? {
        guard isOpen, let prior = facts?.prior else { return nil }
        let says = InboxSay.verb(.prior, on: row, can: here.can) != nil
        return ("\(words.date(prior.at)): \(prior.text)", says ? ItemButton(.prior, "It still stands, close it", style: .primary) : nil)
    }

    /// What «It still stands» says.
    public var priorWords: String { facts?.prior.map { "The \(words.date($0.at)) decision stands: \($0.text)" } ?? "" }

    /// The proposal first, what only the person can do last (I1).
    public var options: [Option] {
        // A card of lampd's own: its step, the one choice, as the mock draws a choice.
        if let step = cardStep {
            // Mock 2: «Drop it» beside it, and the step lampd's proposal once there are two.
            let drop = cardDrop
            // An action's yes is the person's alone: never drawn as the agent's proposal (A-I30).
            let approves: Bool = { if case .approve = step { return true }; return false }()
            let kind = row.kind.flatMap(ItemKind.init(rawValue:))
            return [Option(button: ItemButton(.step, step.label(on: kind), small: step.small(on: kind), style: .primary), key: "1", detail: step.small(on: kind),
                           proposed: drop && !approves, onlyYou: approves)]
                + (drop ? [Option(button: ItemButton(.drop, step.dropLabel), key: "2", detail: nil, proposed: false, onlyYou: false)] : [])
        }
        guard isOpen, InboxSay.verb(.option, on: row, can: here.can) != nil else { return [] }
        return ItemPage.optionActions(row.options ?? [], device: here.device).compactMap { action in
            guard case .option(let id) = action.kind, let option = row.options?.first(where: { $0.id == id }) else { return nil }
            let proposed = option.recommended && !option.onlyYou
            return Option(button: ItemButton(.option(id), option.label), key: action.key, detail: option.detail,
                          proposed: proposed, onlyYou: option.onlyYou)
        }
    }

    public struct Step: Sendable, Equatable, Identifiable {
        public var index: Int
        public var text: String
        public var note: String?
        public var command: String?
        public var link: ItemButton?
        /// `you`, `agent`, or nil.
        public var done: String?
        public var tickable: Bool
        public var id: Int { index }
    }

    /// A card of `lampd`'s own whose step this machine runs: a button, not a command to copy.
    public var cardStep: CardStep? { isOpen && new(.step, CardStep.can) ? CardStep.of(facts?.step) : nil }

    /// Whether this machine drops the task of the card's step: «Drop it» (mock 2).
    public var cardDrop: Bool { cardStep?.drops == true && new(.drop, CardStep.dropCan) }

    public var steps: [Step] {
        guard isOpen, cardStep == nil else { return [] }
        if let steps = facts?.steps, !steps.isEmpty {
            return steps.enumerated().map { index, step in
                let mine = step.done != nil && step.done != "agent" && step.done?.hasPrefix(ItemActor.agentPrefix) != true
                let agents = step.step.who == "agent" || (step.done != nil && !mine)
                return Step(index: index, text: step.step.text, note: agents && step.done == nil ? "\(name) does this one" : agents ? "\(name) did this one" : step.step.note,
                            command: step.step.command, link: step.step.link.flatMap(Self.link), done: mine ? "you" : agents ? "agent" : nil,
                            tickable: new(.tick))
            }
        }
        // The one step of an item that has no list of them.
        guard let command = facts?.step else { return [] }
        return [Step(index: 0, text: "Run this", note: nil, command: command, link: nil, done: nil, tickable: false)]
    }

    public struct Slot: Sendable, Equatable, Identifiable {
        public var index: Int
        public var text: String
        /// The picture chosen for it, by its name here.
        public var file: String?
        public var id: Int { index }
    }

    public var slots: [Slot] {
        guard isOpen, here.can.contains("files") else { return [] }
        return (facts?.slots ?? []).enumerated().map { Slot(index: $0, text: $1, file: here.slots[$0]) }
    }

    /// Asked for, and not takeable from here: said.
    public var slotsNote: String? {
        guard isOpen, !(facts?.slots ?? []).isEmpty, !here.can.contains("files") else { return nil }
        return "It asks for: " + (facts?.slots ?? []).joined(separator: "; ") + ". This machine's lampd takes no pictures yet."
    }

    static func link(_ link: ItemLink) -> ItemButton? { link.address.map { ItemButton(.link($0), link.label) } }

    // MARK: - What can be done

    /// The buttons under what is asked, in order.
    public var actions: [ItemButton] {
        guard isOpen else { return [] }
        var out: [ItemButton] = []
        let link = facts?.link.flatMap(Self.link)
        if !slots.isEmpty {
            let chosen = slots.filter { $0.file != nil }.count
            out.append(ItemButton(.pictures, "Send \(slots.count) screenshot\(slots.count == 1 ? "" : "s")", style: .primary, enabled: chosen == slots.count))
            if let link { out.append(link) }
        }
        if has(.did), row.ask == .do || !steps.isEmpty { out.append(did) }
        if row.ask == .know, let to = suggested { out.append(ItemButton(.give(to.id), "Give to \(to.name)", style: .primary)) }
        if here.device == .mac, has(.split) { out.append(ItemButton(.split, "Split: reversible parts keep the deadline")) }
        if here.device == .mac, has(.run) { out.append(ItemButton(.run, "Run it now")) }
        // In the menu to close, where its machine has one (D352).
        if !closes, view == .todo, has(.snooze) || facts == nil && row.section != "fyi", row.deadline == nil {
            out.append(ItemButton(.popSnooze, "Not now…", style: .ghost))
        }
        if row.ask != .decide, !give.isEmpty {
            let first = row.ask == .know && suggested == nil
            out.append(ItemButton(.popGive, row.ask != .know ? "Let an agent do it…" : first ? "Give to…" : "Another agent…", style: first ? .primary : .ghost))
        }
        if !closes, !more.isEmpty { out.append(ItemButton(.popMore, "More", style: .ghost)) }
        return out
    }

    /// The Mac's page has the menu to close, where its machine takes what is in it.
    var closes: Bool { here.device == .mac && here.can.contains(InboxClose.word) }

    /// Its links, over the buttons: beside the options, or beside what is asked.
    public var links: [ItemButton] {
        guard isOpen, slots.isEmpty else { return [] }
        return ([facts?.link].compactMap { $0 } + (facts?.links ?? [])).compactMap(Self.link)
    }

    private var did: ItemButton {
        if isChecking { return ItemButton(.did, "Checking…", style: .primary, enabled: false) }
        return ItemButton(.did, isChecked ? "Done, check it" : "Done", style: .primary)
    }

    public var isChecking: Bool { here.checking || (facts?.check?.asked != nil && facts?.check?.command != nil) }
    /// Anything but a word can say it is done.
    var isChecked: Bool { facts?.check?.command != nil || facts?.check?.every != nil }

    public var give: [GiveTarget] { has(.give) ? facts?.give ?? [] : [] }

    /// The agent offered first.
    public var suggested: GiveTarget? { facts?.suggested.flatMap { id in give.first { $0.id == id } } }

    /// Under ⋯.
    public var more: [ItemButton] {
        guard isOpen else { return [] }
        var out: [ItemButton] = []
        let says = InboxSay.verb(.already, on: row, can: here.can) != nil && facts?.route?.kind != ItemRoute.State.none
        if says { out.append(ItemButton(.already, "I already decided this", small: "The agent looks for it and stops asking")) }
        else if new(.close) { out.append(ItemButton(.close, "I already decided this", small: "Closed, on your word")) }
        if says { out.append(ItemButton(.notMine, "Not mine", small: "Goes back to its agent")) }
        else if !give.isEmpty { out.append(ItemButton(.popGive, "Not mine", small: "Give it to an agent")) }
        if new(.join), !joinable.isEmpty { out.append(ItemButton(.popJoin, "Same as another item", small: "Joins the two")) }
        // A choice too can be somebody else's.
        if row.ask == .decide, says, !give.isEmpty { out.append(ItemButton(.popGive, "Give it to an agent…", small: "It decides, under the rules")) }
        if says || give.isEmpty, new(.close) { out.append(ItemButton(.close, "Close it", small: "Done, on your word")) }
        else if !has(.close), has(.done), row.ask == .decide { out.append(ItemButton(.close, "Close it", small: "Done, on your word")) }
        if has(.clear) { out.append(ItemButton(.clear, "Clear", small: "It leaves the list")) }
        return out
    }

    /// The other items it can be joined to, of the same machine.
    public var joinable: [(id: String, title: String)] {
        let host = row.id.split(separator: "/").first
        return here.titles.filter { $0.key != row.id && $0.key.split(separator: "/").first == host }
            .map { (id: $0.key, title: $0.value) }.sorted { $0.title < $1.title }
    }

    /// Under the buttons: what its check is doing, what it said, or what closes it.
    public enum Check: Sendable, Equatable { case line(String), notYet(String) }

    public var check: Check? {
        guard isOpen else { return nil }
        let what = facts?.closesWhen ?? facts?.check?.command
        if isChecking { return .line("Checking" + (what.map { ": \($0)" } ?? "…")) }
        if facts?.check?.notYet == true { return .notYet(facts?.check?.note ?? "The check still fails." + (what.map { " It closes when: \($0)." } ?? "")) }
        if let note = facts?.check?.note { return .line(note) }
        if let asked = facts?.check?.asked { return .line("You said you did it at \(words.when(asked)). Its own check says it.") }
        if let what, has(.did) || row.ask != .know { return .line("It closes when: \(what)") }
        if has(.did), !isChecked { return .line("Nothing checks it: it closes on your word, and you can reopen it.") }
        return nil
    }

    public func snoozes() -> [ItemPage.SnoozeChoice] {
        ItemPage.snoozes(now: here.now, window: facts?.notBetween, calendar: here.calendar).map { choice in
            var choice = choice
            if choice.title == "In 3 hours" { choice.small = words.clock(choice.until) }
            return choice
        }
    }

    /// The items of the same visit, still to do.
    public var related: [ItemButton] { visits.map(\.button) }

    /// The same, each with what the visit is: «Same visit to Vercel:».
    public var visits: [(says: String, button: ItemButton)] {
        guard isOpen else { return [] }
        return (facts?.related ?? []).compactMap { id in
            here.titles[id].map { (says: "Same visit" + (facts?.visit?[id].map { " " + $0 } ?? "") + ":", button: ItemButton(.show(id), $0)) }
        }
    }

    // MARK: - The conversation

    public struct Message: Sendable, Equatable, Identifiable {
        public enum By: Sendable { case you, agent, rule }
        public var id: String
        public var by: By
        public var name: String
        public var at: String
        public var text: String
        /// Its pictures, by id, and those still on this Mac, by name.
        public var files: [ItemFile]
        public var here: [String]
        /// «09:20 from iPhone, delivered».
        public var state: String
        public enum Tone: Sendable { case plain, ok, no }
        public var tone: Tone
        /// Read from its conversation: it closes nothing.
        public var read: Bool
        public var buttons: [ItemButton]
    }

    public var thread: [Message] {
        var out = (facts?.thread ?? []).map(message)
        if let local = here.local, local.stage != .sent || !heard(local) { out.append(message(local)) }
        return out
    }

    /// The machine already shows what was sent.
    private func heard(_ local: InboxLocal) -> Bool {
        local.heard(in: row) || facts?.thread?.contains { $0.message.by == "you" && $0.message.at >= local.say.pressed.addingTimeInterval(-1) } == true
    }

    private func message(_ word: ItemFacts.Message) -> Message {
        let m = word.message
        let at = words.when(m.at)
        guard m.by == "you" else {
            let how = m.what == "asked" ? ", what it asked before" : m.read == true ? ", read from its conversation" : ""
            return Message(id: m.id, by: m.by == "agent" ? .agent : .rule, name: m.name ?? name, at: at + how,
                           text: m.text, files: m.files ?? [], here: [], state: "", tone: .plain, read: m.read == true, buttons: [])
        }
        if m.what == "spoke" || m.what == "takeback" {
            return Message(id: m.id, by: .rule, name: "", at: at, text: m.what == "spoke" ? m.text : "You took your answer back: choose again.",
                           files: [], here: [], state: "", tone: .plain, read: false, buttons: [])
        }
        if m.what == "stale" {
            return Message(id: m.id, by: .you, name: "You", at: at, text: m.text, files: m.files ?? [], here: [], state: "\(at), to what it asked before: kept, not sent",
                           tone: .no, read: false, buttons: goes.writes ? [ItemButton(.again(m.text), "Write it again")] : [])
        }
        if word.why == ItemFacts.standsNoMore {
            return Message(id: m.id, by: .you, name: "You", at: at, text: m.text, files: m.files ?? [], here: [], state: "\(at), stands no more, and had not arrived",
                           tone: .no, read: false, buttons: [])
        }
        let labels = ["sent": "sent", "delivered": "delivered", "picked": "picked up", "stuck": "not delivered"]
        let from = m.device.flatMap { ["mac", ""].contains($0) ? nil : " from \(ItemWords.device($0))" } ?? ""
        let stage = word.stage.flatMap { labels[$0] }.map { ", \($0)" } ?? ""
        return Message(id: m.id, by: .you, name: "You", at: at, text: m.text, files: m.files ?? [], here: [], state: at + from + stage,
                       tone: word.stage == "stuck" ? .no : word.stage == "picked" ? .ok : .plain, read: false, buttons: [])
    }

    private func message(_ local: InboxLocal) -> Message {
        let at = words.when(local.say.pressed)
        var state: String, buttons: [ItemButton] = []
        switch local.stage {
        case .held, .uploading: state = "sending"
        case .sent: state = local.isLeaving ? "sending" : "sent"
        case .kept:
            state = local.maybe == true ? "kept here: it may have arrived" : "kept here, not sent"
            if goes.sends { buttons.append(ItemButton(.resend, "Send it now")) }
            buttons.append(ItemButton(.discard, "Discard"))
        }
        let from = here.device == .phone ? " from " + ItemWords.device("phone") : ""
        return Message(id: "here", by: .you, name: "You", at: at, text: local.say.text, files: [], here: local.say.files, state: "\(at)\(from), \(state)",
                       tone: local.stage == .kept ? .no : .plain, read: false, buttons: buttons)
    }

    // MARK: - The composer

    /// Where the next words go, said before they are sent.
    public struct Goes: Sendable, Equatable {
        public enum Tone: String, Sendable { case plain, wait, no }
        public var text: String
        public var tone: Tone
        /// Sent now; else kept here.
        public var sends: Bool
        /// Whether words can be written at all: an older machine may take none.
        public var writes: Bool
        public var button: ItemButton?

        public init(text: String, tone: Tone, sends: Bool, writes: Bool, button: ItemButton? = nil) {
            self.text = text
            self.tone = tone
            self.sends = sends
            self.writes = writes
            self.button = button
        }
    }

    public var goes: Goes {
        guard InboxSay.verb(.words, on: row, can: here.can) != nil || reopens else {
            return Goes(text: "The lampd on this machine takes no messages about this item: open its conversation.", tone: .plain, sends: false, writes: false)
        }
        if let machine = here.offline {
            return Goes(text: "\(machine) does not answer. What you write is kept here and not sent.", tone: .no, sends: false, writes: true)
        }
        guard let route = facts?.route else { return Goes(text: "Goes to \(facts?.ownerName ?? row.project).", tone: .plain, sends: true, writes: true) }
        switch route.kind {
        case .none where route.gone == true:
            return Goes(text: "\(row.project) is gone: \(route.why ?? "its folder is no longer there"). Nothing can start there: close this card.",
                        tone: .no, sends: false, writes: false)
        case .live: return Goes(text: route.sentence, tone: .plain, sends: true, writes: true)
        case .rest, .wake:
            // A start sits on Claude Code's trust question in tmux (row 41): said, with where to answer it, and no
            // second start beside it; one that will meet the question is started in sight.
            let folder = route.folder ?? facts?.session?.folder ?? row.project
            if let held = route.heldIn {
                let plain = held.unicodeScalars.allSatisfy { CharacterSet.alphanumerics.contains($0) || "._-".unicodeScalars.contains($0) }
                let name = plain && !held.isEmpty ? held : NewSession.shellQuoted(held)
                return Goes(text: "\(route.name) has not started: Claude Code is asking whether to trust \(folder), in tmux session «\(held)» on its machine. "
                                + "Open it there (tmux attach -t \(name)) and choose «Yes, I trust this folder»: what you write goes once it is up.",
                            tone: .no, sends: true, writes: true)
            }
            let starts = facts?.session?.folder != nil && here.startable
            if route.asksTrust == true {
                let said = (answered(route) ?? route.sentence) + " Claude Code will first ask whether to trust \(folder): "
                return Goes(text: said + (starts ? "«Start it now» shows its terminal, to answer it." : "answer it in its terminal when it starts."),
                            tone: .wait, sends: true, writes: true, button: starts ? ItemButton(.resume, "Start it now") : nil)
            }
            return Goes(text: answered(route) ?? route.sentence, tone: .wait, sends: true, writes: true, button: starts ? ItemButton(.resume, "Start it now") : nil)
        case .none:
            let why = route.why ?? "\(row.project) has no conversation"
            return Goes(text: "Nobody to write to yet: \(why)" + (why.hasSuffix(".") ? "" : "."), tone: .no, sends: false, writes: true,
                        button: openHere ?? (here.startable ? ItemButton(.start, "Start one") : nil))
        }
    }

    /// The agent answered last, after the person's words, and its run is over: said with its answer,
    /// so that the line under the field does not read as if nothing had happened (a chat after its
    /// reply, Mac round 04/12). A run going now is said as it is.
    private func answered(_ route: ItemRoute) -> String? {
        guard route.running != true, let last = facts?.thread?.last?.message, last.by == "agent" else { return nil }
        let at = words.when(last.at)
        return route.kind == .rest
            ? "\(route.name) answered at \(at) and is not running now: it gets your next message when it starts again."
            : "\(route.name) answered at \(at): your next message goes to it when it is next started."
    }

    /// Words on a done item open it again.
    var reopens: Bool { view == .done && new(.say) }

    public var hint: String {
        guard goes.writes else { return "" }
        if view == .done { return "Write again: it reopens…" }
        return facts?.route?.kind == ItemRoute.State.none ? "Write…" : "Write to \(name)…"
    }

    public var takesFiles: Bool { here.can.contains("files") && goes.writes }
}

extension ItemWords {
    /// «28 November».
    public func date(_ date: Date) -> String {
        let f = DateFormatter()
        f.locale = Locale(identifier: "en_US_POSIX")
        f.calendar = calendar
        f.timeZone = calendar.timeZone
        f.dateFormat = "d MMMM"
        return f.string(from: date)
    }
}
