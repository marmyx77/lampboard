import Foundation
import LampBoardCore

/// What A-A17's walk reads, from the store as the lanes keep it: the pieces of work and where
/// they stand (`work`), what each waits for (part C's `workLinks`, lane requests' `workWaits`),
/// what has a run going, and what waits on the person in the Registro. A table that is not
/// there is named, never taken for «nothing waits».
enum BlockerFacts {

    static let tables = ["workLinks", "workWaits"]

    /// What each piece of work waits for, both ways it is kept: `lampd work depends` (`workLinks`,
    /// blocked_by) and a lane request's waits (`workWaits`). Read wherever «what it waits for» is
    /// asked: one of the two alone misses the other's (E-R14).
    static func waits(_ tx: StoreTransaction, item: String? = nil) throws -> [(item: String, waitsFor: String)] {
        let one = item.map { [SQLValue.text($0)] } ?? []
        let links = try tx.query("SELECT item, other AS waitsFor FROM workLinks WHERE kind = 'blocked_by'" + (item == nil ? "" : " AND item = ?"), one)
        let lanes = try tx.query("SELECT item, waitsFor FROM workWaits" + (item == nil ? "" : " WHERE item = ?"), one)
        var seen = Set<String>(), out: [(item: String, waitsFor: String)] = []
        for row in links + lanes {
            guard let it = row["item"]?.text, let waited = row["waitsFor"]?.text, seen.insert(it + "\u{1}" + waited).inserted else { continue }
            out.append((it, waited))
        }
        return out.sorted { ($0.item, $0.waitsFor) < ($1.item, $1.waitsFor) }
    }

    static func read(_ tx: StoreTransaction, _ state: RegistroState) throws -> (facts: BlockerAttention.Facts, blocked: [String], notRead: [String]) {
        var f = BlockerAttention.Facts()
        let present = Set(try tx.query("SELECT name FROM sqlite_schema WHERE type = 'table'").compactMap { $0["name"]?.text })
        let notRead = tables.filter { !present.contains($0) }
        for work in try tx.all(Engine.Work.self) {
            let entry = state[work.item]
            f.nodes[work.item] = .init(id: work.item, title: entry?.item.title ?? work.item, status: work.state.rawValue, role: work.role)
            if let run = work.run, let row = try tx.get(Engine.Run.self, run), row.state.isOpen { f.active.insert(work.item) }
        }
        // What the person has in hand: their questions and their own steps.
        for entry in state.all where entry.isOpen && (entry.item.kind == .question || entry.item.kind == .onlyYou) {
            if f.nodes[entry.item.id] == nil {
                f.nodes[entry.item.id] = .init(id: entry.item.id, title: entry.item.title, status: "todo", person: "you")
            } else {
                f.waiting.insert(entry.item.id)
            }
        }
        if present.contains("workLinks") {
            for row in try tx.query("SELECT item, kind, other FROM workLinks ORDER BY item, other") {
                guard let item = row["item"]?.text, let other = row["other"]?.text, let kind = row["kind"]?.text else { continue }
                // A part's parent waits on it; a blocked one on its blocker.
                if kind == "child_of" { f.edges[other, default: []].append(item) } else { f.edges[item, default: []].append(other) }
            }
        }
        if present.contains("workWaits") {
            for row in try tx.query("SELECT item, waitsFor FROM workWaits ORDER BY item, waitsFor") {
                guard let item = row["item"]?.text, let waited = row["waitsFor"]?.text, !(f.edges[item] ?? []).contains(waited) else { continue }
                f.edges[item, default: []].append(waited)
            }
        }
        let blocked = f.nodes.values.filter { $0.status == WorkState.blocked.rawValue }.map(\.id).sorted()
        return (f, blocked, notRead)
    }
}

extension AttentionDesk {

    static let blockerPrefix = "attention:blocker:"

    /// One card per terminal blocker, «holds N», kept true at each look (A-A17).
    func blockers(_ store: Store, _ state: RegistroState, now: Date) -> [RegistroEvent] {
        guard let read = (try? store.read { try BlockerFacts.read($0, state) }) else { return [] }
        let rows = BlockerAttention.rows(read.facts, blocked: read.blocked)
        var out: [RegistroEvent] = []
        let open = state.all.filter { $0.isOpen && ($0.item.identityKey?.hasPrefix(Self.blockerPrefix) ?? false) }
        let keys = Set(rows.map { Self.blockerPrefix + $0.terminal })
        for entry in open where !keys.contains(entry.item.identityKey ?? "") {
            out.append(RegistroEvent(at: now, .closed(item: entry.item.id, reason: .recovered, by: "lampd: nothing waits on it any more")))
        }
        for row in rows {
            let key = Self.blockerPrefix + row.terminal
            let terminal = read.facts.nodes[row.terminal]
            let held = row.holds.map { read.facts.nodes[$0]?.title ?? $0 }
            let detail = "Waiting on it: " + held.joined(separator: ", ") + "." + (read.notRead.isEmpty ? "" : " At least: \(read.notRead.joined(separator: ", ")) could not be read.")
            if let entry = open.first(where: { $0.item.identityKey == key }), entry.item.detail == detail { continue }
            var item = RegistroItem(id: "blocker-\(TaskExecutor.slug(row.terminal))-\(Int(now.timeIntervalSince1970))", kind: .problem,
                                    title: "\(terminal?.title ?? row.terminal) holds \(row.weight) \(row.weight == 1 ? "piece" : "pieces") of work",
                                    detail: detail, owner: ItemOwner(project: state[row.terminal]?.item.owner.project ?? "-", role: terminal?.role),
                                    account: "-", author: "lampd", source: ItemSource(text: detail, via: ItemSource.executor), createdAt: now, identityKey: key)
            item.edition = 1
            out.append(RegistroEvent(at: now, .created(item)))
        }
        return out
    }
}
