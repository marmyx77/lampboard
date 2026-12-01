// Follows Paperclip (github.com/paperclipai/paperclip) at dadbc495: the accept branch of
// `resolveSuggestedTasks` in server/src/services/issue-thread-interactions.ts and the
// re-authorisation of each effect in server/src/routes/issues.ts. MIT, Copyright (c) 2025
// Paperclip AI. Changed: a task is an item of the Registro and a piece of work of the store,
// written in the very write that records the yes; who may do it is read from the team as it
// is now. See Ported/PAPERCLIP.md.
import Foundation
import LampBoardCore

/// A yes to suggested work, made into work in the write that records it (A-I08, A-I39, T-O13):
/// the chosen drafts, parents first, each an item and a piece of work of its role, or none.
struct SuggestedWork {
    let paths: LampDPaths

    /// The result to write: the outcome's, with the tasks the yes made.
    /// - Throws: `RequestDesk.NotProposed` when one of them cannot be made now: nothing is written.
    func made(_ outcome: RequestOutcome, _ row: Engine.Request, entry: RegistroState.Entry?, _ tx: StoreTransaction, now: Date) throws -> Engine.JSON {
        guard row.kind == .suggestTasks, outcome.event == .accept, let entry, let request = RequestDesk.request(row),
              case .tasks(let tasks) = request.payload else { return outcome.result }
        let chosen = Set(RequestWakes.list(outcome.result, "selectedClientKeys"))
        let project = entry.item.owner.project
        // theirs: server/src/routes/issues.ts#resolveSuggestedTasksAuthorizedSubset at dadbc495
        if let why = refusal(tasks.drafts.filter { chosen.contains($0.key) }, project: project, asker: entry.item.owner.role) {
            throw RequestDesk.NotProposed(why: why)
        }
        let state = RegistroStore(paths: paths).state()
        let under = try RequestWakes.work(of: row, tx)?.item
        var ids: [String: String] = [:], made: [Engine.JSON] = []
        for draft in Self.parentsFirst(tasks.drafts.filter { chosen.contains($0.key) }) {
            let index = tasks.drafts.firstIndex { $0.key == draft.key } ?? 0
            let id = "\(row.item)-t\(index + 1)"
            let known = try tx.get(Engine.Work.self, id)
            if state[id] != nil || known != nil { throw RequestDesk.NotProposed(why: "\(id) is there already") }
            let role = draft.role ?? entry.item.owner.role
            var item = RegistroItem(id: id, kind: .decided, title: draft.title, detail: draft.description, owner: ItemOwner(project: project, role: role),
                                    account: entry.item.account, author: entry.item.owner.role ?? entry.item.author,
                                    source: ItemSource(session: entry.item.source.session, text: "Suggested in \(row.item)", via: Self.via), createdAt: now)
            item.why = "You said yes to it on \(row.item)."
            try tx.post(RegistroEvent(at: now, .created(item)))
            let work = Engine.Work(item: id, project: project, role: role, state: .todo, at: now)
            try tx.insert(work)
            if let parent = draft.parent.flatMap({ ids[$0] }) ?? under { try tx.insert(Engine.ItemLink(item: id, parent: parent, project: project, at: now)) }
            if let role {
                try tx.post(RegistroEvent(at: now, .given(item: id, to: "\(project)/\(role)")))
                // The person's yes is the person's word: its role is woken for it as for their own gift.
                if !WakeDesk.isDirector(paths, .init(project: project, role: role)) {
                    try CheckoutDesk.wake(tx, work, by: .person, key: "given:\(id):\(Int(now.timeIntervalSince1970 * 1000))", automatic: false)
                }
            }
            ids[draft.key] = id
            var one: [String: Engine.JSON] = ["clientKey": .string(draft.key), "item": .string(id)]
            if let role { one["role"] = .string(role) }
            if let parent = draft.parent.flatMap({ ids[$0] }) { one["parent"] = .string(parent) }
            made.append(.object(one))
        }
        guard case .object(var fields) = outcome.result else { return outcome.result }
        fields["createdTasks"] = .array(made)
        return .object(fields)
    }

    static let via = "suggested"

    /// Why the chosen drafts cannot be made now: a role that is not of the team, or is gone.
    func refusal(_ drafts: [SuggestedTasks.Draft], project: String, asker: String?) -> String? {
        let team = TeamsConfig.load(paths.teamsFile).projects[project]
        let desk = RequestDesk(paths: paths)
        for draft in drafts {
            guard let role = draft.role ?? asker else { continue }
            guard let team, team.roles?.contains(role) == true || team.director == role else {
                return "\(draft.key) is for \(role), and \(project) has no such role now: nothing was made. Ask the agent to suggest it again"
            }
            if desk.standing("\(project)/\(role)") == .gone { return "\(draft.key) is for \(role), which is gone: nothing was made" }
        }
        return nil
    }

    /// Each draft after its parent; in the order they were suggested otherwise.
    static func parentsFirst(_ drafts: [SuggestedTasks.Draft]) -> [SuggestedTasks.Draft] {
        var out: [SuggestedTasks.Draft] = [], placed = Set<String>(), left = drafts
        while !left.isEmpty {
            let ready = left.filter { draft in draft.parent.map { placed.contains($0) || !drafts.contains { $0.key == draft.parent } } ?? true }
            // A ring cannot be read in; what is left goes as it came.
            let next = ready.isEmpty ? left : ready
            out += next
            placed.formUnion(next.map(\.key))
            left.removeAll { draft in next.contains { $0.key == draft.key } }
        }
        return out
    }
}
