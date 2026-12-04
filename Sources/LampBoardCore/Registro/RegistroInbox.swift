import Foundation

/// The Inbox (§4.2): one page, a line at the top, three fixed sections and the
/// History. Computed from the Registro at a moment, never stored.
public struct RegistroInbox: Sendable {

    public enum Section: String, Sendable, CaseIterable { case broken, needsYou, fyi, history }

    public enum Mark: String, Sendable { case red, amber, grey, hollow, green }

    public struct Row: Sendable, Hashable {
        public var id: String
        public var section: Section
        public var mark: Mark
        public var title: String
        public var project: String
        public var account: String
        public var count: Int
        public var phase: ProblemPhase?
        public var deadline: Date?
        /// The director had not seen it when it reached the person (Q8b).
        public var directorUnseen: Bool
        public var directorNote: String?
        public var ownerGoneTo: String?
        /// The one time on the right: the deadline, the start of a problem,
        /// the birth of an item, the closing in History.
        public var time: Date
        public var closeReason: CloseReason?
        /// What the detail shows and the buttons offer.
        public var detail: String?
        public var options: [ItemOption]
        public var actClass: ActClass?
        public var actParts: [String]
        public var via: String
        public var kind: ItemKind
        public var verified: Bool
        /// How far the person's answer got, for a closed item that carried one.
        public var delivery: ItemDelivery?
        /// Where it stands in the new Inbox.
        public var place: ItemPlace?
        /// What its page draws and what can be done to it.
        public var facts: ItemFacts?
    }

    public struct Context: Sendable {
        public var now: Date
        /// The last real beat of `lampd` and its collector.
        public var heartbeat: Date?
        /// Projects whose director has not answered for its limit.
        public var directorsDown: Set<String>
        /// Projects whose proposals this machine runs at their deadline.
        public var runs: Set<String>
        /// STOP is on.
        public var stopped: Bool
        /// The language the person chose for what agents write to them.
        public var language: String?
        /// Where the person's words about an item go, as this machine knows it;
        /// nil where no machine is asked.
        public var route: @Sendable (RegistroState.Entry) -> ItemRoute?
        /// The agents of a project an item can be given to here.
        public var targets: @Sendable (String) -> [GiveTarget]
        /// The form an item asks with, as this machine keeps it.
        public var request: @Sendable (RegistroState.Entry) -> RequestFacts?
        /// How many tasks wait on an item (A-A17).
        public var holds: @Sendable (RegistroState.Entry) -> Int
        /// Whether `lampd` sealed the card's step (`RegistroItem.stepProof`); only `lampd` can tell.
        public var proven: @Sendable (RegistroItem) -> Bool
        /// Items not shown: an older confirmation a newer one of the same asker replaces (A-A23).
        public var hidden: Set<String> = []
        /// A request addressed to an agent that can be woken (A-I21): it waits on that agent, and the
        /// person sees it in Waiting; one whose agent is paused or gone is the person's again.
        public var withAgent: @Sendable (RegistroState.Entry) -> Bool
        /// The directors `lampd` wakes here, as `project/role` (Org chart, executor on): a problem
        /// meant for one is its own first, as a role's block is (G6).
        public var directors: Set<String> = []
        /// Every piece of work that waited on the item is closed (A-A05): «Task closed».
        public var taskClosed: @Sendable (RegistroState.Entry) -> Bool = { _ in false }
        /// The task that waits on the item, by id (A-U11).
        public var task: @Sendable (RegistroState.Entry) -> String? = { _ in nil }
        /// Its work and what it made, as this machine's store has them (A-A18, A-W02).
        public var review: @Sendable (RegistroState.Entry) -> ItemReview? = { _ in nil }
        /// The pictures this machine keeps with the item, oldest first (A-A26).
        public var files: @Sendable (RegistroState.Entry) -> [ItemFile] = { _ in [] }
        /// Where a role's blocked item stands on its reporting line (T-C15); nil where nobody knows
        /// the line, and the director alone is its filter (Q8).
        public var escalation: @Sendable (RegistroState.Entry) -> EscalationLine.Place? = { _ in nil }
        /// The role that watches this work and the person's words for it (A-M15), as lampd keeps them.
        public var watch: @Sendable (RegistroState.Entry) -> (role: String, words: String?)? = { _ in nil }
        /// The first conversation an item is, by its task, while it waits on the person (J2).
        public var interview: @Sendable (RegistroState.Entry) -> String? = { _ in nil }

        public init(now: Date, heartbeat: Date?, directorsDown: Set<String> = [], runs: Set<String> = [], stopped: Bool = false, language: String? = nil,
                    route: @escaping @Sendable (RegistroState.Entry) -> ItemRoute? = { _ in nil },
                    targets: @escaping @Sendable (String) -> [GiveTarget] = { _ in [] },
                    holds: @escaping @Sendable (RegistroState.Entry) -> Int = { _ in 0 },
                    request: @escaping @Sendable (RegistroState.Entry) -> RequestFacts? = { _ in nil },
                    proven: @escaping @Sendable (RegistroItem) -> Bool = { _ in false },
                    withAgent: @escaping @Sendable (RegistroState.Entry) -> Bool = { _ in false }) {
            self.withAgent = withAgent
            self.now = now
            self.heartbeat = heartbeat
            self.directorsDown = directorsDown
            self.runs = runs
            self.stopped = stopped
            self.language = language
            self.route = route
            self.targets = targets
            self.request = request
            self.holds = holds
            self.proven = proven
        }
    }

