import Foundation

/// An item's page as every screen draws it: the Mac's Hub and the phone read
/// the same words and the same buttons from here, and the rule that an open
/// item always has a way forward is tested here, without a screen.
///
/// Made from what the row carries. A row from an older `lampd` has no facts:
/// its page says what it can, and offers only what that `lampd` does.
public struct ItemPage: Sendable, Equatable {

    public enum Tone: String, Sendable { case broken, needs, fyi, back }

    /// Where it is read: the phone has no Split and no Run it now, as in the mock.
    public enum Device: Sendable { case mac, phone }

    public struct Action: Sendable, Equatable, Identifiable {
        public enum Kind: Sendable, Equatable {
            case option(String)
            case reply
            case did
            case done
            case link(URL)
            /// The owner's conversation, running: opened. At rest: taken up again in its folder.
            case open(session: String)
            case resume(session: String, folder: String)
            case give, snooze, split, run, undo, clear, acceptUnverified
        }
        public enum Style: Sendable { case primary, plain, ghost }

        public var kind: Kind
        public var title: String
        /// The small words after the title: «default», «Touch ID».
        public var small: String?
        public var style: Style
        /// An only-you option: it asks who the person is first.
        public var onlyYou: Bool
        /// The digit that presses it.
        public var key: String?

        public init(_ kind: Kind, _ title: String, small: String? = nil, style: Style = .plain, onlyYou: Bool = false, key: String? = nil) {
            self.kind = kind
            self.title = title
            self.small = small
            self.style = style
            self.onlyYou = onlyYou
            self.key = key
        }

        public var id: String {
            switch kind {
            case .option(let id): return "option." + id
            case .reply: return "reply"
            case .did: return "did"
            case .done: return "done"
            case .link: return "link"
            case .open: return "open"
            case .resume: return "resume"
            case .give: return "give"
            case .snooze: return "snooze"
            case .split: return "split"
            case .run: return "run"
            case .undo: return "undo"
            case .clear: return "clear"
            case .acceptUnverified: return "acceptUnverified"
            }
        }

        /// Whether it moves the item forward: everything but putting it off.
        public var forward: Bool {
            switch kind {
            case .snooze, .clear, .acceptUnverified, .undo: return false
            default: return true
            }
        }
    }

    /// A part of the body under its small heading.
    public struct Block: Sendable, Equatable {
        public enum Body: Sendable, Equatable {
            /// The live box: last check, next one, and what will happen.
            case live(last: String, next: String, note: String, good: Bool)
            /// A boxed sentence; its first words may be bold («To check · »).
            case boxed(String, strong: String?)
            case act(ItemFacts.Act, deadline: Date?)
            case words(String)
            case command(String)
            case proposal(ItemFacts.Proposal, account: String)
        }
        /// Nil for a body that goes on under the block before it.
        public var heading: String?
        public var body: Body
    }

    public var tone: Tone
    public var kind: String
    public var place: String
    public var title: String
    public var what: String
    public var notes: [String]
    public var blocks: [Block]
    public var actions: [Action]
    public var give: [GiveTarget]
    /// What the Reply… form says in its empty field: where the words go.
    public var replyHint: String
    /// The note under the buttons: what was said to a check, a gift on its way.
    public var status: String?
    /// How it closed, for a closed item.
    public var closed: String?
    public var timeline: [ItemLine]
    public var provenance: [String]
    /// «Open session» at the end of the provenance line.
    public var session: Action?
    /// «Nothing for you to do»: said, so that an item with no button is not a riddle.
    public var nothingToDo: Bool

    public static let nothing = "Nothing for you to do. " + leaves
    /// What is true of a broken item a check watches, whoever is on it.
    public static let leaves = "It leaves this list by itself when a check sees it work."

    /// Somebody is on it: its owner's conversation is running, or it was given to
    /// an agent. Only then is there nothing for the person to do; with nobody on
    /// it, a broken thing stays broken until they look.
    /// Never when its writer said the person acts and nobody was given it.
    static func isInHand(_ facts: ItemFacts?) -> Bool {
        if facts?.givenTo != nil { return true }
        return facts?.acts != ItemActs.person && facts?.session?.live == true
    }

