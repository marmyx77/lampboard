// Ported from Paperclip (github.com/paperclipai/paperclip), server/src/services/heartbeat/instruction-working-copy.ts
// and server/src/services/agent-instruction-working-copies.ts at dadbc495 (`prepare`, `collectStopped`,
// a receipt that outlives a crash and is collected by the next): a copy of the agent's instructions
// for each run, under a lock of its directory, saved back as a revision at the end, a conflict never
// written over. MIT, Copyright (c) 2025 Paperclip AI. Changed: the canonical files are the role's own
// in its project (agents/<role>/, under git, D344), saved through `TeamDesk`, which keeps their
// revisions. E-K6. See Ported/PAPERCLIP.md.
import Foundation
import LampBoardCore
#if canImport(Glibc)
import Glibc
#elseif canImport(Musl)
import Musl
#elseif canImport(Darwin)
import Darwin
#endif

/// A role's home (E-K6, D411): a folder of lampd's own, `$AGENT_HOME`, where each run of the role finds
/// a working copy of its files. What the run changes there is saved back to `agents/<role>/` when it
/// ends, as a revision of the team's files; a file somebody changed meanwhile is not written over.
/// One run at a time holds it: its lock.
public struct AgentHome {
    public let paths: LampDPaths
    public let project: String
    public let role: String

    public init?(paths: LampDPaths, project: String, role: String) {
        guard TeamAction.isName(project), WorkspaceSetup.isName(role) else { return nil }
        (self.paths, self.project, self.role) = (paths, project, role)
    }

    public var root: String { "\(paths.stateDirectory)/agent-homes/\(project)/\(role)" }
    public var copy: String { root + "/instructions" }
    var lockFile: String { root + "/.lock" }
    var receiptFile: String { root + "/receipt.json" }

    /// The variable the run is told its home by, as Paperclip's agents are.
    public static let variable = "AGENT_HOME"

    /// What the copy was made from: its run, and each file's text then.
    struct Receipt: Codable, Equatable {
        var run: String
        var base: [String: String]
        var at: Date
    }

    static let encoder: JSONEncoder = { let e = JSONEncoder(); e.dateEncodingStrategy = .iso8601; e.outputFormatting = [.sortedKeys]; return e }()
    static let decoder: JSONDecoder = { let d = JSONDecoder(); d.dateDecodingStrategy = .iso8601; return d }()

    // MARK: the lock

    /// The home's lock, held by one process: let go when it ends, whatever way it ends.
    public final class Held {
        let fd: Int32
        init(_ fd: Int32) { self.fd = fd }
        public func release() { flock(fd, LOCK_UN); close(fd) }
    }

    /// Taken now, or nil when another run holds it.
    public func take() -> Held? {
        try? LampDPaths.makeDirectory(root)
        let fd = open(lockFile, O_RDWR | O_CREAT | O_CLOEXEC, 0o600)
        guard fd >= 0 else { return nil }
        guard flock(fd, LOCK_EX | LOCK_NB) == 0 else { close(fd); return nil }
        return Held(fd)
    }

    /// Whether another run holds it now: looked at, never kept.
    public var isBusy: Bool {
        guard FileManager.default.fileExists(atPath: lockFile) else { return false }
        guard let held = take() else { return true }
        held.release()
        return false
    }

    // MARK: a run's copy

    /// The copy made for `run`, after what a run before it left was saved back. Its lock is the caller's.
    public func prepare(run: String, folder: String, now: Date) throws -> [String] {
        var said: [String] = []
        if FileManager.default.fileExists(atPath: receiptFile) { said.append(collect(folder: folder, now: now).words) }
        guard let files = RoleFiles(folder: folder, role: role) else { throw WorkspaceSetup.Refusal("\(role) has no files in \(folder)") }
        try? FileManager.default.removeItem(atPath: copy)
        try LampDPaths.makeDirectory(copy)
        var base: [String: String] = [:]
        for file in (try? files.list()) ?? [] {
            guard let data = try? files.read(file.path), let text = String(data: data, encoding: .utf8) else { continue }
            let target = copy + "/" + file.path
            try LampDPaths.makeDirectory((target as NSString).deletingLastPathComponent)
            try AtomicFile.write(data, to: target)
            base[file.path] = text
        }
        try AtomicFile.write(try Self.encoder.encode(Receipt(run: run, base: base, at: now)), to: receiptFile)
        return said
    }