    /// A question the net found in the text goes back to its agent first; the
    /// person sees it only if the agent has not asked properly by then (I5).
    public static let netDelay: TimeInterval = 30 * 60
    /// The director's window on a step only the person can take (Q8b).
    public static let directorWindow: TimeInterval = 30 * 60
    /// The key of a liveness finding's card (WorkGraph.key).
    public static let livenessPrefix = "harness_liveness:"
    /// A product bug a watchdog filed, with what shows it (A-M14): found, not suspected, and the person's.
    public static let watchdogBugPrefix = "watchdog:bug:"
    /// A role in error (lampd's attention card): the person's to clear, at once (red 7, G6 aside).
    public static let roleErrorPrefix = "attention:role-error:"

    /// Found, not suspected: nothing probes it, it is never «being checked».
    static func isFound(_ item: RegistroItem) -> Bool {
        guard let key = item.identityKey else { return false }
        return [livenessPrefix, watchdogBugPrefix, roleErrorPrefix].contains { key.hasPrefix($0) }
    }
    /// A beat older than this, and the top line says it can't check.
    public static let heartbeatLimit: TimeInterval = 10 * 60

    public private(set) var rows: [Row] = []
    public let context: Context

    /// The rows no section of 2.6 holds and the new Inbox shows: put off.
    public private(set) var more: [Row] = []

    /// The events its state was folded from (A-U17).
    public private(set) var folded = 0

    public init(state: RegistroState, context: Context) {
        self.context = context
        folded = state.folded
        var out: [Row] = []
        for entry in state.all where !context.hidden.contains(entry.item.id) {
            let route = context.route(entry)
            if var row = Self.row(entry, context, route: route) {
                Self.dress(&row, entry, context, route: route, state: state)
                out.append(row)
            } else if entry.isOpen, let until = entry.snoozedUntil, until > context.now,
                      var row = Self.row(entry, context, route: route, parked: true) {
                Self.dress(&row, entry, context, route: route, state: state)
                more.append(row)
            } else if entry.archive != nil {
                // Put away: asked by the page, unless words of theirs did not arrive.
                guard entry.isOpen, var row = Self.row(entry, context, route: route, parked: true) else { continue }
                Self.dress(&row, entry, context, route: route, state: state)
                if row.place?.view != ItemPlace.View.archived.rawValue { more.append(row) }
            } else if entry.isOpen, entry.snoozedUntil.map({ $0 <= context.now }) ?? true {
                // Not shown, and not forgotten: being checked, or with its
                // agent or its director first.
                if entry.item.kind == .problem { checking += 1 } else { pending += 1 }
            }
        }
        rows = Self.sorted(out)
        blocked = state.all.filter { Self.isBlocked($0, context) }.count
        relate(state)
        let joined = AttentionInbox.join(rows + more, state: state)
        (rows, more) = (Array(joined.prefix(rows.count)), Array(joined.dropFirst(rows.count)))
    }

    public static let relatedShown = 3

    /// The items of the same visit, each way, the ones in a view and not done.
    private mutating func relate(_ state: RegistroState) {
        let here = Set((rows + more).filter { $0.place?.view != ItemPlace.View.done.rawValue }.map(\.id))
        var pairs: [String: [String]] = [:]
        var visits: [String: [String: String]] = [:]
        for entry in state.all where here.contains(entry.item.id) {
            for other in entry.item.related ?? [] where here.contains(other) && other != entry.item.id {
                if let name = entry.item.visit?[other] {
                    visits[entry.item.id, default: [:]][other] = name
                    if state[other]?.item.visit?[entry.item.id] == nil { visits[other, default: [:]][entry.item.id] = name }
                }
                if pairs[entry.item.id]?.contains(other) != true { pairs[entry.item.id, default: []].append(other) }
                if pairs[other]?.contains(entry.item.id) != true { pairs[other, default: []].append(entry.item.id) }
            }
        }
        func with(_ row: Row) -> Row {
            var row = row
            let shown = pairs[row.id].map { Array($0.prefix(Self.relatedShown)) }
            row.facts?.related = shown
            row.facts?.visit = visits[row.id].map { all in all.filter { shown?.contains($0.key) == true } }
            return row
        }
        rows = rows.map(with)
        more = more.map(with)
    }

    /// Problems inside their silent wait, and questions with their agent or
    /// their director first: counted in the line under the headline.
    public private(set) var checking = 0
    public private(set) var pending = 0
    /// Stopped work with somebody on it: Waiting's page lists it, the machine counts it (A-U08).
    public private(set) var blocked = 0