    public init(_ row: RegistroInboxJSON.RowPayload, now: Date, device: Device = .mac, calendar: Calendar = .current) {
        let words = ItemWords(now: now, calendar: calendar)
        let facts = row.facts
        // Stopped work in Waiting travels as history and is open (A-A26).
        let open = row.section != "history" || row.view == .blocked && row.closeReason == nil
        title = row.title + (row.section == "broken" && facts?.intermittent == true && row.count >= 2 ? " · intermittent, \(row.count)× this week" : "")
        (tone, kind) = words.kind(row)
        place = "· \(row.project) · \(row.account)"
        what = row.detail ?? ""
        let acts = Self.actions(row, device: device)
        actions = acts
        give = facts?.give ?? []
        let hand = facts?.hand == true || facts?.check?.command != nil
        nothingToDo = row.section == "broken" && row.phase == "broken" && !hand && Self.isInHand(facts)
        notes = words.notes(row)
        blocks = open ? words.blocks(row, hand: hand) : []
        replyHint = facts?.route?.sentence ?? "Your answer goes to \(facts?.ownerName ?? row.project)…"
        status = open ? words.status(row) : nil
        closed = open ? nil : words.closed(row)
        let lines = facts?.timeline ?? []
        timeline = row.section == "broken" || lines.count > 1 ? lines : []
        provenance = words.provenance(row)
        session = Self.session(facts)
    }

    /// The owner's conversation as a button: opened when it runs, taken up
    /// again when its folder is known, else none.
    static func session(_ facts: ItemFacts?) -> Action? {
        guard let session = facts?.session else { return nil }
        if session.live { return Action(.open(session: session.id), "Open session") }
        guard let folder = session.folder else { return nil }
        return Action(.resume(session: session.id, folder: folder), "Resume session")
    }

    /// The buttons, in order. An open item in Needs you or Broken always has
    /// one that moves it forward, or its page says there is nothing to do.
    public static func actions(_ row: RegistroInboxJSON.RowPayload, device: Device = .mac) -> [Action] {
        guard let facts = row.facts else { return older(row) }
        let takes = Set(facts.verbs)
        func has(_ verb: RegistroAction.Verb) -> Bool { takes.contains(verb.rawValue) }
        var out: [Action] = []
        let link = facts.link.flatMap { link in link.address.map { Action(.link($0), link.label) } }
        let did = Action(.did, facts.check?.asked != nil ? "Checking…" : facts.check?.notYet == true ? "I did it, check again" : "I did it",
                         style: .primary)
        let give = has(.give) && !(facts.give ?? []).isEmpty ? Action(.give, "Give to…", style: .ghost) : nil
        let snooze = has(.snooze) && row.deadline == nil ? Action(.snooze, "Snooze…", style: .ghost) : nil
        switch row.section {
        case "needsYou" where facts.delivery?.kind == .stuck:
            // The answer did not arrive: said again, said there, or put away.
            if has(.answer) { out.append(Action(.reply, "Answer again…", style: .primary)) }
            out += [session(facts)].compactMap { $0 }
            if has(.clear) { out.append(Action(.clear, "Put away", style: .ghost)) }
        case "needsYou":
            let options = row.options ?? []
            if !options.isEmpty {
                out += optionActions(options, device: device)
                out += [link].compactMap { $0 }
                out.append(Action(.reply, "Reply…", style: .ghost))
            } else if row.kind == ItemKind.question.rawValue {
                // A question with no options is answered in words.
                out.append(Action(.reply, "Reply…", style: .primary))
                out += [link].compactMap { $0 }
                if has(.done) { out.append(Action(.done, "Done", style: .ghost)) }
            } else {
                if has(.did) { out.append(did) }
                out += [link].compactMap { $0 }
                out.append(Action(.reply, "Reply…", style: .ghost))
            }
            if device == .mac, has(.split) { out.append(Action(.split, "Split: reversible parts keep the deadline")) }
            if device == .mac, has(.run) { out.append(Action(.run, "Run it now")) }
            out += [give, snooze].compactMap { $0 }
        case "broken":
            if has(.did) { out.append(did) }
            out += [link, session(facts), give].compactMap { $0 }
            if has(.snooze), let snooze { out.append(snooze) }
        case "fyi":
            if has(.undo) { out.append(Action(.undo, "Undo")) }
            if let link { out.append(Action(link.kind, link.title, style: row.kind == ItemKind.readyToTry.rawValue ? .primary : .plain)) }
            if has(.acceptUnverified) { out.append(Action(.acceptUnverified, "Accept unverified")) }
            if has(.clear) { out.append(Action(.clear, "Clear", style: .ghost)) }
        default:
            if has(.undo) { out.append(Action(.undo, "Undo")) }
        }
        return out
    }

