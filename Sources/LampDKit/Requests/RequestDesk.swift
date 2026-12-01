import Foundation
import LampBoardCore

/// The requests of the agents: filed, answered, left. One write of the store's each,
/// with what the Registro has to say of it in the same transaction (docs/11).
public struct RequestDesk {
    public let paths: LampDPaths
    /// Checks the patterns where they can be stopped (`PatternChild`).
    let patterns: ([PatternCheck]) -> String?

    /// What a target is at now.
    let reader: TargetReader

    public init(paths: LampDPaths, reader: TargetReader = TargetReader(), patterns: @escaping ([PatternCheck]) -> String? = { PatternChild.refusal($0) }) {
        self.paths = paths
        self.reader = reader
        self.patterns = patterns
    }

    public enum Filed: Equatable {
        /// Written; the older ones it took the place of.
        case written(replaced: [String])
        /// The same request, the same key: the item that asks it.
        case again(item: String)
        case refused(String)
    }

    // MARK: filed

    /// One to be filed: what it asks, and what `item new` would have written for it, its item first.
    public struct Filing {
        public var request: ItemRequest
        public var item: RegistroItem
        public var events: [RegistroEvent]
        public init(request: ItemRequest, item: RegistroItem, events: [RegistroEvent]) {
            self.request = request
            self.item = item
            self.events = events
        }
    }

    /// - Parameters:
    ///   - events: what `item new` would have written, its item first.
    ///   - asker: who runs it: only its own older ones are replaced, whatever the item says of its owner.
    public func file(_ request: ItemRequest, item: RegistroItem, events: [RegistroEvent], by asker: RequestAsker, now: Date) throws -> Filed {
        try file([Filing(request: request, item: item, events: events)], by: asker, now: now).first ?? .refused("nothing was asked")
    }

    /// Several in one write (A-D11): one refused, none is written.
    public func file(_ filings: [Filing], by asker: RequestAsker, now: Date) throws -> [Filed] {
        let registro = RegistroStore(paths: paths).state()
        let store = try Store.open(paths)
        var rows: [Engine.Request] = []
        var filings = filings.map(Self.unrouted)
        for at in filings.indices where !filings[at].request.reviews.isEmpty {
            switch try RequiredReviewDesk(paths: paths, reader: reader).bind(filings[at].request, project: filings[at].item.owner.project) {
            case .success(let bound): filings[at].request = bound
            case .failure(let no): return [.refused(no.why)]
            }
        }
        for filing in filings {
            switch try prepare(filing, store, registro, by: asker, now: now) {
            case .refused(let why): return [.refused(why)]
            case .row(let row): rows.append(row)
            }
        }
        let filed: [Filed]
        do {
            filed = try store.write { tx in try zip(filings, rows).map { try write($0, $1, registro, by: asker, tx, now: now) } }
        } catch let refused as NotProposed { return [.refused(refused.why)] }
        _ = try? store.flush([.registro])
        return filed
    }

    /// A request addressed to one agent goes to that agent, not through the director as a
    /// role's question to the person does (A-I21): its item is the question it was asked as.
    static func unrouted(_ filing: Filing) -> Filing {
        guard filing.request.addressee != nil, filing.item.kind == .blocked, filing.item.waiting == .question,
              case .created? = filing.events.first?.change else { return filing }
        var out = filing
        out.item.kind = .question
        out.item.waiting = nil
        out.item.gesture = false
        out.events[0] = RegistroEvent(at: filing.events[0].at, .created(out.item))
        return out
    }

    enum Prepared {
        case row(Engine.Request)
        case refused(String)
    }

