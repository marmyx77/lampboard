import Foundation

/// Starting a session from LampBoard (D133): what is offered, and what runs.
///
/// On this Mac a new session starts in the background (`claude --bg`), where
/// Claude Code's supervisor keeps it. On another machine it starts inside tmux:
/// it outlives the window and the ssh, any terminal can attach to it, and Remote
/// Control reaches it when that machine has it switched on. Nothing here names a
/// machine: the hosts are the person's, from Settings › Other machines.
public enum NewSession {

    /// The folders a machine's sessions worked in, the most recent first.
    public static func recentFolders(in state: TrafficLightState, host: String?, limit: Int = 12) -> [String] {
        var seen = Set<String>()
        return state.sessions.values
            .filter { $0.workspace.host == host }
            .sorted { $0.updatedAt > $1.updatedAt }
            .map(\.workspace.path)
            .filter { seen.insert($0).inserted }
            .prefix(limit).map { $0 }
    }

    /// Where «New session…» starts from the Hub (real use, 5 December 2026, item 90): the project
    /// the centre is about, its page's or the one whose first conversation it shows, else the open
    /// session's place, else nothing, and the form offers this Mac's recent folders.
    public static func place(project: (host: String?, folder: String)?, interview: (host: String, project: String)?,
                             attached: [AttachedProject], session: (host: String?, folder: String)?) -> (host: String?, folder: String?) {
        if let project { return (project.host, project.folder) }
        if let interview, let found = firstConversation(interview.host, interview.project, in: attached) { return (found.host, found.path) }
        return (session?.host, session?.folder)
    }

    /// The listed project a first conversation is of: its machine, and its folder's name.
    public static func firstConversation(_ host: String, _ project: String, in attached: [AttachedProject]) -> AttachedProject? {
        attached.first { $0.host == host && ($0.path as NSString).lastPathComponent == project }
    }

    /// A tmux session name from a folder: letters, digits, dashes and
    /// underscores, at most forty, and not one already `taken` there.
    public static func tmuxName(for folder: String, taken: Set<String>) -> String {
        let base = (folder as NSString).lastPathComponent
        var name = String(base.unicodeScalars.map { scalar -> Character in
            CharacterSet.alphanumerics.contains(scalar) && scalar.isASCII ? Character(scalar) : (scalar == "_" ? "_" : "-")
        })
        while name.hasPrefix("-") || name.hasPrefix("_") { name.removeFirst() }
        while name.contains("--") { name = name.replacingOccurrences(of: "--", with: "-") }
        name = String(name.prefix(40))
        while name.hasSuffix("-") { name.removeLast() }
        if name.isEmpty { name = "claude" }
        guard taken.contains(name) else { return name }
        var number = 2
        while taken.contains("\(name)-\(number)") { number += 1 }
        return "\(name)-\(number)"
    }