    /// The options, in order: an only-you option never first (I1), the default
    /// said in words, never by colour alone.
    static func optionActions(_ options: [ItemOption], device: Device) -> [Action] {
        let safe = options.filter { !$0.onlyYou }
        let ordered = safe.filter(\.recommended) + safe.filter { !$0.recommended } + options.filter(\.onlyYou)
        return ordered.enumerated().map { index, option in
            let preset = option.recommended && !option.onlyYou
            return Action(.option(option.id), option.label,
                          small: preset ? "default" : option.onlyYou ? (device == .phone ? "Face ID" : "Touch ID") : nil,
                          style: preset ? .primary : .plain, onlyYou: option.onlyYou, key: index < 9 ? "\(index + 1)" : nil)
        }
    }

    /// What an older `lampd` does: answer, done, put off, clear.
    static func older(_ row: RegistroInboxJSON.RowPayload) -> [Action] {
        switch row.section {
        case "needsYou":
            let options = optionActions(row.options ?? [], device: .mac)
            return options + [Action(.reply, "Reply…", style: options.isEmpty ? .primary : .ghost)]
                + (options.isEmpty ? [Action(.done, "Done")] : []) + [Action(.snooze, "Snooze…", style: .ghost)]
        case "broken": return [Action(.snooze, "Snooze…", style: .ghost)]
        case "fyi":
            return row.kind == ItemKind.delivered.rawValue && row.verified != true
                ? [Action(.acceptUnverified, "Accept unverified")] : [Action(.clear, "Clear", style: .ghost)]
        default: return []
        }
    }

    // MARK: - Putting off

    public struct SnoozeChoice: Sendable, Equatable {
        public var title: String
        public var until: Date
        /// The small words after it: the window's own label.
        public var small: String?

        public init(title: String, until: Date, small: String? = nil) {
            self.title = title
            self.until = until
            self.small = small
        }
    }

    /// The choices for an item that should not be done in a window: first the moment
    /// the window ends, said in the person's own zone. The same on the Mac and on the
    /// phone.
    public static func snoozes(now: Date, window: ItemWindow?, calendar: Calendar = .current) -> [SnoozeChoice] {
        let usual = snoozes(now: now, calendar: calendar)
        guard let window, let end = window.nextEnd(after: now, calendar: calendar) else { return usual }
        let words = ItemWords(now: now, calendar: calendar)
        let hour = calendar.component(.hour, from: end)
        let tomorrow = calendar.date(byAdding: .day, value: 1, to: now).map { calendar.isDate(end, inSameDayAs: $0) } ?? false
        let day = calendar.isDate(end, inSameDayAs: now) ? (hour >= 18 ? "Tonight" : "Today") : tomorrow ? "Tomorrow" : ""
        let title = day.isEmpty ? words.when(end) : day + " " + words.clock(end)
        // The same moment is offered once.
        return [SnoozeChoice(title: title, until: end, small: window.label ?? "after \(window.from)–\(window.to)")]
            + usual.filter { abs($0.until.timeIntervalSince(end)) >= 60 }
    }

