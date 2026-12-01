// Grouping, ordering, filtering and the reveal budget are ported from Paperclip
// (github.com/paperclipai/paperclip), ui/src/lib/attention.ts (groupAttentionItems,
// sortAttentionItems, filterAttentionItems, attentionDateBucket, planAttentionRenderRows)
// at dadbc495. MIT, Copyright (c) 2025 Paperclip AI. Changed: rows of the Inbox, the
// person's own days, groups by agent and by what it asks. See Ported/PAPERCLIP.md.
import Foundation

/// How the person looks at the Inbox: what is remembered on this device.
public struct InboxView: Codable, Sendable, Equatable {

    public enum Grouping: String, Codable, Sendable, CaseIterable {
        case kind, when, level, project, source, agent, task, none
        public var label: String {
            switch self {
            case .task: return "Task"
            case .kind: return "What it asks"
            case .when: return "When"
            case .level: return "How urgent"
            case .project: return "Project"
            case .source: return "Where it comes from"
            case .agent: return "Agent"
            case .none: return "Nothing"
            }
        }
    }

    public enum Order: String, Codable, Sendable, CaseIterable {
        case due, newest, oldest
        public var label: String { self == .due ? "Deadline first" : self == .newest ? "Newest first" : "Oldest first" }
    }

    /// A view kept ready: three, filled by what the items are.
    public enum Queue: String, Codable, Sendable, CaseIterable {
        case pullRequests, approvals, questions
        public var label: String { self == .pullRequests ? "Pull requests" : self == .approvals ? "Approvals" : "Questions" }
        public func holds(_ row: RegistroInboxJSON.RowPayload) -> Bool {
            switch self {
            case .pullRequests:
                let links = [row.facts?.link].compactMap { $0 } + (row.facts?.links ?? [])
                return links.contains { $0.address.map(ItemLink.isPullRequest) ?? false } || row.source == .review
            case .approvals: return row.source == .approval
            case .questions: return row.source == .question
            }
        }
    }

    public var grouping = Grouping.kind
    public var order = Order.due
    public var project: String?
    public var source: AttentionSource?
    public var urgent = false
    public var agent: String?
    /// Of Done.
    public var outcome: DoneOutcome?
    public var today = false
    public var queue: Queue?
    /// The groups folded, by id.
    public var folded: Set<String> = []
    /// What was settled without the person and put away from the top.
    public var told: Set<String> = []

    public init() {}

    /// Read field by field: what this reader does not know is its default.
    public init(from decoder: Decoder) throws {
        let c = try decoder.container(keyedBy: CodingKeys.self)
        func one<T: Decodable>(_ type: T.Type, _ key: CodingKeys) -> T? { (try? c.decodeIfPresent(T.self, forKey: key)) ?? nil }
        grouping = one(Grouping.self, .grouping) ?? .kind
        order = one(Order.self, .order) ?? .due
        project = one(String.self, .project)
        source = one(AttentionSource.self, .source)
        urgent = one(Bool.self, .urgent) ?? false
        agent = one(String.self, .agent)
        outcome = one(DoneOutcome.self, .outcome)
        today = one(Bool.self, .today) ?? false
        queue = one(Queue.self, .queue)
        folded = one(Set<String>.self, .folded) ?? []
        told = one(Set<String>.self, .told) ?? []
    }

    /// One filter as a chip says it, with the one thing that takes it away.
    public struct Chip: Sendable, Equatable, Identifiable {
        public var id: String
        public var title: String
    }

    /// The filters on, as far as a view has them.
    public func chips(_ view: ItemPlace.View) -> [Chip] {
        let done = view == .done
        var out: [Chip] = []
        if let project { out.append(Chip(id: "project", title: "Project: " + project)) }
        if let source { out.append(Chip(id: "source", title: "From: " + source.label)) }
        if urgent, !done { out.append(Chip(id: "urgent", title: "Urgent only")) }
        if let agent { out.append(Chip(id: "agent", title: "Agent: " + agent)) }
        if done, let outcome { out.append(Chip(id: "outcome", title: "Outcome: " + outcome.label)) }
        if done, today { out.append(Chip(id: "since", title: "Since: today")) }
        if let queue, view == .todo { out.append(Chip(id: "queue", title: queue.label)) }
        return out
    }

