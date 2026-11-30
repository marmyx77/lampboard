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
        /// Of its bytes; of its size and its time for a large one; of what it is for what
        /// cannot be read (a link, a file or a folder closed, one too deep, a name).
        public var sha: String
        /// Nil for what is no text, or too large.
        public var text: String?
        public var bytes: Int
        public var mode: Int?
        public static func == (a: File, b: File) -> Bool { a.sha == b.sha }
        var isLarge: Bool { sha.hasPrefix("large:") }
        /// Nothing says what is in it.
        var isOdd: Bool { sha.contains(":") && !isLarge }
        /// By the name it is read under there is nothing: no program here can take it away.
        var isNameless: Bool { sha.hasPrefix("name:") }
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
        /// What is put there from what was kept, whole.
        var copy: [String: (from: String, file: File)] = [:]
        /// Each path as the writer knows it was, whatever it is: nil for one that was not there.
        var was: [String: String?]?
        public static func == (a: Edit, b: Edit) -> Bool {
            a.write == b.write && a.delete == b.delete && a.retire == b.retire && a.expect == b.expect && a.base == b.base && a.was == b.was
                && a.copy.mapValues(\.from) == b.copy.mapValues(\.from)
        }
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
    /// The skills a team may cite (D227): kept here or carried; nil, none is asked.
    public var skills: Set<String>?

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

    /// How far down the folders are read.
    static let depth = 16

    /// The team's files as they are on the disk. What cannot be read is one of them, told
    /// by what it is: the rest is read all the same.
    public func disk() -> [String: File] {
        var out: [String: File] = [:]
        let fm = FileManager.default
        func walk(_ relative: String, _ depth: Int) {
            guard depth <= Self.depth else { out[relative] = Self.odd("deep", folder + "/" + relative); return }
            guard let names = try? fm.contentsOfDirectory(atPath: folder + "/" + relative) else { out[relative] = Self.odd("closed", folder + "/" + relative); return }
            for name in names.sorted() where !Self.skipped.contains(name) && !TeamFolder.isLeftover(name) {
                let path = relative + "/" + name
                switch (try? fm.attributesOfItem(atPath: folder + "/" + path))?[.type] as? FileAttributeType {
                case .typeDirectory?: walk(path, depth + 1)
                case nil: out[path] = Self.odd("name", folder + "/" + path)
                default: out[path] = (try? Self.read(folder + "/" + path)) ?? Self.odd("unreadable", folder + "/" + path)
                }
            }
        }
        for name in [TeamFormat.entry, TeamFormat.sidecar] where (try? fm.attributesOfItem(atPath: folder + "/" + name)) != nil {
            out[name] = (try? Self.read(folder + "/" + name)) ?? Self.odd("unreadable", folder + "/" + name)
        }
        for place in TeamFolder.places {
            switch (try? fm.attributesOfItem(atPath: folder + "/" + place))?[.type] as? FileAttributeType {
            case .typeDirectory?: walk(place, 1)
            case nil: continue
            default: out[place] = (try? Self.read(folder + "/" + place)) ?? Self.odd("unreadable", folder + "/" + place)
            }
        }
        return out
    }

    /// What is at a path, a link not followed.
    static func read(_ full: String) throws -> File {
        let fm = FileManager.default
        let attributes = try fm.attributesOfItem(atPath: full)
        switch attributes[.type] as? FileAttributeType {
        case .typeRegular?: break
        case .typeSymbolicLink?: return File(sha: "link:" + ((try? fm.destinationOfSymbolicLink(atPath: full)) ?? ""), text: nil, bytes: 0)
        default: return odd("other", full)
        }
        let size = (attributes[.size] as? NSNumber)?.intValue ?? 0, mode = (attributes[.posixPermissions] as? NSNumber)?.intValue
        guard size <= TeamFormat.maxFileBytes else {
            let at = (attributes[.modificationDate] as? Date)?.timeIntervalSince1970 ?? 0
            return File(sha: "large:\(size):\(at)", text: nil, bytes: size, mode: mode)
        }
        guard let data = fm.contents(atPath: full) else { return odd("unreadable", full) }
        var out = file(data)
        out.mode = mode
        return out
    }

    /// What cannot be read: another when it is written, moved or made again.
    static func odd(_ what: String, _ full: String) -> File {
        let attributes = (try? FileManager.default.attributesOfItem(atPath: full)) ?? [:]
        let size = (attributes[.size] as? NSNumber)?.intValue ?? 0, at = (attributes[.modificationDate] as? Date)?.timeIntervalSince1970 ?? 0
        return File(sha: "\(what):\(size):\(at):\((attributes[.systemFileNumber] as? NSNumber)?.intValue ?? 0)", text: nil, bytes: size)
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
            let files = disk()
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
            let before = disk()
            try adopt(store, before)
            if let expect = edit.expect, try expect != token(before) {
                throw Refusal("the team's files changed since you read them: read them again (lampd team files), and say what you change of them", stale: true)
            }
            let after = try applied(edit, to: before)
            let changed = Set(before.keys).union(after.keys).filter { before[$0] != after[$0] }.sorted()
            if let path = changed.first(where: { path in
                if let was = edit.was?[path] { return before[path]?.sha != was }
                return edit.base.map { before[path]?.text != $0[path] } ?? false
            }) { throw Refusal("\(path) changed since you read it: read it again, and say what you change of it", stale: true) }
            let old = verdict(before), new = verdict(after)
            if let no = check(old, new) { throw no }
            guard !changed.isEmpty else { return Receipt(seq: nil, token: try token(before)) }
            let seq = try begin(store, changed, before, after, TeamRevision.changes(from: old.team, to: new.team), author, source, run, restoredFrom)
            do {
                try cut("begun")
                try put(edit, seq, changed, before, after)
            } catch {
                let left = try takeBack(store, seq)
                let why = (error as? Refusal) ?? Refusal("the team's files could not be written")
                guard !left.isEmpty else { throw why }
                throw Refusal("\(why); not taken back whole: \(left.joined(separator: ", "))", stale: why.stale, problems: why.problems)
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
        for (path, kept) in edit.copy { after[path] = kept.file }
        for path in edit.delete where after[path]?.isNameless != true { after[path] = nil }
        for role in edit.retire { for path in after.keys where path.hasPrefix("agents/\(role)/") && edit.write[path] == nil { after[path] = nil } }
        return after
    }

    /// The team as `TeamFormat` reads it from these files.
    func verdict(_ files: [String: File]) -> TeamCheck {
        TeamFormat.check(files: files.filter { !$0.value.isOdd }.mapValues { $0.text ?? "" }.reduce(into: [:]) { out, entry in
            out[entry.key] = ["md", "yaml", "yml"].contains((entry.key as NSString).pathExtension) ? entry.value : ""
        }, folder: project, skills: skills)
    }

    func begin(_ store: Store, _ changed: [String], _ before: [String: File], _ after: [String: File], _ changes: [TeamRevision.Change], _ author: String,
               _ source: String, _ run: String?, _ restoredFrom: Int?) throws -> Int {
        try store.write { tx in
            let seq = (try tx.query("SELECT max(seq) AS seq FROM teamSaves WHERE project = ?", [.text(project)]).first?["seq"]?.int ?? 0) + 1
            try tx.insert(TeamSave(project: project, seq: seq, state: .writing, at: now(), by: author, source: source, run: run, restoredFrom: restoredFrom, changes: changes, item: nil, note: nil))
            for path in changed {
                try tx.insert(TeamSaveFile(project: project, seq: seq, path: path, beforeSha: before[path]?.sha, afterSha: after[path]?.sha,
                                           beforeText: before[path]?.text, afterText: after[path]?.text, bytes: after[path]?.bytes ?? 0, mode: before[path]?.mode))
            }
            return seq
        }
    }

    /// On the disk: what would be lost kept first, then what is written, then what leaves.
    func put(_ edit: Edit, _ seq: Int, _ changed: [String], _ before: [String: File], _ after: [String: File]) throws {
        let kept = TeamKept(paths: paths, project: project, folder: folder)
        let retired = Set(edit.retire.map { "agents/\($0)/" })
        let written = changed.filter { after[$0] != nil }, leaving = changed.filter { path in after[path] == nil && !retired.contains { path.hasPrefix($0) } }
        for path in written { if let was = before[path], was.text == nil, !was.isOdd { try kept.copy(path, was) } }
        for path in written {
            // What nobody can read is not written over: it is taken away whole.
            if let was = before[path], was.isOdd { try kept.take(path, was, seq: seq) }
            if let copy = edit.copy[path] { try kept.put(copy.from, at: path) } else if let text = after[path]?.text { try write(text, path, mode: before[path]?.mode) }
            try cut(path)
        }
        for path in leaving {
            if let was = before[path] { try kept.take(path, was, seq: seq) }
            try cut(path)
        }
        for path in changed where !written.contains(path) && !leaving.contains(path) { try cut(path) }
        if !edit.retire.isEmpty { try TeamFolder.write([:], to: folder, removing: edit.retire, keep: removed, now: now()) }
    }

    var removed: String { paths.stateDirectory + "/removed-roles" }

    func write(_ text: String, _ path: String, mode: Int?) throws {
        try TeamFolder.write([path: text], to: folder)
        if let mode { try? FileManager.default.setAttributes([.posixPermissions: mode], ofItemAtPath: folder + "/" + path) }
    }

    /// A save that did not come to its end: what of it is on the disk is taken back, and
    /// what somebody else wrote there since is left.
    /// - Returns: what could not be taken back; said in the history too.
    @discardableResult
    func takeBack(_ store: Store, _ seq: Int) throws -> [String] {
        let files = try store.read { try $0.all(TeamSaveFile.self, where: "project = ? AND seq = ?", [.text(project), .int(Int64(seq))], order: "path") }
        let kept = TeamKept(paths: paths, project: project, folder: folder), there = disk()
        var left: [String] = []
        for file in files where there[file.path]?.sha == file.afterSha && file.beforeSha != file.afterSha {
            do { try takeBack(file, kept) } catch { left.append(file.path) }
        }
        try set(store, seq, .failed, note: left.isEmpty ? nil : "not taken back: " + left.joined(separator: ", "))
        return left
    }

    private func takeBack(_ file: TeamSaveFile, _ kept: TeamKept) throws {
        let full = folder + "/" + file.path
        guard let sha = file.beforeSha else { return try FileManager.default.removeItem(atPath: full) }
        if file.afterSha == nil {
            // Taken away by it: the same file, with its mode and its time.
            if try kept.back(file.path, seq: file.seq) { return }
            if let aside = retiredCopy(file) { return try kept.put(aside, at: file.path) }
        }
        if let text = file.beforeText { return try write(text, file.path, mode: file.mode) }
        let was = File(sha: sha, text: nil, bytes: 0)
        // Over what could not be read: what was written goes, and it comes back.
        if was.isOdd { try FileManager.default.removeItem(atPath: full); if try kept.back(file.path, seq: file.seq) { return } }
        guard let from = kept.find(file.path, was, takenBy: [file.seq]) else { throw Refusal("\(file.path) was not kept") }
        try kept.put(from, at: file.path)
    }

    /// In the folder of a role that the save moved aside.
    private func retiredCopy(_ file: TeamSaveFile) -> String? {
        let parts = file.path.components(separatedBy: "/")
        guard parts.count > 2, parts[0] == "agents", let names = try? FileManager.default.contentsOfDirectory(atPath: removed) else { return nil }
        let role = (folder as NSString).lastPathComponent + "-" + parts[1] + "-"
        for name in names.sorted().reversed() where name.hasPrefix(role) && Int(name.dropFirst(role.count)) != nil {
            let at = removed + "/" + name + "/" + parts.dropFirst(2).joined(separator: "/")
            if (try? Self.read(at))?.sha == file.beforeSha { return at }
        }
        return nil
    }

    func set(_ store: Store, _ seq: Int, _ state: TeamSave.State, note: String? = nil) throws {
        try store.write {
            try $0.query("UPDATE teamSaves SET state = ?, note = ? WHERE project = ? AND seq = ?", [.text(state.rawValue), note.map { .text($0) } ?? .null, .text(project), .int(Int64(seq))])
        }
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
        let kept = TeamKept(paths: paths, project: project, folder: folder)
        // What is no text has no row for its words: its bytes are kept beside.
        for (path, file) in files where file.text == nil && !file.isLarge && !file.isOdd { try? kept.copy(path, file) }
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
            let there = disk()
            guard files.allSatisfy({ there[$0.path]?.sha == $0.afterSha }) else { try takeBack(store, save.seq); continue }
            let before = files.reduce(into: there) { out, file in
                out[file.path] = file.beforeSha.map { File(sha: $0, text: file.beforeText, bytes: 0) }
            }
            try finish(store, save.seq, there, verdict(before).team, verdict(there).team)
        }
    }

    /// What somebody changed by another way looked at now, before it is read from.
    @discardableResult
    func adopted() throws -> [String: File] {
        try locked { store in
            let there = disk()
            try adopt(store, there)
            return there
        }
    }

    /// The files somebody changed by another way than this door: kept as a change nobody
    /// is named for, with the runs that were going in its folder since the last look. The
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
        let runs = since.map { TeamEdits.runs(paths, project, since: $0).joined(separator: ",") }?.nilIfEmpty
        let seq = try begin(store, changed, known, there, TeamRevision.changes(from: old, to: new), "disk", "disk", runs, nil)
        try finish(store, seq, there, old, new)
        return try store.read { try $0.get(TeamSave.self, key: [.text(project), .int(Int64(seq))]) }
    }
}