    /// The mock's choices: in three hours, tomorrow and the next Monday at 9.
    public static func snoozes(now: Date, calendar: Calendar = .current) -> [SnoozeChoice] {
        func nine(_ day: Date) -> Date { calendar.date(bySettingHour: 9, minute: 0, second: 0, of: day) ?? day }
        let tomorrow = nine(calendar.date(byAdding: .day, value: 1, to: now) ?? now)
        let monday = calendar.nextDate(after: now, matching: DateComponents(hour: 9, minute: 0, weekday: 2), matchingPolicy: .nextTime) ?? tomorrow
        return [SnoozeChoice(title: "In 3 hours", until: now.addingTimeInterval(3 * 3600)),
                SnoozeChoice(title: "Tomorrow 09:00", until: tomorrow),
                SnoozeChoice(title: "Monday 09:00", until: monday)]
    }

    /// A chosen day's nine in the morning, never in the past.
    public static func snooze(day: Date, now: Date, calendar: Calendar = .current) -> Date {
        let nine = calendar.date(bySettingHour: 9, minute: 0, second: 0, of: day) ?? day
        return max(nine, now.addingTimeInterval(60))
    }
}

/// The page's sentences, and the rows': the mock's own words.
public struct ItemWords: Sendable {
    public let now: Date
    public let calendar: Calendar

    public init(now: Date, calendar: Calendar = .current) {
        self.now = now
        self.calendar = calendar
    }

    private func format(_ date: Date, _ pattern: String) -> String {
        let f = DateFormatter()
        f.locale = Locale(identifier: "en_US_POSIX")
        f.calendar = calendar
        f.timeZone = calendar.timeZone
        f.dateFormat = pattern
        return f.string(from: date)
    }

    public func clock(_ date: Date) -> String { format(date, "HH:mm") }

    /// The time alone today, the day with it on another day.
    public func when(_ date: Date) -> String {
        if calendar.isDate(date, inSameDayAs: now) { return clock(date) }
        let days = abs(date.timeIntervalSince(now)) / 86400
        return format(date, days < 6 ? "EEE HH:mm" : "d MMM HH:mm")
    }

    /// «40 min», «5 h», «3 days».
    public func span(_ seconds: TimeInterval) -> String {
        let minutes = max(0, seconds) / 60
        if minutes < 60 { return "\(max(1, Int(minutes.rounded()))) min" }
        if minutes < 1440 { return "\(Int((minutes / 60).rounded())) h" }
        let days = Int((minutes / 1440).rounded())
        return "\(days)\(days == 1 ? " day" : " days")"
    }

    public func age(_ date: Date) -> String { now.timeIntervalSince(date) < 60 ? "now" : span(now.timeIntervalSince(date)) }

    /// Down for more than a day: it says how long, and does not fade.
    public func isChronic(_ row: RegistroInboxJSON.RowPayload) -> Bool {
        row.section == "broken" && now.timeIntervalSince(row.facts?.openedAt ?? row.time) > 86400
    }

    private func brokenFor(_ row: RegistroInboxJSON.RowPayload) -> String { span(now.timeIntervalSince(row.facts?.openedAt ?? row.time)) }

    // MARK: the list

    /// The right of a row, and its tone.
    public func right(_ row: RegistroInboxJSON.RowPayload) -> (text: String, tone: String) {
        switch (row.section, row.phase) {
        case ("broken", "cant_tell"?): return ("no check since \(when(row.facts?.check?.last ?? row.time))", "bad")
        case ("broken", "back"?): return ("back \(when(row.facts?.check?.last ?? row.time))", "good")
        case ("broken", _):
            if let deadline = row.deadline { return ("by \(when(deadline))", "due") }
            return (isChronic(row) ? brokenFor(row) : "since \(when(row.time))", "bad")
        case ("needsYou", _):
            if row.facts?.delivery?.kind == .stuck { return ("not delivered", "bad") }
            if row.facts?.outcome == DeadlineOutcome.toCheck.rawValue { return ("to check", "due") }
            if let deadline = row.deadline { return ("by \(when(deadline))", deadline.timeIntervalSince(now) < 7200 ? "due" : "") }
            return (age(row.facts?.openedAt ?? row.time), "")
        case ("history", _): return (when(row.time), "")
        default: return (age(row.facts?.openedAt ?? row.time), "")
        }
    }

