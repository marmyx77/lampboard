// Follows Paperclip's server/src/services/decisions.ts at dadbc495, `executeDecisionEffects`,
// `executeEffect`, `settleInvalidEffectOutcome`, and decision-effect-recovery.ts. MIT, Copyright
// (c) 2025 Paperclip AI. Changed: an effect is one transaction of the store, its rows, its
// Registro lines and what came of it together. See Ported/PAPERCLIP.md.
import Foundation
import LampBoardCore

/// The effects of a choice, each done once: killed between any two, the next look goes on from
/// the one not done.
extension DecisionDesk {

    /// How long a choice may be half done before another process goes on with it.
    public static let grace: TimeInterval = 60

    public struct Done: Equatable, Sendable {
        public var state: DecisionState
        public var runs: [Engine.DecisionEffectRun]
        public var words: String
    }

    // theirs: server/src/services/decisions.ts#executeDecisionEffects at dadbc495
    /// Does what is left of a choice, and says what came of each.
    /// - Returns: nil when there is nothing to do here.
    @discardableResult
    public func run(_ item: String, now: Date) throws -> Done? {
        guard try load(item)?.row.state == .running else { return nil }
        let registro = RegistroStore(paths: paths)
        try LampDPaths.makeDirectory((registro.path as NSString).deletingLastPathComponent)
        // One at a time, and another only after the first is over: two do not read one moment.
        return try FileLock.with(registro.path + ".decision.lock") {
            guard let (store, row, request, decision) = try load(item), row.state == .running else { return nil }
            // What a process that was killed had written of it is read before anything else.
            try store.flush([.registro])
            guard (try? signing.verify(Self.spec(row, request.payload), row.signature)) == true else {
                return try settle(item, store, decision, nil, problem: "it was altered after it was proposed, or its key is gone", now: now)
            }
            // The choice as the person's answer wrote it, and nothing written beside it in the file.
            guard let chosen = row.chosen, let by = row.decidedBy, let at = row.decidedAt, let proof = row.proof,
                  (try? signing.verify(Self.choice(item, Decision.Choice(option: chosen, inputs: Self.values(row.inputs)), device: by, at: at, spec: row.signature), proof)) == true else {
                return try settle(item, store, decision, nil, problem: "its choice carries no proof that the person's answer wrote it", now: now)
            }
            guard let option = row.chosen.flatMap(decision.option), row.decidedBy != nil else {
                return try settle(item, store, decision, nil, problem: row.decidedBy == nil ? "nobody is written as having decided it" : "the option chosen is not one of its own", now: now)
            }
            for n in option.effects.indices { try one(item, n, option, store, now: now) }
            return try settle(item, store, decision, option, problem: nil, now: now)
        }
    }

    // theirs: server/src/services/decisions.ts#executeEffect at dadbc495
    private func one(_ item: String, _ n: Int, _ option: DecisionOption, _ store: Store, now: Date) throws {
        let effect = option.effects[n]
        func write(_ body: (StoreTransaction, Engine.Decision) throws -> EffectOutcome) throws {
            try store.write { tx in
                guard try tx.get(Engine.DecisionEffectRun.self, key: [.text(item), .int(Int64(n))]) == nil, let row = try tx.get(Engine.Decision.self, item), row.state == .running else { return }
                let outcome = try body(tx, row)
                try tx.insert(Engine.DecisionEffectRun(item: item, n: n, type: effect.kind.rawValue, target: effect.item, status: outcome.status, error: outcome.error,
                                                       result: .object(outcome.result), at: now))
            }
            try store.flush()
        }
        do {
            // The Registro as it is at this effect: the one before may have changed it.
            let state = RegistroStore(paths: paths).state()
            try write { tx, row in try DecisionEffects(paths: paths, decision: row, state: state, option: option, now: now).apply(effect, n: n, tx) }
        } catch let error as DecisionEffects.Refused {
            // Its own write was undone, and this one says why.
            try write { _, _ in .failed("effect_execution_failed", ["message": .string(error.why)]) }
        }
    }