    /// One word for a POSIX shell: single quotes, a quote inside closed and reopened.
    public static func shellQuoted(_ word: String) -> String {
        "'" + word.replacingOccurrences(of: "'", with: #"'\''"#) + "'"
    }

    /// A script for whatever login shell the other machine has: ssh hands its
    /// command to that shell, and fish or csh would not read a POSIX one.
    public static func posix(_ script: String) -> String { "sh -c " + shellQuoted(script) }

    /// A fresh tag for a session LampBoard starts in tmux.
    public static func newLaunchTag() -> String {
        String(UUID().uuidString.lowercased().filter { $0 != "-" }.prefix(16))
    }

    /// What a tag may be: sixteen to thirty-two lowercase hex digits, safe in a
    /// shell, in a sed pattern and in a tmux option.
    public static func isLaunchTag(_ tag: String) -> Bool {
        (16...32).contains(tag.count) && tag.allSatisfy { ("0"..."9").contains($0) || ("a"..."f").contains($0) }
    }

    /// What a session LampBoard starts runs (hub-terminale R4, R5): a new
    /// conversation under an id LampBoard chose, so its row and its terminal are
    /// known before it says anything, or a past one taken up again.
    /// The permission mode it starts in, chosen in Settings (D169): Auto when
    /// nobody chose (D202), so that a start that forgets to say is not left without.
    public enum Start: Equatable, Hashable, Sendable {
        case new(sessionId: String, permissions: Permissions = .auto, account: Account? = nil)
        /// `name`: what Claude Code shows it as (`--name`), for a role's conversation taken up from
        /// its item (05/12, row 69: the row said Claude Code's «prova96-cc», not «front-desk»).
        case resume(sessionId: String, permissions: Permissions = .auto, account: Account? = nil, name: String? = nil)
        /// A new conversation that starts as a copy of `from`, under an id
        /// LampBoard chose (D186): `from` stays as it was, and may still run.
        case fork(from: String, sessionId: String, permissions: Permissions = .auto, account: Account? = nil)
        /// A new session of another agent than Claude Code (r5.3 §21), under
        /// an id LampBoard chose for its row: the agent knows nothing of it,
        /// and has no account or permission mode of LampBoard's to start in.
        case agent(SessionAgent, sessionId: String)

        public var sessionId: String {
            switch self {
            case .new(let id, _, _), .resume(let id, _, _, _), .fork(_, let id, _, _), .agent(_, let id): return id
            }
        }

        public var permissions: Permissions {
            switch self {
            case .new(_, let mode, _), .resume(_, let mode, _, _), .fork(_, _, let mode, _): return mode
            case .agent: return .ask
            }
        }

        /// The mode it says to Claude Code by name (D202): none for a bypass
        /// flag, and never one for another agent.
        var saidMode: String? { agent.isClaudeCode ? permissions.mode : nil }

        /// The account it signs in with; `nil` for Claude Code's default.
        public var account: Account? {
            switch self {
            case .new(_, _, let account), .resume(_, _, let account, _), .fork(_, _, _, let account): return account
            case .agent: return nil
            }
        }

        /// The agent it runs: Claude Code for all but `.agent`.
        public var agent: SessionAgent {
            if case .agent(let agent, _) = self { return agent }
            return .claudeCode
        }

        /// The same start, in `permissions`; an agent's is its own.
        public func with(_ permissions: Permissions) -> Start {
            switch self {
            case .agent: return self
            case .new(let id, _, let account): return .new(sessionId: id, permissions: permissions, account: account)
            case .resume(let id, _, let account, let name): return .resume(sessionId: id, permissions: permissions, account: account, name: name)
            case .fork(let from, let id, _, let account):
                return .fork(from: from, sessionId: id, permissions: permissions, account: account)
            }
        }

        /// The same start, signed in with `account`; `nil` for the default.
        public func with(account: Account?) -> Start {
            switch self {
            case .agent: return self
            case .new(let id, let mode, _): return .new(sessionId: id, permissions: mode, account: account)
            case .resume(let id, let mode, _, let name): return .resume(sessionId: id, permissions: mode, account: account, name: name)
            case .fork(let from, let id, let mode, _):
                return .fork(from: from, sessionId: id, permissions: mode, account: account)
            }
        }
    }

    /// The Claude Code account a session LampBoard starts signs in with (D187).
    ///
    /// Claude Code keeps several accounts apart by giving each its own
    /// configuration folder, named in `CLAUDE_CONFIG_DIR`, with its own login.
    /// Here an account is such a folder in the home of the machine the session
    /// runs on, `~/.claude-<name>`, made by `Scripts/claude-account.sh`: it
    /// links everything in `~/.claude` except the login, so hooks, settings,
    /// skills and history stay one and the lamps light as for any session.
    /// The default account is `~/.claude` itself and has no value here.
    public struct Account: Equatable, Hashable, Sendable {
        /// `.claude-<name>`, relative to the home of the session's machine.
        public let folder: String

        /// `nil` for anything but `.claude-` and a name: lowercase letters and
        /// digits, dashes inside, at most forty. Safe in a shell's double
        /// quotes, and never a path out of the home.
        public init?(folder: String) {
            guard folder.hasPrefix(Self.prefix) else { return nil }
            let name = folder.dropFirst(Self.prefix.count)
            guard (1...40).contains(name.count), !name.hasPrefix("-"), !name.hasSuffix("-"),
                  name.unicodeScalars.allSatisfy({ ("a"..."z").contains($0) || ("0"..."9").contains($0) || $0 == "-" })
            else { return nil }
            self.folder = folder
        }

        /// The account called `name`, as the script makes its folder.
        public init?(name: String) { self.init(folder: Self.prefix + name) }

        /// What the person called it: the folder without `.claude-`.
        public var name: String { String(folder.dropFirst(Self.prefix.count)) }

        static let prefix = ".claude-"

        /// The marker the script leaves in an account's folder, so that
        /// `~/.claude-mem` and the like are never offered as accounts.
        public static let marker = ".lampboard-account"

        /// The accounts in `home`: its `.claude-<name>` folders that carry the
        /// marker, by name.
        public static func found(in home: String, fileManager: FileManager = .default) -> [Account] {
            let entries = (try? fileManager.contentsOfDirectory(atPath: home)) ?? []
            return entries.compactMap { Account(folder: $0) }
                .filter { fileManager.fileExists(atPath: home + "/" + $0.folder + "/" + marker) }
                .sorted { $0.name < $1.name }
        }

        /// The variable's value, for a shell: the folder under that machine's home.
        var shellPath: String { #""$HOME/"# + folder + #"""# }

        /// What a script runs before starting it: stop, and say why, when that
        /// machine has no such folder. Claude Code would make an empty one and
        /// ask to sign in, as if the account were new.
        func check(on machine: String) -> String {
            "test -d \(shellPath) || { echo \"There is no account \(name) on \(machine): make it with Scripts/claude-account.sh add \(name).\"; exit 1; }"
        }
    }

    /// How a session LampBoard starts treats Claude Code's permission prompts
    /// (D169). Inside a session Shift+Tab cycles the modes, but bypass is among
    /// them only when Claude Code was started with a flag that allows it.
    public enum Permissions: String, CaseIterable, Equatable, Hashable, Sendable {
        /// Claude Code's own check decides what runs, refuses the rest, and asks
        /// after refusing too often (D202).
        case auto
        /// Claude Code asks, whatever its settings start in; its allow rules
        /// still allow without asking.
        case ask
        /// Bypass offered on Shift+Tab, not on at the start.
        case allowBypass
        /// Bypass from the start: no prompt at all.
        case bypass

        /// A stored value; `.auto` for none, `.ask` for one nobody knows: a
        /// value the person stored is never read as a wider one.
        public static func named(_ raw: String?) -> Permissions {
            guard let raw else { return .auto }
            return Permissions(rawValue: raw) ?? .ask
        }

        /// What a person calls it, the same on every screen.
        public var name: String {
            switch self {
            case .auto: return "Auto"
            case .ask: return "Ask"
            case .allowBypass: return "Bypass on Shift+Tab"
            case .bypass: return "Bypass: never ask"
            }
        }

        /// What it does, promising no more than it does.
        public var detail: String {
            switch self {
            case .auto:
                return "Claude Code checks each action itself, refuses what looks risky, and asks after refusing too often."
            case .ask:
                return "Claude Code asks before most actions. What its allow rules permit still runs without asking."
            case .allowBypass:
                return "Starts in Claude Code's own mode, with Bypass among those Shift+Tab cycles."
            case .bypass:
                return "Claude Code runs any command and edits any file without asking."
            }
        }

        /// Claude Code's word for the mode (`--permission-mode`), for the two
        /// that are one of its modes. Claude Code calls Ask `manual`.
        public var mode: String? {
            switch self {
            case .auto: return "auto"
            case .ask: return "manual"
            case .allowBypass, .bypass: return nil
            }
        }

        /// Claude Code's flag for it.
        public var flag: String {
            switch self {
            case .auto, .ask: return "--permission-mode " + (mode ?? "")
            case .allowBypass: return "--allow-dangerously-skip-permissions"
            case .bypass: return "--dangerously-skip-permissions"
            }
        }
    }

    /// A name Claude Code may be given with `--name` in a line no shell quotes: letters, digits,
    /// `.`, `_` and `-`, not starting with a dash, at most 80; `nil` for any other.
    public static func sessionName(_ name: String?) -> String? {
        guard let name, (1...80).contains(name.count), !name.hasPrefix("-"), !name.hasPrefix("."),
              name.unicodeScalars.allSatisfy({ $0.isASCII && (CharacterSet.alphanumerics.contains($0) || "._-".unicodeScalars.contains($0)) })
        else { return nil }
        return name
    }

    /// The `claude` line for `start`; `nil` for an id that is not one.
    /// `saysMode` off leaves out a mode Claude Code may not offer (D202); the
    /// bypass flags, older than any Claude Code LampBoard takes, stay.
    public static func claudeLine(_ start: Start, saysMode: Bool = true) -> String? {
        let id = start.sessionId.lowercased()
        guard ModReport.isSessionId(id), id.count == 36 else { return nil }
        let flag = saysMode || start.saidMode == nil ? " " + start.permissions.flag : ""
        // Another account: its folder, only where it exists (D187). `env`, so
        // that fish takes it too.
        let claude = start.account.map { "test -d \($0.shellPath) && env CLAUDE_CONFIG_DIR=\($0.shellPath) claude" } ?? "claude"
        switch start {
        case .new: return "\(claude) --session-id \(id)" + flag
        case .resume(_, _, _, let name): return "\(claude) --resume \(id)" + (sessionName(name).map { " --name " + $0 } ?? "") + flag
        case .fork(let from, _, _, _):
            let from = from.lowercased()
            guard ModReport.isSessionId(from), from.count == 36, from != id else { return nil }
            return "\(claude) --resume \(from) --fork-session --session-id \(id)" + flag
        case .agent: return nil
        }
    }

    /// What the pane runs for `start`: the `claude` line, or another agent's
    /// own (r5.3 §21); `nil` for an id that is not one, or a line no shell
    /// should be given.
    public static func line(_ start: Start) -> String? {
        guard case .agent(let agent, let id) = start else { return claudeLine(start) }
        guard ModReport.isSessionId(id.lowercased()), id.count == 36, !agent.isClaudeCode,
              !agent.line.isEmpty, !agent.line.unicodeScalars.contains(where: { CharacterSet.controlCharacters.contains($0) })
        else { return nil }
        return agent.line
    }

    /// What tmux keeps of a session of another agent, so that its row can be
    /// found without a transcript: the agent and the id LampBoard chose
    /// (r5.3 §21). Nothing for Claude Code, whose row comes from its own files.
    static func agentTags(_ start: Start) -> [String] {
        guard case .agent(let agent, let id) = start else { return [] }
        return [
            "  tmux set-option -t \"=$n:\" \(AgentPane.agentOption) \(shellQuoted(agent.id))",
            "  tmux set-option -t \"=$n:\" \(AgentPane.sessionOption) \(id.lowercased())",
        ]
    }

    /// What the pane runs: the person's own shell, interactive so that its
    /// startup files put `claude` on PATH, running `line`. When Claude Code
    /// ends well the pane ends, and the tmux session with it: a shell left in
    /// every session ever started kept them all alive for good (D168). When it
    /// fails, a shell stays, to read why. One word for tmux.
    /// A line with a quote of its own (a person's command) stays one word.
    /// Where the mode is to be said, `sh` asks first whether it is offered (D202).
    static func pane(_ start: Start) -> String? {
        let checks = start.saidMode != nil
        guard let run = shellRun(start, after: #" || exec "$SHELL" -l"#, exec: checks) else { return nil }
        return shellQuoted(checks ? posix(run) : run)
    }

    /// What this Mac runs, under `sh`, to start a session in tmux here
    /// (hub-terminale R4): as on another machine (D133), a session tagged
    /// `launch` is found again rather than started twice, and a tmux session of
    /// the person's is never joined. The tmux status line is off in it: the Hub
    /// says what the session is. It prints where the session sits,
    /// `name:window.pane`, and attaches nothing: the Hub does.
    public static func localCommand(folder: String, name: String, launch: String, start: Start) -> String? {
        guard folder.hasPrefix("/"), isLaunchTag(launch), let pane = pane(start) else { return nil }
        let quoted = shellQuoted(name)
        let folder = shellQuoted(folder)
        let made: [String] = [
            #"export PATH="$PATH:/opt/homebrew/bin:/usr/local/bin""#,
            "l=\(launch)",
            #"n=$(tmux list-sessions -F '#{@lampboard} #{session_name}' 2>/dev/null | sed -n "s/^$l //p" | head -n 1)"#,
            "if [ -z \"$n\" ]; then",
            "  test -d \(folder) || { echo \"There is no folder \"\(folder)\" on this Mac.\"; exit 1; }",
            start.account.map { "  " + $0.check(on: "this Mac") } ?? "",
            "  n=\(quoted); i=2; while tmux has-session -t \"=$n\" 2>/dev/null; do n=\(quoted)-$i; i=$((i+1)); done",
            "  tmux new-session -d -s \"$n\" -c \(folder) \(pane) || exit 1",
            "  tmux set-option -t \"=$n:\" @lampboard \"$l\"",
            "  tmux set-option -t \"=$n:\" status off",
        ]
        let said: [String] = [
            "fi",
            #"tmux display-message -p -t "=$n:" '#{session_name}:#{window_index}.#{pane_index}'"#,
        ]
        return (made + agentTags(start) + said).filter { !$0.isEmpty }.joined(separator: "\n")
    }

    /// What the other machine runs, under `sh` (D133). If a tmux session there
    /// already carries `launch`, it attaches to it: a reattach never starts a
    /// second one. Otherwise, in an existing `folder`, a new session named
    /// `name` or, if anything there has that name, `name-2` and on, so a tmux
    /// session of the person's is never joined. Its first pane is the person's
    /// own shell, interactive so that its startup files put `claude` on PATH,
    /// running `claude` and staying open when it ends. One command string for
    /// tmux, which a tmux older than 3.0 needs.
    /// `attach: false` makes the session and leaves (hub-terminale R11: a start
    /// LampMaster asked for, which nobody watches yet).
    public static func remoteCommand(folder: String, name: String, launch: String, start: Start, attach: Bool = true) -> String {
        let quoted = shellQuoted(name)
        let folder = shellQuoted(folder)
        // Who calls it refused a start with no line: one that came here starts nothing.
        let pane = pane(start) ?? "false"
        let made: [String] = [
            #"export PATH="$PATH:/opt/homebrew/bin:/usr/local/bin""#,
            "l=\(launch)",
            #"n=$(tmux list-sessions -F '#{@lampboard} #{session_name}' 2>/dev/null | sed -n "s/^$l //p" | head -n 1)"#,
            "if [ -z \"$n\" ]; then",
            "  test -d \(folder) || { echo \"There is no folder \"\(folder)\" on this machine.\"; exit 1; }",
            start.account.map { "  " + $0.check(on: "this machine") } ?? "",
            "  n=\(quoted); i=2; while tmux has-session -t \"=$n\" 2>/dev/null; do n=\(quoted)-$i; i=$((i+1)); done",
            "  tmux new-session -d -s \"$n\" -c \(folder) \(pane) || exit 1",
            "  tmux set-option -t \"=$n:\" @lampboard \"$l\"",
            "  tmux set-option -t \"=$n:\" status off",
        ]
        let end: [String] = ["fi", attach ? "exec tmux attach-session -t \"=$n:\"" : "echo \"$n\""]
        return (made + agentTags(start) + end).filter { !$0.isEmpty }.joined(separator: "\n")
    }
}

extension NewSession {
    /// A test's own home on a machine (the Hub's test seam): absolute, standardized with
    /// no `.` or `..` component, under /tmp/ and not /tmp itself, nothing a quote or a
    /// control character could break. Nil for anything else: never a person's home.
    public static func testHome(_ path: String) -> String? {
        guard path.hasPrefix("/"), path.count <= 512, !path.contains("'"),
              !path.unicodeScalars.contains(where: { $0.value < 0x20 || $0.value == 0x7F }) else { return nil }
        let parts = path.split(separator: "/", omittingEmptySubsequences: true).map(String.init)
        guard !parts.contains("."), !parts.contains(".."), parts.count >= 2, parts[0] == "tmp" else { return nil }
        return "/" + parts.joined(separator: "/")
    }

    /// What says where a home really is on its machine: `realpath -e`, under `sh`.
    public static func realpathScript(_ path: String) -> String { posix("exec realpath -e -- " + shellQuoted(path)) }

    /// The test's home as its machine resolves it: the path asked must be a test home, and
    /// so must where it leads; a link from /tmp to anywhere else is refused. This Mac's
    /// /tmp is /private/tmp, and is taken for /tmp.
    public static func resolvedTestHome(_ path: String, real: String?) -> String? {
        guard testHome(path) != nil, var real = real?.trimmingCharacters(in: .whitespacesAndNewlines), !real.isEmpty else { return nil }
        if real.hasPrefix("/private/tmp/") { real = String(real.dropFirst("/private".count)) }
        return testHome(real)
    }

    /// A script run on a machine in that home, whole: the login shell there expands
    /// nothing of it, and `sh` reads it with HOME and LAMPBOARD_HOME already the test's.
    public static func inHome(_ home: String, _ script: String) -> String {
        let q = shellQuoted(home)
        return "env HOME=\(q) LAMPBOARD_HOME=\(q) sh -c " + shellQuoted(script)
    }
}
