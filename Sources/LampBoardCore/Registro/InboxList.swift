import Foundation

/// The new Inbox's list (docs/10): three views, their sections, what each says on
/// its tab and over its rows. Worked out from the rows, what this device has said
/// and not heard back, and the choices of the person looking; drawn by nobody here.
public struct InboxList: Sendable {

    public typealias Row = RegistroInboxJSON.RowPayload

    public struct Section: Sendable, Equatable, Identifiable {
        public enum Tone: Sendable { case plain, decide, `do`, bad }
        public var id: String
        public var title: String
        /// The small words after the title.
        public var note: String
        public var tone: Tone
        public var rows: [Row]
        /// A foot that folds its rows: «No word back».
        public var folds = false
        public var open = true
        /// A group the person may fold by its heading (A-U06).
        public var collapses = false
        /// How many it has in all, those not drawn yet with them.
        public var count: Int?
        public var total: Int { count ?? rows.count }
        /// Said quietly, over it: the minutes its rows take, what one click does.
        public var hint: String?
        /// A foot whose rows have nothing new (A-A05).
        public var isStale = false
    }

    /// The four places of Done (D354): what was settled, what expired, what was put away, the runs.
    public enum Place: String, Sendable, CaseIterable { case kept, expired, archived, runs }

    public struct Tab: Sendable, Equatable {
        public var view: ItemPlace.View
        public var title: String
        /// Nothing at zero.
        public var count: Int
        public enum Tone: Sendable { case plain, hot, bad }
        public var tone: Tone
    }

    /// What the person looking has chosen.
    public struct Looking: Sendable, Equatable {
        public var view: ItemPlace.View = .todo
        public var project: String?
        public var chosen: String?
        /// The item that has just moved, kept in To do while it is the one shown.
        public var sticky: String?
        public var foldOpen = false
        public var query = ""
        /// `all`, `you`, `others`.
        public var by = "all"
        /// The groups, the order and the filters, as this device remembers them.
        public var desk = InboxView()
        public var place = Place.kept
        public var staleOpen = false
        /// How many rows of To do are drawn.
        public var limit = InboxList.page
        public init() {}

        /// Leaving a view: the item chosen in it, kept for coming back (A-U08).
        public mutating func leave() { chosenIn[view] = chosen }

        /// Back in a view: the item last chosen in it while it is still listed, else its first.
        public func back(_ listed: [String]) -> String? {
            chosenIn[view].flatMap { listed.contains($0) ? $0 : nil } ?? listed.first
        }

        /// The item chosen in each view, when it was left.
        public var chosenIn: [ItemPlace.View: String] = [:]
    }

    /// How many rows are drawn at first, and by each «Show 50 more».
    public static let page = 50

    public let rows: [Row]
    /// The work each row's item holds up, as lampd's card of it says, by row id.
    public let held: [String: Int]
    /// lampd's card of it, by the row it is drawn on: what waits, in its words.
    public let heldBy: [String: Row]

    /// «Holds 4 tasks»: what an item's box says it holds, and each thing that waits.
    public func holding(_ row: Row) -> (count: Int, waits: [String])? {
        guard let count = held[row.id] else { return nil }
        let waits = (heldBy[row.id]?.detail ?? "").split(separator: ",").map { $0.trimmingCharacters(in: .whitespaces) }.filter { !$0.isEmpty }
        return (count, waits)
    }

    /// «Comes with it»: on a lead, what is counted with it.
    public func comesWith(_ row: Row) -> [ItemObligation.Evidence] { Self.comes(row) }

