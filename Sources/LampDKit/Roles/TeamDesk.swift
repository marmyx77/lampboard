// Ported from Paperclip (github.com/paperclipai/paperclip),
// server/src/lib/agent-configuration-revision.ts (the token), services/
// agent-instruction-revisions.ts (compare-and-set, an identical save, the writer) and
// modules/agent-lifecycle/adapters/configuration.ts (the stale save, what invalidates a
// setup) at dadbc495. MIT, Copyright (c) 2025 Paperclip AI. Changed: the team's files on
// the disk are the configuration, so a save is of files, its row is written before them
// and finished after; every content is kept, not only the last. See Ported/PAPERCLIP.md.
import Foundation
import LampBoardCore
#if canImport(CryptoKit)
import CryptoKit
#else
import Crypto
#endif

/// The one door by which `lampd` writes a team's files (T-L21): read, compared with what
/// the writer read, checked, written and kept, under one lock.
public struct TeamDesk {

    public struct Refusal: Error, Equatable, CustomStringConvertible {
        public let description: String
        /// The files changed since they were read: read again.
        public var stale = false
        /// Problems of the team as it would be.
        public var problems: [String] = []
        public init(_ description: String, stale: Bool = false, problems: [String] = []) {
            self.description = description
            self.stale = stale
            self.problems = problems
        }
    }

    public struct File: Equatable, Sendable {
        public var sha: String
        /// Nil for what is no text, or too large.
        public var text: String?
        public var bytes: Int
    }

    /// What is to be done to the files.
    public struct Edit: Equatable, Sendable {
        public var write: [String: String] = [:]
        public var delete: [String] = []
        /// The roles whose folders leave, kept aside and never deleted.
        public var retire: [String] = []
        /// The whole team as the writer read it.
        public var expect: String?
        /// Each file as the writer read it: its text, or nil in the list for one that was not there.
        public var base: [String: String]?
        public init(write: [String: String] = [:], delete: [String] = [], retire: [String] = [], expect: String? = nil, base: [String: String]? = nil) {
            self.write = write
            self.delete = delete
            self.retire = retire
            self.expect = expect
            self.base = base
        }
    }

    public struct Receipt: Equatable, Sendable {
        /// Nil when there was nothing to change.
        public var seq: Int?
        public var token: String
        public var changed: Bool { seq != nil }
    }

    public let paths: LampDPaths
    public let project: String
    public let folder: String
    public var now: () -> Date
    /// Between the row and the files, and after each file: for the cases that cut it short.
    var cut: (String) throws -> Void = { _ in }

    public init(paths: LampDPaths, folder: String, now: @escaping () -> Date = Date.init) {
        self.paths = paths
        self.folder = folder
        project = (folder as NSString).lastPathComponent
        self.now = now
    }

    /// The registered team's; nil when the project has none.
    public init?(paths: LampDPaths, project: String, now: @escaping () -> Date = Date.init) {
        guard let folder = TeamsConfig.load(paths.teamsFile).projects[project]?.folder else { return nil }
        self.init(paths: paths, folder: folder, now: now)
    }

    // MARK: the files

    static let skipped: Set<String> = [".git", ".DS_Store", "node_modules", "__pycache__", ".venv", "venv"]

