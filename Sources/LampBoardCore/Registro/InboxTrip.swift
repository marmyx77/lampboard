import Foundation

// Where the person's words are, and how an item ended: the boxes over an item.
// A stage is drawn as reached only with its date (docs/10, The trip).
extension InboxItem {

    /// Done's button, whichever way it ended.
    var nextButton: ItemButton { ItemButton(.next, "Next", style: .primary) }

    public var boxes: [InboxTripBox] {
        if let local = here.local, local.travels, local.stage != .sent || !machineMoved(local) { return [localBox(local)] }
        if view == .done || view == .expired { return [ending.map(endedBox) ?? doneBox] }
        var out: [InboxTripBox] = [reviewBox].compactMap { $0 }
        if row.group == .later {
            let back = row.backAt.map { "Back \(words.later($0))" } ?? "Put off"
            out.append(InboxTripBox(icon: .moon, title: back, buttons: new(.wake) ? [ItemButton(.wake, "Bring it back now")] : []))
        }
        if row.group == .check { out.append(checkBox) }
        if view == .waiting, row.group == .stuck { out.append(stuckBox) }
        else if view == .waiting, row.group == .agent, !isOvertaken { out.append(row.stand.folded == true ? noWordBox : travelBox) }
        return out
    }

    /// What did not arrive, when the page offers to say it in the conversation: the app puts it
    /// where the person pastes it there, and says so. Nil when nothing waits to be said again.
    public var sayThere: String? {
        guard boxes.contains(where: { $0.buttons.contains { $0.act == .conversation } }) else { return nil }
        return facts?.thread?.last { $0.message.by == "you" }?.message.text
    }

    /// A question the person's newer words overtook, or that they set aside: nobody has been told
    /// anything on it, and nobody is late (A-I17, A-I18).
    private var isOvertaken: Bool { row.stand.folded == true && facts?.trip == nil && facts?.request?.state == RequestState.pending.rawValue }

    /// The machine has said where the words are since they left.
    private func machineMoved(_ local: InboxLocal) -> Bool {
        guard let sent = facts?.trip?.at["sent"] else { return false }
        return sent >= local.say.pressed.addingTimeInterval(-1)
    }

    // MARK: - Said here

    private func localBox(_ local: InboxLocal) -> InboxTripBox {
        let to = local.say.to
        switch local.stage {
        case .held:
            return InboxTripBox(title: "Sending to \(to) in \(local.left(here.now)) s",
                                buttons: [ItemButton(.cancel, "Undo"), ItemButton(.sendNow, "Send now", style: .ghost), nextButton],
                                rail: [.init("Sent"), .init("Delivered"), .init("Picked up"), .init("Done")])
        case .uploading:
            return InboxTripBox(title: "Sending its pictures to \(to)", buttons: [nextButton],
                                rail: [.init("Sent", now: true), .init("Delivered"), .init("Picked up"), .init("Done")])
        case .sent where local.isLeaving:
            return InboxTripBox(title: "Sending to \(to)", buttons: [nextButton],
                                rail: [.init("Sent", now: true), .init("Delivered"), .init("Picked up"), .init("Done")])
        case .sent, .kept:
            let at = local.at ?? local.say.pressed
            // Over the same link, after the answer: its machine reads them in order.
            let answer = (local.say.kind == .option || local.say.kind == .prior) && here.can.contains("say")
                && InboxSay.verb(local.say.kind, on: row, can: here.can) == .answer
            return InboxTripBox(title: "On its way to \(to)", buttons: (answer ? [ItemButton(.change, "Change my answer")] : []) + [nextButton],
                                rail: [.init("Sent \(words.when(at))", .on), .init("Delivered", now: true), .init("Picked up"), .init("Done")])
        }
    }

    // MARK: - On its way

    private var trip: ItemTrip? { facts?.trip }

    /// Who the last words are with: the agent it was given to, when a gift is the last of them.
    private var with: String {
        if let given = facts?.givenTo, trip?.message == nil, facts?.answer == nil { return given }
        return trip?.to ?? name
    }

    /// The four, those with a date reached, the next one waited for. One passed over
    /// with no proof is not drawn.
    func rail(_ trip: ItemTrip?, waiting: Bool = true) -> [InboxTripBox.Stop] {
        let names = [("sent", "Sent"), ("delivered", "Delivered"), ("picked", "Picked up"), ("done", "Done")]
        let reached = names.lastIndex { trip?.at[$0.0] != nil } ?? -1
        return names.enumerated().compactMap { index, name in
            if let at = trip?.at[name.0] { return .init("\(name.1) \(words.when(at))", .on) }
            if index < reached { return nil }
            return .init(name.1, now: waiting && index == reached + 1)
        }
    }