    /// What is slow, or only read, before the write.
    func prepare(_ filing: Filing, _ store: Store, _ registro: RegistroState, by asker: RequestAsker, now: Date) throws -> Prepared {
        let item = filing.item, request = filing.request
        // The same item again by its identity is the Registro's own rule: the request is
        // the first one's, and a second row would have no item of its own.
        if let key = item.identityKey, let open = registro.all.last(where: { $0.item.identityKey == key && $0.isOpen }) {
            return .refused("\(open.item.id) asks this already under the same --identity: withdraw it first, or ask without --identity")
        }
        // Who may answer it, held as it was asked (A-I20), and the one agent it is for (A-I21).
        let resolver: String
        switch resolverColumn(request, item: item, by: asker) {
        case .failure(let no): return .refused(no.description)
        case .success(let column): resolver = column
        }
        var row = Engine.Request(item: item.id, project: item.owner.project, kind: request.kind, payload: Self.stored(request),
                                 continuation: request.continuation, resolver: resolver, sourceRun: request.sourceRun,
                                 idempotencyKey: request.idempotencyKey, at: now)
        row.sourceComment = request.sourceComment
        row.addressee = request.addressee
        // The same key again is the first one's, whatever its file is at by now; a new request is
        // bound before the write, where nothing is slow.
        let known = try request.idempotencyKey.map { key in
            try store.read { try !$0.all(Engine.Request.self, where: "project = ? AND idempotencyKey = ?", [.text(row.project), .text(key)]).isEmpty }
        } ?? false
        guard !known, !request.targets.isEmpty else { return .row(row) }
        switch bind(request, of: item.owner.project, by: asker) {
        case .refused(let why): return .refused(why)
        case .bound(let bound):
            row.bound = bound.json
            return .row(row)
        }
    }

    func write(_ filing: Filing, _ row: Engine.Request, _ registro: RegistroState, by asker: RequestAsker, _ tx: StoreTransaction, now: Date) throws -> Filed {
        let request = filing.request, item = filing.item
        if try Self.task(of: row, tx) != .open { throw NotProposed(why: "its task is closed: nothing is asked for it any more") }
        if let held = try held(request, row, registro, by: asker, tx, now: now) { return held }
        if request.idempotencyKey != nil {
            // What it asked of who answers is in its payload: a cap changed since is no other request.
            let same = ["kind", "payload", "continuation", "schemaVersion", "sourceComment"]
            switch try tx.insertOnce(row, unique: ["project", "idempotencyKey"], same: same) {
            case .inserted: break
            case .same(let known):
                if let why = try sameRefusal(known, registro, by: asker, tx) { throw NotProposed(why: why) }
                return .again(item: known.item)
            case .conflict(let known):
                throw NotProposed(why: "the key \(request.idempotencyKey ?? "") already asked something else, as \(known.item): "
                                  + "«\(registro[known.item]?.item.title ?? "")». Another question has another idempotencyKey")
            }
        } else {
            try tx.insert(row)
        }
        try RequiredReviewDesk.keep(request, item.id, tx)
        try RequestWakes.addressed(tx, row, title: item.title, asker: asker)
        if case .decision(let decision) = request.payload {
            // Its proposer is who runs it; only the person may name a role for another.
            var origin = item
            if !asker.isPerson { origin.owner.role = asker.scope?.role }
            if let why = try DecisionDesk(paths: paths).propose(decision, payload: row.payload, item: origin, run: row.sourceRun, bundle: request.bundleId, in: registro, tx, now: now) {
                throw NotProposed(why: why)
            }
        }
        for event in filing.events { try tx.post(event) }
        return .written(replaced: try replace(request, by: item, of: asker, in: registro, tx, now: now))
    }

    /// A review's card that is not opened, since one like it waits (A-I41); nil, it is opened.
    private func held(_ request: ItemRequest, _ row: Engine.Request, _ registro: RegistroState, by asker: RequestAsker, _ tx: StoreTransaction, now: Date) throws -> Filed? {
        guard !request.reviews.isEmpty else { return nil }
        if let known = try RequiredReviewDesk.aliased(row, tx) {
            guard known.kind == row.kind, known.payload == row.payload, known.sourceComment == row.sourceComment else {
                throw NotProposed(why: "the key \(row.idempotencyKey ?? "") already asked something else, as \(known.item)")
            }
            if let why = try sameRefusal(known, registro, by: asker, tx, newer: false) { throw NotProposed(why: why) }
            return .again(item: known.item)
        }
        // Its own first key is the ordinary rule's.
        if let key = row.idempotencyKey, try !tx.all(Engine.Request.self, where: "project = ? AND idempotencyKey = ?", [.text(row.project), .text(key)]).isEmpty { return nil }
        switch try RequiredReviewDesk.hold(request, row, owns: { registro[$0].map { asker.owns($0.item) } ?? false }, tx, now: now) {
        case .go: return nil
        case .again(let item): return .again(item: item)
        case .refused(let why): throw NotProposed(why: why)
        }
    }