    public func section(_ section: Section) -> [Row] { rows.filter { $0.section == section } }

    /// The one number: the badge, the Dock, the Inbox row. Every item with a
    /// deadline counts, whatever section holds it (I4).
    public var needsYouCount: Int {
        rows.filter { $0.section == .needsYou || ($0.section == .broken && $0.deadline != nil) }.count
    }

    public var brokenCount: Int { section(.broken).filter { $0.phase != .back }.count }

    /// «4 need you · 2 broken», or nothing to say.
    public var headline: String {
        var parts: [String] = []
        if needsYouCount > 0 { parts.append("\(needsYouCount) need\(needsYouCount == 1 ? "s" : "") you") }
        if brokenCount > 0 { parts.append("\(brokenCount) broken") }
        return parts.isEmpty ? "Nothing waits for you" : parts.joined(separator: " · ")
    }

    /// The beat under the headline: true when the checks have stopped (B4).
    public var cantCheck: Bool {
        guard let beat = context.heartbeat else { return true }
        return context.now.timeIntervalSince(beat) > Self.heartbeatLimit
    }

    // MARK: - One entry

    static func dress(_ row: inout Row, _ entry: RegistroState.Entry, _ context: Context, route: ItemRoute?, state: RegistroState? = nil) {
        let trip = ItemTrip.of(entry, route: route, now: context.now)
        let asked = context.request(entry).flatMap { Engine.RequestKind(rawValue: $0.kind) }
        row.place = ItemPlace.of(entry, trip: trip, inHand: route?.kind == .live, withAgent: entry.isOpen && context.withAgent(entry),
                                 historical: asked.map { RequestStanding.isHistorical(entry, kind: $0) } ?? false, now: context.now)
        row.facts = ItemFacts.of(entry, row: row, context, route: route, trip: trip)
        // Who it is in front of, and why (A-A07); a card's words, short (A-A26).
        let project = entry.item.owner.project
        let director = context.directors.first { $0.hasPrefix(project + "/") }.map { String($0.dropFirst(project.count + 1)) }
        let audience = ItemAudience.of(entry, in: state ?? RegistroState(), addressee: context.request(entry)?.addressee, director: director)
        row.facts?.whyYou = audience.reason == .none ? nil : audience.reason.rawValue
        if case .role(let key) = audience.who { row.facts?.audience = key }
        row.facts?.excerpt = AttentionExcerpt.of(entry.item.source.via == "lampd" ? entry.item.detail : PersonsWords.body(entry.item))
        row.facts?.task = context.task(entry)
        if let place = context.escalation(entry) {
            row.facts?.passedUp = EscalationLine.words(place, from: entry.item.owner.role)
            row.facts?.passedTo = place.role
        }
        // Its real pictures, never the names it asks of the person (A-A26).
        let pictures = Self.pictures(entry, kept: context.files(entry))
        let drawn = Array(pictures.prefix(AttentionExcerpt.images))
        row.facts?.pictures = drawn.isEmpty ? nil : drawn
        row.facts?.images = drawn.isEmpty ? nil : drawn.map(\.name)
        row.facts?.pictureCount = pictures.count > drawn.count ? pictures.count : nil
        firstConversation(&row, entry, context)
        // What comes of the person's own word says so (J4): its machine's word, or the work's own.
        let fromYou = Self.fromYourYes(entry, review: row.facts?.review)
        if let fromYou { row.facts?.fromYou = fromYou }
        // Work handed over for a look waits on the one person who looks: To do, at once (A-A18).
        if entry.isOpen, entry.archive == nil, entry.snoozedUntil.map({ $0 <= context.now }) ?? true, row.facts?.review?.awaitsVerdict == true {
            row.place = ItemPlace(.decide, .todo, .decide)
            // And in its section too, where the text Inbox and the Mac read it: what waits for the
            // person, not news (Paperclip's stalled review is with what waits for the board).
            if row.section == .fyi { row.section = .needsYou; row.mark = .amber }
        } else if fromYou != nil {
            fileFromYourYes(&row, entry, context)
        } else if entry.isOpen, entry.item.kind == .decided, row.place?.group == ItemPlace.Group.told.rawValue, let review = row.facts?.review {
            // A decision of the agents' that is work given to a role is no news (J4): while a role has it, it is with
            // its agent; done, or what it made there to look at, it waits on the person, never filed as decided for them.
            let going = Set([WorkState.backlog, .todo, .inProgress, .blocked].map(\.rawValue))
            let made = review.products.contains { [ProductState.active, .readyForReview].map(\.rawValue).contains($0.status) }
            if let work = review.work, going.contains(work) {
                row.place = ItemPlace(.know, .waiting, .agent)
            } else if review.work == WorkState.done.rawValue || (review.work == nil && made) {
                row.place = ItemPlace(.know, .todo, .know)
                if row.section == .fyi { row.section = .needsYou; row.mark = .amber }
            }
        }
    }