    /// What the View button counts.
    public func count(_ view: ItemPlace.View) -> Int { chips(view).filter { $0.id != "queue" }.count }

    public func without(_ id: String) -> InboxView {
        var out = self
        switch id {
        case "project": out.project = nil
        case "source": out.source = nil
        case "urgent": out.urgent = false
        case "agent": out.agent = nil
        case "outcome": out.outcome = nil
        case "since": out.today = false
        case "queue": out.queue = nil
        default: break
        }
        return out
    }

    /// No filter; its groups and order stay.
    public var clear: InboxView { ["project", "source", "urgent", "agent", "outcome", "since", "queue"].reduce(self) { $0.without($1) } }

    public func shows(_ row: RegistroInboxJSON.RowPayload, view: ItemPlace.View, now: Date, calendar: Calendar) -> Bool {
        if let project, row.project != project { return false }
        if let source, row.source != source { return false }
        if let agent, row.agent != agent { return false }
        if view == .done {
            if let outcome, DoneOutcome.of(row) != outcome { return false }
            return !today || calendar.isDate(InboxList.doneAt(row), inSameDayAs: now)
        }
        if urgent, row.level(now: now, calendar: calendar) != .urgent { return false }
        if let queue, view == .todo, !queue.holds(row) { return false }
        return true
    }
}

/// The groups and the order of a list of rows.
public struct InboxGroups: Sendable {
    public typealias Row = RegistroInboxJSON.RowPayload

    public struct Group: Sendable, Equatable {
        public var id: String
        public var title: String
        public var tone: InboxList.Section.Tone
        public var rows: [Row]
    }

    public let now: Date
    public let calendar: Calendar

    /// The work each row holds up, from lampd's cards of it.
    public let held: [String: Int]

    public init(now: Date, calendar: Calendar, held: [String: Int] = [:]) {
        self.now = now
        self.calendar = calendar
        self.held = held
    }

    static func born(_ row: Row) -> Date { row.facts?.cameBackAt ?? row.facts?.openedAt ?? row.time }

    /// By the order asked; ties as the machine ordered them. The person's own account first.
    public func ordered(_ rows: [Row], _ order: InboxView.Order) -> [Row] {
        let sorted = rows.enumerated().sorted { a, b in
            let x = a.element, y = b.element
            switch order {
            case .newest where Self.born(x) != Self.born(y): return Self.born(x) > Self.born(y)
            case .oldest where Self.born(x) != Self.born(y): return Self.born(x) < Self.born(y)
            case .due:
                let dx = x.due(calendar: calendar) ?? .distantFuture, dy = y.due(calendar: calendar) ?? .distantFuture
                if dx != dy { return dx < dy }
                // What holds the most work first (A-A17).
                let hx = held[x.id] ?? x.facts?.holds ?? 0, hy = held[y.id] ?? y.facts?.holds ?? 0
                if hx != hy { return hx > hy }
                let lx = x.level(now: now, calendar: calendar), ly = y.level(now: now, calendar: calendar)
                if lx != ly { return lx > ly }
                if Self.born(x) != Self.born(y) { return Self.born(x) > Self.born(y) }
            default: break
            }
            return a.offset < b.offset
        }.map(\.element)
        return InboxList.ordered(sorted)
    }

    public enum Day: Int, CaseIterable {
        case today, yesterday, week, older
        var label: String { ["Today", "Yesterday", "Last 7 days", "Older"][rawValue] }
    }

    /// By whole days of the person's own.
    public func day(_ date: Date) -> Day {
        let start = calendar.startOfDay(for: now)
        if date >= start { return .today }
        func back(_ days: Int) -> Date { calendar.date(byAdding: .day, value: -days, to: start) ?? start }
        return date >= back(1) ? .yesterday : date >= back(6) ? .week : .older
    }

