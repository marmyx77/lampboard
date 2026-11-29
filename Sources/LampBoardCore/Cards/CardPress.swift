import Foundation

/// What can be pressed on a card, by any hand: a click, a key, a test.
public enum CardAct: Sendable, Equatable {
    case pick(String, String), propose, send, jump(String)
    case yes, refuse(CardDraft.Refusing), keep, sendNo
    case mark(String), markAll, markNone, markProposed
    case verdict(String, ItemVerdicts.Verdict), verdictRest, sendVerdicts, showAll
    case option(String), go(String), none
    case skip, setAside, answerIt, askAgain, written
    case show(String), link(URL)

    public init?(id: String) {
        let parts = id.split(separator: ":", maxSplits: 2).map(String.init)
        switch (parts.first, parts.count) {
        case ("pick"?, 3): self = .pick(parts[1], parts[2])
        case ("verdict"?, 3):
            guard let verdict = ItemVerdicts.Verdict(rawValue: parts[2]) else { return nil }
            self = .verdict(parts[1], verdict)
        case ("mark"?, 2): self = .mark(parts[1])
        case ("option"?, 2): self = .option(parts[1])
        case ("go"?, 2): self = .go(parts[1])
        case ("jump"?, 2): self = .jump(parts[1])
        case ("show"?, 2): self = .show(parts[1])
        case (let word?, 1):
            let plain: [String: CardAct] = [
                "propose": .propose, "send": .send, "yes": .yes, "no": .refuse(.no), "changes": .refuse(.changes), "keep": .keep, "sendNo": .sendNo,
                "markAll": .markAll, "markNone": .markNone, "markProposed": .markProposed, "verdictRest": .verdictRest, "sendVerdicts": .sendVerdicts,
                "showAll": .showAll, "none": .none, "skip": .skip, "setAside": .setAside, "answerIt": .answerIt, "askAgain": .askAgain, "written": .written]
            guard let act = plain[word] else { return nil }
            self = act
        default: return nil
        }
    }
}

/// What a press comes to.
public enum CardResult: Sendable, Equatable {
    /// Nothing leaves: the card as it is now, and a word about it.
    case draft(CardDraft, said: String? = nil)
    /// Held six seconds, then gone.
    case say(InboxSay.Kind, String, Engine.JSON?)
    /// Sent now; the rest of the card stays.
    case now(Engine.JSON, String)
    /// The person's words to its agent.
    case words(String)
    case show(String)
    case link(URL)
    case details
    case jump(String)
}

extension RequestCard {

    /// The two buttons of a yes or no, in its agent's own words.
    public var yesLabel: String {
        switch body {
        case .confirm(let ask): return ask.acceptLabel ?? (ask.target == nil ? "Yes" : "Approve")
        case .list(let box):
            let n = marked(box).count
            return (box.ask.acceptLabel ?? "Yes") + (n > 0 ? " (\(n))" : "")
        case .tasks(let tasks):
            let n = chosen(tasks).count
            guard n > 0 else { return makesTasks ? "Create tasks" : "Say yes" }
            return makesTasks ? "Create \(Self.count(n, "task"))" : "Say yes to \(Self.count(n, "task"))"
        default: return "Yes"
        }
    }

    /// Nil where the no is only the changes asked.
    public var noLabel: String? {
        switch body {
        case .confirm(let ask): return ask.rejectLabel ?? (ask.target == nil ? "No" : nil)
        case .list(let box): return box.ask.rejectLabel ?? "None of them"
        case .tasks: return "None of them…"
        default: return nil
        }
    }

    /// Sent back with words, where there is something to change.
    public var changesLabel: String? {
        guard case .confirm(let ask) = body, ask.target != nil else { return nil }
        return "Ask for changes"
    }

    var asked: Confirmation? {
        switch body {
        case .confirm(let ask): return ask
        case .list(let box): return box.ask
        default: return nil
        }
    }

