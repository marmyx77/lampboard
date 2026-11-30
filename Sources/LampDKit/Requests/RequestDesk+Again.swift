// Follows Paperclip's server/src/services/approvals.ts at dadbc495, `resubmit`. MIT, Copyright
// (c) 2025 Paperclip AI. Changed: the same item, its words said in its conversation. See
// Ported/PAPERCLIP.md.
import Foundation
import LampBoardCore

/// What was sent back for changes, sent again by the agent that asked it (A-D14).
extension RequestDesk {

    public enum Resubmitted: Equatable {
        /// The new version's item.
        case sent(String)
        case refused(String)
    }

    // theirs: server/src/services/approvals.ts#resubmit at dadbc495
    /// A new version, whole on a page of its own; the one sent back is over, and a yes to it is
    /// none (verifier three on A-D14): the person says yes to what they were shown.
    /// - Parameter request: as it is now; nil, as it was, about what it is about now.
    public func resubmit(_ item: String, _ request: ItemRequest?, by asker: RequestAsker, now: Date) throws -> Resubmitted {
        let registro = RegistroStore(paths: paths).state()
        guard let (store, row, before) = try load(item), let entry = registro[item] else { return .refused("\(item) asks nothing with a form") }
        guard asker.owns(entry.item) || Self.sameTask(row.sourceRun, asker.scope?.run) else { return .refused("\(item) is another agent's") }
        guard entry.isOpen, row.state == .pending, ItemRequest.isRevisionAsked(row.result) else { return .refused("\(item) was not sent back for changes") }
        var next = request ?? before
        guard next.kind == before.kind else { return .refused("\(item) is a \(before.kind.rawValue)") }
        next.title = next.title ?? before.title
        (next.idempotencyKey, next.parallel, next.sourceRun) = (nil, true, row.sourceRun)
        let id = Self.version(after: item, registro), shown = RequestCommand.shown(next, item: id)
        // A new item of the request's own words: nothing of what the old one said beside them comes along.
        var made = RegistroItem(id: id, kind: entry.item.kind, title: shown.title, detail: shown.detail, owner: entry.item.owner, account: entry.item.account,
                                author: entry.item.owner.role ?? "agent", source: ItemSource(session: entry.item.source.session, text: shown.title, via: "item resubmit"),
                                createdAt: now, options: shown.options)
        made.edition = entry.item.edition
        let filing = Filing(request: next, item: made, events: [RegistroEvent(at: now, .created(made))])
        guard case .row(let fresh) = try prepare(filing, store, registro, by: asker, now: now) else {
            if case .refused(let why) = try prepare(filing, store, registro, by: asker, now: now) { return .refused(why) }
            return .refused("\(item) could not be sent again")
        }
        let result = Self.closing(over: row.result, ["outcome": .string("superseded_by_newer_request"), "supersededBy": .string(id)])
        let told = ItemMessage(id: "m-" + UUID().uuidString.lowercased(), by: "rule", name: "lampd", text: "Sent again, changed, as \(id): this one is answered there.", at: now, what: Self.outcomeWord)
        do {
            try store.write { tx in
                guard try tx.move(Engine.Request.self, item, seen: .pending, version: row.version, event: .expire, by: "item resubmit", change: {
                    $0.result = result
                    $0.resolvedBy = "lampd"
                    $0.resolvedAt = now
                }).won != nil else { throw NotProposed(why: "\(item) changed a moment ago") }
                if before.kind == .decision { try DecisionDesk(paths: paths).cancelled(item, reason: "superseded_by_newer_request", tx, now: now) }
                try tx.post(RegistroEvent(at: now, .said(item: item, message: told, back: nil)))
                try tx.post(RegistroEvent(at: now, .withdrawn(item: item, by: entry.item.owner.role ?? entry.item.author)))
                _ = try write(filing, fresh, registro, by: asker, tx, now: now)
            }
        } catch let no as NotProposed { return .refused(no.why) }
        _ = try? store.flush([.registro])
        return .sent(id)
    }

    /// The next version's id: `p-v2`, `p-v3`.
    static func version(after item: String, _ state: RegistroState) -> String {
        let base = item.range(of: #"-v[0-9]+$"#, options: .regularExpression).map { String(item[..<$0.lowerBound]) } ?? item
        var n = 2
        while state["\(base)-v\(n)"] != nil { n += 1 }
        return "\(base)-v\(n)"
    }

    /// Two runs of one task.
    static func sameTask(_ a: String?, _ b: String?) -> Bool {
        guard let a, let b, let left = a.split(separator: "#").first, let right = b.split(separator: "#").first else { return false }
        return left == right
    }
}
