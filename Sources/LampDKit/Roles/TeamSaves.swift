import Foundation
import LampBoardCore

/// One change of a team's files (T-L23, T-I02): who made it, from where, and what each
/// file was and became.
public struct TeamSave: EngineRow, Equatable {
    public static let table = "teamSaves"
    public static let key = ["project", "seq"]
    public static let columns: [String: Engine.Column] = ["seq": .int, "at": .date, "restoredFrom": .int, "changes": .json]
    public enum State: String, Codable, Sendable {
        /// Begun: its files may be on the disk or not.
        case writing
        case saved
        /// It did not come to the disk, or was taken back from it.
        case failed
    }
    public var project: String
    public var seq: Int
    public var state: State
    public var at: Date
    /// `person`, `lampd`, `agent`, or nobody's name: `disk`.
    public var by: String
    /// `apply`, `hire`, `write`, `remove`, `restore`, `disk`.
    public var source: String
    public var run: String?
    public var restoredFrom: Int?
    public var changes: [TeamRevision.Change]
    /// The item that asks the person about it.
    public var item: String?
    /// What of a save that failed is still on the disk.
    public var note: String?
}

public struct TeamSaveFile: EngineRow, Equatable {
    public static let table = "teamSaveFiles"
    public static let key = ["project", "seq", "path"]
    public static let columns: [String: Engine.Column] = ["seq": .int, "bytes": .int, "mode": .int]
    public var project: String
    public var seq: Int
    public var path: String
    /// Nil when it was not there.
    public var beforeSha: String?
    public var afterSha: String?
    /// Nil for what is no text, or too large to be kept.
    public var beforeText: String?
    public var afterText: String?
    public var bytes: Int
    /// How it was, before.
    public var mode: Int?
}

/// A file as the last change left it.
struct TeamHead: EngineRow {
    static let table = "teamHeads"
    static let key = ["project", "path"]
    static let columns: [String: Engine.Column] = [:]
    var project: String
    var path: String
    var sha: String
    var text: String?
}

extension TeamDesk {

    // MARK: reading what was saved

    // theirs: server/src/services/agent-instruction-revisions.ts#history at dadbc495
    /// The saves, newest first, with those that came to nothing; those that touched one path
    /// or one role's files, when named.
    /// - Parameter before: older than this one.
    public func history(path: String? = nil, role: String? = nil, before: Int? = nil, limit: Int = 50) throws -> (saves: [TeamSave], next: Int?) {
        let limit = max(1, min(100, limit))
        guard Store.exists(paths) else { return ([], nil) }
        return try Store.open(paths).read { tx in
            if let before, try tx.get(TeamSave.self, key: [.text(project), .int(Int64(before))]).map({ $0.state != .writing }) != true { throw Refusal("no such change: \(before)") }
            var condition = "project = ? AND state != 'writing'"
            var values: [SQLValue] = [.text(project)]
            if let before { condition += " AND seq < ?"; values.append(.int(Int64(before))) }
            if let path { condition += " AND seq IN (SELECT seq FROM teamSaveFiles WHERE project = ? AND path = ?)"; values += [.text(project), .text(path)] }
            if let role {
                condition += " AND seq IN (SELECT seq FROM teamSaveFiles WHERE project = ? AND substr(path, 1, ?) = ?)"
                let home = "agents/\(role)/"
                values += [.text(project), .int(Int64(home.count)), .text(home)]
            }
            let found = try tx.all(TeamSave.self, where: condition, values, order: "seq DESC LIMIT \(limit + 1)")
            return (Array(found.prefix(limit)), found.count > limit ? found[limit - 1].seq : nil)
        }
    }

    /// The files of a save, whatever became of it.
    func files(of seq: Int) throws -> [TeamSaveFile] {
        try Store.open(paths).read { try $0.all(TeamSaveFile.self, where: "project = ? AND seq = ?", [.text(project), .int(Int64(seq))], order: "path") }
    }

    public func save(_ seq: Int) throws -> (save: TeamSave, files: [TeamSaveFile]) {
        guard Store.exists(paths) else { throw Refusal("no such change: \(seq)") }
        return try Store.open(paths).read { tx in
            guard let save = try tx.get(TeamSave.self, key: [.text(project), .int(Int64(seq))]), save.state == .saved else { throw Refusal("no such change: \(seq)") }
            return (save, try tx.all(TeamSaveFile.self, where: "project = ? AND seq = ?", [.text(project), .int(Int64(seq))], order: "path"))
        }
    }

    /// What a path was.
    enum Content {
        case absent, text(String)
        /// No text: where its bytes are, and what they are.
        case kept(String, File)
        /// Nothing says it, or it is not kept.
        case unknown
    }

