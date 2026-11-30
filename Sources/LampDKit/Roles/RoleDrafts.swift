// Ported from Paperclip (github.com/paperclipai/paperclip),
// server/src/modules/agent-lifecycle (setup drafts: `requestAgentHireInTransaction` with
// `setupOnly`, `setupAgentId`) at dadbc495. MIT, Copyright (c) 2025 Paperclip AI.
// Changed: a draft is a row and no role, so there is nothing to hold; finishing it is the
// person's proposal and their yes at once, by the same road as any other. See
// Ported/PAPERCLIP.md.
import Foundation
import LampBoardCore

/// A role being set up (T-L26): a name and whatever is known so far, kept until it is
/// finished; nothing of it is in the team, and nothing of it runs but the test that is asked.
public struct RoleDrafts {

    public struct Row: EngineRow, Equatable {
        public static let table = "roleDrafts"
        public static let key = ["id"]
        public static let columns: [String: Engine.Column] = ["draft": .json, "revision": .int, "createdAt": .date, "updatedAt": .date]
        public enum State: String, Codable, Sendable {
            case open
            /// Frozen: what is made is this, and no other word of it is taken.
            case finished
        }
        public var id: String
        public var project: String
        public var draft: [String: Engine.JSON]
        public var revision: Int
        public var state: State
        public var item: String?
        public var createdAt: Date
        public var updatedAt: Date
    }

    public let paths: LampDPaths
    public var now: () -> Date
    public init(paths: LampDPaths, now: @escaping () -> Date = Date.init) {
        self.paths = paths
        self.now = now
    }

    typealias Refusal = RoleKeeper.Refusal

    static let fields = RoleProposal.fieldNames.union(["template"])

    /// The same id again is the same draft.
    public func begin(_ id: String, project: String, name: String) throws -> Row {
        guard TeamAction.isName(id) else { throw Refusal("\(id) is not a draft's name") }
        guard !name.trimmed.isEmpty else { throw Refusal("a role being set up has a name") }
        guard TeamsConfig.load(paths.teamsFile).projects[project]?.folder != nil else { throw Refusal("\(project) has no team in teams.json") }
        return try Store.open(paths).write { tx in
            if let known = try tx.get(Row.self, id) {
                guard known.project == project else { throw Refusal("\(id) is a draft of \(known.project)") }
                return known
            }
            let row = Row(id: id, project: project, draft: ["name": .string(name.trimmed)], revision: 1, state: .open, item: nil, createdAt: tx.at, updatedAt: tx.at)
            try tx.insert(row)
            return row
        }
    }

    public func all(_ project: String) throws -> [Row] {
        guard Store.exists(paths) else { return [] }
        return try Store.open(paths).read { try $0.all(Row.self, where: "project = ?", [.text(project)], order: "createdAt, id") }
    }

    public func get(_ id: String) throws -> Row {
        guard Store.exists(paths), let row = try Store.open(paths).read({ try $0.get(Row.self, id) }) else { throw Refusal("no such draft: \(id)") }
        return row
    }

