import Foundation

/// The agent a session LampBoard starts runs (r5.3 §21): Claude Code, as
/// always, or another one the machine has.
///
/// Four are known by name — Claude Code, Codex, opencode and Antigravity
/// (`agy`) — and beside them any command the person configures: a name and a
/// command line, kept in Settings on the Mac and in `lampd`'s configuration on
/// another machine. Every one starts the same way, its interactive program in a
/// tmux pane in the folder, and the Hub's terminal shows it; the terminal does
/// not depend on the agent.
///
/// What differs is the lamp. LampBoard reads working, waiting and ready from
/// Claude Code's own transcripts and hooks (and Codex's on this Mac); for the
/// others a row says only that the session is open, from its tmux pane, until a
/// reader of that agent's state exists. opencode has one (`OpencodeState`).
public struct SessionAgent: Equatable, Hashable, Sendable {
    /// `claude`, `codex`, `opencode`, `agy`, or `command:<name>` for one the
    /// person configured. What a tmux option and a row's entrypoint keep.
    public let id: String
    /// What the person reads.
    public let name: String
    /// What the pane runs, in the person's own interactive shell.
    public let line: String

    init(id: String, name: String, line: String) {
        self.id = id
        self.name = name
        self.line = line
    }

    public static let claudeCode = SessionAgent(id: "claude", name: "Claude Code", line: "claude")
    public static let codex = SessionAgent(id: "codex", name: "Codex", line: "codex")
    public static let opencode = SessionAgent(id: "opencode", name: "opencode", line: "opencode")
    /// Google's Antigravity, from its command line `agy`.
    public static let antigravity = SessionAgent(id: "agy", name: "Antigravity", line: "agy")

    /// The agents LampBoard knows by name, Claude Code first.
    public static let known: [SessionAgent] = [.claudeCode, .codex, .opencode, .antigravity]

    public var isClaudeCode: Bool { id == Self.claudeCode.id }

    /// One the person configured, not one LampBoard knows.
    public var isCommand: Bool { id.hasPrefix(Self.commandPrefix) }

    /// The program looked for to offer a known agent; `nil` for a command,
    /// which the person configured where it runs.
    public var binary: String? { isCommand ? nil : line }

    static let commandPrefix = "command:"

    /// A command the person configured: `nil` for a name or a line that is not
    /// one. A name is 1 to 40 letters, digits, spaces and `-_.()`, one line;
    /// a command line is 1 to 400 characters with no control character. The
    /// line runs in the person's own shell on their own machine, which is the
    /// point; it reaches that shell quoted, never pasted into another script.
    public static func command(name: String, line: String) -> SessionAgent? {
        let name = name.trimmingCharacters(in: .whitespaces)
        let line = line.trimmingCharacters(in: .whitespaces)
        guard isCommandName(name), (1...400).contains(line.count),
              !line.unicodeScalars.contains(where: { CharacterSet.controlCharacters.contains($0) }),
              !known.contains(where: { $0.name.lowercased() == name.lowercased() })
        else { return nil }
        return SessionAgent(id: commandPrefix + name, name: name, line: line)
    }

    static func isCommandName(_ name: String) -> Bool {
        (1...40).contains(name.count) && name == name.trimmingCharacters(in: .whitespaces)
            && name.unicodeScalars.allSatisfy { ($0.isASCII && CharacterSet.alphanumerics.contains($0)) || " -_.()".unicodeScalars.contains($0) }
    }

    /// The name a row shows for an agent's id: a known agent's, a command's
    /// own; `nil` for an id that is neither.
    public static func name(ofId id: String) -> String? {
        if let agent = known.first(where: { $0.id == id }) { return agent.name }
        guard id.hasPrefix(commandPrefix) else { return nil }
        let name = String(id.dropFirst(commandPrefix.count))
        return isCommandName(name) ? name : nil
    }

    /// Whether `id` is an agent's id, as a tmux option or a row may carry it.
    public static func isId(_ id: String) -> Bool { name(ofId: id) != nil }

    // MARK: - Commands as the person writes them

    /// The commands in the text of Settings › Agents: one per line,
    /// `Name = command line`; blank lines and lines starting with `#` are
    /// skipped. Lines that are not a command are returned apart, so the form
    /// can say which.
    public static func commands(fromText text: String) -> (commands: [SessionAgent], refused: [String]) {
        var commands: [SessionAgent] = []
        var refused: [String] = []
        for raw in text.split(whereSeparator: \.isNewline).map(String.init) {
            let line = raw.trimmingCharacters(in: .whitespaces)
            guard !line.isEmpty, !line.hasPrefix("#") else { continue }
            guard let equals = line.firstIndex(of: "="),
                  let agent = command(name: String(line[..<equals]), line: String(line[line.index(after: equals)...])),
                  !commands.contains(where: { $0.id == agent.id })
            else { refused.append(line); continue }
            commands.append(agent)
        }
        return (commands, refused)
    }

