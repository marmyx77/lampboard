import Foundation

/// A request of an agent as its page draws it (docs/10, D237): its questions, its buttons, what
/// is missing, what a press comes to. What it answers is the engine's shape (`ItemRequest.take`),
/// and nothing is drawn that its machine would not take.
public struct RequestCard: Sendable {

    public typealias Row = RegistroInboxJSON.RowPayload

    public enum Body: Sendable, Equatable {
        case questions(QuestionSet)
        case confirm(Confirmation)
        case list(CheckboxConfirmation)
        case verdicts(ItemVerdicts)
        case tasks(SuggestedTasks)
        case decision(Decision)
        /// Its form has not come whole yet.
        case coming
        /// What was written cannot be read: the item is here, and nothing can be answered on it.
        case unreadable
    }

    /// What the device knows beside the row.
    public struct Here: Sendable {
        public var can: Set<String>
        /// The agent, as the page names it.
        public var name: String
        public var device: ItemPage.Device
        /// The titles of the items a choice touches, by their own id.
        public var titles: [String: String]
        public var now: Date
        public var calendar: Calendar
        public init(can: Set<String>, name: String, device: ItemPage.Device = .mac, titles: [String: String] = [:], now: Date, calendar: Calendar = .current) {
            self.can = can
            self.name = name
            self.device = device
            self.titles = titles
            self.now = now
            self.calendar = calendar
        }
    }

    public let row: Row
    public let facts: RequestFacts
    public let request: ItemRequest?
    public let body: Body
    public let draft: CardDraft
    public let here: Here
    let words: ItemWords

    /// Nil where the item asks with no form, or with one this reader does not know: it is drawn
    /// as ever.
    /// - Parameter whole: the form asked for whole, when its row carries less.
    public init?(_ row: Row, whole: RequestFacts? = nil, draft: CardDraft = CardDraft(), here: Here) {
        guard let carried = row.facts?.request, carried.v == RequestFacts.version, Engine.RequestKind(rawValue: carried.kind) != nil else { return nil }
        var facts = carried
        if carried.cut == true, let whole, whole.kind == carried.kind {
            facts.payload = whole.payload ?? carried.payload
            facts.result = carried.result ?? whole.result
            facts.bound = carried.bound ?? whole.bound
            facts.cut = nil
        }
        self.row = row
        self.facts = facts
        self.draft = draft
        self.here = here
        words = ItemWords(now: here.now, calendar: here.calendar)
        let request = facts.payload.flatMap { Self.read(facts, $0) }
        self.request = request
        switch request?.payload {
        case .questions(let set)?: body = .questions(set)
        case .confirmation(let ask)?: body = .confirm(ask)
        case .checkbox(let box)?: body = .list(box)
        case .verdicts(let list)?: body = .verdicts(list)
        case .tasks(let tasks)?: body = .tasks(tasks)
        case .decision(let decision)?: body = .decision(decision)
        case nil: body = facts.payload == nil && facts.cut == true ? .coming : .unreadable
        }
    }

    private static func read(_ facts: RequestFacts, _ payload: Engine.JSON) -> ItemRequest? {
        var fields: [String: Engine.JSON] = ["kind": .string(facts.kind), "payload": payload]
        if let title = facts.title { fields["title"] = .string(title) }
        if let summary = facts.summary { fields["summary"] = .string(summary) }
        return ItemRequest.read(.object(fields), strict: false).request
    }

    /// The whole of it is needed, and is not here.
    public var wantsWhole: Bool { facts.cut == true }

    public var isPending: Bool { facts.state == RequestState.pending.rawValue }

    /// Its machine takes an answer to it now.
    public var isOpen: Bool { isPending && here.can.contains("request") && row.facts?.verbs.contains(RegistroAction.Verb.respond.rawValue) == true }

    func takes(_ verb: RegistroAction.Verb) -> Bool { isOpen && row.facts?.verbs.contains(verb.rawValue) == true }

    /// The run that asks is still at work: a yes waits for it, a no does not.
    public var isPreparing: Bool { facts.preparing == true && isPending }

    public var isSetAside: Bool { facts.dismissed }

    var outcome: String? { Self.text(facts.result, "outcome") }

    /// Sent back for changes, and not sent again yet.
    public var isSentBack: Bool { isPending && ItemRequest.isRevisionAsked(facts.result) }

    static func text(_ json: Engine.JSON?, _ name: String) -> String? {
        guard case .object(let fields)? = json, case .string(let text)? = fields[name] else { return nil }
        return text.nilIfEmpty
    }

    // MARK: what it is, in words