    /// A yes is not taken yet, or not of this.
    public var yesOff: Bool {
        if isPreparing { return true }
        switch body {
        case .list: return list?.bad == true
        case .tasks(let tasks): return chosen(tasks).isEmpty
        default: return false
        }
    }

    /// What is asked with the no: its title, its hint, whether it is needed, its field, its buttons.
    public struct Refusal: Sendable, Equatable {
        public var title: String
        public var hint: String
        public var placeholder: String
        public var problem: String?
        public var send: String
    }

    public var refusal: Refusal? {
        guard let how = draft.refusing else { return nil }
        let needed = how == .changes || asked?.rejectRequiresReason == true
        let why = (draft.why ?? "").trimmed
        let problem = draft.tried == true && needed && why.isEmpty ? (how == .changes ? "Write what to change." : "Write why. \(here.name) needs it to choose another way.") : nil
        let hint = needed ? "needed, \(here.name) reads it" : "optional"
        if how == .changes { return Refusal(title: "What to change?", hint: hint, placeholder: "What to change", problem: problem, send: "Ask for changes") }
        if case .tasks = body { return Refusal(title: "Why not?", hint: hint, placeholder: "Why? Optional, \(here.name) reads it", problem: nil, send: "Say no to all") }
        return Refusal(title: asked?.rejectReasonLabel ?? "Why not?", hint: hint, placeholder: asked?.declineReasonPlaceholder ?? "One line is enough",
                       problem: problem, send: noLabel ?? "No")
    }

    private static func decide(_ word: String, _ more: [String: Engine.JSON] = [:]) -> Engine.JSON { .object(["decision": .string(word)].merging(more) { _, new in new }) }
    private static func names(_ ids: [String]) -> Engine.JSON { .array(ids.map(Engine.JSON.string)) }

    // MARK: pressed

    public func press(_ act: CardAct) -> CardResult? {
        switch act {
        case .jump(let id): return .jump(id)
        case .show(let id): return .show(id)
        case .link(let url): return .link(url)
        case .written: return .details
        case .askAgain: return isPending ? .words(askAgainWords) : nil
        default: break
        }
        guard isOpen else { return nil }
        switch act {
        case .skip: return takes(.skip) ? .say(.skip, "Skip it", nil) : nil
        case .setAside: return takes(.dismiss) && !isSetAside ? .say(.dismiss, "Set it aside", nil) : nil
        case .answerIt: return .draft(draft.with { $0.answering = true })
        case .keep: return .draft(draft.with { $0.refusing = nil; $0.tried = nil; $0.option = nil })
        case .showAll: return .draft(draft.with { $0.all = true })
        default: break
        }
        switch body {
        case .questions(let set): return press(act, set)
        case .confirm, .list, .tasks: return pressDecide(act)
        case .verdicts(let list): return press(act, list)
        case .decision(let decision): return press(act, decision)
        case .coming, .unreadable: return nil
        }
    }

    var askAgainWords: String {
        if body == .unreadable { return "Your question cannot be read here. Ask me again." }
        if !movedItems.isEmpty { return "\(movedItems.map(title).joined(separator: ", ")) changed since you proposed this. Propose it again on what is there now." }
        return "What this is about changed after you asked. Ask me again on what is there now."
    }

    private func press(_ act: CardAct, _ set: QuestionSet) -> CardResult? {
        switch act {
        case .pick(let question, let option):
            guard let q = set.questions.first(where: { $0.id == question }) else { return nil }
            if quickQuestion(set) != nil {
                guard let chosen = q.options.first(where: { $0.id == option }) else { return nil }
                let row: Engine.JSON = .object(["questionId": .string(q.id), "optionIds": .array([.string(chosen.id)])])
                return .say(.respond, chosen.name, .object(["answers": .array([row])]))
            }
            return .draft(picking(q, option))
        case .propose:
            return .draft(draft.with { draft in
                for q in set.questions where q.mode != .text {
                    let proposed = q.options.filter(\.recommended).map(\.id)
                    guard !proposed.isEmpty else { continue }
                    draft.picks = (draft.picks ?? [:]).merging([q.id: q.mode == .single ? Array(proposed.prefix(1)) : proposed]) { _, new in new }
                    draft.customs = draft.customs?.filter { $0 != q.id }
                }
            }, said: "Proposals filled in. Nothing sent yet.")
        case .send:
            guard set.questions.allSatisfy({ problem($0) == nil }) else { return .draft(draft.with { $0.tried = true }) }
            let text = set.questions.map { answer($0).trimmed.nilIfEmpty ?? "No answer" }.joined(separator: " · ")
            return .say(.respond, text, answersResponse)
        default: return nil
        }
    }