    /// The person's word an item of the agents' comes from, by id (J4): written on it by `lampd`, or
    /// traced by its machine through the work it is part of. Only what the agents tell: a question
    /// or a step of theirs asks the person anyway.
    static func fromYourYes(_ entry: RegistroState.Entry, review: ItemReview?) -> String? {
        guard entry.item.author != "you", [.decided, .delivered, .readyToTry].contains(entry.item.kind) else { return nil }
        return entry.item.origin ?? review?.fromYou
    }

    /// What the person said yes to comes back to them to look at (J4), never as news decided for them.
    /// Upstream the onboarding child's own run marks it done and the first task, woken by its
    /// completion, reports the result in the person's conversation; here the result itself is theirs
    /// to look at: while its role has it, it is with its agent; done, or with what it made, it is in To do.
    static func fileFromYourYes(_ row: inout Row, _ entry: RegistroState.Entry, _ context: Context) {
        let review = row.facts?.review
        let made = review?.products.contains { [ProductState.active, .readyForReview].map(\.rawValue).contains($0.status) } == true || !entry.item.products.isEmpty
        func toDo() {
            row.place = ItemPlace(.know, .todo, .know)
            if row.section == .fyi || row.section == .history { row.section = .needsYou; row.mark = .amber }
        }
        if let closed = entry.closed {
            if entry.isPending { return }
            let person = entry.settledBy == "you" || entry.closedBy == "you" || [.answered, .undone, .archived].contains(closed.reason)
            let ended = [.resolved, .done, .verified, .acceptedUnverified].contains(closed.reason)
            // Said done by its own role: theirs to look at until they have seen it; then done, as done.
            if ended, !person, entry.resultSeenAt == nil, entry.archive == nil { return toDo() }
            if row.place?.group == ItemPlace.Group.told.rawValue { row.place = ItemPlace(.know, .done, .closed) }
            return
        }
        guard entry.archive == nil, entry.snoozedUntil.map({ $0 <= context.now }) ?? true else { return }
        let going = Set([WorkState.backlog, .todo, .inProgress, .blocked].map(\.rawValue))
        if let work = review?.work, going.contains(work) { row.place = ItemPlace(.know, .waiting, .agent); return }
        if review?.work == WorkState.done.rawValue || made { return toDo() }
        if review?.work == WorkState.cancelled.rawValue { return }
        row.place = ItemPlace(.know, .waiting, .agent)
    }

    // theirs: server/src/services/attention.ts#issueImageMap at dadbc495
    /// The pictures kept with an item, oldest first, each named as the message that brought
    /// it named it; where the machine says nothing of its files, the conversation's own.
    static func pictures(_ entry: RegistroState.Entry, kept: [ItemFile]) -> [ItemFile] {
        var said: [ItemFile] = [], seen: Set<String> = []
        for file in entry.thread.flatMap({ $0.message.files ?? [] }) where seen.insert(file.id).inserted { said.append(file) }
        let named = Dictionary(said.map { ($0.id, $0.name) }, uniquingKeysWith: { first, _ in first })
        let all = kept.isEmpty ? said : kept.map { file in
            var file = file
            if let name = named[file.id] { file.name = name }
            return file
        }
        return all.filter { $0.type.hasPrefix("image/") }
    }

    /// One entry as the new Inbox shows it, whatever its age: a page of the history.
    public static func row(_ entry: RegistroState.Entry, context: Context) -> Row? {
        let route = context.route(entry)
        guard var row = row(entry, context, route: route, parked: entry.isOpen && entry.archive != nil) else { return nil }
        dress(&row, entry, context, route: route)
        return row
    }