    /// The team's files as they are on the disk; a link is not one of them.
    public func disk() throws -> [String: File] {
        var out: [String: File] = [:]
        let fm = FileManager.default
        func take(_ path: String, _ attributes: [FileAttributeKey: Any]) throws {
            let size = (attributes[.size] as? NSNumber)?.intValue ?? 0
            guard size <= TeamFormat.maxFileBytes else {
                let at = (attributes[.modificationDate] as? Date)?.timeIntervalSince1970 ?? 0
                out[path] = File(sha: "large:\(size):\(at)", text: nil, bytes: size)
                return
            }
            guard let data = fm.contents(atPath: folder + "/" + path) else { throw Refusal("\(path) cannot be read") }
            out[path] = Self.file(data)
        }
        func walk(_ relative: String, _ depth: Int) throws {
            guard depth <= 16 else { throw Refusal("\(relative) is too deep") }
            guard let names = try? fm.contentsOfDirectory(atPath: folder + "/" + relative) else { throw Refusal("\(relative) could not be read") }
            for name in names.sorted() where !Self.skipped.contains(name) {
                let path = relative + "/" + name
                guard let attributes = try? fm.attributesOfItem(atPath: folder + "/" + path) else { continue }
                switch attributes[.type] as? FileAttributeType {
                case .typeDirectory?: try walk(path, depth + 1)
                case .typeRegular?: try take(path, attributes)
                default: continue
                }
            }
        }
        for name in [TeamFormat.entry, TeamFormat.sidecar] {
            if let attributes = try? fm.attributesOfItem(atPath: folder + "/" + name), attributes[.type] as? FileAttributeType == .typeRegular { try take(name, attributes) }
        }
        for place in TeamFolder.places {
            if (try? fm.attributesOfItem(atPath: folder + "/" + place))?[.type] as? FileAttributeType == .typeDirectory { try walk(place, 1) }
        }
        return out
    }

    static func file(_ data: Data) -> File {
        File(sha: sha(data), text: data.contains(0) ? nil : String(data: data, encoding: .utf8), bytes: data.count)
    }
    static func sha(_ data: Data) -> String { SHA256.hash(data: data).map { String(format: "%02x", $0) }.joined() }

    // theirs: server/src/lib/agent-configuration-revision.ts#agentConfigurationRevision at dadbc495
    /// What the files are, under this machine's key: nothing of them can be told from it.
    public func token(_ files: [String: File]) throws -> String {
        let key = try RoleProof.machineKey(paths)
        var data = Data("team-files-1\n".utf8)
        for (path, file) in files.sorted(by: { $0.key < $1.key }) { data.append(Data("\(path.utf8.count):\(path)\(file.sha)\n".utf8)) }
        return "t1:" + HMAC<SHA256>.authenticationCode(for: data, using: key).map { String(format: "%02x", $0) }.joined()
    }
    public func token() throws -> String { try locked { _ in try token(disk()) } }

    /// One file as it is, under the same key.
    static func fileToken(_ file: File, _ path: String, _ key: SymmetricKey) -> String {
        "c1:" + HMAC<SHA256>.authenticationCode(for: Data("\(path.utf8.count):\(path)\(file.sha)".utf8), using: key).prefix(16).map { String(format: "%02x", $0) }.joined()
    }

    /// The files with their token, read together.
    public func read() throws -> (files: [String: File], token: String) {
        try locked { _ in
            let files = try disk()
            return (files, try token(files))
        }
    }

    // MARK: the door

    func locked<T>(_ body: (Store) throws -> T) throws -> T {
        try LampDPaths.makeDirectory(paths.stateDirectory)
        let name = Self.sha(Data(project.utf8)).prefix(16)
        return try FileLock.with(paths.stateDirectory + "/team-files-\(name).lock") {
            let store = try Store.open(paths)
            try recover(store)
            return try body(store)
        }
    }

    // theirs: server/src/services/agent-instruction-revisions.ts#commitInternal at dadbc495
    /// The edit on the disk and kept, or nothing.
    /// - Parameter before: what else is to be so, read under the lock.
    @discardableResult
    public func commit(_ edit: Edit, by author: String, source: String, run: String? = nil, restoredFrom: Int? = nil,
                       check: (TeamCheck, TeamCheck) -> Refusal? = { _, after in after.isValid ? nil : .init("the team would have problems", problems: after.problems.map(\.description)) }) throws -> Receipt {
        try locked { store in
            let before = try disk()
            try adopt(store, before)
            if let expect = edit.expect, try expect != token(before) {
                throw Refusal("the team's files changed since you read them: read them again (lampd team files), and say what you change of them", stale: true)
            }
            let after = try applied(edit, to: before)
            let changed = Set(before.keys).union(after.keys).filter { before[$0] != after[$0] }.sorted()
            if let base = edit.base, let path = changed.first(where: { before[$0]?.text != base[$0] }) {
                throw Refusal("\(path) changed since you read it: read it again, and say what you change of it", stale: true)
            }
            let old = verdict(before), new = verdict(after)
            if let no = check(old, new) { throw no }
            guard !changed.isEmpty else { return Receipt(seq: nil, token: try token(before)) }
            let seq = try begin(store, changed, before, after, TeamRevision.changes(from: old.team, to: new.team), author, source, run, restoredFrom)
            do {
                try cut("begun")
                try put(edit, changed, before, after)
            } catch {
                try takeBack(store, seq)
                throw error is Refusal ? error : Refusal("the team's files could not be written")
            }
            try finish(store, seq, after, old.team, new.team)
            return Receipt(seq: seq, token: try token(after))
        }
    }

