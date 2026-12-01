// The caller of the issue-graph liveness walk ported from Paperclip
// (github.com/paperclipai/paperclip), server/src/services/recovery/issue-graph-liveness.ts at dadbc495. MIT, Copyright
// (c) 2025 Paperclip AI. Changed: the nodes are a project's pieces of work in lampd's store, the
// edges what each waits for; a finding is a card to the person once, and its first candidate is
// woken when lampd starts work by itself. See Ported/PAPERCLIP.md.
import Foundation
import LampBoardCore

/// Work blocked behind a leaf nobody will move (E-R13), and who could move it (E-R14).
extension RecoveryDesk {

    /// What the walk found in a project, each finding once.
    @discardableResult
    func graph(project: String, team: TeamsConfig.Team, on: Bool, now: Date) -> [WorkGraph.Finding] {
        guard let store = try? Store.open(paths) else { return [] }
        let state = RegistroStore(paths: paths).state()
        guard let (nodes, edges, roles) = try? store.read({ tx in try Self.graphFacts(tx, project: project, team: team, state: state, now: now) }) else { return [] }
        let found = WorkGraph.findings(project: project, nodes, edges: edges, roles: roles, now: now)
        let keys = Set(found.map(\.key))
        _ = try? TaskLedger(paths: paths).transact(now: now) { tx in
            // What is no longer found has a path again: its record is settled, and a new one is a new finding.
            for gone in try Self.actions(tx, "project = ? AND cause = ? AND fingerprint LIKE 'harness_liveness:%' AND state IN ('active', 'escalated')",
                                         [.text(project), .text(RecoveryAction.Cause.stranded.rawValue)]) where !keys.contains(gone.fingerprint) {
                if try Self.settle(tx, action: gone.id, .resolved, .restored, note: "it has a path again"), let card = gone.card {
                    try tx.post(RegistroEvent(at: tx.at, .closed(item: card, reason: .recovered, by: "lampd: it has a path again")))
                }
            }
            for finding in found {
                let known = try Self.actions(tx, "project = ? AND item = ? AND fingerprint = ? AND state IN ('active', 'escalated')",
                                             [.text(project), .text(finding.item), .text(finding.key)])
                // A blocker that is nobody's is the person's to give (Paperclip's «Assign blocker»: no
                // owner for blocked_by_unassigned_issue, server/src/services/issues.ts at dadbc495).
                let owner = finding.state == .unassigned ? nil : known.first?.role ?? finding.candidates.first?.role
                let words = "\(finding.reason) \(owner.map { "\($0) is the one to look at it (\(finding.candidates.first?.why.rawValue ?? "its owner"))." } ?? "No role can look at it: it is yours.")"
                if known.isEmpty {
                    var card = RegistroItem(id: "graph-\(finding.item)-\(Int(tx.at.timeIntervalSince1970))", kind: .problem, title: "Blocked with nobody to move it",
                                            detail: words + " Path: " + finding.path.joined(separator: " → ") + ".",
                                            owner: ItemOwner(project: project, role: owner), account: "", author: "lampd",
                                            source: ItemSource(text: finding.reason, via: ItemSource.executor), createdAt: tx.at, identityKey: finding.key)
                    card.edition = 1
                    try tx.post(RegistroEvent(at: tx.at, .created(card)))
                    var action = RecoveryAction(id: "ra-" + UUID().uuidString.lowercased(), project: project, item: finding.item, role: owner, cause: .stranded, fingerprint: finding.key,
                                                owner: owner.map { .role($0) } ?? .person, nextAction: words, maxAttempts: 1, at: tx.at)
                    action.card = card.id
                    try Self.upsert(tx, action)
                }
                // The first who can move it is woken about the leaf, when lampd starts work by itself: at
                // every look while the finding stands, not only the one that found it (a card made while
                // retries were off wakes nobody until they are on), and once for the same finding — the
                // key is the finding's, as Paperclip keys its backstop wake on the state it heals.
                guard on, let owner, try Self.runs(tx, paths, .init(project: project, role: owner)),
                      try tx.query("SELECT 1 FROM wakes WHERE idempotencyKey = ? AND state NOT IN ('skipped', 'cancelled') LIMIT 1", [.text(finding.key)]).isEmpty else { continue }
                let wake = WakeDesk.make(.init(project: project, role: owner), .graphBackstop, source: .automation, item: finding.leaf,
                                         payload: .object(["text": .string(words), "blocked": .string(finding.item)]), by: .lampd, Self.actor, key: finding.key, at: tx.at)
                _ = try WakeDesk.request(tx, wake)
            }
        }
        return found
    }

    /// The project's pieces of work, what each waits for, and its roles as they stand.
    static func graphFacts(_ tx: StoreTransaction, project: String, team: TeamsConfig.Team, state: RegistroState, now: Date) throws -> ([WorkGraph.Node], [WorkGraph.Edge], [WorkGraph.Role]) {
        let rows = try tx.all(Engine.Work.self, where: "project = ?", [.text(project)], order: "item")
        let monitors = Set(try tx.query("SELECT item FROM itemMonitors").compactMap { $0["item"]?.text })
        let nodes = try rows.map { row -> WorkGraph.Node in
            let entry = state[row.item]
            var node = WorkGraph.Node(row.item, entry.map { $0.isOpen ? row.state : (row.state == .cancelled ? .cancelled : .done) } ?? row.state, role: row.role, title: entry?.item.title)
            node.person = row.role == nil && entry?.item.owner.role == nil
            node.creator = entry?.item.author
            node.running = row.run == nil ? 0 : 1
            // Its own role's: a backstop wake of somebody else's about it is no path of its own.
            node.wakes = try tx.query("SELECT count(*) AS n FROM wakes WHERE item = ? AND role = ? AND state IN ('requested', 'held', 'queued')",
                                      [.text(row.item), .text(row.role ?? "")]).first?["n"]?.int ?? 0
            node.questions = state.all.filter { $0.isOpen && $0.item.related?.contains(row.item) == true && [ItemKind.question, .onlyYou].contains($0.item.kind) }.count
            if monitors.contains(row.item) { node.monitorAt = now.addingTimeInterval(60) }
            // In review, the person is its reviewer: a review the person must give, a request asked
            // from the work, or the person's own verdict on the stalled card (A-A18). It is never
            // a leaf for recovery to mend: what nothing looks after is the person's card, not ours.
            if row.state == .inReview { node.reviewer = .person }
            return node
        }
        let ids = Set(rows.map(\.item))
        let edges = try BlockerFacts.waits(tx).compactMap { w -> WorkGraph.Edge? in
            ids.contains(w.item) ? WorkGraph.Edge(w.waitsFor, blocks: w.item) : nil
        }
        let all = Set((team.roles ?? []) + [team.director].compactMap { $0 })
        let roles = try all.sorted().map { role -> WorkGraph.Role in
            let scope = WakeDesk.Scope(project: project, role: role)
            let standing: WorkGraph.Role.Standing = try tx.notInvokable(scope) != nil ? .terminated : tx.pause(of: scope) != nil ? .paused : .ready
            return WorkGraph.Role(role, standing, reportsTo: role == team.director ? nil : team.director)
        }
        return (nodes, edges, roles)
    }
}