    /// «Comes with it» in mock 2's words, mapped from lane 8's evidence on the screen side:
    /// work a failed run blocks «waits for it» and goes on when it passes (A-A22).
    public static func comesLines(_ row: Row) -> [(title: String, detail: String)] {
        comes(row).map { evidence in
            guard evidence.label == Self.blockedByRun else {
                return (evidence.title, [evidence.label, evidence.detail.flatMap(Self.evidenceLine)].compactMap { $0 }.joined(separator: ", "))
            }
            let work = evidence.title.replacingOccurrences(of: #" holds \d+ pieces? of work$"#, with: "", options: .regularExpression)
            return (work + " waits for it", "Blocker, goes on when it passes")
        }
    }

    /// An evidence's detail as the mock's small line says it (A-A22): its first line, its bullet
    /// away, never the terminal's instructions for a form the app draws; nil when nothing is left.
    static func evidenceLine(_ detail: String) -> String? {
        let first = RequestTerminal.without(detail).split(whereSeparator: \.isNewline).lazy
            .map { $0.trimmingCharacters(in: CharacterSet.whitespaces.union(CharacterSet(charactersIn: "·•☐☑-"))) }.first { !$0.isEmpty }
        return first
    }

    /// lane 8's label for a blocker card under a failed run (`AttentionObligation.label`).
    static let blockedByRun = "Blocked by this run"

    /// «What the machine said»: a failed run's or a role error's own words, secrets hidden (A-A35).
    public static func machineSaid(_ row: Row) -> String? {
        guard row.source == .failedRun || row.source == .roleError, let said = row.facts?.filed, !said.isEmpty else { return nil }
        return said
    }

    public static func comes(_ row: Row) -> [ItemObligation.Evidence] {
        guard let obligation = row.facts?.obligation, row.id == obligation.lead || row.id.hasSuffix("/" + obligation.lead) else { return [] }
        return obligation.evidence
    }
    /// What is put away here and has not been heard back (`InboxHides`).
    public let hides: InboxHides
    public let local: [String: InboxLocal]
    /// A form's few words on its row, where the device knows them (A-I01): «1 of 4 answered».
    public var summary: @Sendable (Row) -> String? = { _ in nil }
    public let looking: Looking
    public let now: Date
    public let calendar: Calendar
    /// Done rows the machines sent a page at a time, beside the ones carried.
    public let pages: [Row]
    /// Waiting items the machines count and do not carry.
    public let uncarried: Int
    /// Stopped work the machines count, listed in Waiting once its page is asked (A-U08).
    public let blocked: Int
    /// What the view is made of, worked out once.
    public private(set) var sections: [Section] = []

    public init(rows: [Row], pages: [Row] = [], uncarried: Int = 0, blocked: Int = 0, local: [String: InboxLocal] = [:], hides: InboxHides = InboxHides(),
                looking: Looking, now: Date, calendar: Calendar = .current, pin: OrderPin? = nil, steady: Bool = false) {
        self.hides = hides
        // A card of what holds work whose work has a row of its own is drawn on that row (lane 8, D363).
        let ids = Set(rows.map(\.id))
        var held: [String: Int] = [:], heldBy: [String: Row] = [:]
        self.rows = rows.filter { row in
            let host = row.id.split(separator: "/").first.map(String.init) ?? ""
            var drawn = true
            // A card of what holds work whose work has a row of its own is drawn on that row (lane 8, D363).
            if let leaf = row.facts?.blocks, ids.contains(host + "/" + leaf) {
                held[host + "/" + leaf] = row.facts?.holds
                heldBy[host + "/" + leaf] = row
                drawn = false
            }
            // One obligation, one row (A-A22): what comes with a lead in the list is drawn under it.
            // Its lead by its machine's id: merged pages already carry it (ui-cards' merge).
            if let raw = row.facts?.obligation?.lead {
                let lead = raw.hasPrefix(host + "/") ? raw : host + "/" + raw
                if lead != row.id, ids.contains(lead) { drawn = false }
            }
            return drawn
        }
        self.held = held
        self.heldBy = heldBy
        self.pages = pages
        self.uncarried = uncarried
        self.blocked = blocked
        self.local = local
        self.looking = looking
        self.now = now
        self.calendar = calendar
        sections = worked()
        var fresh = sections.map { OrderPin.Fresh(key: $0.id, rows: $0.rows.map(\.id)) }
        guard let pin else {
            self.pin = .capture(fresh)
            return
        }
        if steady { (fresh, arrived) = Self.waiting(fresh, drawn: pin, chosen: looking.chosen) }
        // The list does not move under the hand (A-U09).
        let pinned = pin.reconcile(fresh, now: now)
        self.pin = pinned.pin
        sections = pinned.shown.compactMap { shown in
            guard var section = sections.first(where: { $0.id == shown.key }) else { return nil }
            let byId = Dictionary(section.rows.map { ($0.id, $0) }, uniquingKeysWith: { a, _ in a })
            section.rows = shown.rows.compactMap { byId[$0] }
            return section
        }
    }

    /// The order drawn, to hold the next one to.
    public private(set) var pin = OrderPin(sections: [])

    /// What came while the pointer was on the list, not drawn yet: «N new» says it, and it takes
    /// its place once the pointer leaves or the person asks (Mac round, 04/12, item 54).
    public private(set) var arrived: [String] = []

    /// While the pointer is on the list, only the rows already drawn in their section are drawn:
    /// one that comes, or comes into another section, waits, so that no row under the pointer
    /// moves and a click lands on the row it was aimed at. The item shown is never held back.
    static func waiting(_ fresh: [OrderPin.Fresh], drawn pin: OrderPin, chosen: String?) -> (fresh: [OrderPin.Fresh], arrived: [String]) {
        var drawn: [String: Set<String>] = [:]
        for section in pin.sections where section.missingSince == nil {
            drawn[section.key] = Set(section.rows.filter { $0.missingSince == nil }.map(\.key))
        }
        var arrived: [String] = [], kept: [OrderPin.Fresh] = []
        for section in fresh {
            let known = drawn[section.key] ?? []
            let rows = section.rows.filter { known.contains($0) || $0 == chosen }
            for id in section.rows where !rows.contains(id) && !arrived.contains(id) { arrived.append(id) }
            // A section all of whose rows wait is not drawn either: its heading would move the rest.
            if !rows.isEmpty || drawn[section.key] != nil { kept.append(OrderPin.Fresh(key: section.key, rows: rows)) }
        }
        return (kept, arrived)
    }

    /// Every row of an Inbox: its sections' and those no section holds.
    public static func rows(_ inbox: RegistroInboxJSON.Payload?) -> [Row] { (inbox?.rows ?? []) + (inbox?.more ?? []) }

    /// How many waiting items the machines count past the rows they carry.
    public static func uncarried(_ inboxes: [String: RegistroInboxJSON.Payload]) -> Int {
        inboxes.values.reduce(0) { sum, inbox in
            guard let counts = inbox.counts else { return sum }
            let told = counts.stuck + counts.agent + counts.check + counts.later
            return sum + max(0, told - rows(inbox).filter { $0.view == .waiting }.count)
        }
    }

    /// « · 4 pictures», or nothing (A-A26).
    static func pictures(_ row: Row) -> String {
        guard let count = row.facts?.pictureCount ?? row.facts?.pictures?.count ?? row.facts?.images?.count else { return "" }
        return " · \(count) picture\(count == 1 ? "" : "s")"
    }

    /// How much stopped work the machines count: Waiting's «Blocked, somebody is on it».
    public static func blocked(_ inboxes: [String: RegistroInboxJSON.Payload]) -> Int {
        inboxes.values.reduce(0) { $0 + ($1.counts?.blocked ?? 0) }
    }

    // MARK: - Where a row is, now

    /// Said here and travelling, it waits already: the machine has not said so yet.
    public func view(_ row: Row) -> ItemPlace.View {
        if local[row.id]?.travels == true { return .waiting }
        return row.view
    }

    public func group(_ row: Row) -> ItemPlace.Group? {
        local[row.id]?.travels == true ? .agent : row.group
    }

    /// No word back, and nothing said here since.
    public func folded(_ row: Row) -> Bool { row.stand.folded == true && local[row.id]?.travels != true }

    private func inProject(_ row: Row) -> Bool { passes(row, rows: true) }

    /// What the person looks for: its project, the filters of the desk, the words.
    func passes(_ row: Row, rows: Bool = false) -> Bool {
        if let project = looking.project, row.project != project { return false }
        guard looking.desk.shows(row, view: looking.view, now: now, calendar: calendar) else { return false }
        // Done's words are matched with who closed it, where they are looked for.
        return looking.view == .done || Self.matches(row, query: looking.query, by: "all")
    }

    /// In To do, and asked of the person: not put away here, not gone quiet.
    private func asks(_ row: Row) -> Bool { view(row) == .todo && !row.isQuiet && !hides.hides(row.id) }

    private func todo(_ group: ItemPlace.Group, filtered: Bool = true) -> [Row] {
        Self.ordered(rows.filter { asks($0) && self.group($0) == group && (!filtered || inProject($0)) })
    }

    /// Nothing to do with any of it: on their own, or waiting for a limit to end.
    var goingOn: [Row] { rows.filter { $0.goesOn && local[$0.id]?.travels != true && !hides.hides($0.id) && passes($0) } }

    /// In To do with nothing new in them, folded at its foot.
    var staleRows: [Row] { rows.filter { view($0) == .todo && $0.stale != nil && !$0.goesOn && !hides.hides($0.id) && passes($0) } }

    /// The person's own account first; else as the machine ordered them.
    static func ordered(_ rows: [Row]) -> [Row] {
        rows.filter { $0.otherAccount == nil } + rows.filter { $0.otherAccount != nil }
    }

    private func waiting(_ group: ItemPlace.Group, filtered: Bool = true) -> [Row] {
        rows.filter { view($0) == .waiting && self.group($0) == group && (!filtered || inProject($0)) }
    }

    // MARK: - The tabs

    /// The badge: all of To do, whatever is being looked at.
    public var todoCount: Int { rows.filter(asks).count }
    public var stuckCount: Int { rows.filter { view($0) == .waiting && group($0) == .stuck && !Self.kept($0) }.count }

    /// An answer with nobody to send it to: kept on its machine for whoever asked, as Paperclip keeps
    /// an answer, and never «did not arrive» (Mac round, 01/12/2026).
    public static func kept(_ row: Row) -> Bool { row.group == .stuck && row.facts?.route?.kind == ItemRoute.State.none }
    /// What Waiting lists: its rows and the stopped work that came with its page (A-U08). What the
    /// machines only count is not listed, so it is not counted: «Waiting 579» over 19 rows meant
    /// nothing to the person (real use, 4 December 2026).
    public var waitingCount: Int {
        let ids = Set(rows.map(\.id))
        let listed = pages.filter { $0.view == .blocked && !ids.contains($0.id) }.count
        return rows.filter { view($0) == .waiting }.count + listed
    }

    public var tabs: [Tab] {
        let stuck = stuckCount
        return [Tab(view: .todo, title: "To do", count: todoCount, tone: .hot),
                // Red is only what did not arrive.
                Tab(view: .waiting, title: "Waiting", count: stuck > 0 ? stuck : waitingCount, tone: stuck > 0 ? .bad : .plain),
                Tab(view: .done, title: "Done", count: 0, tone: .plain)]
    }

    // MARK: - Over the rows

    /// «3 to decide, 8 to do, about 28 min», and what the other views say.
    public var lead: String {
        switch looking.view {
        case .todo:
            let decide = todo(.decide), act = todo(.do)
            let minutes = Self.minutes(decide + act)
            return "\(decide.count) to decide, \(act.count) to do" + (minutes > 0 ? ", about \(minutes) min" : "")
        case .waiting: return stuckCount > 0 ? "\(stuckCount) did not arrive" : "Nothing for you here"
        case .done: return "Kept for good, nothing is deleted"
        // Drawn by no app until its mock is approved (docs/10).
        case .expired, .archived, .blocked, .runs: return ""
        }
    }

    /// The agents of what is listed or may be, by name.
    public var agents: [String] { Array(Set((rows + pages).map(\.agent))).sorted { $0.lowercased() < $1.lowercased() } }

    /// How many of To do a kept view holds.
    public func count(of queue: InboxView.Queue) -> Int { rows.filter { asks($0) && queue.holds($0) }.count }

    static func minutes(_ rows: [Row]) -> Int { rows.reduce(0) { $0 + ($1.facts?.estimate ?? 0) } }

    /// The projects to look at, in the order the three views meet them.
    public var projects: [String] {
        let order: [ItemPlace.View: Int] = [.todo: 0, .waiting: 1, .done: 2], asks: [ItemAsk: Int] = [.decide: 0, .do: 1, .know: 2]
        let met = (rows + pages).filter { [.todo, .waiting, .done].contains($0.view) }.enumerated().sorted { a, b in
            let x = (order[a.element.view] ?? 0, a.element.view == .todo ? asks[a.element.ask] ?? 0 : 0, a.offset)
            let y = (order[b.element.view] ?? 0, b.element.view == .todo ? asks[b.element.ask] ?? 0 : 0, b.offset)
            return x < y
        }
        return met.map(\.element.project).reduce(into: []) { if !$0.contains($1) { $0.append($1) } }
    }

    // MARK: - The sections

    private mutating func worked() -> [Section] {
        switch looking.view {
        case .todo: return todoSections()
        case .waiting: return waitingSections
        case .done: return doneSections
        case .expired, .archived, .blocked, .runs: return []
        }
    }

    public var listed: [Row] { sections.filter(\.open).flatMap(\.rows).filter { hides.tomb($0.id) == nil } }

    /// More of To do than is drawn.
    public private(set) var hasMore = false

    /// Something is looked for, and not everything.
    public var isFiltered: Bool { looking.project != nil || !looking.desk.chips(looking.view).isEmpty || !looking.query.trimmed.isEmpty }

    /// What an empty view says.
    public var empty: String? {
        guard sections.allSatisfy({ $0.rows.isEmpty }) else { return nil }
        switch looking.view {
        case .todo: return isFiltered ? "Nothing matches." : "Nothing to do."
        case .waiting: return isFiltered ? "Nothing matches." : "Nothing is waiting on anyone."
        case .done: return isFiltered ? "Nothing matches." : looking.place == .kept ? "Nothing here yet." : "Nothing here."
        case .expired, .archived, .blocked, .runs: return nil
        }
    }

    private mutating func todoSections() -> [Section] {
        var out: [Section] = []
        if let moved = rows.first(where: { $0.id == looking.sticky && $0.id == looking.chosen }), view(moved) != .todo {
            out.append(Section(id: "moved", title: "Just moved", note: "", tone: .plain, rows: [moved]))
        }
        let asked = rows.filter { row in
            view(row) == .todo && !row.isQuiet && (!hides.hides(row.id) || hides.tomb(row.id) != nil) && passes(row)
        }
        let groups = InboxGroups(now: now, calendar: calendar, held: held).groups(asked, looking.desk)
        func folded(_ id: String) -> Bool { looking.desk.folded.contains(id) }
        let plan = InboxGroups.reveal(groups.map { ($0.id, $0.rows.count, folded($0.id)) }, limit: looking.limit)
        hasMore = plan.more
        for group in groups {
            let shown = plan.shown[group.id] ?? 0
            // Past what is drawn, its heading too.
            guard shown > 0 || folded(group.id) else { continue }
            var section = Section(id: group.id, title: group.title, note: group.id == "now" ? "with a deadline" : "\(group.rows.count)", tone: group.tone,
                                  rows: folded(group.id) ? group.rows : Array(group.rows.prefix(shown)))
            section.open = !folded(group.id)
            section.collapses = true
            section.count = group.rows.count
            section.hint = hint(group)
            out.append(section)
        }
        if !staleRows.isEmpty {
            var section = Section(id: "stale", title: "Nothing new in these · \(staleRows.count)", note: "", tone: .plain, rows: staleRows, folds: true,
                                  open: looking.staleOpen)
            section.isStale = true
            out.append(section)
        }
        return out
    }

    private func hint(_ group: InboxGroups.Group) -> String? {
        if group.id == "know" {
            return group.rows.contains { $0.facts?.verbs.contains(RegistroAction.Verb.give.rawValue) == true } ? "one click gives it away" : nil
        }
        let minutes = Self.minutes(group.rows)
        return minutes > 0 ? "about \(minutes) min" : nil
    }

    private var waitingSections: [Section] {
        var out: [Section] = []
        func add(_ id: String, _ title: String, _ note: String, tone: Section.Tone = .plain, _ rows: [Row]) {
            guard !rows.isEmpty else { return }
            var section = Section(id: id, title: title, note: note, tone: tone, rows: rows)
            section.collapses = true
            section.open = !looking.desk.folded.contains(id)
            out.append(section)
        }
        let check = waiting(.check), later = waiting(.later).sorted { ($0.backAt ?? .distantFuture) < ($1.backAt ?? .distantFuture) }
        let quiet = rows.filter { view($0) == .waiting && folded($0) && inProject($0) }
        add("stuck", "Did not arrive", "", tone: .bad, waiting(.stuck).filter { !Self.kept($0) })
        add("kept", "Kept, nobody to send it to", "", waiting(.stuck).filter(Self.kept))
        let agent = waiting(.agent).filter { !folded($0) }
        add("agent", "With an agent", "\(agent.count)", agent)
        add("goeson", "Goes on by itself", "not counted", goingOn)
        let blocked = pages.filter { $0.view == .blocked && passes($0) }
        add("blocked", "Blocked, somebody is on it", "\(blocked.count)", InboxBlocked.ordered(blocked))
        add("check", "Waiting for a check", "shipped, not seen working", check)
        add("later", "Later", later.first?.backAt.map { "back " + words.later($0) } ?? "you put it off", later)
        if !quiet.isEmpty {
            out.append(Section(id: "noword", title: "No word back · \(quiet.count + uncarried)", note: "", tone: .plain, rows: quiet, folds: true,
                               open: looking.foldOpen))
        }
        return out
    }

    /// What was settled without the person, over To do; nothing while something is looked for.
    public var receipts: [InboxReceipt] {
        guard looking.view == .todo, !isFiltered else { return [] }
        return InboxReceipt.of(rows, put: looking.desk.told, now: now, calendar: calendar)
    }

    // MARK: - Done

    /// Put away, or ended before an answer: what was asked of the machines, newest first.
    private func placeSections(_ view: ItemPlace.View) -> [Section] {
        let all = pages.filter { $0.view == view && passes($0) && Self.matches($0, query: looking.query, by: "all") }
            .sorted { Self.doneAt($0) > Self.doneAt($1) }
        return byDay(all.filter { !hides.restores($0.id) })
    }

    private func byDay(_ rows: [Row]) -> [Section] {
        var out: [Section] = []
        for row in rows {
            let day = words.day(Self.doneAt(row))
            if out.last?.title == day { out[out.count - 1].rows.append(row) } else {
                var section = Section(id: "day-\(day)", title: day, note: "", tone: .plain, rows: [row])
                section.collapses = true
                section.open = !looking.desk.folded.contains(section.id)
                out.append(section)
            }
        }
        return out
    }

    private var doneSections: [Section] {
        switch looking.place {
        case .archived: return placeSections(.archived)
        case .expired: return placeSections(.expired)
        case .runs: return placeSections(.runs)
        case .kept: break
        }
        let carried = Set(rows.map(\.id))
        let all = (rows + pages.filter { !carried.contains($0.id) })
            .filter { view($0) == .done && inProject($0) && Self.matches($0, query: looking.query, by: looking.by) }
            .sorted { Self.doneAt($0) > Self.doneAt($1) }
        let told = all.filter { $0.group == .told }, rest = all.filter { $0.group != .told }
        var out = byDay(rest)
        if !told.isEmpty {
            out.append(Section(id: "told", title: "Told, nothing to do", note: "decided or shipped without you", tone: .plain, rows: told))
        }
        return out
    }

    private var words: ItemWords { ItemWords(now: now, calendar: calendar) }

    public static func doneAt(_ row: Row) -> Date { row.facts?.archivedAt ?? row.facts?.settled?.at ?? row.facts?.trip?.at["done"] ?? row.time }

    /// Every word, in any order, in what was asked, said or done; and by whom.
    public static func matches(_ row: Row, query: String, by: String) -> Bool {
        let person = by == "all" ? false : isPersons(row)
        if by == "you", !person { return false }
        if by == "others", person { return false }
        let wanted = query.lowercased().split(whereSeparator: \.isWhitespace)
        guard !wanted.isEmpty else { return true }
        var parts = [row.title, row.project, row.agent, row.detail ?? "", row.facts?.result ?? "", row.facts?.answer ?? ""]
        parts += (row.facts?.thread ?? []).map(\.message.text) + (row.facts?.signals ?? []).map(\.title)
        let text = parts.joined(separator: " ").lowercased()
        return wanted.allSatisfy { text.contains($0) }
    }

    /// Answered by the person, or closed on their word.
    static func isPersons(_ row: Row) -> Bool {
        row.group == .answered || row.facts?.settled?.by == "person" || row.facts?.onWord == true
    }

    // MARK: - The column's line

    /// Under «Inbox» in the column: what did not arrive, in red, else what To do asks.
    public var column: (text: String, bad: Bool) {
        let stuck = stuckCount
        if stuck > 0 { return ("\(stuck) answer\(stuck == 1 ? "" : "s") did not arrive", true) }
        let decide = todo(.decide, filtered: false).count, act = todo(.do, filtered: false).count, know = todo(.know, filtered: false).count
        if decide + act > 0 { return ("\(decide) to decide, \(act) to do", false) }
        return know > 0 ? ("\(know) with nobody on \(know == 1 ? "it" : "them")", true) : ("Nothing to do", false)
    }

    /// What waits, in words, for the pages that only point at the Inbox; nil when
    /// nothing does.
    public static func headline(_ inbox: RegistroInboxJSON.Payload) -> String? {
        let list = InboxList(rows: rows(inbox), looking: Looking(), now: Date())
        let decide = list.todo(.decide).count, act = list.todo(.do).count, know = list.todo(.know).count
        var parts: [String] = []
        if list.stuckCount > 0 { parts.append("\(list.stuckCount) not delivered") }
        if decide > 0 { parts.append("\(decide) to decide") }
        if act > 0 { parts.append("\(act) to do") }
        if know > 0 { parts.append("\(know) with nobody on \(know == 1 ? "it" : "them")") }
        return parts.isEmpty ? nil : parts.joined(separator: ", ")
    }

    /// The item after one, in To do's order; the first when it is the last, or is not there.
    public func next(after id: String?) -> Row? {
        var all = self.looking
        all.view = .todo
        all.sticky = nil
        all.limit = .max
        let list = InboxList(rows: rows, local: local, hides: hides, looking: all, now: now, calendar: calendar).listed
        if let at = list.firstIndex(where: { $0.id == id }), at + 1 < list.count { return list[at + 1] }
        return list.first { $0.id != id }
    }
}

extension ItemWords {
    /// «Today», «Yesterday», «Saturday 22 November».
    public func day(_ date: Date) -> String {
        if calendar.isDate(date, inSameDayAs: now) { return "Today" }
        if let yesterday = calendar.date(byAdding: .day, value: -1, to: now), calendar.isDate(date, inSameDayAs: yesterday) { return "Yesterday" }
        let year = calendar.component(.year, from: date) == calendar.component(.year, from: now)
        return pattern(date, year ? "EEEE d MMMM" : "EEEE d MMMM yyyy")
    }