    /// The files as the edit leaves them.
    func applied(_ edit: Edit, to before: [String: File]) throws -> [String: File] {
        var after = before
        for (path, text) in edit.write {
            guard !path.hasPrefix("/"), !path.unicodeScalars.split(separator: "/").contains(where: { String($0) == ".." }), !path.isEmpty else {
                throw Refusal("\(path) is not a path inside the team folder")
            }
            let data = Data(text.utf8)
            // What was read as no text is not written over with nothing.
            if data.isEmpty, let there = before[path], there.text == nil || !["md", "yaml", "yml"].contains((path as NSString).pathExtension) { continue }
            after[path] = Self.file(data)
        }
        for path in edit.delete { after[path] = nil }
        for role in edit.retire { for path in after.keys where path.hasPrefix("agents/\(role)/") && edit.write[path] == nil { after[path] = nil } }
        return after
    }

    /// The team as `TeamFormat` reads it from these files.
    func verdict(_ files: [String: File]) -> TeamCheck {
        TeamFormat.check(files: files.mapValues { $0.text ?? "" }.reduce(into: [:]) { out, entry in
            out[entry.key] = ["md", "yaml", "yml"].contains((entry.key as NSString).pathExtension) ? entry.value : ""
        }, folder: project)
    }

    func begin(_ store: Store, _ changed: [String], _ before: [String: File], _ after: [String: File], _ changes: [TeamRevision.Change], _ author: String,
               _ source: String, _ run: String?, _ restoredFrom: Int?) throws -> Int {
        try store.write { tx in
            let seq = (try tx.query("SELECT max(seq) AS seq FROM teamSaves WHERE project = ?", [.text(project)]).first?["seq"]?.int ?? 0) + 1
            try tx.insert(TeamSave(project: project, seq: seq, state: .writing, at: now(), by: author, source: source, run: run, restoredFrom: restoredFrom, changes: changes, item: nil))
            for path in changed {
                try tx.insert(TeamSaveFile(project: project, seq: seq, path: path, beforeSha: before[path]?.sha, afterSha: after[path]?.sha,
                                           beforeText: before[path]?.text, afterText: after[path]?.text, bytes: after[path]?.bytes ?? 0))
            }
            return seq
        }
    }

    func put(_ edit: Edit, _ changed: [String], _ before: [String: File], _ after: [String: File]) throws {
        let retired = Set(edit.retire.map { "agents/\($0)/" })
        for path in changed {
            if let text = after[path]?.text {
                try TeamFolder.write([path: text], to: folder)
            } else if after[path] == nil, !retired.contains(where: path.hasPrefix) {
                try FileManager.default.removeItem(atPath: folder + "/" + path)
            }
            try cut(path)
        }
        if !edit.retire.isEmpty { try TeamFolder.write([:], to: folder, removing: edit.retire, keep: paths.stateDirectory + "/removed-roles", now: now()) }
    }

    /// A save that did not come to its end: what of it is on the disk is taken back, and
    /// what somebody else wrote there since is left.
    func takeBack(_ store: Store, _ seq: Int) throws {
        let files = try store.read { try $0.all(TeamSaveFile.self, where: "project = ? AND seq = ?", [.text(project), .int(Int64(seq))], order: "path") }
        let there = try disk()
        for file in files where there[file.path]?.sha == file.afterSha && file.beforeSha != file.afterSha {
            if file.beforeSha == nil { try? FileManager.default.removeItem(atPath: folder + "/" + file.path); continue }
            guard let text = file.beforeText else { continue }
            try TeamFolder.write([file.path: text], to: folder)
        }
        try set(store, seq, .failed)
    }

