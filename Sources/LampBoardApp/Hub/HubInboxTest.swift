import AppKit
import Foundation
import LampBoardCore

/// The Inbox as the tests read it and use it (fake home only).
@MainActor
extension HubInboxFeed {

    /// What it shows.
    var report: [String: Any] {
        func shown(_ button: ItemButton) -> String { button.title + (button.enabled ? "" : " (off)") }
        var out: [String: Any] = [
            "chosen": chosen ?? NSNull(), "view": looking.view.rawValue, "only": looking.desk.project ?? NSNull(), "opened": opened?.rawValue ?? NSNull(),
            "list": list.listed.map(\.id), "lead": list.lead, "empty": list.empty ?? NSNull(), "column": list.column.text,
            "badge": NSApp?.dockTile.badgeLabel ?? NSNull(),
            "tabs": list.tabs.map { "\($0.title) \($0.count)" + ($0.tone == .bad ? " red" : "") },
            "sections": list.sections.map { "\($0.title)" + ($0.note.isEmpty ? "" : " · \($0.note)") + " · \($0.rows.count)" + ($0.open ? "" : " folded") },
            "rows": list.listed.map { row -> String in
                let line = list.line(row, fresh: isFresh(row))
                return [row.title, line.said, line.under, line.right].compactMap { $0 }.joined(separator: " | ")
            },
            "tombs": list.sections.flatMap(\.rows).compactMap { row in hides.tomb(row.id).map { "\(row.id) \($0)" } },
            "hides": hides.all.map { "\($0.key) \($0.value.act.rawValue) sent \($0.value.sent.map { "\($0)" } ?? "-") heard \($0.value.heard.map { "\($0)" } ?? "-")" }.sorted(),
            "refusedHide": hides.refused.map { "\($0.key) \($0.value)" }.sorted(),
            "filterChips": looking.desk.chips(looking.view).map(\.title), "looking": picking, "place": looking.place.rawValue,
            "receipts": list.receipts.map { $0.text + " | " + $0.small }, "hasMore": list.hasMore, "bulk": bulk?.text ?? NSNull(),
            "stale": stalePlan.title, "silent": silent, "new": list.listed.filter { list.line($0).new }.map(\.id),
            "sent": said ?? NSNull(), "notice": notice ?? NSNull(), "copied": copied ?? NSNull(), "went": went, "writing": writing,
            "pressed": pressed.map { action in
                let text = [action.option, action.text, action.to, action.step.map { "\($0)" }, action.on.map { "\($0)" },
                            action.files.map { "\($0.count) files" }, action.version.map { "v\($0)" }].compactMap { $0 }
                return "\(action.verb.rawValue) \(action.item)" + text.map { " " + $0 }.joined()
            },
            "machine": Self.sent,
            "asked": HubInboxTestMachine.shared.asked.map { "\($0.view ?? "done") \($0.by ?? "all") \($0.query ?? "")" },
            "uploads": HubInboxTestMachine.shared.uploads.count, "pictures": files.shown.count,
            "made": madeReport, "lines": HubInboxTestMachine.shared.lines, "seen": HubInboxTestMachine.shared.seen,
            "arrived": list.arrived, "connecting": connecting, "beat": beatLine.text.map { $0 as Any } ?? NSNull(), "columnLine": HubInboxText.columnLine(self).text,
        ]
        guard let item else { return out }
        let goes = item.goes
        out["kind"] = item.kind.text
        out["chips"] = item.chips
        out["title"] = item.title
        out["say"] = item.say
        out["sayMarkdown"] = InboxItem.isMarkdown(card?.say ?? item.say)
        out["itemPictures"] = (item.row.facts?.pictures ?? []).map { $0.name + (files.shown[$0.id] == nil ? " (not yet here)" : " (drawn)") }
        out["leave"] = item.leave ?? NSNull()
        out["who"] = [item.who.name, item.who.sub]
        out["conversation"] = item.conversation?.title ?? NSNull()
        out["boxes"] = item.boxes.map { box in
            [box.title, box.aside, box.text, box.buttons.map(shown).joined(separator: ", "),
             box.rail.map { ($0.tone == .on ? "+" : $0.tone == .no ? "!" : "") + $0.text + ($0.now ? "…" : "") }.joined(separator: " > ")]
                .compactMap { $0 }.filter { !$0.isEmpty }.joined(separator: " | ")
        }
        out["close"] = InboxClose(item).entries.map { entry -> String in
            if case .noWithdraw(let why) = entry { return entry.title + " (off): " + why }
            return entry.title
        }.filter { !$0.isEmpty }
        out["why"] = InboxClose.why(item.row) ?? NSNull()
        out["mayAnswer"] = InboxClose.mayAnswer(item.row) ?? NSNull()
        out["holding"] = list.holding(item.row).map { ["\($0.count)"] + $0.waits } ?? []
        out["comesWith"] = InboxList.comesLines(item.row).map { $0.title + " | " + $0.detail }
        out["machineSaid"] = InboxList.machineSaid(item.row)
        out["when"] = InboxWhen(item.row).chosen
        out["whenSaid"] = InboxWhen(item.row).said ?? NSNull()
        out["prior"] = item.prior?.text ?? NSNull()
        out["options"] = item.options.map { ($0.key ?? "-") + " " + $0.button.title + ($0.proposed ? " *" : "") + ($0.onlyYou ? " (Touch ID)" : "") }
        out["comes"] = item.comes.map { comes in [comes.title + " · " + comes.hint] + comes.rows.map { $0.text + " | " + $0.small } } ?? []
        out["steps"] = item.steps.map { ($0.done ?? "-") + " " + $0.text + ($0.command.map { " $ " + $0 } ?? "") }
        out["slots"] = item.slots.map { ($0.file == nil ? "-" : "+") + " " + $0.text }
        out["actions"] = item.actions.map(shown)
        out["products"] = item.products.map { "\($0.label) \($0.title) | \($0.status)" + ($0.by.map { " | by " + $0 } ?? "") + ($0.link.map { " | " + $0.absoluteString } ?? "") }
        out["productsOpen"] = productsOpen
        out["previews"] = previews.report
        out["more"] = item.more.map(\.title)
        out["give"] = item.give.map(\.name)
        out["snoozes"] = item.snoozes().map { $0.title + ($0.small.map { " · " + $0 } ?? "") }
        out["related"] = item.visits.map { $0.says + " " + $0.button.title }
        out["joinable"] = item.joinable.map(\.id)
        switch item.check {
        case .line(let text)?: out["check"] = text
        case .notYet(let text)?: out["check"] = "Not yet | " + text
        case nil: out["check"] = NSNull()
        }
        out["thread"] = item.thread.map { m in
            ([m.by == .you ? "you" : m.by == .agent ? m.name : "·", m.text, m.by == .you ? m.state : ""] + m.buttons.map { "[\($0.title)]" })
                .filter { !$0.isEmpty }.joined(separator: " | ")
        }
        out["goes"] = goes.text + (goes.button.map { " [\($0.title)]" } ?? "")
        out["goesTone"] = goes.tone.rawValue
        out["hint"] = item.hint
        out["draft"] = text(item.row.id)
        out["attached"] = drafts.files[item.row.id]?.count ?? 0
        if let card { out["card"] = cardReport(item, card) }
        if HubMeasure.on { out["frames"] = HubMeasure.report }
        out["details"] = (item.details + (card?.details ?? [])).map { "\($0.name): \($0.text)" }
        return out
    }

