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
}

public struct TeamSaveFile: EngineRow, Equatable {
    public static let table = "teamSaveFiles"
    public static let key = ["project", "seq", "path"]
    public static let columns: [String: Engine.Column] = ["seq": .int, "bytes": .int]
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
    /// The saves, newest first; those that touched one path or one role's files, when named.
    /// - Parameter before: older than this one.
    public func history(path: String? = nil, role: String? = nil, before: Int? = nil, limit: Int = 50) throws -> (saves: [TeamSave], next: Int?) {
        let limit = max(1, min(100, limit))
        guard Store.exists(paths) else { return ([], nil) }
        return try Store.open(paths).read { tx in
            if let before, try tx.get(TeamSave.self, key: [.text(project), .int(Int64(before))])?.state != .saved { throw Refusal("no such change: \(before)") }
            var condition = "project = ? AND state = 'saved'"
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

    public func save(_ seq: Int) throws -> (save: TeamSave, files: [TeamSaveFile]) {
        guard Store.exists(paths) else { throw Refusal("no such change: \(seq)") }
        return try Store.open(paths).read { tx in
            guard let save = try tx.get(TeamSave.self, key: [.text(project), .int(Int64(seq))]), save.state == .saved else { throw Refusal("no such change: \(seq)") }
            return (save, try tx.all(TeamSaveFile.self, where: "project = ? AND seq = ?", [.text(project), .int(Int64(seq))], order: "path"))
        }
    }

    /// A path as a save left it; `.some(nil)` when it was not there, nil when nothing
    /// says how it was, or its content was not kept.
    func content(of path: String, at seq: Int, in tx: StoreTransaction) throws -> String?? {
        if let last = try tx.all(TeamSaveFile.self, where: "project = ? AND path = ? AND seq <= ? AND seq IN (SELECT seq FROM teamSaves WHERE project = ? AND state = 'saved')",
                                 [.text(project), .text(path), .int(Int64(seq)), .text(project)], order: "seq DESC LIMIT 1").first {
            return last.afterSha == nil ? .some(nil) : last.afterText.map { .some($0) }
        }
        if let next = try tx.all(TeamSaveFile.self, where: "project = ? AND path = ? AND seq > ? AND seq IN (SELECT seq FROM teamSaves WHERE project = ? AND state = 'saved')",
                                 [.text(project), .text(path), .int(Int64(seq)), .text(project)], order: "seq LIMIT 1").first {
            return next.beforeSha == nil ? .some(nil) : next.beforeText.map { .some($0) }
        }
        return nil
    }

    // theirs: server/src/services/agent-instruction-revisions.ts#readRevision at dadbc495
    /// A file as a save left it.
    public func read(_ path: String, at seq: Int) throws -> String {
        _ = try save(seq)
        let found = try Store.open(paths).read { try content(of: path, at: seq, in: $0) }
        guard let found else { throw Refusal("the content of \(path) at \(seq) is not kept") }
        guard let text = found else { throw Refusal("\(path) was not there at \(seq)") }
        return text
    }

    // theirs: server/src/services/agent-instruction-revisions.ts#diff at dadbc495
    /// What changed of a path between two saves; with one, what that save changed.
    public func diff(_ path: String, from: Int? = nil, to: Int) throws -> (removed: [String], added: [String]) {
        let (_, files) = try save(to)
        if let from {
            _ = try save(from)
            return try Store.open(paths).read { tx in
                guard let a = try content(of: path, at: from, in: tx), let b = try content(of: path, at: to, in: tx) else { throw Refusal("the content of \(path) is not kept") }
                return TeamRevision.diff(a ?? "", b ?? "")
            }
        }
        guard let file = files.first(where: { $0.path == path }) else { throw Refusal("\(to) did not change \(path)") }
        guard file.beforeText != nil || file.beforeSha == nil, file.afterText != nil || file.afterSha == nil else { throw Refusal("the content of \(path) is not kept") }
        return TeamRevision.diff(file.beforeText ?? "", file.afterText ?? "")
    }

    /// Who last wrote the bytes a file has now; nil when nobody's save is of them.
    public func writer(of path: String) throws -> TeamSave? {
        guard Store.exists(paths), let now = try disk()[path] else { return nil }
        return try Store.open(paths).read { tx in
            guard let file = try tx.all(TeamSaveFile.self, where: "project = ? AND path = ? AND afterSha = ? AND seq IN (SELECT seq FROM teamSaves WHERE project = ? AND state = 'saved')",
                                        [.text(project), .text(path), .text(now.sha), .text(project)], order: "seq DESC LIMIT 1").first else { return nil }
            return try tx.get(TeamSave.self, key: [.text(project), .int(Int64(file.seq))])
        }
    }

    /// The edit that puts the files back as a save left them; one path, or all of them.
    func restoring(_ seq: Int, path: String? = nil) throws -> Edit {
        _ = try save(seq)
        let now = try disk()
        return try Store.open(paths).read { tx in
            let known = try path.map { [$0] } ?? tx.query("SELECT DISTINCT path FROM teamSaveFiles WHERE project = ? ORDER BY path", [.text(project)]).compactMap { $0["path"]?.text }
            var edit = Edit()
            for path in known {
                guard let was = try content(of: path, at: seq, in: tx) else {
                    // Binary, or never touched: whole, or said.
                    if known.count == 1 { throw Refusal("the content of \(path) at \(seq) is not kept") }
                    continue
                }
                if let text = was { if now[path]?.text != text { edit.write[path] = text } } else if now[path] != nil { edit.delete.append(path) }
            }
            return edit
        }
    }
}
