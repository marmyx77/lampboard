#if canImport(CryptoKit)
import CryptoKit
#else
// Linux: the same API, from swift-crypto (Package.swift).
import Crypto
#endif
import Foundation

/// The agents' manual as a skill: `SKILL.md`, its references, and the twelve lines
/// every fresh run starts with (D236).
///
/// The text is `docs/09-registro-for-agents.md`, carried by the binary
/// (`AgentManualText.swift`), so that what a run reads is what this `lampd` does.
public enum AgentManual {

    /// The skill's name, as an agent's CLI lists it.
    public static let name = "lampboard"

    public struct File: Sendable, Equatable {
        public var path: String
        public var text: String
        public init(path: String, text: String) { self.path = path; self.text = text }
    }

    /// The sections read only when they are needed, by the reference that holds them.
    static let references: [(name: String, sections: [String])] = [
        ("tasks", ["Running a task"]),
        ("teams", ["In an Org chart team", "Rotating a long session", "When an owner is gone", "Teams"]),
        ("tidy", ["Tidying the person's Inbox"]),
    ]

    /// The contract, whole: what goes before a run's own instructions.
    public static var contract: String { section("The contract") ?? "" }

    /// The manual's files. `commands` is the binary's own help, so that no command the
    /// skill lists is missing from it.
    public static func files(commands: String, examples: String = ItemFormat.examples) -> [File] {
        let parts = sections(text)
        var out = [File(path: "SKILL.md", text: front + parts.intro + pointers
                            + parts.sections.filter { reference(of: $0.title) == nil }.map(\.text).joined())]
        for (name, _) in references {
            let body = parts.sections.filter { reference(of: $0.title) == name }.map(\.text).joined()
            out.append(File(path: "references/\(name).md", text: body))
        }
        out.append(File(path: "references/commands.md", text: "# Every command\n\n```\n\(commands)\n```\n"))
        out.append(File(path: "references/examples.md", text: "# An item of each kind\n\n```\n\(examples)\n```\n"))
        return out
    }

    /// The version of what the files say: the same words, the same version.
    public static func version(_ files: [File]) -> String {
        var hash = SHA256()
        for file in files.sorted(by: { $0.path < $1.path }) { hash.update(data: Data("\(file.path)\u{1F}\(file.text)\u{1E}".utf8)) }
        return hash.finalize().prefix(8).map { String(format: "%02x", $0) }.joined()
    }

    public static func section(_ title: String) -> String? {
        sections(text).sections.first { $0.title == title }?.text
    }

    static func reference(of title: String) -> String? {
        references.first { $0.sections.contains(title) }?.name
    }

    private static let front = """
    ---
    name: \(name)
    description: >
      How to reach the person through LampBoard from this machine: ask a question, hand over a step
      only they can take, report a problem with its check, say what was decided or delivered, read
      their answer. Use it before asking, waiting, reporting or finishing.
    ---


    """

    private static let pointers = """
    Read when they are needed: `references/commands.md` (every command, with its options),
    `references/examples.md` (an item of each kind, whole), `references/tasks.md` (running a task),
    `references/teams.md` (a team's roles, its director, its files), `references/tidy.md` (putting away
    the person's cards you already solved, one or by a proposal).


    """

    /// A manual cut at its second-level headings, code blocks left whole.
    static func sections(_ text: String) -> (intro: String, sections: [(title: String, text: String)]) {
        var intro = "", out: [(title: String, text: String)] = [], fenced = false
        for line in text.split(separator: "\n", omittingEmptySubsequences: false) {
            if line.hasPrefix("```") { fenced.toggle() }
            if !fenced, line.hasPrefix("## ") {
                out.append((String(line.dropFirst(3)).trimmed, ""))
            }
            if out.isEmpty { intro += line + "\n" } else { out[out.count - 1].text += line + "\n" }
        }
        return (intro, out)
    }
}

/// Which skills a run has: the operational one always, whatever else was chosen.
///
/// Follows Paperclip's `packages/adapter-utils/src/server-utils.ts`,
/// `resolveLegacyPaperclipDesiredSkillNames` and `buildRuntimeMountedSkillSnapshot`
/// (MIT, Ported/PAPERCLIP.md).
public enum SkillSelection {

    /// A skill, where it comes from, and whether the next run has it.
    public struct Entry: Codable, Sendable, Equatable {
        public enum State: String, Codable, Sendable { case configured, available, missing, external }
        public enum Origin: String, Codable, Sendable { case lampboard, userInstalled = "user_installed", unknown }
        public var key: String
        public var desired: Bool
        public var state: State
        public var origin: Origin?
        /// Where it is, as a person reads it: `~/.claude/skills`.
        public var location: String?
        /// Installed outside LampBoard, which never changes it.
        public var readOnly: Bool?
        public var detail: String?

        public init(key: String, desired: Bool, state: State, origin: Origin? = nil, location: String? = nil,
                    readOnly: Bool? = nil, detail: String? = nil) {
            self.key = key
            self.desired = desired
            self.state = state
            self.origin = origin
            self.location = location
            self.readOnly = readOnly
            self.detail = detail
        }
    }

    /// What a run mounts: the operational skill first when there is one, with no
    /// choice, an empty one, or one that does not name it.
    public static func desired(_ chosen: [String]?, available: [String]) -> [String] {
        let operational = available.contains(AgentManual.name) ? [AgentManual.name] : []
        return (operational + (chosen ?? [])).reduce(into: []) { if !$0.contains($1) { $0.append($1) } }
    }

    /// What is mounted, what is there, and what was chosen and is nowhere.
    public static func snapshot(_ chosen: [String]?, available: [String], host: [String] = [], hostLocation: String? = nil) -> [Entry] {
        let desired = desired(chosen, available: available)
        let missing = desired.filter { !available.contains($0) && !host.contains($0) }.map {
            Entry(key: $0, desired: true, state: .missing, origin: .unknown, detail: "It was chosen, and it is not on this machine.")
        }
        let own = available.map { Entry(key: $0, desired: desired.contains($0), state: desired.contains($0) ? .configured : .available, origin: .lampboard) }
        let outside = host.filter { !available.contains($0) }.map {
            Entry(key: $0, desired: desired.contains($0), state: .external, origin: .userInstalled, location: hostLocation, readOnly: true,
                  detail: "Installed outside LampBoard.")
        }
        return (missing + own + outside).sorted { $0.key < $1.key }
    }
}