    /// - Parameter parked: one put off, as it would stand were it not.
    static func row(_ entry: RegistroState.Entry, _ context: Context, route: ItemRoute?, parked: Bool = false) -> Row? {
        let item = entry.item
        let now = context.now
        var row = Row(id: item.id, section: .fyi, mark: .grey, title: PlainText.line(item.title), project: item.owner.project,
                      account: item.account, count: entry.count, phase: nil, deadline: item.deadline,
                      directorUnseen: false, directorNote: entry.directorNote,
                      ownerGoneTo: entry.ownerGoneTo, time: entry.openedAt, closeReason: nil,
                      // What a machine wrote of a failure may hold a key of it (A-A35).
                      detail: item.source.via == "lampd" ? item.detail.map(SecretRedaction.diagnostic) : PersonsWords.body(item),
                      options: item.options.map { option in var option = option; option.id = entry.rowId(option); return option }, actClass: item.act?.actClass,
                      // What silence would approve, as it would run: the command
                      // and its folder, not only the agent's words (finding 6).
                      actParts: item.act?.parts.map { part in
                          var line = part.summary
                          if let command = part.command { line += ": `\(command)`" + (part.cwd.map { " in \($0)" } ?? "") }
                          return line + " (\(part.actClass.label))"
                      } ?? [],
                      via: item.source.via, kind: item.kind, verified: item.verified)

        if let closed = entry.closed {
            // Joined to another: it is a sign of it, and shown there.
            if entry.joinedTo != nil { return nil }
            // A problem that never showed is not news either (§3.3).
            if item.kind == .problem, closed.reason == .recovered, !entry.probe.confirmedBroken, entry.count == 1,
               entry.probe.episodes.allSatisfy({ $0.end.timeIntervalSince($0.start) < ProbeTrack.grace }),
               !entry.probe.flapping(now: closed.at) {
                return nil
            }
            // Nor one its director mended inside its window: it never reached the person (G6).
            if item.kind == .problem, closed.reason == .recovered, forDirector(entry, context), !pastDirector(entry, now: closed.at) { return nil }
            row.section = .history
            row.time = closed.at
            row.closeReason = closed.reason
            row.deadline = nil
            row.delivery = ItemDelivery.of(entry, route: route, now: now)
            // The person's answer did not arrive: it stays in front of them.
            if let delivery = row.delivery, delivery.kind == .stuck {
                row.section = .needsYou
                row.mark = .red
                row.options = []
                row.actClass = nil
                row.actParts = []
                let said = closed.reason == .undone ? "Your undo" : entry.answer.map { "Your answer \"\(ItemLog.label($0, entry))\"" } ?? "Your answer"
                row.detail = "\(said) did not arrive. \(delivery.why ?? "")"
                return row
            }
            if item.kind == .blocked { return nil }
            return row
        }
        if !parked, entry.archive != nil { return nil }
        if !parked, let until = entry.snoozedUntil, until > now { return nil }

        switch item.kind {
        case .problem:
            // A liveness finding is found, not suspected: the walk is its own check, so it is never
            // «being checked» (Paperclip lists it in the board's inbox as found), and nobody is woken by it.
            // A watchdog's product bug the same: found with its evidence, nothing probes it (red 5).
            // theirs: server/src/routes/issues.ts#resolveTaskWatchdogProductBugFollowUp at dadbc495
            let found = Self.isFound(item)
            let phase = found ? .broken : entry.probe.phase(now: now, every: item.probeEvery, closed: false)
            guard phase != .checking else { return nil }
            // The director's to work first: the person's only when it stays broken past the director's window (G6).
            if Self.forDirector(entry, context), !Self.pastDirector(entry, now: now) { return nil }
            row.section = .broken
            row.phase = phase
            row.mark = phase == .back ? .green : (phase == .cantTell ? .hollow : .red)
            row.time = entry.probe.downSince ?? entry.openedAt
            return row
        case .question, .onlyYou, .roleProposal, .quotaExhausted:
            if item.source.via == "net", now.timeIntervalSince(entry.openedAt) < netDelay { return nil }
            // Another agent's to answer first: in Waiting, not in front of the person.
            if item.kind == .question, context.withAgent(entry) {
                row.section = .fyi
                return row
            }
            row.section = .needsYou
            row.mark = .amber
            if let deadline = item.deadline { row.time = deadline }
            return row
        case .blocked:
            // To the director, never the Inbox; only a step only the person can
            // take reaches them, after the director's window, or at once with
            // a deadline when the director is down.
            guard item.gesture else {
                // Up the role's reporting line, a manager after the other; at the top, the person (T-C15).
                guard context.escalation(entry)?.withPerson == true else { return nil }
                row.section = .needsYou
                row.mark = .amber
                return row
            }
            let down = context.directorsDown.contains(item.owner.project)
            if down {
                guard item.deadline != nil else { return nil }
                row.directorUnseen = entry.directorNote == nil
            } else if now.timeIntervalSince(entry.openedAt) < directorWindow {
                return nil
            }
            row.section = .needsYou
            row.mark = .amber
            if let deadline = item.deadline { row.time = deadline }
            return row
        case .decided, .delivered, .readyToTry:
            row.section = .fyi
            row.mark = .grey
            return row
        }
    }

    /// A problem a director `lampd` wakes is meant for: suggested to it, or written as its own.
    static func forDirector(_ entry: RegistroState.Entry, _ context: Context) -> Bool {
        // Work blocked with nobody to move it is the person's at once, whoever it names (E-R13,
        // E-R14): Paperclip lists a liveness finding in the board's inbox with its owner, and
        // never waits on that owner first.
        if entry.item.identityKey?.hasPrefix(Self.livenessPrefix) == true { return false }
        // A role's error is the person's to clear (`role clear`), and theirs shows it on the board at once (red 7).
        if entry.item.identityKey?.hasPrefix(Self.roleErrorPrefix) == true { return false }
        let project = entry.item.owner.project
        let named = [entry.item.owner.role, entry.item.suggested].compactMap { $0 }.map { $0.contains("/") ? $0 : "\(project)/\($0)" }
        return named.contains { $0.hasPrefix(project + "/") && context.directors.contains($0) }
    }

    /// Broken longer than the director's window, now or in a drop of its life (G6).
    static func pastDirector(_ entry: RegistroState.Entry, now: Date) -> Bool {
        if let since = entry.probe.brokenSince(now: now), now.timeIntervalSince(since) >= directorWindow { return true }
        // A drop that ended: as long as it was Broken.
        return entry.probe.episodes.contains { episode in
            let broken = episode.start.addingTimeInterval(ProbeTrack.grace)
            return episode.end.timeIntervalSince(entry.probe.brokenAt.map { max($0, episode.start) } ?? broken) >= directorWindow
        }
    }

