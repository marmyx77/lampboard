import Foundation
import LampBoardCore
#if canImport(Glibc)
import Glibc
#elseif canImport(Musl)
import Musl
#elseif canImport(Darwin)
import Darwin
#endif

/// The agents' manual on disk, one folder a version, and which version a
/// conversation started with (D236).
///
/// `<version>/.claude/skills/lampboard/` is what `claude --add-dir` reads a skill
/// from. A version is written once, beside the others, and never changed: what a
/// running conversation reads stays what it started with.
public struct AgentSkill {
    public let paths: LampDPaths
    public let files: [AgentManual.File]

    public init(paths: LampDPaths, files: [AgentManual.File] = AgentManual.files(commands: AgentCommands.text)) {
        self.paths = paths
        self.files = files
    }

    public var version: String { AgentManual.version(files) }

    var root: String { paths.home + "/.local/share/lampboard/skill" }

    /// What `--add-dir` is given for a version.
    public func folder(_ version: String) -> String { root + "/" + version }

    /// Where the skill itself is, for an agent whose CLI has no skills.
    public static func inside(_ folder: String) -> String { folder + "/.claude/skills/" + AgentManual.name }

    /// The current version's folder, written when it is not there or not as it was.
    @discardableResult
    public func materialise() throws -> String {
        let folder = folder(version)
        guard !isWhole(folder) else { return folder }
        try LampDPaths.makeDirectory(paths.stateDirectory)
        try FileLock.with(paths.stateDirectory + "/skill.lock") {
            // Two runs may write the same version at once: the first to arrive wrote it.
            guard !isWhole(folder) else { return }
            if !FileManager.default.fileExists(atPath: folder) {
                try LampDPaths.makeDirectory(root, mode: 0o755)
                let draft = root + "/." + UUID().uuidString.lowercased()
                defer { try? FileManager.default.removeItem(atPath: draft) }
                try write(to: draft)
                guard rename(draft, folder) == 0 else { throw LampDError.io("could not write \(folder)") }
            } else {
                // A run may be reading it: each file put back whole, none taken away.
                try write(to: folder)
            }
        }
        return folder
    }

    private func write(to folder: String) throws {
        for file in files {
            let path = Self.inside(folder) + "/" + file.path
            try LampDPaths.makeDirectory((path as NSString).deletingLastPathComponent, mode: 0o755)
            try AtomicFile.write(Data(file.text.utf8), to: path, mode: 0o444)
        }
    }

    func isWhole(_ folder: String) -> Bool {
        files.allSatisfy { FileManager.default.contents(atPath: Self.inside(folder) + "/" + $0.path) == Data($0.text.utf8) }
    }

    /// The version of the words a folder holds now; nil when it holds none.
    static func versionOnDisk(_ folder: String) -> String? {
        let root = inside(folder)
        guard let paths = try? FileManager.default.subpathsOfDirectory(atPath: root) else { return nil }
        var files: [AgentManual.File] = []
        for path in paths {
            var isFolder: ObjCBool = false
            guard FileManager.default.fileExists(atPath: root + "/" + path, isDirectory: &isFolder), !isFolder.boolValue else { continue }
            guard let data = FileManager.default.contents(atPath: root + "/" + path), let text = String(data: data, encoding: .utf8) else { return nil }
            files.append(AgentManual.File(path: path, text: text))
        }
        return files.isEmpty ? nil : AgentManual.version(files)
    }

    /// The folder for a run: a conversation taken up again keeps the version it
    /// started with, while that is still on disk.
    public func folder(resuming session: String?) throws -> String {
        if let session, let kept = SkillSessions(paths: paths).version(session) {
            let folder = folder(kept)
            // Its words are what its name says, or it is not that version any more.
            if Self.versionOnDisk(folder) == kept { return folder }
        }
        return try materialise()
    }

    /// The skills a person installed for Claude Code, by name; read, never changed.
    public var host: [String] {
        let folder = paths.claudeDirectory + "/skills"
        let names = (try? FileManager.default.contentsOfDirectory(atPath: folder)) ?? []
        return names.filter { FileManager.default.fileExists(atPath: "\(folder)/\($0)/SKILL.md") }.sorted()
    }
}

/// Which version of the skill each conversation started with.
public struct SkillSessions {
    let file: String
    /// The newest kept: a conversation this old starts from the current version.
    static let kept = 500

    struct Row: Codable { var session: String; var version: String; var at: Date }

    public init(paths: LampDPaths) { file = paths.stateDirectory + "/skill-sessions.json" }

    private func rows() -> [Row] {
        guard let data = FileManager.default.contents(atPath: file) else { return [] }
        return (try? JSONDecoder().decode([Row].self, from: data)) ?? []
    }

    public func version(_ session: String) -> String? { rows().last { $0.session == session }?.version }

    /// The first version said of a conversation stays.
    public func keep(_ session: String, version: String, at: Date) throws {
        try LampDPaths.makeDirectory((file as NSString).deletingLastPathComponent)
        try FileLock.with(file + ".lock") {
            let before = rows()
            guard !before.contains(where: { $0.session == session }) else { return }
            let after = (before + [Row(session: session, version: version, at: at)]).suffix(Self.kept)
            try AtomicFile.write(JSONEncoder().encode(Array(after)), to: file)
        }
    }
}

/// The commands an agent may use, from the table `lampd` checks its arguments with.
public enum AgentCommands {

    /// The person's own, or the machine's: named, with no usage to copy.
    static let notTheirs: Set<String> = [
        "serve", "v1-stdio", "devices add", "devices list", "devices revoke", "replay", "mac-link", "routes", "rows", "release", "name", "look",
        "compare", "projects list", "projects attach", "projects detach", "move", "guard", "stop", "resume", "away", "task exec", "--version",
        "item answer", "item seen", "item snooze", "item give", "item did", "item undo", "item run", "item split", "item close", "item settle",
        "item respond", "item skip", "item dismiss", "pattern",
        "item spoke", "item tick", "item wake", "item reopen", "item change", "item join", "item retry", "item attach", "item file",
        "item message", "item relink", "item gone", "language", "places add", "places remove", "places on", "places off", "answers cap",
    ]

    static func isTheirs(_ verb: LampDArguments.Verb) -> Bool { !notTheirs.contains(verb.path.joined(separator: " ")) }

    public static var text: String {
        // The examples have a file of their own.
        LampDArguments.verbs.filter(isTheirs).map { "lampd " + $0.usage.components(separatedBy: "\n")[0] }.joined(separator: "\n")
    }

    /// What a headless run may call without asking: to write and read its own items,
    /// nothing of the person's.
    static let allowed = RunScope.itemVerbs.map { "Bash(lampd item \($0):*)" }
        // A role's own word on its standing checks, and its offer to repeat a task (R18, R19).
        + ["Bash(lampd skill:*)", "Bash(lampd work:*)"] + RunScope.routineVerbs.map { "Bash(lampd routine \($0):*)" } + ["Skill"]
}