    /// The same commands as text, one per line.
    public static func text(of commands: [SessionAgent]) -> String {
        commands.filter(\.isCommand).map { "\($0.name) = \($0.line)" }.joined(separator: "\n")
    }
}

/// Which agents a machine offers (r5.3 §21): an agent is listed only where its
/// program is installed. Claude Code is always first, as today; then the known
/// agents found, then the person's commands.
public enum AgentRoster {

    /// The agents of a machine: `isInstalled` answers for a known agent's
    /// program, `commands` are the person's own.
    public static func offered(isInstalled: (String) -> Bool, commands: [SessionAgent]) -> [SessionAgent] {
        [.claudeCode] + SessionAgent.known.dropFirst().filter { $0.binary.map(isInstalled) ?? false }
            + commands.filter(\.isCommand)
    }

    /// Where a program is looked for: the PATH given, then the folders the
    /// installers of these agents use, which a PATH without the person's shell
    /// (an app started from the Dock, a service, a non-interactive ssh) leaves
    /// out. The pane runs the agent in the person's interactive shell, which has them.
    public static func folders(path: String?, home: String) -> [String] {
        var folders = (path ?? "").split(separator: ":").map(String.init).filter { $0.hasPrefix("/") }
        folders += [".local/bin", ".opencode/bin", ".bun/bin", ".npm-global/bin", ".cargo/bin", "bin"].map { home + "/" + $0 }
        folders += ["/opt/homebrew/bin", "/usr/local/bin", "/usr/bin"]
        var seen = Set<String>()
        return folders.filter { seen.insert($0).inserted }
    }

    /// Whether `binary` is an executable in one of `folders`, or in a Node
    /// version nvm keeps under `home` (where `npm i -g` puts Codex there).
    public static func isInstalled(_ binary: String, folders: [String], home: String,
                                   fileManager: FileManager = .default) -> Bool {
        guard !binary.contains("/"), !binary.isEmpty else { return false }
        if folders.contains(where: { fileManager.isExecutableFile(atPath: $0 + "/" + binary) }) { return true }
        let nvm = home + "/.nvm/versions/node"
        let versions = (try? fileManager.contentsOfDirectory(atPath: nvm)) ?? []
        return versions.contains { fileManager.isExecutableFile(atPath: "\(nvm)/\($0)/bin/\(binary)") }
    }

    // MARK: - `lampd agents`

    /// What `lampd agents` prints: one JSON line.
    public static func json(_ agents: [SessionAgent]) -> String {
        let records = agents.map { ["id": $0.id, "name": $0.name, "line": $0.line] }
        let data = (try? JSONSerialization.data(withJSONObject: ["agents": records], options: [.sortedKeys])) ?? Data()
        return String(data: data, encoding: .utf8) ?? #"{"agents":[]}"#
    }

    /// `lampd agents`' answer read back, from the last line that is one
    /// (a shell's startup files may print before it); `nil` when there is none.
    /// A known agent keeps the line LampBoard knows for it, whatever came; a
    /// command is checked as the person's own; anything else is skipped.
    /// Claude Code is first whatever the answer says.
    public static func parse(_ output: String) -> [SessionAgent]? {
        guard let line = output.split(whereSeparator: \.isNewline).last(where: { $0.hasPrefix(#"{"agents""#) }),
              let object = try? JSONSerialization.jsonObject(with: Data(line.utf8)) as? [String: Any],
              let records = object["agents"] as? [[String: Any]] else { return nil }
        var agents: [SessionAgent] = [.claudeCode]
        for record in records {
            guard let id = record["id"] as? String else { continue }
            let agent: SessionAgent?
            if let known = SessionAgent.known.first(where: { $0.id == id }) {
                agent = known
            } else if id.hasPrefix(SessionAgent.commandPrefix), let line = record["line"] as? String {
                agent = SessionAgent.command(name: String(id.dropFirst(SessionAgent.commandPrefix.count)), line: line)
            } else {
                agent = nil
            }
            if let agent, !agents.contains(agent) { agents.append(agent) }
        }
        return agents
    }
}
