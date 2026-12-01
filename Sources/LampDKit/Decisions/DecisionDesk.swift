// Follows Paperclip's server/src/services/decisions.ts at dadbc495: create, decide, dismiss,
// and the snapshots and the signature they read. MIT, Copyright (c) 2025 Paperclip AI. Changed:
// a decision is a request of an item; no companies and no members. See Ported/PAPERCLIP.md.
import Foundation
import LampBoardCore

/// The decisions with effects: proposed with what they were about, signed, chosen once.
public struct DecisionDesk {
    public let paths: LampDPaths
    let signing: DecisionSigning

    public init(paths: LampDPaths, environment: [String: String] = ProcessInfo.processInfo.environment) {
        self.paths = paths
        signing = DecisionSigning(paths: paths, environment: environment)
    }

    // MARK: proposed

    // theirs: server/src/services/decisions.ts#createInStore at dadbc495
    /// The row beside the request, in its transaction: refused when its proposer may not do, now,
    /// each of what its options would do.
    func propose(_ decision: Decision, payload: Engine.JSON, item: RegistroItem, run: String?, bundle: String?, in state: RegistroState,
                 _ tx: StoreTransaction, now: Date) throws -> String? {
        let project = item.owner.project, role = item.owner.role
        let until = decision.expiresAt ?? now.addingTimeInterval(Decision.defaultLife)
        guard until > now, until <= now.addingTimeInterval(Decision.longestLife) else { return "expiresAt is after now and within 30 days" }
        var row = Engine.Decision(item: item.id, project: project, role: role, session: item.owner.chain.last, run: run, ruleKey: decision.ruleKey, bundle: bundle,
                                  snapshots: .null, signature: "", tellsOrigin: decision.tellsOrigin, expiresAt: until, at: now)
        let who = role.map(SQLValue.text) ?? row.session.map(SQLValue.text) ?? .null
        let open = try tx.query("SELECT count(*) AS n FROM decisions WHERE state = 'open' AND project = ? AND " + (role == nil ? "role IS NULL AND session IS ?" : "role = ?"),
                                [.text(project), who]).first?["n"]?.int ?? 0
        if open >= Decision.openCap { return "\(open) decisions of \(role ?? "this conversation") are open: \(Decision.openCap) at most. Wait for an answer, or withdraw some" }
        let rights = DecisionRights(paths: paths, origin: row)
        if let why = try rights.refusal(decision.items, roles: decision.effects.compactMap { $0.role ?? $0.draft?.role }, state, tx) { return why }
        var shots: [String: Engine.JSON] = [:]
        let stops = Set(decision.effects.filter { $0.kind == .stop }.map(\.item))
        // The person's cards it would put away, each open, not away, not kept (D420).
        let cards = Set(decision.effects.filter { $0.kind == .archive }.flatMap(\.cards).map(\.item))
        if let why = TidyDesk.refusal(proposing: decision, state) { return why }
        for id in decision.items {
            guard let shot = try Self.snapshot(id, tree: stops.contains(id), pinned: cards.contains(id), state, tx) else { return "\(id) is not there" }
            if let under = shot.under, let why = try rights.refusal(under, roles: [], state, tx) { return why }
            shots[id] = shot.json
        }
        row.snapshots = .object(shots)
        row.signature = try signing.sign(Self.spec(row, payload))
        try tx.insert(row)
        return nil
    }

    /// What is signed of a choice: which, with what was written, by whom and when, of which proposal.
    static func choice(_ item: String, _ choice: Decision.Choice, device: String, at: Date, spec: String) -> Engine.JSON {
        .object(["decision": .string(item), "option": .string(choice.option), "inputs": .object(choice.inputs.mapValues(Engine.JSON.string)),
                 "by": .string(device), "at": .string(EngineRowCodec.stamp(at)), "spec": .string(spec)])
    }

    static func spec(_ row: Engine.Decision, _ payload: Engine.JSON) -> Engine.JSON {
        DecisionSigning.spec(row.item, payload: payload, snapshots: row.snapshots, origin: [row.project, row.role, row.session, row.run], expiresAt: row.expiresAt)
    }

    static func snapshot(_ id: String, tree: Bool, pinned: Bool = false, _ state: RegistroState, _ tx: StoreTransaction) throws -> ItemSnapshot? {
        guard let entry = state[id] else { return nil }
        return ItemSnapshot(entry, work: try tx.get(Engine.Work.self, id), under: tree ? try under(id, tx) : nil, pinned: pinned)
    }

    // theirs: server/src/services/decisions.ts#collectDescendantIds at dadbc495
    /// Everything under an item, each once: a ring ends where it began.
    static func under(_ root: String, _ tx: StoreTransaction) throws -> [String] {
        var queue = [root], seen: Set<String> = [root], out: [String] = []
        while !queue.isEmpty {
            let parent = queue.removeFirst()
            for link in try tx.all(Engine.ItemLink.self, where: "parent = ?", [.text(parent)], order: "createdAt, item") where seen.insert(link.item).inserted {
                out.append(link.item)
                queue.append(link.item)
            }
        }
        return out
    }