    private static var sent: Any {
        guard let data = try? wire.encode(HubInboxTestMachine.shared.actions), let list = try? JSONSerialization.jsonObject(with: data) else { return NSNull() }
        return list
    }

    private static let wire: JSONEncoder = {
        let encoder = JSONEncoder()
        encoder.dateEncodingStrategy = .iso8601
        return encoder
    }()

    /// Every button the item shown offers, wherever it is drawn.
    private var buttons: [ItemButton] {
        guard let item else { return [] }
        var out = item.boxes.flatMap(\.buttons) + item.options.map(\.button) + item.links + item.steps.compactMap(\.link) + item.actions
        out += [item.prior?.button, item.conversation, item.goes.button].compactMap { $0 } + item.related + item.thread.flatMap(\.buttons)
        for step in item.steps where step.tickable { out.append(ItemButton(.tick(step.index, step.done != "you"), "")) }
        for step in item.steps where step.command != nil { out.append(ItemButton(.copy(step.index), "")) }
        // The menu to close: its lines are the same presses.
        for entry in InboxClose(item).entries {
            switch entry {
            case .snooze: out.append(ItemButton(.popSnooze, entry.title))
            case .give: out.append(ItemButton(.popGive, entry.title))
            case .more(let button): out += [button, ItemButton(.popMore, "More")]
            default: break
            }
        }
        switch opened {
        case .give?: out += item.give.map { ItemButton(.give($0.id), $0.name) }
        case .more?: out += item.more
        case .join?: out += item.joinable.map { ItemButton(.join($0.id), $0.title) }
        case .snooze?: out += item.snoozes().map { ItemButton(.snooze($0.until), $0.title) }
        case nil: break
        }
        return out
    }

