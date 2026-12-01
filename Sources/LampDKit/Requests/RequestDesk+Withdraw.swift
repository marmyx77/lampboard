// Follows Paperclip's server/src/services/issue-thread-interactions.ts at dadbc495,
// `withdrawInteraction`. MIT, Copyright (c) 2025 Paperclip AI. Changed: a decision at work in the
// place of a linked action; the person's own withdrawal is their skip. See Ported/PAPERCLIP.md.
import Foundation
import LampBoardCore

extension RequestDesk {

    // theirs: server/src/services/issue-thread-interactions.ts#withdrawInteraction at dadbc495
    /// Taken back by the agent that asked it, or the one that has it now (A-I15): with why, once,
    /// and not when its effects are being done.
    /// - Returns: nil when the item asks nothing with a form, and the Registro's own rule stands.
    public func withdraw(_ item: String, reason: String?, by asker: RequestAsker, name: String, now: Date) throws -> Answered? {
        guard let (store, row, _) = try load(item), let entry = RegistroStore(paths: paths).state()[item] else { return nil }
        guard asker.owns(entry.item) || holds(entry, asker) else { return .refused("\(item) is another agent's: only the one that asked it, or that has it now, takes it back") }
        guard row.state == .pending, entry.isOpen else {
            let busy = try store.read { try $0.get(Engine.Decision.self, item)?.state == .running }
            return .refused(busy ? "\(item) was chosen, and its effects are being done: it is not taken back" : "\(item) is \(row.state == .pending ? "closed" : row.state.rawValue) already")
        }
        var fields: [String: Engine.JSON] = ["outcome": .string("withdrawn"), "by": .string(name)]
        if let reason = reason?.trimmed.nilIfEmpty { fields["reason"] = .string(reason) }
        let result = Self.closing(over: row.result, fields)
        let won = try store.write { tx -> Bool in
            guard try tx.move(Engine.Request.self, item, seen: .pending, version: row.version, event: .cancel, by: "item withdraw", change: {
                $0.result = result
                $0.resolvedBy = ItemActor.agentPrefix + name
                $0.resolvedAt = now
            }).won != nil else { return false }
            try DecisionDesk(paths: paths).cancelled(item, reason: reason, tx, now: now)
            try tx.post(RegistroEvent(at: now, .withdrawn(item: item, by: name)))
            return true
        }
        _ = try? store.flush([.registro])
        return won ? .taken(words: "Withdrawn" + (reason?.trimmed.nilIfEmpty.map { ": \($0)" } ?? ""), resolved: [], complete: true) : .refused("\(item) was answered a moment ago from elsewhere")
    }

    /// Given to it, or passed to it when its owner was gone.
    private func holds(_ entry: RegistroState.Entry, _ asker: RequestAsker) -> Bool {
        guard let scope = asker.scope, let role = scope.role else { return false }
        // A gift names its project; an owner gone passes to the director by its role alone.
        return (entry.item.owner.project == scope.project && AssignedWork.same(entry.givenTo, role, in: scope.project)) || entry.givenTo == "\(scope.project)/\(role)"
            || RunScope.isDirector(entry, project: scope.project, role: role)
    }
}
