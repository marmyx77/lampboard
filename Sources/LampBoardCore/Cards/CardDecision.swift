import Foundation

/// A choice whose options do things: what each will do before it is chosen, and what came of
/// each after (A-D01, A-D07).
extension RequestCard {

    public struct Effect: Sendable, Equatable, Identifiable {
        public enum Icon: String, Sendable { case say, create, set, give, stop, unblock, archive, none }
        /// Of one being done, or done.
        public enum Stage: String, Sendable { case ok, failed, skipped, running, waiting }
        public var id: Int
        public var icon: Icon
        public var text: String
        public var small: String?
        public var stage: Stage?
        /// The item it made or changed.
        public var shows: String?

        public static let nothing = Effect(id: 0, icon: .none, text: "Does nothing", small: nil, stage: nil, shows: nil)
    }

    public struct Field: Sendable, Equatable, Identifiable {
        public var id: String
        public var label: String
        public var placeholder: String
        public var missing: Bool
        public var problem: String?
    }

    public struct Option: Sendable, Equatable, Identifiable {
        public var id: String
        public var key: String
        public var title: String
        public var detail: String?
        public var proposed: Bool
        public var destructive: Bool
        public var effects: [Effect]
        /// Why it is off.
        public var off: String?
        /// Opened, to be confirmed.
        public var open: Bool
        public var fields: [Field]
        /// The word to type before it goes on.
        public var typed: String?
        public var goes: Bool
    }

    /// The word typed before a tree is stopped (A-U10).
    public static let stopWord = "stop"

    public func title(_ item: String) -> String { here.titles[item] ?? item }

    public func effects(_ option: DecisionOption) -> [Effect] {
        option.effects.enumerated().map { index, effect in
            let (icon, text) = line(effect)
            // The words of a stop are its reason, said where it is opened.
            let uses = effect.kind != .stop && effect.text?.contains("{{input.") == true ? "uses your words below" : nil
            return Effect(id: index, icon: icon, text: text, small: uses ?? detail(effect), stage: nil, shows: nil)
        }
    }

    private func line(_ effect: DecisionEffect) -> (Effect.Icon, String) {
        let name = title(effect.item)
        switch effect.kind {
        case .say: return (.say, "Writes on \(name)")
        case .create: return (.create, "New task for \(effect.draft?.role ?? ""): \(effect.draft?.title ?? "")")
        case .status: return (.set, "\(name) becomes \(effect.status?.rawValue.replacingOccurrences(of: "_", with: " ") ?? "")")
        case .give: return (.give, "\(name) goes to \(effect.role ?? "")")
        case .stop: return (.stop, "Stops \(name) and what is under it")
        case .unblock: return (.unblock, "\(name) no longer waits for \(effect.removes.map(title).joined(separator: ", "))")
        case .archive: return (.archive, "Puts away \(effect.cards.count) card\(effect.cards.count == 1 ? "" : "s") until each changes")
        }
    }

    private func detail(_ effect: DecisionEffect) -> String? {
        if effect.kind == .create, let waits = effect.draft?.waitsFor, !waits.isEmpty { return "after \(waits.map(title).joined(separator: ", "))" }
        if effect.kind == .archive { return effect.cards.map { "\(title($0.item)): \($0.reason)" }.joined(separator: " · ").nilIfEmpty }
        // What the person will write is not shown as its template.
        guard effect.text?.contains("{{input.") != true else { return nil }
        return effect.text?.split(whereSeparator: \.isNewline).joined(separator: " ").nilIfEmpty
    }

    // MARK: before

    public var isDecision: Bool { if case .decision = body { return true }; return false }

    /// An agent's proposal to put the person's cards away, still asked (D420): it is drawn as mock 2
    /// draws it, «Put away N» and «None of them» under its cards, and nothing else of a decision's.
    public var isTidy: Bool {
        guard isPending, case .decision(let decision) = body else { return false }
        return decision.effects.contains { $0.kind == .archive }
    }

    /// Beside the head's own: who chooses, and when it ends by itself.
    public var chips: [String] { isDecision && isPending ? ["Only you"] + [ends].compactMap { $0 } : [] }

    /// The items its options touch that are not as they were.
    public var movedItems: [String] { isPending ? facts.changed ?? [] : [] }

    private func off(_ option: DecisionOption) -> String? {
        let names = option.effects.filter { $0.staleness == .strict }.flatMap(\.items).filter(movedItems.contains)
        guard let first = names.first else { return nil }
        return "Off: \(title(first)) is not as it was."
    }