    private func picking(_ q: QuestionSet.Question, _ option: String) -> CardDraft {
        draft.with { draft in
            let before = draft.picked(q.id), custom = draft.isCustom(q.id)
            var picks = before, own = custom
            if option == Self.customId, q.custom != nil, !q.options.contains(where: { $0.id == option }) {
                own = q.mode == .single ? true : !custom
                if q.mode == .single { picks = [] }
            } else if q.mode == .single {
                picks = [option]
                own = false
            } else {
                picks = before.contains(option) ? before.filter { $0 != option } : before + [option]
            }
            draft.picks = (draft.picks ?? [:]).merging([q.id: picks]) { _, new in new }
            let others = (draft.customs ?? []).filter { $0 != q.id }
            draft.customs = own ? others + [q.id] : others
        }
    }

    private func pressDecide(_ act: CardAct) -> CardResult? {
        switch (act, body) {
        case (.yes, _): return yesOff || isStale ? nil : accepting
        case (.refuse(let how), _):
            if how == .changes, changesLabel == nil { return nil }
            if how == .no, noLabel == nil { return nil }
            if how == .no, let ask = asked, !ask.allowDeclineReason, !ask.rejectRequiresReason {
                return .say(.respond, noLabel ?? "No", Self.decide("reject"))
            }
            if draft.refusing == how { return .draft(draft.with { $0.refusing = nil; $0.tried = nil }) }
            return .draft(draft.with { $0.refusing = how; $0.tried = nil })
        case (.sendNo, _): return refusing
        case (.mark(let id), .list(let box)):
            guard box.options.contains(where: { $0.id == id }) else { return nil }
            let on = marked(box)
            return .draft(draft.with { $0.selected = on.contains(id) ? on.filter { $0 != id } : on + [id] })
        case (.markNone, .list), (.markNone, .tasks): return .draft(draft.with { $0.selected = [] })
        case (.markProposed, .list), (.markAll, .tasks): return .draft(draft.with { $0.selected = nil })
        case (.mark(let key), .tasks(let tasks)):
            guard tasks.drafts.contains(where: { $0.key == key }) else { return nil }
            return .draft(draft.with { $0.selected = toggled(key, tasks) })
        default: return nil
        }
    }

    private var accepting: CardResult? {
        switch body {
        case .confirm: return .say(.respond, yesLabel, Self.decide("accept"))
        case .list(let box):
            let on = marked(box)
            let names = box.options.filter { on.contains($0.id) }.map(\.label)
            return .say(.respond, (box.ask.acceptLabel ?? "Yes") + ": " + (names.isEmpty ? "none selected" : names.joined(separator: ", ")),
                        Self.decide("accept", ["selectedOptionIds": Self.names(on)]))
        case .tasks(let tasks):
            let on = chosen(tasks)
            return .say(.respond, (makesTasks ? "Create" : "Yes to") + " \(on.count) of \(tasks.drafts.count)", Self.decide("accept", ["selectedClientKeys": Self.names(on)]))
        default: return nil
        }
    }