    /// The second line of a row.
    public func under(_ row: RegistroInboxJSON.RowPayload) -> String {
        if row.section == "history" { return "\(row.project) · \(closed(row))" }
        if row.section == "broken", row.phase == "back", let check = row.facts?.check {
            return "\(row.project) · watching: \(check.good) of \(check.needed) checks ok"
        }
        if let given = row.facts?.givenTo { return "\(row.project) · given to \(given)" }
        if let gone = row.ownerGoneTo { return "\(row.project) · owner gone → \(gone)" }
        var parts = [row.project]
        if let name = row.facts?.ownerName, row.facts?.session != nil, name != row.project { parts.append(name) }
        if row.count > 1, row.section != "broken" || row.facts?.intermittent != true { parts.append("×\(row.count)") }
        return parts.joined(separator: " · ")
    }

    /// The line under the headline.
    public func beat(_ inbox: RegistroInboxJSON.Payload, sessions: Int?) -> String {
        guard let beat = inbox.heartbeat else { return "Can't check: no machine has looked yet" }
        if inbox.cantCheck { return "lampd has not answered since \(when(beat)): what you see may be old" }
        var out = "Checked \(when(beat))"
        if let sessions, sessions > 0 { out += " · \(sessions) session\(sessions == 1 ? "" : "s")" }
        if let checking = inbox.checking, checking > 0 { out += " · \(checking) being checked" }
        if let pending = inbox.pending, pending > 0 { out += " · \(pending) with its agent or manager first" }
        if inbox.stopped == true { out += " · Stopped by you" }
        return out
    }

    /// «1 decided · 2 shipped · 1 to try», for a folded project of FYI.
    public func summary(_ rows: [RegistroInboxJSON.RowPayload]) -> String {
        func count(_ kind: ItemKind) -> Int { rows.filter { $0.kind == kind.rawValue }.count }
        let parts = [(count(.decided), "decided"), (count(.delivered), "shipped"), (count(.readyToTry), "to try")]
        return parts.filter { $0.0 > 0 }.map { "\($0.0) \($0.1)" }.joined(separator: " · ")
    }

    // MARK: the page

    func kind(_ row: RegistroInboxJSON.RowPayload) -> (ItemPage.Tone, String) {
        switch row.section {
        case "broken":
            switch row.phase {
            case "back"?: return (.back, "Back · watching")
            case "cant_tell"?: return (.broken, "Can't tell · no check since \(when(row.facts?.check?.last ?? row.time))")
            default: return (.broken, isChronic(row) ? "Broken for \(brokenFor(row))" : "Broken")
            }
        case "needsYou":
            if row.facts?.delivery?.kind == .stuck { return (.broken, "Your answer did not arrive") }
            if row.facts?.outcome == DeadlineOutcome.toCheck.rawValue { return (.needs, "To check") }
            return (.needs, "Needs you")
        case "fyi":
            switch row.kind {
            case ItemKind.decided.rawValue?: return (.fyi, "Decided for you")
            case ItemKind.delivered.rawValue?: return (.fyi, row.verified == true ? "Shipped" : "Shipped, unverified")
            case ItemKind.readyToTry.rawValue?: return (.fyi, "Try it")
            default: return (.fyi, "FYI")
            }
        default: return (.fyi, "Closed")
        }
    }