    /// A path as a save left it.
    func content(of path: String, at seq: Int, in tx: StoreTransaction) throws -> Content {
        let saved = "seq IN (SELECT seq FROM teamSaves WHERE project = ? AND state = 'saved')"
        if let last = try tx.all(TeamSaveFile.self, where: "project = ? AND path = ? AND seq <= ? AND " + saved,
                                 [.text(project), .text(path), .int(Int64(seq)), .text(project)], order: "seq DESC LIMIT 1").first {
            return try content(path, last.afterSha, last.afterText, in: tx)
        }
        if let next = try tx.all(TeamSaveFile.self, where: "project = ? AND path = ? AND seq > ? AND " + saved,
                                 [.text(project), .text(path), .int(Int64(seq)), .text(project)], order: "seq LIMIT 1").first {
            return try content(path, next.beforeSha, next.beforeText, in: tx)
        }
        return .unknown
    }

    func content(_ path: String, _ sha: String?, _ text: String?, in tx: StoreTransaction) throws -> Content {
        guard let sha else { return .absent }
        if let text { return .text(text) }
        let file = File(sha: sha, text: nil, bytes: 0)
        let seqs = try tx.all(TeamSaveFile.self, where: "project = ? AND path = ? AND beforeSha = ?", [.text(project), .text(path), .text(sha)], order: "seq DESC").map(\.seq)
        return TeamKept(paths: paths, project: project, folder: folder).find(path, file, takenBy: seqs).map { .kept($0, file) } ?? .unknown
    }

    // theirs: server/src/services/agent-instruction-revisions.ts#readRevision at dadbc495
    /// A file as a save left it.
    public func read(_ path: String, at seq: Int) throws -> String {
        _ = try save(seq)
        switch try Store.open(paths).read({ try content(of: path, at: seq, in: $0) }) {
        case .text(let text): return text
        case .absent: throw Refusal("\(path) was not there at \(seq)")
        case .kept(let at, _): throw Refusal("\(path) at \(seq) is no text: it is kept in \(at)")
        case .unknown: throw Refusal("the content of \(path) at \(seq) is not kept")
        }
    }

    // theirs: server/src/services/agent-instruction-revisions.ts#diff at dadbc495
    /// What changed of a path between two saves; with one, what that save changed.
    public func diff(_ path: String, from: Int? = nil, to: Int) throws -> (removed: [String], added: [String]) {
        let (_, files) = try save(to)
        if let from {
            _ = try save(from)
            return try Store.open(paths).read { tx in
                func words(_ seq: Int) throws -> String {
                    switch try content(of: path, at: seq, in: tx) {
                    case .text(let text): return text
                    case .absent: return ""
                    case .kept: throw Refusal("\(path) at \(seq) is no text")
                    case .unknown: throw Refusal("the content of \(path) is not kept")
                    }
                }
                return TeamRevision.diff(try words(from), try words(to))
            }
        }
        guard let file = files.first(where: { $0.path == path }) else { throw Refusal("\(to) did not change \(path)") }
        guard file.beforeText != nil || file.beforeSha == nil, file.afterText != nil || file.afterSha == nil else { throw Refusal("the content of \(path) is not kept") }
        return TeamRevision.diff(file.beforeText ?? "", file.afterText ?? "")
    }

    /// The paths that are as somebody wrote them on the disk, and the person has not said
    /// they keep: since the team was first looked at.
    func unsaid() throws -> [String] {
        _ = try adopted()
        let state = RegistroStore(paths: paths).state()
        return try Store.open(paths).read { tx in
            let known = try tx.query("SELECT DISTINCT path FROM teamSaveFiles WHERE project = ? ORDER BY path", [.text(project)]).compactMap { $0["path"]?.text }
            return try known.filter { !$0.hasPrefix("projects/") }.filter { path in
                guard let last = try tx.all(TeamSaveFile.self, where: "project = ? AND path = ? AND seq IN (SELECT seq FROM teamSaves WHERE project = ? AND state = 'saved')",
                                            [.text(project), .text(path), .text(project)], order: "seq DESC LIMIT 1").first,
                      let save = try tx.get(TeamSave.self, key: [.text(project), .int(Int64(last.seq))]), save.source == "disk" else { return false }
                return save.item.flatMap { state[$0] }?.answer != TeamEdits.keep
            }
        }
    }

