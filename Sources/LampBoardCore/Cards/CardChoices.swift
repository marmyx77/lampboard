import Foundation

/// A list to mark, verdicts one by one, a tree of work proposed (A-I06, A-I07, A-I08).
extension RequestCard {

    // MARK: a list

    func marked(_ box: CheckboxConfirmation) -> [String] {
        let marked = draft.selected ?? box.defaults
        return box.options.map(\.id).filter(marked.contains)
    }

    public struct Line: Sendable, Equatable, Identifiable {
        public var id: String
        public var title: String
        public var detail: String?
        public var on: Bool
        /// Of a tree: how deep, and who does it.
        public var depth = 0
        public var who: String?
    }

    public var list: (lines: [Line], head: String, bounds: String?, foot: String, bad: Bool)? {
        guard case .list(let box) = body else { return nil }
        let on = marked(box), n = on.count
        let max = box.maxSelected ?? box.options.count
        let bad = n > max ? "\(n - max) too many" : n < box.minSelected ? "choose at least \(box.minSelected)" : nil
        let bounds = box.maxSelected != nil || box.minSelected > 0 ? "\(box.minSelected) to \(max)" : nil
        return (box.options.map { Line(id: $0.id, title: $0.label, detail: $0.description?.nilIfEmpty, on: on.contains($0.id)) },
                "\(n) of \(box.options.count) chosen", bounds, bad ?? (n == 0 ? "none selected" : "The rest stay as they are"), bad != nil)
    }

    // MARK: verdicts

    public static let verdictNames: [ItemVerdicts.Verdict: String] = [.approve: "Keep", .reject: "Drop", .defer: "Later"]
    static let verdictSaid: [ItemVerdicts.Verdict: String] = [.approve: "Kept", .reject: "Dropped", .defer: "Later"]
    /// How many of a long list are drawn at first.
    public static let shownFirst = 12

    public struct Thing: Sendable, Equatable, Identifiable {
        public var id: String
        public var title: String
        public var detail: String?
        public var preview: String?
        public var link: URL?
        /// What was given and stands; the rest can be marked.
        public var sent: (verdict: ItemVerdicts.Verdict, words: String)?
        public var marked: ItemVerdicts.Verdict?
        /// The reason it needs, in its field's own words.
        public var reasonHint: String?
        public var reasonMissing: Bool
        /// It moved since it was asked: its verdict is not taken.
        public var moved: Bool

        public static func == (a: Thing, b: Thing) -> Bool {
            a.id == b.id && a.title == b.title && a.detail == b.detail && a.preview == b.preview && a.link == b.link && a.sent?.words == b.sent?.words
                && a.marked == b.marked && a.reasonHint == b.reasonHint && a.reasonMissing == b.reasonMissing && a.moved == b.moved
        }
    }

    /// The verdict that stands on its machine.
    func stands(_ id: String) -> ItemVerdicts.Verdict? {
        Self.text(ItemRequest.rows(facts.result)[id], "verdict").flatMap(ItemVerdicts.Verdict.init(rawValue:))
    }

    func verdict(_ id: String) -> ItemVerdicts.Verdict? { stands(id) ?? draft.verdicts?[id].flatMap(ItemVerdicts.Verdict.init(rawValue:)) }

    private func reason(_ id: String) -> String { (draft.reasons?[id] ?? "").trimmed }

    /// Marked here and not given, that its machine would take.
    func pending(_ list: ItemVerdicts) -> [ItemVerdicts.Thing] {
        list.things.filter { stands($0.id) == nil && verdict($0.id).map(list.verdicts.contains) == true && bound?.thing($0.id)?.isChanged != true }
    }

    func left(_ list: ItemVerdicts) -> [ItemVerdicts.Thing] { list.things.filter { verdict($0.id) == nil } }

    func needy(_ list: ItemVerdicts) -> [ItemVerdicts.Thing] { pending(list).filter { list.reasonOn.contains(verdict($0.id) ?? .approve) && reason($0.id).isEmpty } }