    // theirs: server/src/services/issue-thread-interactions.ts#create (idempotent replay) at dadbc495
    /// Why the same key is not handed its first request: another agent's, one whose thing moved
    /// since it was answered, or one that a newer of the same agent came after.
    /// - Parameter newer: a newer one of the same agent's is looked for; not of a review asked again under another key.
    private func sameRefusal(_ known: Engine.Request, _ registro: RegistroState, by asker: RequestAsker, _ tx: StoreTransaction, newer looked: Bool = true) throws -> String? {
        guard let entry = registro[known.item] else { return nil }
        guard asker.owns(entry.item) else { return "the key \(known.idempotencyKey ?? "") is another agent's: another question has another idempotencyKey" }
        guard known.state != .pending else { return nil }
        if let whole = RequestBound(known.bound)?.whole, case .moved = look(whole) {
            return "what \(known.item) was asked of changed since it was answered: ask again with another idempotencyKey"
        }
        guard looked else { return nil }
        let newer = try tx.all(Engine.Request.self, where: "project = ? AND kind = ? AND state = 'pending' AND item <> ?", [.text(known.project), .text(known.kind.rawValue), .text(known.item)], order: "createdAt, item")
            .last { row in row.createdAt >= known.createdAt && registro[row.item].map { Self.sameOwner($0.item, entry.item) && $0.isOpen } ?? false }
        return newer.map { "\(known.item) was answered, and a newer waits: \($0.item)" }
    }

    /// A write undone whole, with why.
    struct NotProposed: Error { let why: String }

    /// With the title, so that the same key with another title is another request.
    static func stored(_ request: ItemRequest) -> Engine.JSON {
        var fields: [String: Engine.JSON] = ["kind": .string(request.kind.rawValue), "payload": request.json]
        if let title = request.title { fields["title"] = .string(title) }
        if let summary = request.summary { fields["summary"] = .string(summary) }
        if let subject = request.subject { fields["subject"] = .string(subject) }
        if request.parallel { fields["parallel"] = .bool(true) }
        if let bundle = request.bundle { fields["bundle"] = bundle }
        if let policy = request.resolverPolicy { fields["resolverPolicy"] = .string(policy.rawValue) }
        if let addressee = request.addressee { fields["addressee"] = .string(addressee) }
        return .object(fields)
    }

    /// The request of a row, as it was written; a newer lampd's fields are let be.
    public static func request(_ row: Engine.Request) -> ItemRequest? { ItemRequest.read(row.payload, strict: false).request }

    /// The kinds a newer one takes the place of (A-I12).
    static let replaceable: Set<Engine.RequestKind> = [.askUserQuestions, .requestConfirmation]

    /// The older pending ones of the same owner, kind, subject and piece of work, expired with a pointer.
    private func replace(_ request: ItemRequest, by item: RegistroItem, of asker: RequestAsker, in state: RegistroState, _ tx: StoreTransaction, now: Date) throws -> [String] {
        guard Self.replaceable.contains(request.kind), !request.parallel else { return [] }
        let older = try tx.all(Engine.Request.self, where: "project = ? AND kind = ? AND state = 'pending' AND item <> ?",
                               [.text(item.owner.project), .text(request.kind.rawValue), .text(item.id)], order: "createdAt, item")
        let piece = try Self.piece(ofRun: request.sourceRun, tx)
        var out: [String] = []
        for row in older {
            guard let entry = state[row.item], entry.isOpen, Self.sameOwner(entry.item, item), asker.owns(entry.item),
                  let asked = Self.request(row), !asked.parallel, asked.subject == request.subject, try Self.piece(ofRun: row.sourceRun, tx) == piece else { continue }
            let outcome = request.kind == .askUserQuestions ? "superseded_by_newer_interaction" : "superseded_by_newer_request"
            let result = ItemRequest.result(outcome, ["supersededBy": .string(item.id)])
            guard try tx.move(Engine.Request.self, row.item, seen: .pending, version: row.version, event: .expire, by: "item new",
                              change: { $0.result = result; $0.resolvedBy = item.author; $0.resolvedAt = now }).won != nil else { continue }
            try tx.post(RegistroEvent(at: now, .withdrawn(item: row.item, by: item.author)))
            out.append(row.item)
        }
        return out
    }