    func set(_ store: Store, _ seq: Int, _ state: TeamSave.State) throws {
        try store.write { try $0.query("UPDATE teamSaves SET state = ? WHERE project = ? AND seq = ?", [.text(state.rawValue), .text(project), .int(Int64(seq))]) }
    }

    /// Kept, its heads moved, and the roles whose runs would be others prepared again: one write.
    func finish(_ store: Store, _ seq: Int, _ after: [String: File], _ old: TeamPackage?, _ new: TeamPackage?) throws {
        try store.write { tx in
            try tx.query("UPDATE teamSaves SET state = 'saved' WHERE project = ? AND seq = ?", [.text(project), .int(Int64(seq))])
            try heads(tx, after)
            guard let old, let new else { return }
            for role in TeamRevision.executionChanged(from: old, to: new) { try EngineRoleStore.invalidate(tx, "\(project)/\(role)") }
        }
    }

    func heads(_ tx: StoreTransaction, _ files: [String: File]) throws {
        try tx.query("DELETE FROM teamHeads WHERE project = ?", [.text(project)])
        for (path, file) in files { try tx.insert(TeamHead(project: project, path: path, sha: file.sha, text: file.text)) }
        try look(tx)
    }

    func look(_ tx: StoreTransaction) throws {
        try tx.query("INSERT INTO teamLooks (project, at) VALUES (?, ?) ON CONFLICT (project) DO UPDATE SET at = excluded.at",
                     [.text(project), .text(EngineRowCodec.stamp(now()))])
    }

    // MARK: what was not finished, and what nobody saved

    /// A save cut short: all of it on the disk, it is one; otherwise it is taken back.
    func recover(_ store: Store) throws {
        let cut = try store.read { try $0.all(TeamSave.self, where: "project = ? AND state = 'writing'", [.text(project)], order: "seq") }
        guard !cut.isEmpty else { return }
        for save in cut {
            let files = try store.read { try $0.all(TeamSaveFile.self, where: "project = ? AND seq = ?", [.text(project), .int(Int64(save.seq))], order: "path") }
            let there = try disk()
            guard files.allSatisfy({ there[$0.path]?.sha == $0.afterSha }) else { try takeBack(store, save.seq); continue }
            let before = files.reduce(into: there) { out, file in
                out[file.path] = file.beforeSha.map { File(sha: $0, text: file.beforeText, bytes: 0) }
            }
            try finish(store, save.seq, there, verdict(before).team, verdict(there).team)
        }
    }

    /// The files somebody changed by another way than this door: kept as a change nobody
    /// is named for, with the runs of the team's that were going since the last look. The
    /// first time, they are only taken note of.
    @discardableResult
    func adopt(_ store: Store, _ there: [String: File]) throws -> TeamSave? {
        let heads = try store.read { try $0.all(TeamHead.self, where: "project = ?", [.text(project)]) }
        let looked = try store.read { try !$0.query("SELECT 1 FROM teamLooks WHERE project = ?", [.text(project)]).isEmpty }
        let known = Dictionary(uniqueKeysWithValues: heads.map { ($0.path, File(sha: $0.sha, text: $0.text, bytes: $0.text?.utf8.count ?? 0)) })
        let changed = looked ? Set(known.keys).union(there.keys).filter { known[$0]?.sha != there[$0]?.sha }.sorted() : []
        guard !changed.isEmpty else {
            try store.write { tx in if looked { try look(tx) } else { try self.heads(tx, there) } }
            return nil
        }
        let old = verdict(known).team, new = verdict(there).team
        let since = try store.read { try $0.query("SELECT at FROM teamLooks WHERE project = ?", [.text(project)]).first?["at"]?.text }.flatMap(EngineRowCodec.date)
        let runs = since.map { TeamEdits.runs(paths, project, since: $0).map(\.id).joined(separator: ",") }?.nilIfEmpty
        let seq = try begin(store, changed, known, there, TeamRevision.changes(from: old, to: new), "disk", "disk", runs, nil)
        try finish(store, seq, there, old, new)
        return try store.read { try $0.get(TeamSave.self, key: [.text(project), .int(Int64(seq))]) }
    }
}
