// Follows Paperclip's server/src/services/decisions.ts at dadbc495, the six effects of
// `executeEffect`. MIT, Copyright (c) 2025 Paperclip AI. See Ported/PAPERCLIP.md.
import Foundation
import LampBoardCore

/// What an effect came to.
struct EffectOutcome {
    var status: Engine.DecisionEffectRun.Status
    var error: String?
    var result: [String: Engine.JSON]

    static func done(_ result: [String: Engine.JSON]) -> EffectOutcome { EffectOutcome(status: .executed, error: nil, result: result) }
    static func failed(_ error: String, _ result: [String: Engine.JSON] = [:]) -> EffectOutcome { EffectOutcome(status: .failed, error: error, result: result) }
    static let changed = EffectOutcome(status: .skipped, error: "target_changed", result: ["reason": .string("target_changed")])
}

/// One effect, inside its one transaction: the rights read there, the targets compared there,
/// and everything it does and says in the same write.
struct DecisionEffects {
    let paths: LampDPaths
    let decision: Engine.Decision
    let state: RegistroState
    let option: DecisionOption
    let now: Date

    /// It cannot be done: what was written of it is undone.
    struct Refused: Error { let why: String }

    func apply(_ effect: DecisionEffect, n: Int, _ tx: StoreTransaction) throws -> EffectOutcome {
        let shots = ItemSnapshot.read(decision.snapshots)
        var tree: [String] = []
        if effect.kind == .stop {
            guard let under = shots[effect.item]?.under else { return .failed("invalid_signed_cancellation_scope") }
            tree = under
        }
        for id in effect.items + tree where state[id] == nil { return .failed("invalid_effect_reference", ["message": .string("\(id) is not there")]) }
        let rights = DecisionRights(paths: paths, origin: decision)
        if let why = try rights.refusal(effect.items + tree, roles: [effect.role, effect.draft?.role].compactMap { $0 }, state, tx) {
            return .failed("deny_decision_intersection", ["reason": .string("deny_decision_intersection"), "message": .string(why)])
        }
        // All of the cards as they were proposed, or none (D420): its own pins, its own code.
        if effect.kind == .archive { return try archive(effect, shots, tx) }
        if effect.staleness == .strict {
            // What an earlier strict effect of this very choice touched was compared then, and
            // changed by it since.
            let own = Set(try tx.all(Engine.DecisionEffectRun.self, where: "item = ? AND n < ? AND status = 'executed'", [.text(decision.item), .int(Int64(n))]).map(\.target)
                .filter { target in option.effects.prefix(n).contains { $0.staleness == .strict && $0.item == target } })
            for id in effect.items where !own.contains(id) { if try DecisionDesk.snapshot(id, tree: false, state, tx)?.mark != shots[id]?.mark { return .changed } }
            if effect.kind == .stop, Set(try DecisionDesk.under(effect.item, tx)) != Set(tree) { return .changed }
        }
        let values = DecisionDesk.values(decision.inputs)
        let text = effect.text.map { Decision.interpolate($0, values) }
        switch effect.kind {
        case .say: return .done(["message": .string(try say(effect.item, text ?? "", n, tx))])
        case .status: return try status(effect, text, n, tx)
        case .give: return try give(effect, text, n, tx)
        case .create: return try create(effect, values, n, tx)
        case .stop: return try stop(effect, tree, text ?? "", n, tx)
        case .unblock: return try unblock(effect, tx)
        case .archive: return try archive(effect, shots, tx)
        }
    }

    /// Signed with its proposer's name: the person said yes to it, and did not write it.
    @discardableResult
    private func say(_ item: String, _ text: String, _ n: Int, _ tx: StoreTransaction) throws -> String {
        let id = "d-\(decision.item)-\(n)"
        let message = ItemMessage(id: id, by: "agent", name: decision.role ?? decision.project, text: text, at: now, what: RequestDesk.outcomeWord)
        try tx.post(RegistroEvent(at: now, .said(item: item, message: message, back: nil)))
        return id
    }