    // theirs: server/src/services/issue-thread-interactions.ts#createForIssue (siblingCondition: issueId) at dadbc495
    /// The piece of work a request is asked from: its run's (A-I29). A newer request takes the place only of
    /// one on the same piece; asked from no piece of work, they are of the same conversation.
    static func piece(ofRun run: String?, _ tx: StoreTransaction) throws -> String? {
        guard let run, let row = try tx.get(Engine.Run.self, run) else { return nil }
        return try tx.get(Engine.Execution.self, row.execution)?.item
    }

    /// The same role, or the same conversation: never another agent's.
    static func sameOwner(_ a: RegistroItem, _ b: RegistroItem) -> Bool {
        if a.owner.role != nil || b.owner.role != nil { return a.owner.role == b.owner.role }
        return !Set(a.owner.chain).isDisjoint(with: b.owner.chain)
    }

    // MARK: answered

    public enum Answered: Equatable {
        /// What it came to, and what it resolved when there is more to come.
        case taken(words: String, resolved: [String], complete: Bool)
        /// Said before: nothing is written twice.
        case already
        case refused(String)
    }

    public func respond(_ item: String, _ response: Engine.JSON, device: String, now: Date, patternsChecked: Bool = false, again: Int = 0) throws -> Answered {
        do { return try take(item, response, device: device, now: now, patternsChecked: patternsChecked, again: again) } catch let no as NotProposed { return .refused(no.why) } catch is DecisionDesk.Lost {
            return .refused("\(item) was answered a moment ago from elsewhere")
        }
    }

    private func take(_ item: String, _ response: Engine.JSON, device: String, now: Date, patternsChecked: Bool, again: Int) throws -> Answered {
        switch try judge(item, response, device: device, now: now) {
        case .no(let answered): return answered
        case .go(let store, let row, let outcome, let checks):
            if !patternsChecked, let why = patterns(checks) { return .refused(why) }
            let wrote = try write(outcome, row, store, device: device, now: now)
            // What a round wrote beside it meanwhile is no answer of somebody else's.
            if case .refused = wrote, again < 2, try load(item)?.row.state == .pending {
                return try respond(item, response, device: device, now: now, patternsChecked: true, again: again + 1)
            }
            return wrote
        }
    }

    enum Judged {
        case no(Answered)
        case go(Store, Engine.Request, RequestOutcome, checks: [PatternCheck])
    }

    /// What a response comes to, before it is written. What it is about is looked at, and one
    /// that moved expires here.
    /// - Parameter look: false for a first reading, which looks at nothing and writes nothing.
    func judge(_ item: String, _ response: Engine.JSON, device: String, look: Bool = true, now: Date) throws -> Judged {
        guard let (store, row, request) = try load(item) else { return .no(.refused("\(item) asks nothing with a form")) }
        if row.state != .pending {
            return .no(again(item, row, request, response, device: device, now: now))
        }
        guard let entry = RegistroStore(paths: paths).state()[item], entry.isOpen else { return .no(.refused("\(item) is closed already")) }
        if try isClosedWithTask(row, entry, store) { return .no(.refused("\(item) is closed with its task: open it again to answer")) }
        if look, request.kind == .decision, let why = try DecisionDesk(paths: paths).refusal(item, now: now) { return .no(.refused(why)) }
        if look, let why = try targetRefusal(row, store, now: now) { return .no(.refused(why)) }
        switch request.take(response, by: device, at: now, earlier: row.result) {
        case .refused(let problems):
            return .no(.refused(problems.map(\.description).joined(separator: "\n")))
        case .taken(let outcome, let checks):
            if outcome.event == nil, outcome.resolved.isEmpty { return .no(.already) }
            if look, let why = thingRefusal(row, outcome.resolved) { return .no(.refused(why)) }
            if outcome.event == .accept, try store.read({ try Self.isPreparing(row, $0) }) { return .no(.refused(Self.preparingWords)) }
            return .go(store, row, outcome, checks: checks)
        }
    }