    static func sorted(_ rows: [Row]) -> [Row] {
        func rank(_ phase: ProblemPhase?) -> Int {
            switch phase { case .broken?: return 0; case .cantTell?: return 1; case .back?: return 2; default: return 3 }
        }
        return rows.sorted { a, b in
            if a.section != b.section {
                return Section.allCases.firstIndex(of: a.section)! < Section.allCases.firstIndex(of: b.section)!
            }
            switch a.section {
            case .broken:
                if rank(a.phase) != rank(b.phase) { return rank(a.phase) < rank(b.phase) }
                return a.time < b.time
            case .needsYou:
                // By deadline, soonest first; then the oldest.
                switch (a.deadline, b.deadline) {
                case let (x?, y?): return x < y
                case (_?, nil): return true
                case (nil, _?): return false
                default: return a.time < b.time
                }
            case .fyi:
                if a.project != b.project { return a.project < b.project }
                return a.time > b.time
            case .history:
                return a.time > b.time
            }
        }
    }

    // MARK: - What a gesture may do

    /// «Clear all» in FYI leaves «Shipped, unverified»: it leaves only by its
    /// probe or by «Accept unverified» (I14).
    public static func clearable(_ entry: RegistroState.Entry) -> Bool {
        switch entry.item.kind {
        case .delivered: return entry.closed == nil && entry.item.verified
        case .decided, .readyToTry: return entry.closed == nil
        default: return false
        }
    }
}

/// The Inbox as the apps read it from `lampd inbox --json` and, later, over
/// `v1`: the headline, the beat, and the rows in order.
public enum RegistroInboxJSON {

    public struct Payload: Codable, Sendable, Equatable {
        public var headline: String
        public var needsYou: Int
        public var broken: Int
        public var cantCheck: Bool
        public var heartbeat: Date?
        public var rows: [RowPayload]
        /// Problems inside their silent wait; questions with their agent or
        /// director first; STOP on. Absent from an older `lampd`.
        public var checking: Int?
        public var pending: Int?
        public var stopped: Bool?
        /// The new Inbox's (docs/10): the rows no section here holds, the counts,
        /// and what this machine takes. Absent from an older `lampd`.
        public var more: [RowPayload]?
        public var counts: Counts?
        public var can: [String]?
        /// The language agents write in, as the person chose it here: `system`, a tag.
        public var language: String?
        /// This machine's sequence: the Registro's events read for it. A client keeps the newest
        /// of a machine and drops a late, older one, which would bring an answered row back (A-U17).
        public var seq: Int?
        /// Whether agents may put the person's cards away here, and the roles they may name (D420).
        public var tidy: InboxTidy.Policy?
        public var tidyRoles: [String]?
    }

    public struct Counts: Codable, Sendable, Equatable {
        public var decide = 0, `do` = 0, know = 0
        /// Minutes the person was told they take.
        public var minutes = 0
        public var stuck = 0, agent = 0, check = 0, later = 0
        /// Stopped work with somebody on it, listed by Waiting's page; nil from a `lampd` before it (A-U08).
        public var blocked: Int?
        public init() {}

        /// The badge: all of To do.
        public var todo: Int { decide + self.do + know }

        public init(_ rows: [RowPayload]) {
            self.init()
            for row in rows {
                // Nothing new in it, or goes on by itself: not asked of the person (D353).
                if row.isQuiet { continue }
                switch row.place.map({ ($0.view, $0.group) }) {
                case ("todo", "decide")?: decide += 1; minutes += row.facts?.estimate ?? 0
                case ("todo", "do")?: self.do += 1; minutes += row.facts?.estimate ?? 0
                case ("todo", "know")?: know += 1
                case ("waiting", "stuck")?: stuck += 1
                case ("waiting", "agent")?: agent += 1
                case ("waiting", "check")?: check += 1
                case ("waiting", "later")?: later += 1
                default: break
                }
            }
        }

        static func + (a: Counts, b: Counts) -> Counts {
            var out = a
            out.decide += b.decide; out.do += b.do; out.know += b.know; out.minutes += b.minutes
            out.stuck += b.stuck; out.agent += b.agent; out.check += b.check; out.later += b.later
            if a.blocked != nil || b.blocked != nil { out.blocked = (a.blocked ?? 0) + (b.blocked ?? 0) }
            return out
        }
    }

    /// What this `lampd` takes beyond 2.6: a button whose word is missing is not drawn.
    public static let can = ["say", "files", "trip", "done", "spoke", "language", "version", "request", CardStep.can, CardStep.dropCan, "archive", "runs"]