    private var refusing: CardResult? {
        guard let how = draft.refusing, let refusal else { return nil }
        let why = (draft.why ?? "").trimmed
        if why.isEmpty, how == .changes || asked?.rejectRequiresReason == true { return .draft(draft.with { $0.tried = true }) }
        var label = how == .changes ? refusal.send : (noLabel ?? "No")
        if case .tasks = body { label = "None of them" }
        return .say(.respond, label + (why.isEmpty ? "" : ": \(why)"), Self.decide(how == .changes ? "revise" : "reject", why.isEmpty ? [:] : ["reason": .string(why)]))
    }

    private func press(_ act: CardAct, _ list: ItemVerdicts) -> CardResult? {
        switch act {
        case .verdict(let id, let verdict):
            guard list.verdicts.contains(verdict), list.things.contains(where: { $0.id == id }), stands(id) == nil else { return nil }
            return .draft(draft.with { draft in
                var marks = draft.verdicts ?? [:]
                marks[id] = marks[id] == verdict.rawValue ? nil : verdict.rawValue
                draft.verdicts = marks
            })
        case .verdictRest:
            guard list.allowBulkApprove, list.verdicts.contains(.approve) else { return nil }
            let rest = left(list).map(\.id)
            guard !rest.isEmpty else { return nil }
            return .draft(draft.with { draft in draft.verdicts = rest.reduce(into: draft.verdicts ?? [:]) { $0[$1] = ItemVerdicts.Verdict.approve.rawValue } },
                          said: "The rest are marked \"Keep\". Nothing sent yet.")
        case .sendVerdicts:
            let now = pending(list)
            guard !now.isEmpty, !isStale else { return nil }
            guard needy(list).isEmpty else { return .draft(draft.with { $0.tried = true }) }
            let given = list.things.filter { stands($0.id) != nil }.count, after = list.things.count - given - now.count
            if after == 0 { return .say(.respond, "All \(list.things.count) decided", verdictsResponse) }
            return .now(verdictsResponse, "\(now.count) sent to \(here.name). \(after) still here.")
        default: return nil
        }
    }

    private func press(_ act: CardAct, _ decision: Decision) -> CardResult? {
        switch act {
        case .none: return takes(.skip) ? .say(.skip, "None of these", nil) : nil
        case .option(let id):
            guard let option = decision.option(id), let shown = options.first(where: { $0.id == id }), shown.off == nil else { return nil }
            guard opens(option, decision) else { return .say(.respond, option.label, choiceResponse(id, decision)) }
            return .draft(draft.with { $0.option = $0.option == id ? nil : id; $0.tried = nil; $0.typed = nil })
        case .go(let id):
            guard let option = decision.option(id), let shown = options.first(where: { $0.id == id }), shown.open, shown.off == nil else { return nil }
            guard decision.inputs.allSatisfy({ problem($0) == nil }) else { return .draft(draft.with { $0.tried = true }) }
            guard shown.goes else { return nil }
            let said = decision.inputs.compactMap { draft.word($0.id).trimmed.nilIfEmpty }
            return .say(.respond, option.label + (said.isEmpty ? "" : ": " + said.joined(separator: " · ")), choiceResponse(id, decision))
        default: return nil
        }
    }

    /// A key's press: what `1` to `9`, and Return, come to here.
    public func act(key: String) -> CardAct? {
        guard isOpen, !isSetAside || draft.answering == true else { return nil }
        if key == "\r" {
            if case .questions = body, quick.isEmpty { return .send }
            return nil
        }
        guard let n = Int(key), n > 0 else { return nil }
        switch body {
        case .questions(let set):
            guard let q = quickQuestion(set), n <= q.options.count else { return nil }
            return .pick(q.id, q.options[n - 1].id)
        case .confirm, .list:
            let two: [CardAct] = [.yes] + (changesLabel != nil ? [.refuse(.changes)] : []) + (noLabel != nil ? [.refuse(.no)] : [])
            return n <= two.count ? two[n - 1] : nil
        case .decision(let decision): return n <= decision.options.count ? .option(decision.options[n - 1].id) : nil
        default: return nil
        }
    }
}