    private var travelBox: InboxTripBox {
        guard let trip else {
            // Somebody is on it, and the person said nothing: nothing for them to do.
            let given = page.status.map { [$0] } ?? []
            let title = facts?.givenTo.map { "\($0) has it" } ?? "\(name) is on it"
            return InboxTripBox(title: title, buttons: [nextButton], text: (given + [row.section == "broken" && facts?.givenTo == nil ? ItemPage.nothing : ""])
                .filter { !$0.isEmpty }.joined(separator: " "))
        }
        let to = with
        let resting = facts?.route?.kind == .rest || facts?.route?.kind == .wake
        var title: String, buttons: [ItemButton] = []
        switch trip.kind {
        case .delivered?: title = "In \(to)'s conversation"
        case .picked?: title = "\(to) is working on it"
        default:
            title = resting ? "\(to) is not running: it waits for it" : "On its way to \(to)"
            if resting, canResume { buttons.append(ItemButton(.resume, "Start \(to)", style: .primary)) }
        }
        let first = buttons.isEmpty
        // A request's answer stands once it is written: taken back, its form would take no other.
        if new(.change), facts?.request == nil { buttons.append(ItemButton(.change, "Change my answer")) }
        buttons.append(ItemButton(.next, "Next", style: first ? .primary : .plain))
        return InboxTripBox(title: title, buttons: buttons, rail: rail(trip))
    }

    private var canResume: Bool { here.startable && facts?.session?.folder != nil }

    private var stuckBox: InboxTripBox {
        let why = trip?.why ?? facts?.delivery?.why ?? ""
        let since = facts?.delivery?.since ?? trip?.at["sent"] ?? row.time
        let message = facts?.thread?.last { $0.message.by == "you" }?.message.what == nil && facts?.answer == nil
        let what = message ? "message" : "answer"
        var buttons: [ItemButton] = []
        switch facts?.route?.kind {
        case .live? where new(.retry): buttons.append(ItemButton(.retry(nil), "Send to \(name)", style: .primary))
        case .rest? where canResume, .wake? where canResume: buttons.append(ItemButton(.resume, "Start \(name)", style: .primary))
        // Its project's folder is gone: none of its agents can be started there to take it (row 72).
        case _ where facts?.route?.gone == true: break
        default:
            // Nobody to send it to: one of its project's agents, when there is one.
            if new(.retry), let to = facts?.give?.first(where: \.live) ?? facts?.give?.first {
                buttons.append(ItemButton(.retry(to.id), "Send to \(to.name)", style: .primary))
            }
        }
        if conversation?.act == .conversation { buttons.append(ItemButton(.conversation, "Say it there")) }
        if has(.clear) { buttons.append(ItemButton(.putAway, "Put it away", style: .ghost)) }
        // Nobody to send it to: kept on its machine for whoever asked, not lost.
        let kept = facts?.route?.kind == ItemRoute.State.none
        let gone = facts?.route?.gone == true
        let title = gone ? "Your \(what) is kept: its project's folder is gone" : kept ? "Your \(what) is kept: nobody to send it to yet" : "Your \(what) did not arrive"
        return InboxTripBox(kept ? .plain : .bad, title: title, buttons: buttons, text: why,
                            rail: [.init((message ? "Said " : "Answered ") + words.when(since), .on), kept ? .init("Kept here", .on) : .init("Not delivered", .no),
                                   .init("Picked up"), .init("Done")])
    }

    private var noWordBox: InboxTripBox {
        let to = with
        var said: [String] = []
        if let picked = trip?.at["picked"] { said.append("Picked up \(words.when(picked))") }
        else if let delivered = trip?.at["delivered"] { said.append("Delivered \(words.when(delivered))") }
        if let nudged = trip?.at["nudged"] { said.append((said.isEmpty ? "Reminded " : "reminded ") + words.when(nudged)) }
        var buttons: [ItemButton] = []
        if new(.retry) { buttons.append(ItemButton(.retry(nil), "Ask again", style: .primary)) }
        if new(.close) { buttons.append(ItemButton(.close, "Close it, on my word")) }
        let head = said.isEmpty ? "" : said.joined(separator: ", ") + ". "
        return InboxTripBox(title: "No word back from \(to)", buttons: buttons, text: head + "Nobody said it is done, so it is not called done.",
                            rail: rail(trip, waiting: false))
    }

    // MARK: - Waiting for a check, and done

    private var checkBox: InboxTripBox {
        var buttons: [ItemButton] = []
        if let link = facts?.link.flatMap(Self.link) { buttons.append(link) }
        if has(.acceptUnverified) { buttons.append(ItemButton(.accept, "Accept unverified")) }
        return InboxTripBox(title: "Waiting for a check", buttons: buttons, text: "It moves to Done when a check sees it work.")
    }

