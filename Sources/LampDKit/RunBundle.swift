// Ported from Paperclip (github.com/paperclipai/paperclip),
// packages/adapters/claude-local/src/server/prompt-cache.ts and the skills of
// packages/adapters/claude-local/src/server/execute.ts at dadbc495. MIT, Copyright
// (c) 2025 Paperclip AI. Changed: the skills copied and not linked, so that a
// folder changed later changes nothing that runs; no file that is a link out of its
// skill. See Ported/PAPERCLIP.md.
import Foundation
import LampBoardCore
#if canImport(CryptoKit)
import CryptoKit
#else
import Crypto
#endif

/// What a run is given beside its instructions: a folder named by what is in it,
/// made once. A run given another is another conversation (E-E8).
public struct RunBundle: Equatable, Sendable {

    /// A skill a role has, and the folder it is kept in.
    public struct Skill: Equatable, Sendable {
        public var name: String
        public var folder: String
        /// Why it cannot be given, when it is known before its folder is looked at (T-S10).
        public var unavailable: String?
        public init(name: String, folder: String, unavailable: String? = nil) {
            self.name = name
            self.folder = folder
            self.unavailable = unavailable
        }
    }

    public var key: String
    /// The folder for `--add-dir`; nil when there is nothing in it.
    public var folder: String?
    /// The skills in it, and what is to be known of the rest.
    public var skills: [String]
    public var notes: [String]
    /// The role's skills that are not in it, each with why (T-S10: shown, not dropped).
    public var missing: [String] = []

