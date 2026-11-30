// Ported from Paperclip (github.com/paperclipai/paperclip),
// server/src/services/agent-instructions.ts at dadbc495 (list, read, write and
// delete of a bundle's files). MIT, Copyright (c) 2025 Paperclip AI. Changed: the
// role's folder is the only root; a link anywhere on the way is refused, in reading
// too. See Ported/PAPERCLIP.md.
import Foundation
import LampBoardCore
#if canImport(CryptoKit)
import CryptoKit
#else
import Crypto
#endif

/// A role's files on the disk (T-I01), and what of them its runs read (T-I04).
public struct RoleFiles {

    public struct Refusal: Error, Equatable, CustomStringConvertible {
        public let description: String
        public init(_ description: String) { self.description = description }
    }

    /// `<team folder>/agents/<role>`.
    public let root: String
    public let role: String

    public init?(folder: String, role: String) {
        guard folder.hasPrefix("/"), role.range(of: #"^[a-z0-9]+(?:-[a-z0-9]+)*$"#, options: .regularExpression) != nil,
              !role.hasSuffix("\n") else { return nil }
        root = (folder as NSString).standardizingPath + "/agents/" + role
        self.role = role
    }

    // theirs: server/src/services/agent-instructions.ts#listFilesRecursive at dadbc495
    /// Every file, `AGENTS.md` first, then by path. A link, and what is junk, are not files.
    public func list() throws -> [RoleBundle.File] {
        try folderOnly("")
        var out: [RoleBundle.File] = []
        func walk(_ relative: String, depth: Int) throws {
            guard depth <= 16 else { throw Refusal("\(relative) is too deep") }
            let names = (try? FileManager.default.contentsOfDirectory(atPath: root + (relative.isEmpty ? "" : "/" + relative))) ?? []
            for name in names.sorted() {
                let path = relative.isEmpty ? name : relative + "/" + name
                guard RoleBundle.problem(path) == nil, let attributes = try? FileManager.default.attributesOfItem(atPath: root + "/" + path) else { continue }
                switch attributes[.type] as? FileAttributeType {
                case .typeDirectory?: try walk(path, depth: depth + 1)
                case .typeRegular?: out.append(file(path, attributes))
                default: continue
                }
            }
        }
        if FileManager.default.fileExists(atPath: root) { try walk("", depth: 0) }
        return out.sorted { ($0.isEntry ? 0 : 1, $0.path) < ($1.isEntry ? 0 : 1, $1.path) }
    }

    func file(_ path: String, _ attributes: [FileAttributeKey: Any]) -> RoleBundle.File {
        let size = (attributes[.size] as? NSNumber)?.intValue ?? 0
        // A large file is not read to be listed: it is no text a role reads.
        let binary = size > RoleBundle.maxBytes || RoleBundle.isBinary(FileManager.default.contents(atPath: root + "/" + path) ?? Data([0]))
        return RoleBundle.File(path: path, size: size, updatedAt: attributes[.modificationDate] as? Date, binary: binary)
    }

    // theirs: server/src/services/agent-instructions.ts#readFile at dadbc495
    public func read(_ path: String) throws -> Data {
        try reach(path)
        guard let data = FileManager.default.contents(atPath: root + "/" + path) else { throw Refusal("\(path) is not there") }
        return data
    }

    // theirs: server/src/services/agent-instructions.ts#writeFileUnversioned at dadbc495
    /// That this may be one of its files, with these words.
    public func writable(_ path: String, _ text: String) throws {
        guard text.utf8.count <= RoleBundle.maxBytes else { throw Refusal("\(path) is larger than \(RoleBundle.maxBytes) bytes") }
        if RoleBundle.isEntryTwin(path) { throw Refusal("\(path) is \(RoleBundle.entry) on some disks: write \(RoleBundle.entry)") }
        if path == RoleBundle.entry, text.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty { throw Refusal("a role's \(path) cannot be empty") }
        try reach(path, making: true)
    }

    /// Written whole or not at all.
    public func write(_ path: String, _ text: String) throws {
        try writable(path, text)
        let url = URL(fileURLWithPath: root + "/" + path)
        do {
            try FileManager.default.createDirectory(at: url.deletingLastPathComponent(), withIntermediateDirectories: true)
            try Data(text.utf8).write(to: url, options: .atomic)
        } catch { throw Refusal("\(path) could not be written") }
    }

    // theirs: server/src/services/agent-instructions.ts#deleteFileUnversioned at dadbc495
    public func removable(_ path: String) throws {
        if path == RoleBundle.entry || RoleBundle.isEntryTwin(path) { throw Refusal("\(path) is what the role is: it goes with the role") }
        try reach(path)
    }

    public func delete(_ path: String) throws {
        try removable(path)
        do { try FileManager.default.removeItem(atPath: root + "/" + path) } catch { throw Refusal("\(path) could not be removed") }
    }

    // theirs: server/src/services/agent-instructions.ts#resolvePathWithinRoot at dadbc495
    /// The path is one of the role's files, and no link is on the way to it.
    func reach(_ path: String, making: Bool = false) throws {
        if let why = RoleBundle.problem(path) { throw Refusal(why) }
        var walked = ""
        try folderOnly("")
        for part in RoleBundle.folders(path) {
            walked = walked.isEmpty ? part : walked + "/" + part
            try folderOnly(walked)
        }
        let type = (try? FileManager.default.attributesOfItem(atPath: root + "/" + path))?[.type] as? FileAttributeType
        guard type == .typeRegular || (making && type == nil) else { throw Refusal(type == nil ? "\(path) is not there" : "\(path) is not a file") }
    }

    /// A folder that is there is a folder, not a link to one: the role's own, and its `agents`.
    func folderOnly(_ relative: String) throws {
        let paths = relative.isEmpty ? [(root as NSString).deletingLastPathComponent, root] : [root + "/" + relative]
        for path in paths {
            let type = (try? FileManager.default.attributesOfItem(atPath: path))?[.type] as? FileAttributeType
            guard type == nil || type == .typeDirectory else { throw Refusal("\(relative.isEmpty ? "the role's folder" : relative) is not a folder of its own") }
        }
    }

    // MARK: what a run reads

    /// The entry file's instructions, without its header.
    public func instructions() -> String? {
        guard let text = (try? read(RoleBundle.entry)).flatMap({ String(data: $0, encoding: .utf8) }) else { return nil }
        let lines = text.components(separatedBy: "\n")
        guard lines.first?.trimmingCharacters(in: .whitespaces) == "---",
              let end = lines.dropFirst().firstIndex(where: { $0.trimmingCharacters(in: .whitespaces) == "---" }) else { return text.trimmed.nilIfEmpty }
        return lines[(end + 1)...].joined(separator: "\n").trimmed.nilIfEmpty
    }

    /// What a fresh session of the role begins with; nil when it has no files.
    public func preamble() -> String? {
        guard let own = instructions() else { return nil }
        var out = "Who you are (agents/\(role)/\(RoleBundle.entry)):\n\n\(own)"
        let others = ((try? list()) ?? []).filter { !$0.isEntry }
        if !others.isEmpty {
            out += "\n\nYour other files, under agents/\(role)/, to read when you need them: " + others.map(\.path).joined(separator: ", ")
        }
        return out
    }

    /// A change of any of these begins a new session: the project's CLAUDE.md and
    /// AGENTS.md, and every text of the role's. Nil when there is none of them.
    public static func fingerprint(folder: String, role: String) -> String? {
        let project = RegistroCollect.instructionsFingerprint(folder)
        guard let files = RoleFiles(folder: folder, role: role), let list = try? files.list(), !list.isEmpty else { return project }
        var hash = SHA256()
        hash.update(data: Data((project ?? "").utf8))
        for file in list {
            hash.update(data: Data("\n\(file.path)\n".utf8))
            hash.update(data: (try? files.read(file.path)) ?? Data())
        }
        return hash.finalize().map { String(format: "%02x", $0) }.joined()
    }
}