    /// The sidecar as it was before the changes nobody saved by the door and the person has not
    /// kept: nil when there are none since what the person last kept.
    /// Read only: it writes no look and makes no store.
    func heldSidecar() throws -> String? {
        guard Store.exists(paths) else { return nil }
        let state = RegistroStore(paths: paths).state()
        return try Store.open(paths).read { tx in
            var held: String?
            let saved = "seq IN (SELECT seq FROM teamSaves WHERE project = ? AND state = 'saved')"
            for file in try tx.all(TeamSaveFile.self, where: "project = ? AND path = ? AND " + saved, [.text(project), .text(TeamFormat.sidecar), .text(project)], order: "seq DESC") {
                guard let save = try tx.get(TeamSave.self, key: [.text(project), .int(Int64(file.seq))]), save.source == "disk" else { break }
                // Kept by the person, or nothing to ask: from here on it holds.
                if save.item == TeamEdits.nothing || save.item.flatMap({ state[$0] })?.answer == TeamEdits.keep { break }
                held = file.beforeText
            }
            if let held { return held }
            // Changed since the last look, and not looked at yet: what the last look saw.
            let head = try tx.get(TeamHead.self, key: [.text(project), .text(TeamFormat.sidecar)])
            guard let head, head.sha != disk()[TeamFormat.sidecar]?.sha else { return nil }
            return head.text
        }
    }

    /// Whether the team had this role by the person's word: by Change team or by a hire, and
    /// not by what somebody wrote in the folder.
    func wasRole(_ role: String) -> Bool {
        let rows = try? Store.open(paths).read { tx in
            try tx.query("SELECT 1 FROM teamSaveFiles f JOIN teamSaves s ON s.project = f.project AND s.seq = f.seq WHERE f.project = ? AND f.path = ? AND s.state = 'saved' AND s.source IN ('apply', 'hire') LIMIT 1",
                         [.text(project), .text("agents/\(role)/\(RoleBundle.entry)")])
        }
        return rows?.isEmpty == false
    }

    /// Who last wrote the bytes a file has now; nil when nobody's save is of them.
    public func writer(of path: String) throws -> TeamSave? {
        guard Store.exists(paths), let now = disk()[path] else { return nil }
        return try Store.open(paths).read { tx in
            guard let file = try tx.all(TeamSaveFile.self, where: "project = ? AND path = ? AND afterSha = ? AND seq IN (SELECT seq FROM teamSaves WHERE project = ? AND state = 'saved')",
                                        [.text(project), .text(path), .text(now.sha), .text(project)], order: "seq DESC LIMIT 1").first else { return nil }
            return try tx.get(TeamSave.self, key: [.text(project), .int(Int64(file.seq))])
        }
    }

    /// The edit that puts the files back as a save left them; one path, or all of them. What
    /// a role may do and what it may spend stay as they are now (D270).
    /// - Returns: with it, the paths whose content was not kept: they stay as they are.
    func restoring(_ seq: Int, path: String? = nil) throws -> (edit: Edit, left: [String]) {
        _ = try save(seq)
        let now = try adopted()
        return try Store.open(paths).read { tx in
            let known = try path.map { [$0] } ?? tx.query("SELECT DISTINCT path FROM teamSaveFiles WHERE project = ? ORDER BY path", [.text(project)]).compactMap { $0["path"]?.text }
            var edit = Edit(), left: [String] = []
            for path in known {
                switch try content(of: path, at: seq, in: tx) {
                case .text(let text): if now[path]?.text != text { edit.write[path] = text }
                case .absent:
                    guard let there = now[path] else { continue }
                    if there.isNameless { left.append(path) } else { edit.delete.append(path) }
                case .kept(let from, let file): if now[path]?.sha != file.sha { edit.copy[path] = (from, file) }
                case .unknown:
                    if known.count == 1 { throw Refusal("the content of \(path) at \(seq) is not kept") }
                    left.append(path)
                }
            }
            edit.was = Dictionary(uniqueKeysWithValues: known.map { ($0, now[$0]?.sha) })
            var after = try applied(edit, to: now)
            // The sidecar it puts back, or the one there for a role that comes back.
            let present = verdict(now).team, joins = verdict(after).team?.roles.contains { present?.role($0.slug) == nil } == true
            if let was = edit.write[TeamFormat.sidecar] ?? (present != nil && joins ? now[TeamFormat.sidecar]?.text : nil) {
                after[TeamFormat.sidecar] = Self.file(Data(was.utf8))
                let text = try TeamLimits.kept(of: present, in: was) { candidate in
                    after[TeamFormat.sidecar] = Self.file(Data(candidate.utf8))
                    return verdict(after).team
                }
                edit.write[TeamFormat.sidecar] = text == now[TeamFormat.sidecar]?.text ? nil : text
            }
            return (edit, left)
        }
    }
}
