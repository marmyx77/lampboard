import Foundation
import LampBoardCore

/// The requests of the agents: filed, answered, left. One write of the store's each,
/// with what the Registro has to say of it in the same transaction (docs/11).
public struct RequestDesk {
    public let paths: LampDPaths
    /// Checks the patterns where they can be stopped (`PatternChild`).
    let patterns: ([PatternCheck]) -> String?

    public init(paths: LampDPaths, patterns: @escaping ([PatternCheck]) -> String? = { PatternChild.refusal($0) }) {
        self.paths = paths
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

    /// - Parameters:
    ///   - events: what `item new` would have written, its item first.
    public func file(_ request: ItemRequest, item: RegistroItem, events: [RegistroEvent], now: Date) throws -> Filed {
        let registro = RegistroStore(paths: paths).state()
        // The same item again by its identity is the Registro's own rule: the request is
        // the first one's, and a second row would have no item of its own.
        if let key = item.identityKey, let open = registro.all.last(where: { $0.item.identityKey == key && $0.isOpen }) {
            return .refused("\(open.item.id) asks this already under the same --identity: withdraw it first, or ask without --identity")
        }
        var row = Engine.Request(item: item.id, project: item.owner.project, kind: request.kind, payload: Self.stored(request),
                                 continuation: request.continuation, resolver: "person", sourceRun: request.sourceRun,
                                 idempotencyKey: request.idempotencyKey, at: now)
        row.sourceComment = request.sourceComment
        let store = try Store.open(paths)
        let filed: Filed = try store.write { tx in
            if request.idempotencyKey != nil {
                let same = ["kind", "payload", "continuation", "resolver", "schemaVersion", "sourceRun", "sourceComment"]
                switch try tx.insertOnce(row, unique: ["project", "idempotencyKey"], same: same) {
                case .inserted: break
                case .same(let known): return .again(item: known.item)
                case .conflict(let known):
                    return .refused("the key \(request.idempotencyKey ?? "") already asked something else, as \(known.item): "
                                    + "«\(registro[known.item]?.item.title ?? "")». Another question has another idempotencyKey")
                }
            } else {
                try tx.insert(row)
            }
            for event in events { try tx.post(event) }
            return .written(replaced: try replace(request, by: item, in: registro, tx, now: now))
        }
        _ = try? store.flush([.registro])
        return filed
    }

    /// With the title, so that the same key with another title is another request.
    private static func stored(_ request: ItemRequest) -> Engine.JSON {
        var fields: [String: Engine.JSON] = ["kind": .string(request.kind.rawValue), "payload": request.json]
        if let title = request.title { fields["title"] = .string(title) }
        if let summary = request.summary { fields["summary"] = .string(summary) }
        if let subject = request.subject { fields["subject"] = .string(subject) }
        if request.parallel { fields["parallel"] = .bool(true) }
        return .object(fields)
    }

    /// The request of a row, as it was written; a newer lampd's fields are let be.
    public static func request(_ row: Engine.Request) -> ItemRequest? { ItemRequest.read(row.payload, strict: false).request }

    /// The kinds a newer one takes the place of (A-I12).
    static let replaceable: Set<Engine.RequestKind> = [.askUserQuestions, .requestConfirmation]

    /// The older pending ones of the same owner, kind and subject, expired with a pointer.
    private func replace(_ request: ItemRequest, by item: RegistroItem, in state: RegistroState, _ tx: StoreTransaction, now: Date) throws -> [String] {
        guard Self.replaceable.contains(request.kind), !request.parallel else { return [] }
        let older = try tx.all(Engine.Request.self, where: "project = ? AND kind = ? AND state = 'pending' AND item <> ?",
                               [.text(item.owner.project), .text(request.kind.rawValue), .text(item.id)], order: "createdAt, item")
        var out: [String] = []
        for row in older {
            guard let entry = state[row.item], entry.isOpen, Self.sameOwner(entry.item, item),
                  let asked = Self.request(row), !asked.parallel, asked.subject == request.subject else { continue }
            let outcome = request.kind == .askUserQuestions ? "superseded_by_newer_interaction" : "superseded_by_newer_request"
            let result = ItemRequest.result(outcome, ["supersededBy": .string(item.id)])
            guard try tx.move(Engine.Request.self, row.item, seen: .pending, version: row.version, event: .expire, by: "item new",
                              change: { $0.result = result; $0.resolvedBy = item.author; $0.resolvedAt = now }).won != nil else { continue }
            try tx.post(RegistroEvent(at: now, .withdrawn(item: row.item, by: item.author)))
            out.append(row.item)
        }
        return out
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

    public func respond(_ item: String, _ response: Engine.JSON, device: String, now: Date) throws -> Answered {
        guard let (store, row, request) = try load(item) else { return .refused("\(item) asks nothing with a form") }
        if row.state != .pending {
            // A sheet of verdicts sent twice is one; and so is any answer sent twice on a
            // link that breaks. Another answer is refused: the first is the one.
            if row.state == .answered, request.kind == .requestItemVerdicts { return .already }
            if case .taken(let again, _) = request.take(response, by: device, at: now), again.result == row.result,
               again.event.map({ RequestState.pending.after($0) }) == .to(row.state) { return .already }
            return .refused("\(item) is \(row.state.rawValue) already")
        }
        guard RegistroStore(paths: paths).state()[item]?.isOpen == true else { return .refused("\(item) is closed already") }
        switch request.take(response, by: device, at: now, earlier: row.result) {
        case .refused(let problems):
            return .refused(problems.map(\.description).joined(separator: "\n"))
        case .taken(let outcome, let checks):
            if let why = patterns(checks) { return .refused(why) }
            if outcome.event == nil, outcome.resolved.isEmpty { return .already }
            return try write(outcome, row, store, device: device, now: now)
        }
    }

    /// The longest words a message carries; the rest is in `item show`.
    static let maxWords = 4000

    static func carried(_ words: String, item: String) -> String {
        words.count <= maxWords ? words : String(words.prefix(maxWords)) + "…\nThe rest: lampd item show --item \(item)"
    }

    private func write(_ outcome: RequestOutcome, _ row: Engine.Request, _ store: Store, device: String, now: Date) throws -> Answered {
        let words = Self.carried(outcome.words, item: row.item)
        let won = try store.write { tx -> Bool in
            guard let event = outcome.event else {
                // Some of it: the request waits for the rest, and its agent has these now.
                guard try tx.claim(Engine.Request.self, row.item, column: "version", seen: .int(Int64(row.version)),
                                   set: ["result": .text(try Self.text(outcome.result))], by: "item respond") else { return false }
                try tx.post(Self.said(row.item, words, what: nil, device: device, now: now))
                return true
            }
            guard try tx.move(Engine.Request.self, row.item, seen: .pending, version: row.version, event: event, by: "item respond", change: {
                $0.result = outcome.result
                $0.resolvedBy = device
                $0.resolvedAt = now
            }).won != nil else { return false }
            try tx.post(RegistroEvent(at: now, .answered(item: row.item, option: nil, text: words, seq: nil, device: device)))
            return true
        }
        _ = try? store.flush([.registro])
        return won ? .taken(words: outcome.words, resolved: outcome.resolved, complete: outcome.event != nil)
            : .refused("\(row.item) was answered a moment ago from elsewhere")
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

    /// What `item show` says of it: as its item stands, whether or not a round has settled
    /// the row. Reading writes nothing.
    public func shown(_ entry: RegistroState.Entry) -> [String: Any]? {
        guard var row = (try? load(entry.item.id))?.row else { return nil }
        if row.state == .pending, let reason = entry.closed?.reason {
            let (event, result) = Self.read(entry, reason, row)
            row.state = RequestState.pending.after(event).state ?? row.state
            row.result = result
        }
        func plain(_ json: Engine.JSON?) -> Any? {
            json.flatMap { try? Self.text($0) }.flatMap { try? JSONSerialization.jsonObject(with: Data($0.utf8), options: [.fragmentsAllowed]) }
        }
        var out: [String: Any] = ["kind": row.kind.rawValue, "state": row.state.rawValue]
        if case .object(let fields) = row.payload, let payload = plain(fields["payload"]) { out["payload"] = payload }
        if let result = plain(row.result) { out["result"] = result }
        return out
    }
}