    // MARK: chosen

    func load(_ item: String) throws -> (store: Store, row: Engine.Decision, request: Engine.Request, decision: Decision)? {
        guard Store.exists(paths) else { return nil }
        let store = try Store.open(paths)
        guard let row = try store.read({ try $0.get(Engine.Decision.self, item) }), let request = try store.read({ try $0.get(Engine.Request.self, item) }),
              case .decision(let decision)? = RequestDesk.request(request)?.payload else { return nil }
        return (store, row, request, decision)
    }

    /// Why nothing of it may be done, whatever is chosen, or nil: altered, or past its time.
    func refusal(_ item: String, now: Date) throws -> String? {
        guard let (_, row, request, _) = try load(item) else { return "\(item) is no decision" }
        guard (try? signing.verify(Self.spec(row, request.payload), row.signature)) == true else { return "\(item) was altered after it was proposed, or its key is gone: nothing of it is done" }
        if row.state == .open, row.expiresAt <= now {
            _ = try expire(row, request, .time, now: now)
            _ = try? Store.open(paths).flush([.registro])
            return "\(item) expired at \(EngineRowCodec.stamp(row.expiresAt)): nothing of it was done"
        }
        if RegistroSwitches(paths: paths).stopped(project: row.project) { return "STOP is on: lampd resume first" }
        return nil
    }

    /// The choice, in the write that takes the request's answer: from here its effects are owed.
    func chosen(_ item: String, _ choice: Decision.Choice, device: String, _ tx: StoreTransaction, now: Date) throws -> Bool {
        guard let row = try tx.get(Engine.Decision.self, item) else { return false }
        let proof = try signing.sign(Self.choice(item, choice, device: device, at: now, spec: row.signature), create: false)
        return try tx.move(Engine.Decision.self, item, seen: .open, version: row.version, event: .decide, by: "decide") {
            $0.proof = proof
            $0.chosen = choice.option
            $0.inputs = .object(choice.inputs.mapValues(Engine.JSON.string))
            $0.decidedBy = device
            $0.decidedAt = now
        }.won != nil
    }

    // theirs: server/src/services/decisions.ts#dismiss at dadbc495
    /// Set aside by the person: the option that does nothing, when there is one, else none. It
    /// counts as a no, and its agent is told.
    func dismiss(_ item: String, reason: String?, device: String, now: Date) throws -> RequestDesk.Answered {
        if let why = try refusal(item, now: now) { return .refused(why) }
        guard let (store, row, request, decision) = try load(item) else { return .refused("\(item) is no decision") }
        guard request.state == .pending, row.state == .open else { return .refused("\(item) is \(request.state.rawValue) already") }
        let option = decision.empty?.id ?? Decision.dismissed, why = reason?.trimmed.nilIfEmpty
        var fields: [String: Engine.JSON] = ["optionId": .string(option), "dismissed": .bool(true)]
        if let why { fields["reason"] = .string(why) }
        let result = ItemRequest.result(Decision.dismissed, fields)
        let words = RequestWords.with(reason: why, "Dismissed: nothing of it is done. Do not propose it again as it is.")
        do { try store.write { tx in
            guard try tx.move(Engine.Decision.self, item, seen: .open, version: row.version, event: .dismiss, by: "dismiss", change: {
                $0.chosen = option
                $0.decidedBy = device
                $0.decidedAt = now
                $0.reason = why
            }).won != nil, try tx.move(Engine.Request.self, item, seen: .pending, version: request.version, event: .cancel, by: "dismiss", change: {
                $0.result = result
                $0.resolvedBy = device
                $0.resolvedAt = now
            }).won != nil else { throw Lost() }
            // A no of the person's, and not an answer: it counts as one.
            let told = ItemMessage(id: "m-" + UUID().uuidString.lowercased(), by: "rule", name: "lampd", text: words, at: now, device: device, what: RequestDesk.outcomeWord)
            try tx.post(RegistroEvent(at: now, .said(item: item, message: told, back: nil)))
            try tx.post(RegistroEvent(at: now, .closed(item: item, reason: .notNow, by: device)))
            try RequestWakes.decided(tx, request, entry: RegistroStore(paths: paths).state()[item], outcome: .cancelled, words: words, by: device)
        } } catch is Lost { return .refused("\(item) was answered a moment ago from elsewhere") }
        _ = try? store.flush([.registro])
        return .taken(words: words, resolved: [], complete: true)
    }

    /// Half of two moves is none.
    struct Lost: Error {}

    /// Withdrawn by its agent, or closed by another road: nothing of it is done.
    func cancelled(_ item: String, reason: String?, _ tx: StoreTransaction, now: Date) throws {
        guard let row = try tx.get(Engine.Decision.self, item), row.state == .open else { return }
        _ = try tx.move(Engine.Decision.self, item, seen: .open, version: row.version, event: .cancel, by: "closed") { $0.reason = reason }
    }
}

extension Engine.Decision: EngineStateRow {}