    private func settle(_ item: String, _ store: Store, _ decision: Decision, _ option: DecisionOption?, problem: String?, now: Date) throws -> Done? {
        var done: Done?
        try store.write { tx in
            guard let row = try tx.get(Engine.Decision.self, item), row.state == .running, let request = try tx.get(Engine.Request.self, item) else { return }
            let runs = try tx.all(Engine.DecisionEffectRun.self, where: "item = ?", [.text(item)], order: "n")
            let executed = runs.filter { $0.status == .executed }.count
            let event: DecisionState.Event = problem == nil && executed == runs.count ? .succeed : executed > 0 ? .part : .fail
            let values = Self.values(row.inputs)
            let words = Self.words(decision, option, runs, inputs: values, problem: problem)
            guard let moved = try tx.move(Engine.Decision.self, item, seen: .running, version: row.version, event: event, by: "effects", change: { $0.reason = problem }).won else { return }
            var fields: [String: Engine.JSON] = [:]
            if case .object(let before)? = request.result { fields = before }
            fields["execution"] = .string(moved.state.rawValue)
            fields["effects"] = .array(runs.map { run in
                .object(["type": .string(run.type), "item": .string(run.target), "status": .string(run.status.rawValue), "error": run.error.map(Engine.JSON.string) ?? .null, "result": run.result ?? .null])
            })
            _ = try tx.claim(Engine.Request.self, item, column: "version", seen: .int(Int64(request.version)), set: ["result": .text(try RequestDesk.text(.object(fields)))], by: "effects")
            let entry = RegistroStore(paths: paths).state()[item]
            if entry?.isOpen == true {
                try tx.post(RegistroEvent(at: now, .answered(item: item, option: nil, text: RequestDesk.carried(words, item: item), seq: nil, device: row.decidedBy ?? "lampd")))
            } else {
                // Answered by a plain button: what came of it is said beside the answer.
                try tx.post(RegistroEvent(at: now, .said(item: item, message: ItemMessage(id: "m-" + UUID().uuidString.lowercased(), by: "rule", name: "lampd", text: RequestDesk.carried(words, item: item),
                                                                                         at: now, what: RequestDesk.outcomeWord), back: nil)))
            }
            try RequestWakes.decided(tx, request, entry: entry, outcome: .decided, words: words, by: row.decidedBy ?? "lampd")
            done = Done(state: moved.state, runs: runs, words: words)
        }
        _ = try? store.flush([.registro])
        return done
    }

    static func values(_ json: Engine.JSON?) -> [String: String] {
        guard case .object(let fields)? = json else { return [:] }
        return fields.compactMapValues { if case .string(let text) = $0 { return text }; return nil }
    }

    /// «1 of 2 done», and of each what it came to.
    static func words(_ decision: Decision, _ option: DecisionOption?, _ runs: [Engine.DecisionEffectRun], inputs: [String: String], problem: String?) -> String {
        var lines = ["Decided: \(option?.label ?? "nothing")"]
        for input in decision.inputs { if let text = inputs[input.id]?.trimmed.nilIfEmpty { lines.append("\(input.label): \(text)") } }
        if let problem { lines.append("Nothing more of it is done: \(problem).") }
        guard let option, !option.effects.isEmpty else { return lines.joined(separator: "\n") }
        lines.append("\(runs.filter { $0.status == .executed }.count) of \(option.effects.count) done:")
        for (n, effect) in option.effects.enumerated() {
            let run = runs.first { $0.n == n }
            let end: String
            switch run?.status {
            case .executed?: end = "done" + (Self.said(run?.result).map { " (\($0))" } ?? "")
            case .skipped?: end = "not done: it changed since it was proposed"
            case .failed?: end = "not done: \(Self.message(run?.result) ?? run?.error ?? "")"
            case nil: end = "not done"
            }
            lines.append("- \(WakePrompt.line(effect.words)): \(end)")
        }
        return lines.joined(separator: "\n")
    }

    private static func message(_ json: Engine.JSON?) -> String? {
        guard case .object(let fields)? = json, case .string(let text)? = fields["message"] else { return nil }
        return text
    }
    private static func said(_ json: Engine.JSON?) -> String? {
        guard case .object(let fields)? = json, case .string(let text)? = fields["note"] else { return nil }
        return text
    }

    // theirs: server/src/services/decision-effect-recovery.ts#decisionEffectRecoveryService at dadbc495
    /// The choices left half done by a process that is gone, each by itself: one that cannot go
    /// on stops no other.
    /// - Returns: those it finished, and how many it could not.
    @discardableResult
    public func recover(now: Date, grace: TimeInterval = DecisionDesk.grace, limit: Int = 100) throws -> (finished: [String], failed: Int) {
        guard Store.exists(paths) else { return ([], 0) }
        let due = EngineRowCodec.stamp(now.addingTimeInterval(-grace))
        let rows = try Store.open(paths).read { try $0.all(Engine.Decision.self, where: "state = 'running' AND updatedAt <= ?", [.text(due)], order: "updatedAt, item LIMIT \(max(1, limit))") }
        var out: [String] = [], failed = 0
        for row in rows {
            do { if try run(row.item, now: now) != nil { out.append(row.item) } } catch { failed += 1 }
        }
        return (out, failed)
    }
}