    public struct RowPayload: Codable, Sendable, Equatable {
        public var id: String
        public var section: String
        public var mark: String
        public var title: String
        public var project: String
        public var account: String
        public var count: Int
        public var phase: String?
        public var deadline: Date?
        public var time: Date
        /// Always false since D196: an app of 2.6 needs the key.
        public var maybeAnswered: Bool
        public var directorUnseen: Bool
        public var directorNote: String?
        public var ownerGoneTo: String?
        public var closeReason: String?
        public var detail: String?
        public var options: [ItemOption]?
        public var actClass: String?
        public var actParts: [String]?
        public var via: String?
        public var kind: String?
        public var verified: Bool?
        /// The item's page (`ItemFacts`); absent from an older `lampd`.
        public var facts: ItemFacts?
        /// Where it stands in the new Inbox; absent from an older `lampd`.
        public var place: ItemPlace?
    }

    /// The History a payload carries: the latest this many, of the last week.
    /// The rest stays in the file; a line on the Mac's link is at most 1 MiB
    /// (review, finding 2).
    public static let historyCarried = 50
    public static let historyAge: TimeInterval = 7 * 24 * 3600

    public static func payload(_ inbox: RegistroInbox) -> Payload {
        let recent = inbox.rows.filter { $0.section == .history && inbox.context.now.timeIntervalSince($0.time) <= historyAge }
            .prefix(historyCarried)
        let kept = inbox.rows.filter { $0.section != .history } + recent
        // Waiting is not a history: what an agent still has travels at any age.
        let carried = Set(kept.map(\.id))
        let waiting = inbox.rows.filter { $0.section == .history && $0.place?.view == ItemPlace.View.waiting.rawValue && !carried.contains($0.id) }
        let all = kept.map(row) + (inbox.more + waiting).map(row)
        var counts = Counts(all)
        counts.blocked = inbox.blocked > 0 ? inbox.blocked : nil
        // What is folded goes last, and past the bound it is asked by the page.
        let old = waiting.filter { $0.place?.folded != true } + waiting.filter { $0.place?.folded == true }
        let rows = fit(kept.map(row)), more = fit((inbox.more + old.prefix(waitingCarried)).map(row))
        return Payload(headline: inbox.headline, needsYou: inbox.needsYouCount, broken: inbox.brokenCount,
                cantCheck: inbox.cantCheck, heartbeat: inbox.context.heartbeat,
                rows: rows, checking: inbox.checking, pending: inbox.pending, stopped: inbox.context.stopped ? true : nil,
                more: more.isEmpty ? nil : more, counts: counts, can: can, language: inbox.context.language, seq: inbox.folded)
    }

    /// Whether `next` from a machine may take the place of what is known of it: not when it is older (A-U17).
    /// A payload with no sequence comes from a `lampd` that predates it, and is taken.
    public static func newer(_ next: Payload, than known: Payload?) -> Bool {
        guard let seq = next.seq, let was = known?.seq else { return true }
        return seq >= was
    }

    /// Waiting rows older than the history carried, at most this many: the rest by
    /// the page (`DoneQuery.view`). A line of the Mac's link is at most 1 MiB.
    public static let waitingCarried = 80
    /// The words of all the conversations a payload carries, in bytes.
    static let threadBudget = 200_000

    /// The conversations cut until they fit: fewer messages, then shorter ones.
    static func fit(_ rows: [RowPayload]) -> [RowPayload] {
        func size(_ rows: [RowPayload]) -> Int {
            rows.reduce(0) { $0 + ($1.facts?.thread ?? []).reduce(0) { $0 + $1.message.text.utf8.count + 250 } }
        }
        var out = rows
        for (messages, letters) in [(6, 1500), (3, 600), (1, 200), (0, 0)] where size(out) > threadBudget {
            out = out.map { row in
                var row = row
                let words = row.facts?.thread
                row.facts?.thread = messages == 0 ? nil : words?.suffix(messages).map { word in
                    var word = word
                    if word.message.text.count > letters { word.message.text = word.message.text.prefix(letters) + "…" }
                    return word
                }
                return row
            }
        }
        return forms(out)
    }

    /// The forms of the rows until they fit, the first rows' first: the rest by `item.request`.
    static func forms(_ rows: [RowPayload]) -> [RowPayload] {
        var left = RequestFacts.payloadBudget
        return rows.map { row in
            guard let request = row.facts?.request else { return row }
            var row = row
            left -= request.size
            if left < 0 { row.facts?.request = request.bare }
            return row
        }
    }

    public static func row(_ row: RegistroInbox.Row) -> RowPayload {
        RowPayload(id: row.id, section: row.section.rawValue, mark: row.mark.rawValue, title: row.title,
                   project: row.project, account: row.account, count: row.count, phase: row.phase?.rawValue,
                   deadline: row.deadline, time: row.time, maybeAnswered: false,
                   directorUnseen: row.directorUnseen, directorNote: row.directorNote,
                   ownerGoneTo: row.ownerGoneTo, closeReason: row.closeReason?.rawValue,
                   detail: row.detail, options: row.options.isEmpty ? nil : row.options,
                   actClass: row.actClass?.label, actParts: row.actParts.isEmpty ? nil : row.actParts,
                   via: row.via, kind: row.kind.rawValue, verified: row.kind == .delivered ? row.verified : nil,
                   facts: row.facts, place: row.place)
    }