    private func pattern(_ date: Date, _ format: String) -> String {
        let f = DateFormatter()
        f.locale = Locale(identifier: "en_US_POSIX")
        f.calendar = calendar
        f.timeZone = calendar.timeZone
        f.dateFormat = format
        return f.string(from: date)
    }
}

// MARK: - A row

extension InboxList {

    public enum Icon: String, Sendable { case decide, `do`, know, wait, moon, check }
    public enum Tone: String, Sendable { case plain, bad, good, due }

    /// A row's words.
    public struct Line: Sendable, Equatable {
        public var icon: Icon
        /// The person's own words, when the row quotes them.
        public var said: String?
        public var under: String
        public var right: String
        public var tone: Tone
        public var gone: Bool
        /// Nothing the person did: drawn in grey (put away, expired, settled without them).
        public var grey = false
        /// New today, or back because it changed, and not looked at (A-U19).
        public var new = false
        /// By when, in amber, under the row.
        public var due: String?
        /// A part of `under` said louder: nothing new in it, or waits for the person.
        public var strong: String?
        public var alarm = false
        /// What it says, short, its markdown taken away (A-A26).
        public var excerpt: String?
    }

    /// - Parameter fresh: an agent's reply has not been looked at.
    public func line(_ row: Row, fresh: Bool = false) -> Line {
        let words = self.words
        let name = row.facts?.ownerName, account = row.otherAccount.map { " · \($0)" } ?? ""
        switch view(row) {
        case .todo:
            var under = row.project + account
            if let given = row.facts?.givenTo { under += " · given to \(given)" }
            else if let gone = row.ownerGoneTo { under += " · owner gone → \(gone)" }
            else if row.section == "broken", row.phase == "back", let check = row.facts?.check {
                under += " · watching: \(check.good) of \(check.needed) checks ok"
            } else if let name, name != row.project, row.facts?.route?.kind != ItemRoute.State.none { under += " · \(name)" }
            // A form says what there is to do on it, in the minutes' place (A-I01).
            // Who may answer a request, as lampd says it (A-U05).
            if let may = row.facts?.request?.mayAnswer, row.facts?.request?.state == RequestState.pending.rawValue { under += " · \(may.short)" }
            if let words = summary(row) { under += " · \(words)" }
            else if let minutes = row.facts?.estimate { under += " · \(minutes) min" }
            // Said by its box when lampd keeps a card of it (lane 8); else what waits on it directly.
            if held[row.id] == nil, row.facts?.blocks == nil, let holds = row.facts?.holds { under += " · holds \(holds) task\(holds == 1 ? "" : "s")" }
            if let stale = row.stale, !row.goesOn {
                return Line(icon: icon(row), said: nil, under: row.project + account + staleTail(row), right: words.age(row.facts?.openedAt ?? row.time), tone: .plain,
                            gone: false, new: row.isNew(now: now, calendar: calendar), strong: words.stale(stale, row))
            }
            let signals = row.facts?.signals?.count ?? 0
            if signals > 0 { under += " · \(signals + 1) signals, one cause" }
            else if row.count > 1 { under += " · ×\(row.count)" }
            under += Self.pictures(row)
            let right = right(row, words)
            var line = Line(icon: row.goesOn && looking.view == .waiting ? .wait : icon(row), said: nil, under: under, right: fresh ? "new reply" : right.text,
                            tone: fresh ? .good : right.tone, gone: false, new: row.isNew(now: now, calendar: calendar),
                            due: row.facts?.decideBy.flatMap { $0.by == "whenever" ? nil : "Decide by: " + ItemTriage.label($0.by, calendar: calendar) })
            line.excerpt = row.facts?.excerpt.flatMap { $0 == row.title ? nil : $0 }
            return line
        case .waiting:
            if group(row) == .later {
                return Line(icon: .moon, said: nil, under: row.project + account, right: row.backAt.map(words.later) ?? "put off", tone: .plain, gone: false)
            }
            if group(row) == .check {
                let who = name.map { $0 == row.project ? "" : " · \($0)" } ?? ""
                return Line(icon: .wait, said: nil, under: row.project + account + who, right: "unverified", tone: .plain, gone: false)
            }
            let stuck = group(row) == .stuck && !Self.kept(row)
            return Line(icon: stuck ? .know : .wait, said: local[row.id]?.say.text ?? row.lastWords, under: (name ?? row.project) + account,
                        right: travel(row), tone: stuck ? .bad : .plain, gone: false)
        case .runs:
            return Line(icon: .wait, said: nil, under: row.facts?.result ?? "", right: words.when(Self.doneAt(row)), tone: .plain, gone: true)
        case .archived:
            return Line(icon: .check, said: nil, under: words.putAway(row), right: words.clock(Self.doneAt(row)), tone: .plain, gone: true, grey: true)
        case .blocked:
            let waits = InboxBlocked.words(row)
            var line = Line(icon: .wait, said: nil, under: row.project + account + Self.pictures(row), right: "stopped " + words.age(row.facts?.openedAt ?? row.time),
                            tone: .plain, gone: false, strong: waits.text, alarm: waits.you)
            line.excerpt = row.facts?.excerpt.flatMap { $0 == row.title ? nil : $0 }
            return line
        case .done, .expired:
            return Line(icon: .check, said: row.lastWords.map { "You: \($0)" }, under: row.facts?.result ?? words.closed(row),
                        right: words.clock(Self.doneAt(row)), tone: .plain, gone: true, grey: view(row) == .expired || !Self.isPersons(row) && row.group != .told)
        }
    }