    static func isName(_ name: String) -> Bool {
        name.range(of: #"^[a-z0-9]+(?:[-_.][a-z0-9]+)*$"#, options: .regularExpression)?.upperBound == name.endIndex && !name.isEmpty && name.utf8.count <= 64
    }

    /// The content's key: names in order, a link read as what it leads to, a loop
    /// said as one.
    // theirs: packages/adapters/claude-local/src/server/prompt-cache.ts#buildClaudePromptBundleKey at dadbc495
    public static func key(instructions: String?, skills: [Skill]) -> String {
        var hash = SHA256()
        func add(_ text: String) { hash.update(data: Data(text.utf8)) }
        add("lampboard-prompt-bundle:v1\n")
        if let instructions { add("instructions\n" + instructions + "\n") } else { add("instructions:none\n") }
        for skill in skills.sorted(by: { $0.name < $1.name }) {
            add("skill:\(skill.name)\n")
            var seen = Set<String>()
            contents(skill.folder, skill.name, &hash, &seen)
        }
        return hash.finalize().map { String(format: "%02x", $0) }.joined()
    }

    // theirs: packages/adapters/claude-local/src/server/prompt-cache.ts#hashPathContents at dadbc495
    private static func contents(_ path: String, _ relative: String, _ hash: inout SHA256, _ seen: inout Set<String>) {
        func add(_ text: String, _ hash: inout SHA256) { hash.update(data: Data(text.utf8)) }
        let fm = FileManager.default
        switch (try? fm.attributesOfItem(atPath: path))?[.type] as? FileAttributeType {
        case .typeSymbolicLink?:
            add("symlink:\(relative)\n", &hash)
            let real = URL(fileURLWithPath: path).resolvingSymlinksInPath().path
            guard fm.fileExists(atPath: real), real != path else { return add("missing\n", &hash) }
            contents(real, relative, &hash, &seen)
        case .typeDirectory?:
            let real = URL(fileURLWithPath: path).resolvingSymlinksInPath().path
            add("dir:\(relative)\n", &hash)
            guard seen.insert(real).inserted else { return add("loop\n", &hash) }
            for name in ((try? fm.contentsOfDirectory(atPath: path)) ?? []).sorted() { contents(path + "/" + name, relative.isEmpty ? name : relative + "/" + name, &hash, &seen) }
        case .typeRegular?:
            add("file:\(relative)\n", &hash)
            hash.update(data: fm.contents(atPath: path) ?? Data())
            add("\n", &hash)
        default: add("other:\(relative)\n", &hash)
        }
    }

    /// Made once for what is in it. A skill that is not there, or cannot be copied,
    /// is said and left out: it fails no run.
    // theirs: packages/adapters/claude-local/src/server/prompt-cache.ts#prepareClaudePromptBundle at dadbc495
    public static func prepare(instructions: String?, skills: [Skill], in root: String) -> RunBundle {
        var notes: [String] = [], good: [Skill] = [], missing: [String] = []
        func without(_ name: String, _ why: String) {
            notes.append("the skill «\(name)» \(why): the run goes on without")
            missing.append("\(name): \(why)")
        }
        for skill in skills {
            if !isName(skill.name) { notes.append("«\(skill.name.prefix(64))» is no skill's name: the run goes on without"); continue }
            if good.contains(where: { $0.name == skill.name }) || missing.contains(where: { $0.hasPrefix(skill.name + ": ") }) { continue }
            if let why = skill.unavailable { without(skill.name, why); continue }
            guard FileManager.default.fileExists(atPath: skill.folder + "/SKILL.md") else {
                without(skill.name, "is not there")
                continue
            }
            good.append(skill)
        }
        let key = key(instructions: instructions, skills: good)
        guard !good.isEmpty else { return RunBundle(key: key, folder: nil, skills: [], notes: notes, missing: missing) }
        let folder = root + "/" + key
        do {
            try LampDPaths.makeDirectory(root)
            // One at a time: one that is half made is told from one being made.
            try FileLock.with(root + ".lock") { try make(good, at: folder) }
        } catch {
            return RunBundle(key: key, folder: nil, skills: [], notes: notes + ["its skills could not be put together: \(error)"],
                             missing: missing + good.map { "\($0.name): could not be put together" })
        }
        return RunBundle(key: key, folder: folder, skills: good.map(\.name).sorted(), notes: notes, missing: missing)
    }

    /// Made whole, then put in place; one a machine that died left half made is
    /// made again.
    private static func make(_ skills: [Skill], at folder: String) throws {
        let fm = FileManager.default
        if fm.fileExists(atPath: folder + "/.complete") { return }
        let staging = folder + ".part"
        if fm.fileExists(atPath: staging) { try fm.removeItem(atPath: staging) }
        for skill in skills { try copy(skill.folder, to: staging + "/.claude/skills/" + skill.name, root: skill.folder) }
        guard fm.createFile(atPath: staging + "/.complete", contents: Data(), attributes: [.posixPermissions: 0o400]) else { throw RunSpawn.Failure(code: 5) }
        if fm.fileExists(atPath: folder) { try fm.removeItem(atPath: folder) }
        try fm.moveItem(atPath: staging, toPath: folder)
    }

    /// Plain files and folders of the skill's own: a link out of it is left out.
    private static func copy(_ from: String, to: String, root: String, depth: Int = 0) throws {
        guard depth <= 16 else { return }
        let fm = FileManager.default
        try fm.createDirectory(atPath: to, withIntermediateDirectories: true, attributes: [.posixPermissions: 0o700])
        for name in try fm.contentsOfDirectory(atPath: from).sorted() {
            let source = from + "/" + name
            switch try fm.attributesOfItem(atPath: source)[.type] as? FileAttributeType {
            case .typeDirectory?: try copy(source, to: to + "/" + name, root: root, depth: depth + 1)
            case .typeRegular?:
                // Nobody runs a file of a skill because it was copied: no execute bit but its own.
                let mode = ((try fm.attributesOfItem(atPath: source)[.posixPermissions]) as? Int ?? 0o600) & 0o500 | 0o400
                guard fm.createFile(atPath: to + "/" + name, contents: fm.contents(atPath: source), attributes: [.posixPermissions: mode]) else { throw RunSpawn.Failure(code: 5) }
            default: continue
            }
        }
    }
}