    private var doneBox: InboxTripBox {
        let at = words.when(InboxList.doneAt(row))
        let told = row.group == .told
        var title = "Done at \(at)", aside: String?, text = facts?.result ?? words.closed(row)
        if told {
            switch row.kind {
            case ItemKind.delivered.rawValue?: title = (row.verified == true ? "Shipped at " : "Accepted unverified at ") + at
            case ItemKind.readyToTry.rawValue?: title = "Ready to try at \(at)"
            default: title = "Decided for you at \(at)"
            }
            if facts?.result == nil { text = row.kind == ItemKind.delivered.rawValue && row.verified == true ? "Checked live, not on the agent's word." : told && row.section == "fyi" ? "" : text }
        } else if let settled = facts?.settled {
            switch settled.by {
            case "check": text += (text.isEmpty || text.hasSuffix(".") ? " " : ". ") + "Checked, not on anyone's word."
            case "agent": aside = "says \(settled.name ?? "its agent")"
            case "person": aside = "on your word"
            default: break
            }
        }
        var buttons: [ItemButton] = []
        if told, let link = facts?.link.flatMap(Self.link) { buttons.append(link) }
        // A decision of the agents' is undone; the rest is opened again.
        if has(.undo) { buttons.append(ItemButton(.undo, row.kind == ItemKind.decided.rawValue && facts?.fromYou == nil ? "Undo" : "Reopen")) }
        else if new(.reopen) { buttons.append(ItemButton(.reopen, "Reopen")) }
        if has(.clear) { buttons.append(ItemButton(.clear, "Clear", style: .ghost)) }
        buttons.append(nextButton)
        return InboxTripBox(.good, icon: .check, title: title, aside: aside, buttons: buttons, text: text.trimmed.isEmpty ? nil : text.trimmed)
    }

    /// It closed without the answer it asked for: not drawn as done.
    private func endedBox(_ ending: RequestEnding) -> InboxTripBox {
        var buttons: [ItemButton] = []
        if let other = ending.shows { buttons.append(ItemButton(.show(sibling(other)), "Open the new question")) }
        if new(.reopen), ending.reopens { buttons.append(ItemButton(.reopen, "Reopen")) }
        if has(.clear) { buttons.append(ItemButton(.clear, "Clear", style: .ghost)) }
        buttons.append(nextButton)
        return InboxTripBox(icon: .box, title: ending.word, buttons: buttons, text: ending.text)
    }

    /// Another item of the same machine, by its own id.
    private func sibling(_ id: String) -> String {
        row.id.firstIndex(of: "/").map { row.id[...$0] + id } ?? id
    }

    // MARK: - Details

    public struct Detail: Sendable, Equatable {
        public var name: String
        public var text: String
        public var code: Bool
        public init(_ name: String, _ text: String, code: Bool = false) {
            self.name = name
            self.text = text
            self.code = code
        }
    }

    /// What the page leaves out of the way: why it is the person's, as it was filed,
    /// its check, its timeline.
    public var details: [Detail] {
        var out = [Detail("Why you", facts?.why ?? "—")]
        out.append(Detail("As filed", facts?.filed ?? row.title))
        out.append(Detail("Filed by", filedBy))
        out.append(Detail("Check", checkWords, code: true))
        out.append(Detail("Item", "\(row.project)/\(row.id.split(separator: "/").last.map(String.init) ?? row.id)", code: true))
        if let account = row.otherAccount { out.append(Detail("Account", account)) }
        if let facts, facts.owner != facts.ownerName, facts.owner != row.project { out.append(Detail("Owner", facts.owner)) }
        for block in page.blocks {
            if case .live(let last, let next, let note, _) = block.body {
                out.append(Detail("Last check", last))
                out.append(Detail("Next", next))
                out.append(Detail(block.heading ?? "State", note))
            }
        }
        if let status = page.status, view != .waiting, facts?.givenTo != nil { out.append(Detail("Given", status)) }
        if let signals = facts?.signals, !signals.isEmpty {
            out.append(Detail("Signals", signals.map { $0.title + ($0.count > 1 ? " ×\($0.count)" : "") + ", \(words.when($0.last))" }.joined(separator: "\n")))
        }
        if let closed = page.closed { out.append(Detail("Closed", closed)) }
        if let by = facts?.watchedBy { out.append(Detail("Watchdog", by + (facts?.watchWords.map { " · " + $0 } ?? ""))) }
        if let lacks = facts?.format, !lacks.isEmpty { out.append(Detail("Format", lacks.joined(separator: "; "))) }
        if let lines = facts?.timeline, lines.count > 1 {
            out.append(Detail("Timeline", lines.map { "\(words.when($0.at)) · \($0.text)" + ($0.until.map { " \(words.when($0))" } ?? "") }.joined(separator: "\n")))
        }
        return out
    }

    private var filedBy: String {
        // The provenance's own words: who, then how it came.
        let via = words.provenance(row).filter { $0 != facts?.ownerName && !$0.hasPrefix("owner ") && !$0.hasSuffix(" ago") && $0 != "just now" && !$0.hasSuffix("×") }
        return via.joined(separator: ", ").isEmpty ? "—" : via.joined(separator: ", ")
    }

    private var checkWords: String {
        if let command = facts?.check?.command { return command }
        return words.every(facts?.check?.every) ?? facts?.closesWhen ?? "—"
    }
}
