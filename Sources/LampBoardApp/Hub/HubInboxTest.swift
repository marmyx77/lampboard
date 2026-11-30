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
            "chosen": chosen ?? NSNull(), "view": looking.view.rawValue, "only": looking.project ?? NSNull(), "opened": opened?.rawValue ?? NSNull(),
            "list": list.listed.map(\.id), "lead": list.lead, "empty": list.empty ?? NSNull(), "column": list.column.text,
            "badge": NSApp?.dockTile.badgeLabel ?? NSNull(),
            "tabs": list.tabs.map { "\($0.title) \($0.count)" + ($0.tone == .bad ? " red" : "") },
            "sections": list.sections.map { "\($0.title)" + ($0.note.isEmpty ? "" : " · \($0.note)") + " · \($0.rows.count)" + ($0.open ? "" : " folded") },
            "rows": list.listed.map { row -> String in
                let line = list.line(row, fresh: isFresh(row))
                return [row.title, line.said, line.under, line.right].compactMap { $0 }.joined(separator: " | ")
            },
            "sent": said ?? NSNull(), "notice": notice ?? NSNull(), "copied": copied ?? NSNull(), "went": went, "writing": writing,
            "pressed": pressed.map { action in
                let text = [action.option, action.text, action.to, action.step.map { "\($0)" }, action.on.map { "\($0)" },
                            action.files.map { "\($0.count) files" }, action.version.map { "v\($0)" }].compactMap { $0 }
                return "\(action.verb.rawValue) \(action.item)" + text.map { " " + $0 }.joined()
            },
            "machine": Self.sent,
            "asked": HubInboxTestMachine.shared.asked.map { "\($0.view ?? "done") \($0.by ?? "all") \($0.query ?? "")" },
            "uploads": HubInboxTestMachine.shared.uploads.count, "pictures": files.shown.count,
        ]
        guard let item else { return out }
        let goes = item.goes
        out["kind"] = item.kind.text
        out["chips"] = item.chips
        out["title"] = item.title
        out["say"] = item.say
        out["leave"] = item.leave ?? NSNull()
        out["who"] = [item.who.name, item.who.sub]
        out["conversation"] = item.conversation?.title ?? NSNull()
        out["boxes"] = item.boxes.map { box in
            [box.title, box.aside, box.text, box.buttons.map(shown).joined(separator: ", "),
             box.rail.map { ($0.tone == .on ? "+" : $0.tone == .no ? "!" : "") + $0.text + ($0.now ? "…" : "") }.joined(separator: " > ")]
                .compactMap { $0 }.filter { !$0.isEmpty }.joined(separator: " | ")
        }
        out["prior"] = item.prior?.text ?? NSNull()
        out["options"] = item.options.map { ($0.key ?? "-") + " " + $0.button.title + ($0.proposed ? " *" : "") + ($0.onlyYou ? " (Touch ID)" : "") }
        out["comes"] = item.comes.map { comes in [comes.title + " · " + comes.hint] + comes.rows.map { $0.text + " | " + $0.small } } ?? []
        out["steps"] = item.steps.map { ($0.done ?? "-") + " " + $0.text + ($0.command.map { " $ " + $0 } ?? "") }
        out["slots"] = item.slots.map { ($0.file == nil ? "-" : "+") + " " + $0.text }
        out["actions"] = item.actions.map(shown)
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
    /// `{"payload": {…}}`, `{"offline": true}`, `{"refuse": {…}}`.
    func applyTest(_ wish: [String: Any]) -> Bool {
        let machine = HubInboxTestMachine.shared
        if let payload = wish["payload"] {
            guard let decoded = HubInboxTestMachine.decode(RegistroInboxJSON.Payload.self, payload) else { return false }
            machine.payload.value = decoded
        }
        if let offline = wish["offline"] as? Bool { machine.isOnline = !offline; refresh() }
        if let real = wish["choosing"] as? Bool { machine.choosesForReal = real }
        if let why = wish["refusePictures"] as? String { machine.refusesPictures = why.isEmpty ? nil : why }
        if let refusal = wish["refuse"] as? [String: String], let item = refusal["item"], let why = refusal["why"] {
            machine.refusals.send((HubInboxTestMachine.host, ItemRefusal(item: item, why: why)))
        }
        if let view = (wish["view"] as? String).flatMap(ItemPlace.View.init(rawValue:)) { show(view) }
        if let id = wish["choose"] as? String { choose(id) }
        if let id = wish["openItem"] as? String { open(id) }
        if let only = wish["only"] as? String { showOnly(only.isEmpty ? nil : only) }
        if let query = wish["search"] as? String { search(query) }
        if let by = wish["by"] as? String { searchBy(by) }
        if wish["fold"] as? Bool == true { unfold() }
        if wish["picking"] as? Bool == true { picking.toggle() }
        if let open = wish["details"] as? Bool { detailsOpen = open }
        if let words = wish["write"] as? String, let chosen {
            objectWillChange.send()
            write(chosen, words)
        }
        if wish["send"] as? Bool == true { sendWords() }
        if let paths = wish["attach"] as? [String], let chosen {
            attach(paths.compactMap { try? Data(contentsOf: URL(fileURLWithPath: $0)) }, to: chosen, slot: wish["slot"] as? Int)
        }
        if let id = wish["press"] as? String {
            guard let button = buttons.first(where: { $0.id == id }), button.enabled else { return false }
            press(button)
        }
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