    public func groups(_ rows: [Row], _ view: InboxView) -> [Group] {
        guard !rows.isEmpty else { return [] }
        var out: [Group] = []
        func add(_ id: String, _ title: String, _ tone: InboxList.Section.Tone, _ rows: [Row]) {
            if !rows.isEmpty { out.append(Group(id: id, title: title, tone: tone, rows: ordered(rows, view.order))) }
        }
        func named(_ prefix: String, _ name: (Row) -> String) {
            let order = ordered(rows, view.order).map(name).reduce(into: [String]()) { if !$0.contains($1) { $0.append($1) } }
            for key in order { add("\(prefix):\(key)", key, .plain, rows.filter { name($0) == key }) }
        }
        switch view.grouping {
        case .kind:
            let due = rows.filter { $0.due(calendar: calendar) != nil }
            let rest = rows.filter { $0.due(calendar: calendar) == nil }
            add("now", "Decide now", .decide, due)
            add("decide", "Decide", .decide, rest.filter { $0.ask == .decide })
            add("do", "Do", .do, rest.filter { $0.ask == .do })
            add("know", "Nobody is on it", .bad, rest.filter { $0.ask == .know })
        case .when: for day in Day.allCases { add("when:\(day.rawValue)", day.label, .plain, rows.filter { self.day(Self.born($0)) == day }) }
        case .level:
            for level in AttentionLevel.allCases.reversed() {
                add("level:\(level.rawValue)", level.label, .plain, rows.filter { $0.level(now: now, calendar: calendar) == level })
            }
        case .project: named("project", \.project)
        case .agent: named("agent") { $0.facts?.route?.kind == ItemRoute.State.none ? "Nobody" : $0.agent }
        case .source: for source in AttentionSource.allCases { add("source:\(source.rawValue)", source.label, .plain, rows.filter { $0.source == source }) }
        case .task:
            // One group a task while any of what it asks is open, gone with the last (A-U11).
            let order = ordered(rows, view.order).compactMap(Self.task).reduce(into: [String]()) { if !$0.contains($1) { $0.append($1) } }
            for key in order {
                let mine = rows.filter { Self.task($0) == key }
                add("task:\(key)", "Task \(key) · \(mine.count) left", .plain, mine)
            }
            add("task:-", "About no task", .plain, rows.filter { Self.task($0) == nil })
        case .none: add("all", "Everything", .plain, rows)
        }
        return out
    }

    /// The task a row asks for: the run's that asked it, else the work that waits on it.
    public static func task(_ row: Row) -> String? { row.facts?.request?.task ?? row.facts?.task }

    /// What is drawn of each, within `limit` rows in all: a folded one costs nothing.
    public static func reveal(_ sizes: [(id: String, count: Int, folded: Bool)], limit: Int) -> (shown: [String: Int], more: Bool) {
        var left = limit, more = false, shown: [String: Int] = [:]
        for size in sizes {
            guard !size.folded else {
                shown[size.id] = 0
                continue
            }
            let taken = min(size.count, max(0, left))
            shown[size.id] = taken
            left -= taken
            if taken < size.count { more = true }
        }
        return (shown, more)
    }
}

/// What left To do without the person, told once, over the list (A-A12).
public struct InboxReceipt: Sendable, Equatable, Identifiable {
    public var id: String
    public var text: String
    public var small: String
    /// Older than a day: drawn faint, and not taken away (A-U11).
    public var faded = false

    public static let shown = 20
    public static let life: TimeInterval = 7 * 86400
    public static let fadesAfter: TimeInterval = 86400

    /// Closed by an agent or by a rule, asked of the person, and never answered by them.
    public static func of(_ rows: [RegistroInboxJSON.RowPayload], put: Set<String>, now: Date, calendar: Calendar) -> [InboxReceipt] {
        let words = ItemWords(now: now, calendar: calendar)
        return rows.filter { row in
            guard row.view == .done, row.group == .closed, row.ask != .know, !put.contains(row.id), row.facts?.answer == nil,
                  let settled = row.facts?.settled, ["agent", "rule"].contains(settled.by), now.timeIntervalSince(settled.at) <= life else { return false }
            return !(row.facts?.thread ?? []).contains { $0.message.by == "you" }
        }
        .sorted { InboxList.doneAt($0) > InboxList.doneAt($1) }.prefix(shown).map { row in
            let settled = row.facts?.settled
            let who = settled?.by == "rule" ? "A rule" : settled?.name ?? row.agent
            let at = "at " + words.when(settled?.at ?? row.time)
            let verb = row.closeReason == CloseReason.superseded.rawValue ? "withdrew" : "settled"
            return InboxReceipt(id: row.id, text: "\(who) \(verb) \"\(row.title)\" for you",
                                small: row.facts?.result.map { PlainText.line($0) + ", " + at } ?? at,
                                faded: now.timeIntervalSince(settled?.at ?? row.time) > fadesAfter)
        }
    }
}