    /// A test's press, as a click on the same thing: `{"choose": id}`, `{"press": id}`,
    /// `{"view": "todo"}`, `{"only": project}`, `{"key": k}`, `{"write": words}`,
    /// `{"send": true}`, `{"search": words}`, `{"by": who}`, `{"fold": true}`,
    /// `{"attach": [paths], "slot": n}`, `{"details": true}`; and what its machine does:
    /// `{"payload": {…}}`, `{"offline": true}`, `{"connecting": true}`, `{"refuse": {…}}`; and `{"pointer": true}`, `{"letIn": true}`.
    func applyTest(_ wish: [String: Any]) -> Bool {
        let machine = HubInboxTestMachine.shared
        if let look = wish["made"] as? [String: Any] { madeTest(look) }
        if let name = wish["listPicture"] as? String { return HubListTest.picture(name) }
        if let pages = wish["pages"], !HubListTest.pages(pages) { return false }
        if let payload = wish["payload"] {
            guard let decoded = HubInboxTestMachine.decode(RegistroInboxJSON.Payload.self, payload) else { return false }
            machine.payload.value = decoded
        }
        if let reading = wish["reading"] as? Bool {
            machine.isReading = reading
            if reading { machine.payload.value = nil }
            objectWillChange.send()
        }
        if let offline = wish["offline"] as? Bool { machine.isOnline = !offline; refresh() }
        if let connecting = wish["connecting"] as? Bool { machine.isConnecting = connecting; refresh(); objectWillChange.send() }
        // The pointer over the list, or gone from it; «N new» pressed (item 54).
        if let on = wish["pointer"] as? Bool { pointer(onList: on) }
        if wish["letIn"] as? Bool == true { letIn() }
        if let real = wish["choosing"] as? Bool { machine.choosesForReal = real }
        if let why = wish["refusePictures"] as? String { machine.refusesPictures = why.isEmpty ? nil : why }
        if let refusal = wish["refuse"] as? [String: String], let item = refusal["item"], let why = refusal["why"] {
            machine.refusals.send((HubInboxTestMachine.host, ItemRefusal(item: item, why: why)))
        }
        if let view = (wish["view"] as? String).flatMap(ItemPlace.View.init(rawValue:)) { show(view) }
        // A link as macOS hands it to the app (A-U08): through the same door.
        if let link = (wish["link"] as? String).flatMap(URL.init(string:)) { HubInboxLinks.take([link]) }
        if let id = wish["choose"] as? String { choose(id) }
        if let id = wish["openItem"] as? String { open(id) }
        if let only = wish["only"] as? String { showOnly(only.isEmpty ? nil : only) }
        if let query = wish["search"] as? String { search(query) }
        if let by = wish["by"] as? String { searchBy(by) }
        if wish["fold"] as? Bool == true { unfold() }
        if wish["picking"] as? Bool == true { picking.toggle() }
        if let look = wish["look"] as? [String: String] {
            for (key, value) in look {
                self.look { desk in
                    switch key {
                    case "group": desk.grouping = InboxView.Grouping(rawValue: value) ?? .kind
                    case "order": desk.order = InboxView.Order(rawValue: value) ?? .due
                    case "project": desk.project = value.isEmpty ? nil : value
                    case "source": desk.source = AttentionSource(rawValue: value)
                    case "urgent": desk.urgent = value == "urgent"
                    case "agent": desk.agent = value.isEmpty ? nil : value
                    case "outcome": desk.outcome = DoneOutcome(rawValue: value)
                    case "queue": desk.queue = InboxView.Queue(rawValue: value)
                    case "without": desk = desk.without(value)
                    default: break
                    }
                }
            }
        }
        if wish["everything"] as? Bool == true { clearFilters() }
        if let place = (wish["place"] as? String).flatMap(InboxList.Place.init(rawValue:)) { show(place) }
        if let id = wish["group"] as? String { fold(id) }
        if wish["staleFold"] as? Bool == true { unfoldStale() }
        if wish["showMore"] as? Bool == true { showMore() }
        if let id = wish["archive"] as? String { hide(id, .archive) }
        if let id = wish["withdraw"] as? String { hide(id, .withdraw, text: wish["why"] as? String) }
        if let id = wish["undoHide"] as? String { undoHide(id) }
        if wish["withdrawStale"] as? Bool == true { withdrawStale() }
        if wish["undoStale"] as? Bool == true { undoStale() }
        if wish["closeMenu"] as? Bool == true { closing.toggle() }
        if wish["withdrawOpen"] as? Bool == true { withdrawing.toggle() }
        if wish["bulkOpen"] as? Bool == true { bulkOpen.toggle() }
        if let id = wish["receipt"] as? String { putReceipt(id) }
        if let when = wish["when"] as? String, let chosen { decide(by: when, chosen) }
        if let id = wish["unread"] as? String { markUnread(id) }
        if let open = wish["details"] as? Bool { detailsOpen = open }
        if let words = wish["write"] as? String, let chosen {
            objectWillChange.send()
            write(chosen, words)
        }
        if wish["send"] as? Bool == true { sendWords() }
        if let paths = wish["attach"] as? [String], let chosen {
            attach(paths.compactMap { try? Data(contentsOf: URL(fileURLWithPath: $0)) }, to: chosen, slot: wish["slot"] as? Int)
        }
        if let act = wish["act"] as? String {
            switch act {
            case "restore": press(ItemButton(.restore, ""))
            case "keep": press(ItemButton(.keep, ""))
            default: return false
            }
        }
        if let id = wish["press"] as? String {
            guard let button = buttons.first(where: { $0.id == id }), button.enabled else { return false }
            press(button)
        }
        // D420: the person's word on tidying, and a proposal's cards, as their buttons do.
        if let mode = (wish["tidyMode"] as? String).flatMap(InboxTidy.Mode.init(rawValue:)), let said = tidyPolicy {
            setTidy(InboxTidy.Policy(mode: mode, allowed: (wish["tidyAllow"] as? [String]) ?? said.policy.allowed), host: said.host)
        }
        if !tidyTest(wish) { return false }
        if let id = wish["card"] as? String {
            guard let act = CardAct(id: id), press(card: act) else { return false }
        }
        if let pick = wish["bundlePick"] as? [String: String], let id = pick["item"], let option = pick["option"] { self.pick(option, of: id) }
        if wish["bundleSend"] as? Bool == true, !sendBundle() { return false }
        if let field = wish["cardField"] as? [String: String], let chosen, let at = field["id"].flatMap(CardField.init(id:)) {
            write(field["text"] ?? "", in: at, of: chosen)
        }
        if let item = wish["refuseCard"] as? [String: Any], let refusal = HubInboxTestMachine.decode(ItemRefusal.self, item) {
            machine.refusals.send((HubInboxTestMachine.host, refusal))
        }
        if let name = wish["picture"] as? String { return Self.picture(name) }
        if let on = wish["measure"] as? Bool {
            HubMeasure.on = on
            HubMeasure.frames = []
            // The page drawn again, so that each of its pieces says where it is.
            let kept = looking.chosen
            looking.chosen = nil
            DispatchQueue.main.async { [weak self] in self?.looking.chosen = kept }
        }
        if let key = wish["key"] as? String { return self.key(key) }
        return true
    }
}