    public var options: [Option] {
        guard case .decision(let decision) = body else { return [] }
        return decision.options.enumerated().map { index, option in
            let destructive = option.style == .destructive, open = draft.option == option.id && off(option) == nil
            let fields = decision.inputs.map { input -> Field in
                let problem = problem(input)
                return Field(id: input.id, label: "\(input.label) (\(input.required ? "needed" : "optional"))", placeholder: input.placeholder ?? "",
                             missing: draft.tried == true && problem != nil, problem: draft.tried == true ? problem : nil)
            }
            let typed = destructive ? Self.stopWord : nil
            return Option(id: option.id, key: "\(index + 1)", title: option.label, detail: option.description?.trimmed.nilIfEmpty, proposed: option.style == .primary,
                          destructive: destructive, effects: effects(option), off: off(option), open: open, fields: open ? fields : [], typed: typed,
                          goes: typed == nil || (draft.typed ?? "").trimmed.lowercased() == typed)
        }
    }

    func problem(_ input: DecisionInput) -> String? {
        let text = draft.word(input.id)
        if input.required, text.trimmed.isEmpty { return "Write it: it goes with the choice." }
        let max = input.maxLength ?? 20_000
        return text.utf16.count > max ? "\(text.utf16.count - max) characters too many." : nil
    }

    /// It opens before it goes: there is something to write, or work to stop.
    func opens(_ option: DecisionOption, _ decision: Decision) -> Bool { option.style == .destructive || !decision.inputs.isEmpty }

    func choiceResponse(_ option: String, _ decision: Decision) -> Engine.JSON {
        var out: [String: Engine.JSON] = ["optionId": .string(option)]
        let given = decision.inputs.compactMap { input in draft.words?[input.id].flatMap { $0.trimmed.isEmpty ? nil : (input.id, Engine.JSON.string($0)) } }
        if !given.isEmpty { out["inputs"] = .object(Dictionary(given, uniquingKeysWith: { a, _ in a })) }
        return .object(out)
    }

    /// When it ends by itself, where its author said so.
    public var ends: String? {
        guard case .decision(let decision) = body, isPending, let until = decision.expiresAt else { return nil }
        return "ends \(words.calendar.isDate(until, inSameDayAs: here.now) ? words.clock(until) : words.date(until))"
    }

    // MARK: after

    public struct Outcomes: Sendable, Equatable {
        public var head: String
        public var option: String
        public var effects: [Effect]
        public var foot: String?
    }

    /// What came of the choice, one line an effect.
    public var outcomes: Outcomes? {
        guard case .decision(let decision) = body, !isPending, Self.flag(facts.result, "dismissed") != true,
              let chosen = Self.text(facts.result, "optionId").flatMap(decision.option), !chosen.effects.isEmpty else { return nil }
        let over = Self.text(facts.result, "execution") != nil
        let runs = Self.list(facts.result, "effects")
        let rows = effects(chosen).map { effect -> Effect in
            var out = effect
            out.small = nil
            guard effect.id < runs.count, case .object(let run) = runs[effect.id], case .string(let status)? = run["status"] else {
                out.stage = over ? .failed : effect.id == runs.count ? .running : .waiting
                out.small = over ? "not done" : nil
                return out
            }
            switch status {
            case "executed": out.stage = .ok; out.small = Self.text(run["result"], "note")
            case "skipped": out.stage = .skipped; out.small = "Changed since it was proposed: left alone."
            default: out.stage = .failed; out.small = Self.text(run["result"], "message") ?? Self.text(.object(run), "error")
            }
            if out.stage == .ok { out.shows = Self.text(run["result"], "item") ?? chosen.effects[effect.id].item }
            return out
        }
        let ok = rows.filter { $0.stage == .ok }.count, bad = rows.filter { $0.stage == .failed }.count, skipped = rows.filter { $0.stage == .skipped }.count
        let told = "\(here.name) is told what came of each."
        guard over else { return Outcomes(head: "Doing it", option: chosen.label, effects: rows, foot: nil) }
        guard bad + skipped > 0 else { return Outcomes(head: "All done", option: chosen.label, effects: rows, foot: told) }
        let head = ["\(ok) done", bad > 0 ? "\(bad) failed" : nil, skipped > 0 ? "\(skipped) skipped" : nil].compactMap { $0 }.joined(separator: ", ")
        return Outcomes(head: head, option: chosen.label, effects: rows, foot: "The others were not held back. " + told)
    }

    static func flag(_ json: Engine.JSON?, _ name: String) -> Bool? {
        guard case .object(let fields)? = json, case .bool(let flag)? = fields[name] else { return nil }
        return flag
    }

    static func list(_ json: Engine.JSON?, _ name: String) -> [Engine.JSON] {
        guard case .object(let fields)? = json, case .array(let items)? = fields[name] else { return [] }
        return items
    }
}
