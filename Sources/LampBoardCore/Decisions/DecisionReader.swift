// Follows Paperclip's packages/shared/src/validators/decision.ts at dadbc495. MIT, Copyright
// (c) 2025 Paperclip AI. See Ported/PAPERCLIP.md.
import Foundation

extension Decision {

    // theirs: packages/shared/src/validators/decision.ts#decisionSpecSchema at dadbc495
    /// Read and checked, with every problem in the shape.
    static func read(_ s: RequestShape) -> Decision? {
        let title = s.text("title", max: 500, min: 1, needed: true) ?? ""
        let body = s.text("body", max: 100_000, verbatim: true) ?? ""
        let options = s.objects("options", 1...8) { o, _ in option(o) }
        s.unique("options", options.map(\.id), "Decision option ids must be unique")
        let inputs = s.objects("inputs", 0...4, needed: false) { i, _ in input(i) }
        s.unique("inputs", inputs.map(\.id), "Decision input ids must be unique")
        let rule = s.text("ruleKey", max: 240)?.nilIfEmpty
        var until: Date?
        if let text = s.text("expiresAt", max: 60) {
            until = moment(text)
            if until == nil { s.fail("expiresAt", "is a moment like 2026-12-01T09:00:00Z") }
        }
        return Decision(title: title, body: body, options: options, inputs: inputs, ruleKey: rule, expiresAt: until, tellsOrigin: s.flag("tellsOrigin") ?? false)
    }

    /// A moment as JSON writes it, with or without its thousandths.
    static func moment(_ text: String) -> Date? {
        let plain = ISO8601DateFormatter(), fine = ISO8601DateFormatter()
        fine.formatOptions = [.withInternetDateTime, .withFractionalSeconds]
        return plain.date(from: text) ?? fine.date(from: text)
    }

    private static func input(_ i: RequestShape) -> DecisionInput {
        let id = i.text("id", max: 120, min: 1, needed: true) ?? ""
        return DecisionInput(id: id, label: i.text("label", max: 240, min: 1, needed: true) ?? "", placeholder: i.text("placeholder", max: 500, verbatim: true),
                             required: i.flag("required") ?? false, maxLength: i.whole("maxLength", 1...20_000))
    }

    // theirs: packages/shared/src/validators/decision.ts#decisionOptionSchema at dadbc495
    private static func option(_ o: RequestShape) -> DecisionOption {
        let id = o.text("id", max: 120, min: 1, needed: true) ?? ""
        if id == dismissed { o.fail("id", "\(dismissed) is what setting it aside is called") }
        let label = o.text("label", max: 240, min: 1, needed: true) ?? ""
        let description = o.text("description", max: 2_000, verbatim: true)
        if o.isNull("style") { o.fail("style", "is left out when it is none") }
        let style = o.choice("style", DecisionOption.Style.self) ?? .default
        if !o.has("effects") { o.fail("effects", "is needed, and may be empty") }
        let effects = o.objects("effects", 0...10) { e, _ in effect(e) }
        if effects.contains(where: { $0.kind == .stop }), style != .destructive { o.fail("style", "Options that stop a tree must use destructive style") }
        return DecisionOption(id: id, label: label, description: description, style: style, effects: effects)
    }

    public static let dismissed = "dismissed"