    func notes(_ row: RegistroInboxJSON.RowPayload) -> [String] {
        guard row.section != "history" else { return [] }
        var out: [String] = []
        if row.section == "needsYou", row.count > 1 { out.append("Asked \(row.count) times.") }
        if let gone = row.ownerGoneTo { out.append("Owner gone: its agent is no longer running. This item goes to \(gone).") }
        if let note = row.directorNote { out.append("The manager: \(note)") } else if let up = row.facts?.passedUp { out.append(up) }
        if row.directorUnseen { out.append("The manager has not seen this: it is not answering.") }
        return out
    }

    /// «every minute», «every 5 minutes», «every 2 hours».
    func every(_ seconds: TimeInterval?) -> String? {
        guard let seconds, seconds > 0 else { return nil }
        let minutes = max(1, Int((seconds / 60).rounded()))
        if minutes == 1 { return "every minute" }
        if minutes < 60 { return "every \(minutes) minutes" }
        if minutes < 1440 { let h = Int((seconds / 3600).rounded()); return h == 1 ? "every hour" : "every \(h) hours" }
        let days = Int((seconds / 86400).rounded())
        return days == 1 ? "every day" : "every \(days) days"
    }

    func blocks(_ row: RegistroInboxJSON.RowPayload, hand: Bool) -> [ItemPage.Block] {
        var out: [ItemPage.Block] = []
        let facts = row.facts
        switch row.section {
        case "broken":
            out.append(live(row, hand: hand))
            if let act = facts?.act {
                out.append(.init(heading: "If you do nothing", body: .act(act, deadline: row.deadline)))
            } else if let words = facts?.ifNothing {
                out.append(.init(heading: "If you do nothing", body: .boxed(words, strong: nil)))
            }
        case "needsYou":
            if facts?.delivery?.kind != .stuck { out += nothing(row) }
        default:
            if row.kind == ItemKind.delivered.rawValue {
                out.append(.init(heading: "Proof", body: .boxed(row.verified == true ? "Checked live, not on the agent's word."
                    : "Not verified yet: no check has seen it live. It stays \"unverified\" until one does; Clear all leaves it here.", strong: nil)))
            }
            if let words = facts?.ifNothing { out.append(.init(heading: "If you do nothing", body: .boxed(words, strong: nil))) }
        }
        if let why = facts?.why { out.append(.init(heading: "Why you", body: .words(why))) }
        if let proposal = facts?.proposal { out.append(.init(heading: "Proposed role", body: .proposal(proposal, account: row.account))) }
        if let step = facts?.step { out.append(.init(heading: "Step", body: .command(step))) }
        return out
    }

    private func live(_ row: RegistroInboxJSON.RowPayload, hand: Bool) -> ItemPage.Block {
        let check = row.facts?.check
        let last: String
        if row.phase == "cant_tell" {
            last = check?.last.map { when($0) + (check?.ok == nil && check?.every == nil ? " · the check fails" : " · missed its round") } ?? "never"
        } else {
            last = check?.last.map { when($0) + (check?.ok == true ? " · passed" : check?.ok == false ? " · failed" : " · could not run") } ?? "none yet"
        }
        let next = every(check?.every) ?? (check?.command != nil ? "when you say you did it" : "when its agent says it is back")
        let chronic = isChronic(row) ? " Broken for \(brokenFor(row)): it does not fade with age." : ""
        switch row.phase {
        case "back"?:
            return .init(heading: "Watching", body: .live(last: last, next: next, note:
                "Moves to History after \(check?.needed ?? ProbeTrack.watchRuns) good checks (\(check?.good ?? 0) so far). If it fails again, it is Broken again.", good: true))
        case "cant_tell"?:
            return .init(heading: "Can't tell", body: .live(last: last, next: next, note:
                "Nobody can say if it is still broken: the check itself is not running. It stays here, and does not fade, until a check runs.", good: false))
        default:
            let note = hand ? (check?.every != nil || check?.command != nil ? ItemPage.leaves
                                : "No check watches it: it leaves this list on your word.")
                : ItemPage.isInHand(row.facts) ? ItemPage.nothing : ItemPage.leaves
            return .init(heading: "Live state", body: .live(last: last, next: next, note: note + chronic, good: false))
        }
    }