/// «Made» as the tests read it and press it (A-W11).
@MainActor
extension HubInboxFeed {
    var madeReport: [String: Any] {
        let shown = made.shown(rows), stars = ProductGallery.stars(rows)
        return ["starred": made.starred, "agent": made.agent ?? NSNull(), "project": made.project ?? NSNull(), "pages": made.pages, "more": shown.next,
                "kind": made.kind ?? NSNull(), "search": made.search, "kinds": ProductGallery(rows).kinds,
                "agents": ProductGallery(rows).agents,
                "groups": shown.groups.map { group in
                    group.id + (stars[group.id] != nil ? " *" : "") + " | "
                        + group.products.map { $0.title + ($0.by.map { " by " + $0 } ?? "") + ($0.starredAt != nil ? " *" : "") }.joined(separator: ", ")
                }]
    }

    /// `{"starred": true}`, `{"agent": "qa"}`, `{"project": "shop"}`, `{"kind": "image"}`, `{"search": words}`,
    /// `{"more": true}`, `{"star": id, "off": true}`, `{"star": id, "product": productId}` (one card, m3).
    func madeTest(_ look: [String: Any]) {
        if let kind = look["kind"] as? String { made.kind = kind.isEmpty ? nil : kind; made.pages = 1 }
        if let words = look["search"] as? String { made.search = words; made.pages = 1 }
        if let starred = look["starred"] as? Bool { made.starred = starred; made.pages = 1 }
        if let agent = look["agent"] as? String { made.agent = agent.isEmpty ? nil : agent; made.pages = 1 }
        if let project = look["project"] as? String { made.project = project.isEmpty ? nil : project; made.pages = 1 }
        if look["more"] as? Bool == true { made.pages += 1 }
        if let id = look["star"] as? String { act(id, .star, option: look["product"] as? String, on: look["off"] as? Bool == true ? false : true) }
    }
}