    public enum Collected: Equatable {
        case nothing, unchanged
        case saved(Int, [String])
        /// Somebody changed the role's files meanwhile: the copy is kept aside, never written over them.
        case conflict(String)
        case failed(String)

        public var words: String {
            switch self {
            case .nothing: return "nothing to save back"
            case .unchanged: return "its instructions' working copy is unchanged"
            case .saved(let seq, let paths): return "its working copy was saved back as change \(seq) of the team's files: \(paths.joined(separator: ", "))"
            case .conflict(let why): return "its working copy was not saved back: \(why)"
            case .failed(let why): return "its working copy could not be saved back: \(why)"
            }
        }
        public var isRed: Bool { if case .conflict = self { return true }; if case .failed = self { return true }; return false }
    }

    /// What the copy says now, saved back to `agents/<role>/` against what it was made from.
    public func collect(folder: String, now: Date) -> Collected {
        guard let data = FileManager.default.contents(atPath: receiptFile), let receipt = try? Self.decoder.decode(Receipt.self, from: data) else { return .nothing }
        defer { try? FileManager.default.removeItem(atPath: receiptFile) }
        var current = [String: String]()
        let fm = FileManager.default
        if let walker = fm.enumerator(atPath: copy) {
            for case let path as String in walker {
                var dir: ObjCBool = false
                guard fm.fileExists(atPath: copy + "/" + path, isDirectory: &dir), !dir.boolValue,
                      (try? fm.destinationOfSymbolicLink(atPath: copy + "/" + path)) == nil, RoleBundle.problem(path) == nil,
                      let text = fm.contents(atPath: copy + "/" + path).flatMap({ String(data: $0, encoding: .utf8) }) else { continue }
                current[path] = text
            }
        }
        let written = current.filter { receipt.base[$0.key] != $0.value }
        let removed = receipt.base.keys.filter { current[$0] == nil }.sorted()
        guard !written.isEmpty || !removed.isEmpty else { return .unchanged }
        let prefix = "agents/\(role)/"
        var base: [String: String] = [:]
        for (path, text) in receipt.base { base[prefix + path] = text }
        let edit = TeamDesk.Edit(write: Dictionary(uniqueKeysWithValues: written.map { (prefix + $0.key, $0.value) }), delete: removed.map { prefix + $0 }, base: base)
        do {
            let r = try TeamDesk(paths: paths, folder: folder, now: { now }).commit(edit, by: role, source: "run", run: receipt.run) { old, new in
                // A run's copy makes the team no worse than it found it.
                let added = Set(new.problems.map(\.description)).subtracting(old.problems.map(\.description))
                return added.isEmpty ? nil : .init("the team would have problems", problems: added.sorted())
            }
            return r.seq.map { .saved($0, (written.keys + removed).sorted()) } ?? .unchanged
        } catch let refusal as TeamDesk.Refusal where refusal.stale {
            let aside = "\(root)/conflicts/\(receipt.run.map { $0.isLetter || $0.isNumber || $0 == "-" ? $0 : "_" }.map(String.init).joined())"
            try? fm.removeItem(atPath: aside)
            try? LampDPaths.makeDirectory((aside as NSString).deletingLastPathComponent)
            try? fm.moveItem(atPath: copy, toPath: aside)
            return .conflict("\(refusal.description); the copy is kept at \(aside)")
        } catch {
            return .failed("\(error)")
        }
    }

    /// What a run is told of its home.
    public var words: String {
        "Your home is $\(Self.variable) (\(root)). A working copy of your own files (agents/\(role)/) is in $\(Self.variable)/instructions: "
            + "what you change there is saved back to agents/\(role)/ as a revision of the team's files when this run ends."
    }
}