    private func nothing(_ row: RegistroInboxJSON.RowPayload) -> [ItemPage.Block] {
        let facts = row.facts
        let heading = "If you do nothing"
        let own = facts?.ifNothing.map { " " + $0 } ?? ""
        func block(_ text: String, strong: String? = nil) -> ItemPage.Block { .init(heading: heading, body: .boxed(text, strong: strong)) }
        if facts?.outcome == DeadlineOutcome.toCheck.rawValue {
            return [block("Nothing ran: a check before the act did not hold, or it was cut short.", strong: "To check · ")]
        }
        guard let act = facts?.act else {
            let goes = facts?.expires.map { " On \(when($0)) it goes to \"Not now\" by itself." } ?? ""
            // Only what is known: the agent's own words, the deadline, the week of
            // a proposal. What nobody said is not filled in.
            let at = row.deadline.map { "No act runs at \(when($0))." } ?? ""
            let text = (at + own + goes).trimmed
            return text.isEmpty ? [] : [block(text)]
        }
        let box = ItemPage.Block(heading: nil, body: .act(act, deadline: act.due ?? row.deadline))
        if facts?.outcome == DeadlineOutcome.held.rawValue {
            let why = act.kind == ActClass.reversible.label ? "this project does not run its proposals by itself" : "the act is \(act.kind) by rule"
            return [block("Nothing ran: \(why)." + own), box]
        }
        let at = (act.due ?? row.deadline).map { " at \(when($0))" } ?? ""
        if act.runs { return [block("The act below runs\(at), after its checks." + own), box] }
        let why = act.kind != ActClass.reversible.label ? "the act is \(act.kind) by rule"
            : facts?.messageAt != nil ? "it has been talked about since"
            : act.preconditions.isEmpty ? "the act has nothing to check it by" : "this project does not run its proposals by itself"
        return [block("The act below does not run\(at): \(why)." + own), box]
    }

    func status(_ row: RegistroInboxJSON.RowPayload) -> String? {
        guard let facts = row.facts else { return nil }
        if let delivery = facts.delivery, delivery.kind == .stuck { return delivery.why }
        if let to = facts.givenTo {
            guard let note = facts.givenNote else {
                return "Given to \(to): its conversation has it." + (row.section == "broken" ? " It stays here until its check passes." : "")
            }
            return "Given to \(to): \(note)"
        }
        guard let check = facts.check else { return nil }
        if let asked = check.asked {
            if check.command != nil { return "Checking…" }
            let due = check.every.map { every in max(check.last ?? asked, asked.addingTimeInterval(-every)).addingTimeInterval(every) }
            return "You said you did it at \(when(asked)). Its own check says it" + (due.map { ", by \(when($0))." } ?? ".")
        }
        if check.notYet { return "Not yet: the check still fails." }
        // What a press would run is shown before it is pressed.
        return check.note ?? check.command.map { "«I did it» runs its check: \($0)" }
    }

    /// The device as a person calls it.
    public static func device(_ name: String) -> String {
        switch name {
        case "mac": return "Mac"
        case "phone": return "iPhone"
        case "you", "lampd item": return "the command line"
        default: return name.hasPrefix(ItemActor.agentPrefix) ? String(name.dropFirst(ItemActor.agentPrefix.count)) : name
        }
    }

    /// «by Mac», «by marketing», «from the command line»: who closed it.
    static func who(_ by: String) -> String {
        if case .commandLine = ItemActor(by) { return "from the command line" }
        return by.isEmpty ? "" : "by \(device(by))"
    }

    /// What made it done: a check's answer and a word are never said alike.
    private func settled(_ row: RegistroInboxJSON.RowPayload) -> String {
        guard let settled = row.facts?.settled else { return "" }
        switch settled.by {
        case "check": return " · done, the check confirms it"
        case "agent": return " · done, says \(settled.name ?? "its agent")"
        case "person": return row.facts?.onWord == true ? " · done, on your word" : ""
        default: return ""
        }
    }