    /// An answer that comes when there is one: the very same, sent again on a link that broke,
    /// is taken as said. Another is refused, and so is what is no answer: nothing was written.
    func again(_ item: String, _ row: Engine.Request, _ request: ItemRequest, _ response: Engine.JSON, device: String, now: Date) -> Answered {
        // A sheet is compared thing by thing: it is given in as many sittings as the person likes.
        let sheet = request.kind == .requestItemVerdicts && row.state == .answered
        switch request.take(response, by: device, at: now, earlier: sheet ? row.result : nil) {
        case .taken(let again, _) where row.kind == .decision && row.state == .answered && Self.choice(again.result) == Self.choice(row.result): return .already
        case .taken(let again, _) where sheet && again.event != .reject: return .already
        case .taken(let again, _) where again.result == Self.bare(row.result) && again.event.map({ RequestState.pending.after($0) }) == .to(row.state): return .already
        case .refused(let problems) where sheet: return .refused("\(item) is answered already\n" + problems.map(\.description).joined(separator: "\n"))
        default: return .refused("\(item) is \(row.state.rawValue) already")
        }
    }

    /// The longest words a message carries; the rest is in `item show`.
    static let maxWords = 4000

    static func carried(_ words: String, item: String) -> String {
        words.count <= maxWords ? words : String(words.prefix(maxWords)) + "…\nThe rest: lampd item show --item \(item)"
    }

    private func write(_ outcome: RequestOutcome, _ row: Engine.Request, _ store: Store, device: String, now: Date) throws -> Answered {
        let words = Self.carried(outcome.words, item: row.item)
        let entry = RegistroStore(paths: paths).state()[row.item]
        let won = try store.write { tx -> Bool in
            if try RequiredReviewDesk.isTaskClosed(row.item, tx) { throw NotProposed(why: "\(row.item) reviews for a task that has ended") }
            // The rule of the work it is a verdict on, read in this write (A-I27).
            if let why = try WorkReviewDesk.answerRefusal(row, device: device, tx, entry: entry) { throw NotProposed(why: why) }
            guard let event = outcome.event else {
                // Some of it: the request waits for the rest, and its agent has these now.
                guard try tx.claim(Engine.Request.self, row.item, column: "version", seen: .int(Int64(row.version)),
                                   set: ["result": .text(try Self.text(outcome.result))], by: "item respond") else { return false }
                try tx.post(Self.said(row.item, words, what: nil, device: device, now: now))
                return true
            }
            // A yes to suggested work makes it, in this write, or nothing is written (A-I08).
            let result = try SuggestedWork(paths: paths).made(outcome, row, entry: entry, tx, now: now)
            guard let moved = try tx.move(Engine.Request.self, row.item, seen: .pending, version: row.version, event: event, by: "item respond", change: {
                $0.result = result
                $0.resolvedBy = device
                $0.resolvedAt = now
            }).won else {
                // What the yes made goes with it.
                if row.kind == .suggestTasks { throw NotProposed(why: "\(row.item) was answered a moment ago from elsewhere") }
                return false
            }
            if row.kind == .decision {
                // Its answer is said when its effects are done, with what came of each.
                guard let choice = Self.choice(outcome.result), try DecisionDesk(paths: paths).chosen(row.item, choice, device: device, tx, now: now) else { throw DecisionDesk.Lost() }
                return true
            }
            try tx.post(RegistroEvent(at: now, .answered(item: row.item, option: nil, text: words, seq: nil, device: device)))
            try RequestWakes.settled(tx, moved, entry: entry, newlyResolved: outcome.resolved, by: device)
            return true
        }
        _ = try? store.flush([.registro])
        return won ? .taken(words: outcome.words, resolved: outcome.resolved, complete: outcome.event != nil)
            : .refused("\(row.item) was answered a moment ago from elsewhere")
    }

    /// What an answer written by an agent from the person's words was marked with, in the rows
    /// of 2.6's lane before that road was taken out: no such answer counts as the person's.
    static let wordField = "fromWord"

    /// A result without whose words it was: the same answer by another road.
    static func bare(_ result: Engine.JSON?) -> Engine.JSON? {
        guard case .object(var fields)? = result else { return result }
        fields[wordField] = nil
        return .object(fields)
    }