    // theirs: server/src/services/decisions.ts#executeEffect (update_issue_status) at dadbc495
    private func status(_ effect: DecisionEffect, _ text: String?, _ n: Int, _ tx: StoreTransaction) throws -> EffectOutcome {
        guard let status = effect.status, let work = try tx.get(Engine.Work.self, effect.item) else { throw Refused(why: "\(effect.item) is not work a role has") }
        let event: WorkState.Event
        switch status {
        case .inProgress: throw Refused(why: "only a run takes work in progress")
        case .backlog: throw Refused(why: "work does not go back to the backlog")
        case .todo: event = work.state == .done || work.state == .cancelled ? .reopen : work.state == .inProgress ? .release : .plan
        case .inReview: event = .review
        case .blocked: event = .block
        case .done: event = .finish
        case .cancelled: event = .cancel
        }
        if work.run != nil, event != .block, event != .review { throw Refused(why: "a run has \(effect.item): stop it first") }
        switch try tx.move(Engine.Work.self, effect.item, seen: work.state, version: work.version, event: event, by: "decision") {
        case .refused(_, let why): throw Refused(why: why)
        case .lost: throw Refused(why: "\(effect.item) changed a moment ago")
        case .moved, .same: break
        }
        if state[effect.item]?.isOpen == true {
            // The person's word closes it: they chose it.
            if status == .done { try tx.post(RegistroEvent(at: now, .closed(item: effect.item, reason: .done, by: decision.decidedBy ?? "lampd"))) }
            if status == .cancelled { try tx.post(RegistroEvent(at: now, .withdrawn(item: effect.item, by: decision.role ?? decision.project))) }
        }
        if let text { try say(effect.item, text, n, tx) }
        return .done(["item": .string(effect.item), "status": .string(status.rawValue)])
    }

    // theirs: server/src/services/decisions.ts#executeEffect (assign_issue) at dadbc495
    private func give(_ effect: DecisionEffect, _ text: String?, _ n: Int, _ tx: StoreTransaction) throws -> EffectOutcome {
        guard let role = effect.role else { throw Refused(why: "to nobody") }
        guard state[effect.item]?.isOpen == true else { throw Refused(why: "\(effect.item) is closed already") }
        let to = "\(decision.project)/\(role)"
        if let work = try tx.get(Engine.Work.self, effect.item) {
            if work.run != nil { throw Refused(why: "a run has \(effect.item): stop it first") }
            guard try tx.claim(Engine.Work.self, effect.item, column: "version", seen: .int(Int64(work.version)), set: ["role": .text(role)], by: "decision") else {
                throw Refused(why: "\(effect.item) changed a moment ago")
            }
        }
        if let text { try say(effect.item, text, n, tx) }
        try tx.post(RegistroEvent(at: now, .given(item: effect.item, to: to)))
        return .done(["item": .string(effect.item), "to": .string(to), "note": .string(reach(to))])
    }

    /// What a gift will meet: said now, and not found out later.
    private func reach(_ to: String) -> String {
        let reach = ItemReach(paths: paths, state: state)
        return reach.conversation(of: to, project: decision.project) != nil || reach.wakes(to) ? "carried to its conversation when it runs" : "no conversation of \(to) is known yet: it waits there"
    }

    // theirs: server/src/services/decisions.ts#executeEffect (create_issue) at dadbc495
    private func create(_ effect: DecisionEffect, _ values: [String: String], _ n: Int, _ tx: StoreTransaction) throws -> EffectOutcome {
        guard let draft = effect.draft else { throw Refused(why: "nothing to make") }
        // By the decision and the effect: the same one twice would be one item twice.
        let id = "t-\(decision.item)-\(n)", to = "\(decision.project)/\(draft.role)"
        if state[id] != nil { throw Refused(why: "\(id) is there already") }
        // With what was written in it, it is still one line of its length, or it is no task.
        let title = Decision.interpolate(draft.title, values).split(whereSeparator: \.isWhitespace).joined(separator: " "), detail = draft.detail.map { Decision.interpolate($0, values) }
        guard !title.isEmpty, title.unicodeScalars.count <= 500 else { throw Refused(why: "its title, with what was written in it, is \(title.isEmpty ? "nothing" : "over 500 characters")") }
        var item = RegistroItem(id: id, kind: .decided, title: title, detail: detail, owner: ItemOwner(project: decision.project, role: draft.role), account: "default",
                                author: decision.role ?? decision.project, source: ItemSource(session: decision.session, text: "Chosen on \(decision.item)", via: "decision"), createdAt: now)
        item.why = "The person chose it on \(decision.item)."
        let parent = draft.parent ?? effect.item
        try tx.post(RegistroEvent(at: now, .created(item)))
        try tx.post(RegistroEvent(at: now, .given(item: id, to: to)))
        try tx.insert(Engine.Work(item: id, project: decision.project, role: draft.role, state: draft.waitsFor.isEmpty ? .todo : .blocked, at: now))
        try tx.insert(Engine.ItemLink(item: id, parent: parent, project: decision.project, at: now))
        for waited in draft.waitsFor { try tx.query("INSERT INTO workWaits (item, waitsFor) VALUES (?, ?) ON CONFLICT DO NOTHING", [.text(id), .text(waited)]) }
        return .done(["item": .string(id), "parent": .string(parent), "to": .string(to), "note": .string("\(id); " + reach(to))])
    }