    /// Under the title, where the plain page has the form written out.
    public var say: String {
        guard let request else { return body == .unreadable ? "\(here.name) asked something that cannot be read. Nothing is lost, the other items are not touched." : facts.summary ?? "" }
        var out = [facts.summary]
        func prompt(_ text: String) { if facts.title != nil, text != facts.title { out.append(text) } }
        switch request.payload {
        case .questions(let set): out.append(set.description)
        case .confirmation(let ask): prompt(ask.prompt); out.append(ask.details)
        case .checkbox(let box): prompt(box.ask.prompt); out.append(box.ask.details)
        case .verdicts(let list): prompt(list.prompt); out.append(list.details)
        case .tasks: break
        case .decision(let decision): out.append(decision.body)
        }
        return out.compactMap { $0?.trimmed.nilIfEmpty }.joined(separator: "\n")
    }

    /// The list's few words: what there is to do on it (A-I01).
    public var summary: String? {
        guard isPending else { return nil }
        if isSentBack { return "changes asked" }
        switch body {
        case .questions(let set) where quickQuestion(set) != nil: return nil
        case .questions(let set): return "\(set.questions.filter(isAnswered).count) of \(set.questions.count) answered"
        case .confirm(let ask):
            if isPreparing { return "preparing" }
            if let target = ask.target { return [target.name.nilIfEmpty, target.number.map { "version \($0)" }].compactMap { $0 }.joined(separator: ", ").nilIfEmpty ?? "yes or no" }
            return "yes or no"
        case .list(let box): return isPreparing ? "preparing" : "\(marked(box).count) selected"
        case .verdicts(let list): return "\(list.things.filter { verdict($0.id) != nil }.count) of \(list.things.count) decided"
        case .tasks(let tasks):
            let parents = Set(tasks.drafts.compactMap(\.parent)).count
            return "\(Self.count(tasks.drafts.count, "task"))" + (parents == 0 ? "" : ", \(parents) with sub-tasks")
        case .decision(let decision): return Self.count(decision.options.count, "choice")
        case .coming: return nil
        case .unreadable: return "cannot be read"
        }
    }

    static func count(_ n: Int, _ noun: String) -> String { "\(n) \(noun)\(n == 1 ? "" : "s")" }

    /// Who may answer, as the machine that keeps the request said it (A-U05): the same words as its
    /// row. Nil when it said nothing (a `lampd` that predates them): an app never guesses it.
    public var audience: String? { facts.mayAnswer?.short }

    /// What it is about, at its version (A-I09).
    public struct About: Sendable, Equatable {
        public var name: String
        public var at: String?
        public var moved: Bool
        public var link: URL?
        /// A file, to open where it is on its machine (real use, 4 December 2026, item 61: the chip
        /// «SALUTO.md as of 22:21» opened nothing).
        public var opens: InboxItem.Opens?
    }

    var bound: RequestBound? { RequestBound(facts.bound) }

    public var about: About? {
        let target: ItemTarget?
        switch body {
        case .confirm(let ask): target = ask.target
        case .list(let box): target = box.ask.target
        case .verdicts(let list): target = list.target
        default: target = nil
        }
        guard let asked = target else { return nil }
        let row = bound?.whole, moved = row?.isChanged == true && isPending
        func time(_ stamp: String?) -> String? { stamp?.split(separator: " ").last.flatMap { Double($0) }.map { words.when(Date(timeIntervalSince1970: $0)) } }
        var at = time(row?.stamp)
        if at == nil, let revision = (row?.target ?? asked).revision { at = String(revision.prefix(asked.isLookedAt ? 8 : 40)) }
        let link = (asked.href ?? asked.url).flatMap { ItemLink($0)?.address }
        let opens = asked.kind == .file ? asked.folder.flatMap { folder in asked.path.map { InboxItem.Opens(folder: folder, path: $0) } } : nil
        guard moved else { return About(name: asked.name, at: at.map { "as of " + $0 }, moved: false, link: link, opens: opens) }
        // What it is at now, as lampd read it (A-U01): its time, or that it is gone.
        let now = time(row?.nowStamp) ?? row?.now.map { String($0.prefix(8)) }
        let then = at.map { "was " + $0 } ?? "changed"
        let said = row?.now == nil && row?.nowStamp == nil ? (at.map { "was \($0), changed since" } ?? "changed since") : now.map { "\(then), now \($0)" } ?? "\(then), gone"
        return About(name: asked.name, at: said, moved: true, link: link, opens: opens)
    }

    /// What it is about moved under it: no yes of it is taken any more (A-I10).
    public var isStale: Bool { about?.moved == true }
}