    // theirs: packages/shared/src/validators/decision.ts#decisionEffectSchema at dadbc495
    private static func effect(_ e: RequestShape) -> DecisionEffect? {
        guard let kind = e.choice("type", DecisionEffect.Kind.self, needed: true) else { e.passOver(); return nil }
        guard let item = e.text("item", max: 255, min: 1, needed: true) else { e.passOver(); return nil }
        let staleness = e.choice("staleness", DecisionEffect.Staleness.self, needed: true) ?? .strict
        var out = DecisionEffect(kind: kind, item: item, staleness: staleness)
        switch kind {
        case .say: out.text = e.text("text", max: 20_000, min: 1, needed: true)
        case .create: out.draft = e.object("draft", draft)
            if !e.has("draft") { e.fail("draft", "is needed") }
        case .status:
            out.status = e.choice("status", WorkState.self, needed: true)
            out.text = e.text("comment", max: 20_000, min: 1)
        case .give:
            out.role = e.text("role", max: 80, min: 1, needed: true)
            out.text = e.text("comment", max: 20_000, min: 1)
        case .stop:
            out.text = e.text("reason", max: 20_000, min: 1, needed: true)
            if staleness != .strict { e.fail("staleness", "is strict: a tree is stopped as it was shown") }
        case .unblock:
            out.removes = e.names("removes", 1...100, max: 255) ?? []
            if !e.has("removes") { e.fail("removes", "is needed") }
        case .archive:
            // theirs: server/src/routes/decisions.ts (archive-proposals: at most 50, each with its reason) at dadbc495
            out.cards = e.objects("cards", 1...InboxTidy.proposalMost) { c, _ in card(c) }
            if !e.has("cards") { e.fail("cards", "is needed") }
            e.unique("cards", out.cards.map(\.item), "A card is named once")
            if out.cards.first?.item != item { e.fail("item", "is the first card's") }
            if staleness != .strict { e.fail("staleness", "is strict: cards are put away as they were proposed") }
        }
        return out
    }

    private static func card(_ c: RequestShape) -> DecisionEffect.Card {
        DecisionEffect.Card(item: c.text("item", max: 255, min: 1, needed: true) ?? "", reason: c.text("reason", max: 500, min: 1, needed: true) ?? "",
                            ticked: c.flag("ticked") ?? true)
    }

    private static func draft(_ d: RequestShape) -> DecisionEffect.Draft {
        DecisionEffect.Draft(title: d.text("title", max: 500, min: 1, needed: true) ?? "", detail: d.text("description", max: 100_000, verbatim: true),
                             role: d.text("role", max: 80, min: 1, needed: true) ?? "", parent: d.text("parent", max: 255, min: 1), waitsFor: d.names("waitsFor", 0...100, max: 255) ?? [])
    }

    // MARK: answered

    /// The option chosen and what was written beside it.
    public struct Choice: Sendable, Equatable {
        public var option: String
        public var inputs: [String: String]
        public init(option: String, inputs: [String: String]) { self.option = option; self.inputs = inputs }
    }

    // theirs: server/src/services/decisions.ts#decide at dadbc495
    func choose(_ s: RequestShape) -> Choice? {
        guard let option = s.text("optionId", max: 120, min: 1, needed: true) else { return nil }
        if self.option(option) == nil { s.fail("optionId", "Unknown optionId: \(option)") }
        var values: [String: String] = [:]
        if case .object(let given)? = s.raw("inputs") {
            for (id, value) in given.sorted(by: { $0.key < $1.key }) {
                guard inputs.contains(where: { $0.id == id }) else { s.fail("inputs", "Unknown input: \(id)"); continue }
                guard case .string(let text) = value else { s.fail("inputs", "Input \(id) is not text"); continue }
                values[id] = text
            }
        } else if s.has("inputs") { s.fail("inputs", "is an object") }
        for field in inputs {
            let value = values[field.id] ?? ""
            if field.required, value.trimmed.isEmpty { s.fail("inputs", "Input \(field.id) is required") }
            if value.utf16.count > field.maxLength ?? 20_000 { s.fail("inputs", "Input \(field.id) is too long") }
        }
        return s.problems.isEmpty ? Choice(option: option, inputs: values) : nil
    }

    // MARK: in words

    /// For a page that draws no form: what each option does, before it is chosen.
    var plain: [String] {
        // What it does comes first, and in its own words only: nothing its author writes is above it.
        var lines: [String] = []
        for option in options {
            lines.append("· \(option.label)" + (option.description.map { " — \($0)" } ?? ""))
            if option.effects.isEmpty { lines.append("    does nothing") }
            for effect in option.effects { lines.append("    " + effect.words.split(whereSeparator: \.isNewline).joined(separator: " ")) }
        }
        if title.count > 240 { lines += ["", "Its title: \(title)"] }
        if !body.trimmed.isEmpty { lines += ["", "In its author's words:", body] }
        return lines
    }
}