    /// When it is put away by itself, when that is near enough to say.
    private func staleTail(_ row: Row) -> String {
        guard row.stale == .aged, let at = row.facts?.archivesAt else { return "" }
        let days = max(0, Int((at.timeIntervalSince(now) / 86400).rounded(.up)))
        return " · goes to Archived in \(days) day\(days == 1 ? "" : "s")"
    }

    private func icon(_ row: Row) -> Icon {
        switch row.ask { case .decide: return .decide; case .do: return .do; case .know: return .know }
    }

    private func right(_ row: Row, _ words: ItemWords) -> (text: String, tone: Tone) {
        let own = words.right(row)
        // What has a deadline, a check that cannot run, or a check that is back, says it.
        if row.deadline != nil || row.phase == "cant_tell" || row.phase == "back" || row.facts?.outcome == DeadlineOutcome.toCheck.rawValue {
            return (own.text, Tone(rawValue: own.tone) ?? .plain)
        }
        return (words.age(row.facts?.openedAt ?? row.time), .plain)
    }

    /// Where the person's last words are, in the row's few letters.
    private func travel(_ row: Row) -> String {
        if let held = local[row.id], held.travels { return held.stage == .sent ? "sent" : "sending" }
        if folded(row) { return "no word back" }
        if Self.kept(row) { return "kept" }
        switch row.facts?.trip?.kind {
        case .sent?: return "sent"
        case .delivered?: return "delivered"
        case .picked?: return "working on it"
        case .stuck?: return "not delivered"
        case .done?, nil: return row.group == .stuck ? "not delivered" : row.ask == .know ? "somebody is on it" : "with its agent"
        }
    }
}

extension ItemWords {
    /// What waits without the person: problems being checked, questions with their
    /// agent or manager first, STOP. Nil when there is none.
    public func quiet(_ inbox: RegistroInboxJSON.Payload) -> String? {
        var parts: [String] = []
        if let checking = inbox.checking, checking > 0 { parts.append("\(checking) being checked") }
        if let pending = inbox.pending, pending > 0 { parts.append("\(pending) with its agent or manager first") }
        if inbox.stopped == true { parts.append("Stopped by you") }
        return parts.isEmpty ? nil : parts.joined(separator: " · ")
    }