    /// What is said of it changed: a field with nothing is taken away. Every field, or none.
    public func set(_ id: String, _ data: Data, expecting: Int?) throws -> Row {
        guard let patch = try? JSONDecoder().decode([String: Engine.JSON].self, from: data) else { throw Refusal(#"not a JSON object: {"why":…,"tokens":…}"#) }
        if let odd = patch.keys.sorted().first(where: { !Self.fields.contains($0) }) { throw Refusal("\(odd) is not a field of a role") }
        return try Store.open(paths).write { tx in
            guard var row = try tx.get(Row.self, id) else { throw Refusal("no such draft: \(id)") }
            guard row.state == .open else { throw Refusal("\(id) is finished: what it made is changed as any role is") }
            if let expecting, expecting != row.revision { throw Refusal("\(id) changed since: read it again (it is at \(row.revision))") }
            for (key, value) in patch { row.draft[key] = value == .null ? nil : value }
            guard case .string(let name)? = row.draft["name"], !name.trimmed.isEmpty else { throw Refusal("a role being set up has a name") }
            row.revision += 1
            row.updatedAt = tx.at
            try tx.save(row)
            return row
        }
    }

    public func drop(_ id: String) throws {
        try Store.open(paths).write { tx in
            guard let row = try tx.get(Row.self, id) else { throw Refusal("no such draft: \(id)") }
            guard row.state == .open else { throw Refusal("\(id) is finished") }
            try tx.query("DELETE FROM roleDrafts WHERE id = ?", [.text(id)])
        }
    }

    /// The proposal a draft is now: what it does not say has the words it would have; its
    /// folder's name is its own, or the first free one of its name.
    func proposal(_ row: Row) throws -> RoleProposal {
        var draft = row.draft
        let taken = Set(RoleMembers.live(row.project, paths: paths).filter { $0.status != .terminated }.map(\.slug))
        if draft["role"] == nil, case .string(let name)? = draft["name"] { draft["role"] = .string(RoleNames.free(name, taken: taken).slug) }
        if draft["why"] == nil { draft["why"] = .string("You set it up.") }
        switch RoleProposal.read(try JSONEncoder().encode(draft), project: row.project) {
        case .success(let proposal): return proposal
        case .failure(let problems): throw Refusal("not finished: " + problems.lines.joined(separator: "; "))
        }
    }

    /// What its test would be of: the agent it says, in the team's folder and account.
    func trial(_ row: Row) throws -> Data {
        var out: [String: Engine.JSON] = [:]
        if let agent = row.draft["agent"] { out["agent"] = agent }
        return try JSONEncoder().encode(out)
    }

    // theirs: server/src/modules/agent-lifecycle/index.ts#requestAgentHireInTransaction at dadbc495
    /// Finished: frozen as it is, proposed by the person and said yes to, once. Asked again
    /// before its item was written, the same item is written.
    /// - Returns: the item.
    public func finish(_ id: String) throws -> String {
        let store = try Store.open(paths)
        let before = try get(id)
        let registro = RegistroStore(paths: paths)
        if before.state == .finished {
            guard let item = before.item else { throw Refusal("\(id) is no longer available: it is finished") }
            if let entry = registro.state()[item] {
                // Proposed, and cut short before its yes: that yes is said now. Said, and being carried out: by this too.
                guard entry.isOpen && RoleProposal.stage(of: entry) == .proposed && entry.thread.isEmpty || RoleProposal.stage(of: entry) == .preparing else { throw Refusal("\(id) is no longer available: it is finished (\(item))") }
                return item
            }
        }
        let proposal = try proposal(before)
        var there: String?
        switch proposal.admission(project: before.project, in: registro.state()) {
        case .refused(let why): throw Refusal(why)
        // The same words wait for a yes already: it is that one's.
        case .same(let item): there = item
        case .new: break
        }
        // A name nobody can have taken, said before it is written; the same when it is asked again.
        let item = before.item ?? there ?? "draft-\(id)-" + UUID().uuidString.prefix(8).lowercased()
        try store.write { tx in
            guard var row = try tx.get(Row.self, id), row.revision == before.revision else { throw Refusal("\(id) changed since: read it again") }
            // As it is made: its name and its words do not move from here.
            row.draft = try JSONDecoder().decode([String: Engine.JSON].self, from: JSONEncoder().encode(proposal))
            row.state = .finished
            row.item = item
            row.updatedAt = tx.at
            try tx.save(row)
        }
        if there != nil, registro.state()[item] != nil { return item }
        var made = proposal.item(id: item, project: before.project, by: nil, account: TeamsConfig.load(paths.teamsFile).projects[before.project]?.account ?? "default", now: now())
        made.author = "you"
        made.idempotencyKey = item
        try registro.append(RegistroEvent(at: now(), .created(made)))
        return item
    }
}