    public static func encode(_ inbox: RegistroInbox) -> String {
        let encoder = JSONEncoder()
        encoder.dateEncodingStrategy = .iso8601
        encoder.outputFormatting = [.sortedKeys, .withoutEscapingSlashes]
        guard let data = try? encoder.encode(payload(inbox)) else { return "{}" }
        return String(decoding: data, as: UTF8.self)
    }
}

extension RegistroInboxJSON {

    /// An Inbox that says only that it cannot check: the machines that keep a
    /// Registro did not answer. Never an empty green (second review, finding 10).
    public static func cantCheck() -> Payload {
        Payload(headline: "Can't check", needsYou: 0, broken: 0, cantCheck: true, heartbeat: nil, rows: [])
    }

    /// One Inbox from several machines' (the person sees everything, Q9): the
    /// rows together, each id prefixed with its machine so two machines' items
    /// never collide, the counts added, and the beat the oldest of them — one
    /// machine that stopped checking makes the whole page say it can't.
    public static func merge(_ inboxes: [String: Payload]) -> Payload? {
        guard !inboxes.isEmpty else { return nil }
        var rows: [RowPayload] = []
        var needsYou = 0, broken = 0
        var cantCheck = false
        var beat: Date?
        var checking = 0, pending = 0, stopped = false
        func hosted(_ row: RowPayload, _ host: String) -> RowPayload {
            var row = row
            row.id = "\(host)/\(row.id)"
            let related = row.facts?.related
            row.facts?.related = related?.map { "\(host)/\($0)" }
            let visit = row.facts?.visit
            row.facts?.visit = visit.map { Dictionary($0.map { ("\(host)/\($0.key)", $0.value) }) { first, _ in first } }
            // One obligation's ids are the machine's too (A-A22).
            if var obligation = row.facts?.obligation {
                obligation.lead = "\(host)/\(obligation.lead)"
                obligation.evidence = obligation.evidence.map { var one = $0; one.id = "\(host)/\(one.id)"; return one }
                row.facts?.obligation = obligation
            }
            return row
        }
        var more: [RowPayload] = []
        var counts: Counts?
        var cans: [Set<String>] = []
        var languages: Set<String> = []
        var tidies: [InboxTidy.Policy] = []
        for host in inboxes.keys.sorted() {
            let inbox = inboxes[host]!
            needsYou += inbox.needsYou
            broken += inbox.broken
            cantCheck = cantCheck || inbox.cantCheck
            checking += inbox.checking ?? 0
            pending += inbox.pending ?? 0
            stopped = stopped || inbox.stopped == true
            more += (inbox.more ?? []).map { hosted($0, host) }
            if let own = inbox.counts { counts = (counts ?? Counts()) + own }
            cans.append(Set(inbox.can ?? []))
            if let language = inbox.language { languages.insert(language) }
            if let tidy = inbox.tidy, !tidies.contains(tidy) { tidies.append(tidy) }
            if let at = inbox.heartbeat { beat = beat.map { min($0, at) } ?? at } else { cantCheck = true }
            rows += inbox.rows.map { hosted($0, host) }
        }
        let order = ["broken", "needsYou", "fyi", "history"]
        rows.sort { a, b in
            let i = order.firstIndex(of: a.section) ?? 9, j = order.firstIndex(of: b.section) ?? 9
            if i != j { return i < j }
            if a.section == "broken" {
                // Red, then can't tell, then back: as one machine's Inbox sorts.
                let rank = ["broken": 0, "cant_tell": 1, "back": 2]
                let x = rank[a.phase ?? ""] ?? 3, y = rank[b.phase ?? ""] ?? 3
                if x != y { return x < y }
            }
            if a.section == "needsYou" {
                switch (a.deadline, b.deadline) {
                case let (x?, y?): return x < y
                case (_?, nil): return true
                case (nil, _?): return false
                default: break
                }
            }
            return a.section == "history" || a.section == "fyi" ? a.time > b.time : a.time < b.time
        }
        var parts: [String] = []
        if needsYou > 0 { parts.append("\(needsYou) need\(needsYou == 1 ? "s" : "") you") }
        if broken > 0 { parts.append("\(broken) broken") }
        return Payload(headline: parts.isEmpty ? "Nothing waits for you" : parts.joined(separator: " · "),
                       needsYou: needsYou, broken: broken, cantCheck: cantCheck, heartbeat: beat, rows: rows,
                       checking: checking, pending: pending, stopped: stopped ? true : nil,
                       more: more.isEmpty ? nil : more, counts: counts,
                       // Only what every machine takes.
                       can: cans.dropFirst().reduce(cans.first ?? []) { $0.intersection($1) }.sorted(),
                       // Said only where the machines agree.
                       language: languages.count == 1 ? languages.first : nil, tidy: tidies.count == 1 ? tidies.first : nil)
    }
}