    /// Whether the answer arrived, for the history; nothing from an older `lampd`.
    private func arrived(_ row: RegistroInboxJSON.RowPayload) -> String {
        guard let delivery = row.facts?.delivery else { return "" }
        switch delivery.kind {
        case .delivered?:
            return " · delivered" + (delivery.to.map { " to \($0)" } ?? "") + (delivery.at.map { " at \(when($0))" } ?? "")
        case .waiting?, .stuck?: return " · not delivered"
        case nil: return ""
        }
    }

    /// How it left, in the mock's words.
    public func closed(_ row: RegistroInboxJSON.RowPayload) -> String {
        let at = " at \(when(row.time))"
        let from = row.facts?.closedBy.map { " from \(Self.device($0))" } ?? ""
        // «By you» only for a device of the person's.
        let by = row.facts?.closedBy.flatMap { ItemActor($0).by }.map { " " + $0 } ?? ""
        switch row.closeReason.flatMap(CloseReason.init(rawValue:)) {
        case .answered?: return (row.facts?.answer.map { "answered \"\($0)\"\(at)\(from)" } ?? "answered\(at)") + arrived(row) + settled(row)
        case .done?: return row.facts?.onWord == true ? "done\(at), on your word: nothing checks it" : "done\(at)\(from)"
        case .verified?: return "done, verified\(at) by the check"
        case .recovered?: return "back\(at): the check passed"
        case .given?: return "given to \(row.facts?.givenTo ?? "an agent")\(at)" + settled(row)
        case .undone?: return "undone\(by)\(at)" + arrived(row) + settled(row)
        case .archived?: return "cleared\(by)\(at)"
        case .acceptedUnverified?: return "accepted unverified\(by)\(at): no check has seen it live"
        // The person's no (an ask-first action declined, a decision put off); a rule's is the week that passed.
        case .notNow?: return by.isEmpty ? "not now: a week without an answer" : "declined\(by)\(at)"
        case .superseded?: return "withdrawn by the agent\(at)"
        case .resolved?: return "settled\(at), says \(row.facts?.settled?.name ?? "its agent")"
        case .expiredExecuted?: return "no answer\(at): the frozen act ran"
        case .expiredHeld?: return "no answer\(at): nothing ran"
        case .taskClosed?: return "closed with its task"
        case .lapsed?: return "expired\(at): nobody chose, and nothing happened"
        case .withdrawn?: return "withdrawn\(by)\(at)" + (withdrawnWhy(row).map { ": \"\($0)\"" } ?? "")
        case .staleTarget?: return "what it was about changed before it was answered"
        case .seenInConversation?: return "a message came into its conversation after it\(at)"
        case nil: return "closed\(at)" + (row.closeReason.map { ": \($0.replacingOccurrences(of: "_", with: " "))" } ?? "")
        }
    }

    /// What the person said as they withdrew it.
    private func withdrawnWhy(_ row: RegistroInboxJSON.RowPayload) -> String? {
        row.facts?.thread?.last { $0.message.what == ItemMessage.withdrawn }?.message.text.trimmed.nilIfEmpty
    }

    func provenance(_ row: RegistroInboxJSON.RowPayload) -> [String] {
        var out: [String] = []
        if let facts = row.facts {
            out.append(facts.ownerName)
            out.append("owner \(facts.owner)")
        }
        switch row.via {
        case "net"?, "block"?: out.append("caught in the text")
        case "lampd"?: out.append("a rule of lampd")
        case "lampd item"?, "ask_person"?, "report"?, "cli"?: out.append("declared by the agent")
        case "split"?: out.append("split by you")
        case let via?: out.append("from \(via)")
        case nil: break
        }
        let age = age(row.facts?.openedAt ?? row.time)
        out.append(age == "now" ? "just now" : age + " ago")
        if row.count > 1 { out.append("\(row.count)×") }
        return out
    }
}