    static func choice(_ result: Engine.JSON?) -> Decision.Choice? {
        guard case .object(let fields)? = result, case .string(let option)? = fields["optionId"], fields["dismissed"] == nil else { return nil }
        return Decision.Choice(option: option, inputs: DecisionDesk.values(fields["inputs"]))
    }

    static func said(_ item: String, _ text: String, what: String?, device: String, now: Date) -> RegistroEvent {
        RegistroEvent(at: now, .said(item: item, message: ItemMessage(id: "m-" + UUID().uuidString.lowercased(), by: "you", text: text,
                                                                     at: now, device: device, what: what), back: nil))
    }

    static func text(_ json: Engine.JSON) throws -> String {
        let encoder = JSONEncoder()
        encoder.outputFormatting = [.sortedKeys, .withoutEscapingSlashes]
        return String(decoding: try encoder.encode(json), as: UTF8.self)
    }

    /// The row of an item that asks with a form; nil when there is none.
    func load(_ item: String) throws -> (store: Store, row: Engine.Request, request: ItemRequest)? {
        guard Store.exists(paths) else { return nil }
        let store = try Store.open(paths)
        guard let row = try store.read({ try $0.get(Engine.Request.self, item) }), let request = Self.request(row) else { return nil }
        return (store, row, request)
    }

    /// A row as its item stands, whether or not a round has settled it yet.
    static func settled(_ row: Engine.Request, as entry: RegistroState.Entry, closed: Bool = false) -> Engine.Request {
        guard row.state == .pending, let reason = entry.closed?.reason ?? (closed ? .taskClosed : nil) else { return row }
        var out = row
        let (event, result) = read(entry, reason, row)
        out.state = RequestState.pending.after(event).state ?? row.state
        out.result = result
        return out
    }

    /// The rows an Inbox shows: what is pending, and what was settled in the week it carries.
    public func forms(now: Date = Date()) -> [String: Engine.Request] {
        guard Store.exists(paths), let store = try? Store.open(paths) else { return [:] }
        let since = EngineRowCodec.stamp(now.addingTimeInterval(-RegistroInboxJSON.historyAge))
        let rows = (try? store.read { try $0.all(Engine.Request.self, where: "state = 'pending' OR resolvedAt > ?", [.text(since)]) }) ?? []
        return Dictionary(rows.map { ($0.item, $0) }, uniquingKeysWith: { a, _ in a })
    }

    /// A request whole, in pieces: `item.request`.
    public func give(_ fetch: ItemRequestFetch) -> ItemPiece {
        guard let kept = (try? load(fetch.item))?.row, let entry = RegistroStore(paths: paths).state()[fetch.item],
              let whole = try? Self.encoder.encode(RequestFacts.whole(Self.settled(kept, as: entry))) else {
            return ItemPiece(item: fetch.item, why: "that item asks nothing with a form")
        }
        return fetch.piece(of: whole)
    }

    private static let encoder: JSONEncoder = {
        let encoder = JSONEncoder()
        encoder.outputFormatting = [.sortedKeys, .withoutEscapingSlashes]
        return encoder
    }()

    /// What `item show` says of it: as its item stands, whether or not a round has settled
    /// the row. Reading writes nothing.
    public func shown(_ entry: RegistroState.Entry) -> [String: Any]? {
        guard let (store, kept, _) = try? load(entry.item.id) else { return nil }
        let row = Self.settled(kept, as: entry, closed: (try? isClosedWithTask(kept, entry, store)) == true)
        func plain(_ json: Engine.JSON?) -> Any? {
            json.flatMap { try? Self.text($0) }.flatMap { try? JSONSerialization.jsonObject(with: Data($0.utf8), options: [.fragmentsAllowed]) }
        }
        var out: [String: Any] = ["kind": row.kind.rawValue, "state": row.state.rawValue]
        if let bound = plain(row.bound) { out["bound"] = bound }
        if (try? store.read { try Self.isPreparing(row, $0) }) == true { out["preparing"] = true }
        if case .object(let fields) = row.payload, let payload = plain(fields["payload"]) { out["payload"] = payload }
        if let result = plain(row.result) { out["result"] = result }
        return out
    }
}