    /// «tonight 22:00», «tomorrow 09:00», «Monday 09:00», «1 Dec 09:00».
    public func later(_ date: Date) -> String {
        if calendar.isDate(date, inSameDayAs: now) { return (calendar.component(.hour, from: date) >= 18 ? "tonight " : "today ") + clock(date) }
        if let tomorrow = calendar.date(byAdding: .day, value: 1, to: now), calendar.isDate(date, inSameDayAs: tomorrow) { return "tomorrow " + clock(date) }
        return pattern(date, date.timeIntervalSince(now) < 6 * 86400 ? "EEEE HH:mm" : "d MMM HH:mm")
    }
}

extension ItemWords {
    /// Why nothing is new in it.
    func stale(_ why: ItemStale, _ row: RegistroInboxJSON.RowPayload) -> String {
        let idle = span(now.timeIntervalSince(row.changed))
        switch why {
        case .taskClosed: return "Its task is closed"
        case .expiring: return row.facts?.expires.map { "Ends in " + span($0.timeIntervalSince(now)) } ?? "Ends soon"
        case .aged: return "Unchanged for " + idle
        case .unowned: return "Nobody on it for " + idle
        }
    }

    /// Who put it away, and what brings it back.
    public func putAway(_ row: RegistroInboxJSON.RowPayload) -> String {
        let by = row.facts?.archivedBy ?? ""
        if by == ItemArchive.rule { return "Put away by itself: nothing for 90 days" }
        // An agent's own hand says whose (D420); on its proposal it was the person's yes.
        if by.hasPrefix(ItemActor.agentPrefix) { return "Put away by \(by.dropFirst(ItemActor.agentPrefix.count)), comes back if it changes" }
        return "Put away by you, comes back if it changes"
    }
}