    public var things: (shown: [Thing], hidden: Int, head: String, problem: String?, verdicts: [ItemVerdicts.Verdict])? {
        guard case .verdicts(let list) = body else { return nil }
        let needy = Set(needy(list).map(\.id))
        let all = list.things.map { thing -> Thing in
            let given = stands(thing.id), mark = given == nil ? verdict(thing.id) : nil
            let asks = mark.map { list.reasonOn.contains($0) || $0 == .reject } ?? false
            let hint = list.reasonLabel ?? "Why \((mark.flatMap { Self.verdictNames[$0] } ?? "").lowercased()) it? \(here.name) reads this"
            return Thing(id: thing.id, title: thing.label, detail: thing.description?.nilIfEmpty, preview: thing.preview?.trimmed.nilIfEmpty,
                         link: thing.href.flatMap { ItemLink($0)?.address }, sent: given.map { ($0, (Self.verdictSaid[$0] ?? "") + ", sent") }, marked: mark,
                         reasonHint: asks ? hint : nil, reasonMissing: draft.tried == true && needy.contains(thing.id), moved: given == nil && bound?.thing(thing.id)?.isChanged == true)
        }
        let decided = list.things.filter { verdict($0.id) != nil }.count
        let cut = all.count > Self.shownFirst && draft.all != true
        return (cut ? Array(all.prefix(Self.shownFirst)) : all, cut ? all.count - Self.shownFirst : 0, "\(decided) of \(list.things.count) decided",
                draft.tried == true && !needy.isEmpty ? "\(needy.count) without a reason." : nil, ItemVerdicts.Verdict.allCases.filter(list.verdicts.contains))
    }

    /// How many are marked to be sent, and how many nobody decided yet.
    public var pendingCount: Int { if case .verdicts(let list) = body { return pending(list).count }; return 0 }
    public var undecidedCount: Int { if case .verdicts(let list) = body { return left(list).count }; return 0 }

    /// «3 stay here», «that closes the card».
    public var sittingLine: String {
        guard case .verdicts(let list) = body else { return "" }
        let pending = pending(list).count, given = list.things.filter { stands($0.id) != nil }.count
        guard pending > 0 else { return "Nothing marked yet" }
        let stay = list.things.count - given - pending
        return stay > 0 ? "\(stay) stay here" : "that closes the card"
    }

    var verdictsResponse: Engine.JSON {
        guard case .verdicts(let list) = body else { return .null }
        return .object(["verdicts": .array(pending(list).map { thing in
            var row: [String: Engine.JSON] = ["id": .string(thing.id), "verdict": .string(verdict(thing.id)?.rawValue ?? "")]
            if let reason = reason(thing.id).nilIfEmpty { row["reason"] = .string(reason) }
            return .object(row)
        })])
    }

    // MARK: work proposed

    func chosen(_ tasks: SuggestedTasks) -> [String] {
        guard let marked = draft.selected else { return tasks.drafts.map(\.key) }
        return tasks.drafts.map(\.key).filter(marked.contains)
    }

    static func parents(_ key: String, _ tasks: SuggestedTasks) -> [String] {
        var out: [String] = [], at = tasks.drafts.first { $0.key == key }?.parent
        while let parent = at, !out.contains(parent) { out.append(parent); at = tasks.drafts.first { $0.key == parent }?.parent }
        return out
    }

    static func under(_ key: String, _ tasks: SuggestedTasks) -> [String] {
        tasks.drafts.filter { $0.key != key && parents($0.key, tasks).contains(key) }.map(\.key)
    }

    /// A child under its parent, as the agent wrote them.
    private static func ordered(_ tasks: SuggestedTasks) -> [SuggestedTasks.Draft] {
        func below(_ parent: String?) -> [SuggestedTasks.Draft] { tasks.drafts.filter { $0.parent == parent }.flatMap { [$0] + below($0.key) } }
        return below(nil)
    }

    /// A child brings its parent; without its parent it goes too.
    func toggled(_ key: String, _ tasks: SuggestedTasks) -> [String] {
        let on = chosen(tasks)
        let next = on.contains(key) ? Set(on).subtracting([key] + Self.under(key, tasks)) : Set(on).union([key] + Self.parents(key, tasks))
        return tasks.drafts.map(\.key).filter(next.contains)
    }

    /// Its machine makes the tasks of a yes itself; else a yes is told to its agent, and says so.
    public var makesTasks: Bool { here.can.contains("tasks") }

    public var tree: (lines: [Line], head: String, foot: String)? {
        guard case .tasks(let tasks) = body else { return nil }
        let on = chosen(tasks)
        let lines = Self.ordered(tasks).map { draft in
            Line(id: draft.key, title: draft.title, detail: draft.description?.trimmed.nilIfEmpty, on: on.contains(draft.key),
                 depth: min(Self.parents(draft.key, tasks).count, 2), who: draft.role)
        }
        return (lines, "\(on.count) of \(tasks.drafts.count) tasks",
                makesTasks ? "Each goes to its role, in this order." : "\(here.name) is told which ones.")
    }
}