    // theirs: server/src/services/decisions.ts#executeEffect (cancel_issue_tree) at dadbc495
    /// What was signed and no more, the deepest first.
    private func stop(_ effect: DecisionEffect, _ tree: [String], _ reason: String, _ n: Int, _ tx: StoreTransaction) throws -> EffectOutcome {
        let ids = Array(([effect.item] + tree).reversed())
        var held: [String] = []
        for id in ids {
            if let work = try tx.get(Engine.Work.self, id), work.state != .cancelled, work.state != .done {
                guard try tx.move(Engine.Work.self, id, seen: work.state, version: work.version, event: .cancel, by: "decision").won != nil else { throw Refused(why: "\(id) changed a moment ago") }
            }
            for execution in try tx.all(Engine.Execution.self, where: "item = ?", [.text(id)]) {
                if var record = TaskRecord(execution), [.ready, .deferred, .suspended].contains(record.status) {
                    record.status = .failed
                    record.reason = "stopped by the person's choice on \(decision.item)"
                    record.waitingOn = []
                    record.at = now
                    try tx.write(record)
                    try tx.post(String(decoding: try TaskLedger.encoder.encode(record), as: UTF8.self), to: .tasks)
                }
                held += try tx.all(Engine.Run.self, where: "execution = ? AND state NOT IN (\(RunState.ended.map { "'\($0.rawValue)'" }.joined(separator: ", ")))", [.text(execution.id)]).map(\.id)
            }
            if state[id]?.isOpen == true { try tx.post(RegistroEvent(at: now, .withdrawn(item: id, by: decision.role ?? decision.project))) }
        }
        try say(effect.item, reason, n, tx)
        var result: [String: Engine.JSON] = ["stopped": .array(ids.map(Engine.JSON.string))]
        // A run at work is stopped by its own Stop, which is not this one's to do.
        if !held.isEmpty {
            result["running"] = .array(held.map(Engine.JSON.string))
            result["note"] = .string("still running, to be stopped by hand: \(held.joined(separator: ", "))")
        }
        return .done(result)
    }

    // theirs: server/src/services/decisions.ts#executeEffect (resolve_blocker) at dadbc495
    /// Only the named ones: what else a task waits for stays, and what waits for it too.
    private func unblock(_ effect: DecisionEffect, _ tx: StoreTransaction) throws -> EffectOutcome {
        var freed: [String] = [], touched: [String] = []
        for execution in try tx.all(Engine.Execution.self, where: "item = ? OR id = ?", [.text(effect.item), .text(effect.item)]) {
            guard var record = TaskRecord(execution), record.status == .deferred, record.waitingOn.contains(where: effect.removes.contains) else { continue }
            record.waitingOn = record.waitingOn.filter { !effect.removes.contains($0) }
            // With nothing left to wait for it is ready, and starts by nobody's hand but the person's.
            if record.waitingOn.isEmpty { record.status = .ready; freed.append(record.id) }
            record.at = now
            try tx.write(record)
            try tx.post(String(decoding: try TaskLedger.encoder.encode(record), as: UTF8.self), to: .tasks)
            touched.append(record.id)
        }
        // A piece of work a choice made, waiting for what it named.
        let waits = try tx.query("SELECT waitsFor FROM workWaits WHERE item = ?", [.text(effect.item)]).compactMap { $0["waitsFor"]?.text }
        let gone = waits.filter(effect.removes.contains)
        var planned: [String] = []
        if !gone.isEmpty {
            for waited in gone { try tx.query("DELETE FROM workWaits WHERE item = ? AND waitsFor = ?", [.text(effect.item), .text(waited)]) }
            touched.append(effect.item)
            // It waits for nothing: the contract has no move from blocked but a run's, so it is said.
            if gone.count == waits.count { planned.append(effect.item) }
        }
        guard !touched.isEmpty else { throw Refused(why: "nothing of \(effect.item) waits for \(effect.removes.joined(separator: ", "))") }
        var result: [String: Engine.JSON] = ["removed": .array(effect.removes.map(Engine.JSON.string)), "tasks": .array(touched.map(Engine.JSON.string))]
        if !freed.isEmpty { result["note"] = .string("ready, and not started: nothing starts \(freed.joined(separator: ", ")) by itself") }
        if !planned.isEmpty { result["note"] = .string("\(planned.joined(separator: ", ")) waits for nothing any more") }
        return .done(result)
    }
}
