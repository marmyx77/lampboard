// Follows Paperclip's server/src/services/approvals.ts at dadbc495, `resubmit`. MIT, Copyright
// (c) 2025 Paperclip AI. Changed: the same item, its words said in its conversation. See
// Ported/PAPERCLIP.md.
import Foundation
import LampBoardCore

/// What was sent back for changes, sent again by the agent that asked it (A-D14).
extension RequestDesk {

    // theirs: server/src/services/approvals.ts#resubmit at dadbc495
    /// - Parameter request: as it is now; nil, as it was, about what it is about now.
    public func resubmit(_ item: String, _ request: ItemRequest?, by asker: RequestAsker, now: Date) throws -> Filed {
        guard let (store, row, before) = try load(item), let entry = RegistroStore(paths: paths).state()[item] else { return .refused("\(item) asks nothing with a form") }
        guard asker.owns(entry.item) else { return .refused("\(item) is another agent's") }
        guard entry.isOpen, row.state == .pending, ItemRequest.isRevisionAsked(row.result) else { return .refused("\(item) was not sent back for changes") }
        var next = request ?? before
        guard next.kind == before.kind else { return .refused("\(item) is a \(before.kind.rawValue)") }
        next.title = next.title ?? before.title
        var bound: Engine.JSON?
        switch bind(next, of: entry.item.owner.project, by: asker) {
        case .refused(let why): return .refused(why)
        case .bound(let rows): bound = next.targets.isEmpty ? nil : rows.json
        }
        let words = (["Sent again" + (RequestWords.plain(next).map { ":\n\($0)" } ?? ".")] + [RequestTerminal.words(next, item: item)].compactMap { $0 }).joined(separator: "\n\n")
        let message = ItemMessage(id: "m-" + UUID().uuidString.lowercased(), by: "agent", name: entry.item.owner.role ?? entry.item.author, text: String(words.prefix(ItemMessage.maxText)), at: now)
        let won = try store.write { tx -> Bool in
            guard try tx.claim(Engine.Request.self, item, column: "version", seen: .int(Int64(row.version)),
                               set: ["payload": .text(try Self.text(Self.stored(next))), "bound": try bound.map { .text(try Self.text($0)) } ?? .null, "result": .null], by: "item resubmit") else { return false }
            try tx.post(RegistroEvent(at: now, .said(item: item, message: message, back: true)))
            return true
        }
        _ = try? store.flush([.registro])
        return won ? .written(replaced: []) : .refused("\(item) changed a moment ago")
    }
}
