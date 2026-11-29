import Foundation

/// The permission mode said to Claude Code by name, and only to one that offers
/// it (D202).
///
/// `--permission-mode <mode>` with a mode a Claude Code does not know ends it
/// before it starts. So what starts it first asks the very `claude` it is about
/// to run, on the machine and in the shell that run it, for its `--help`: a few
/// hundredths of a second, never out of date, whatever alias or PATH the person
/// has. Not offered, or not said: it starts without the flag, and one line in
/// its terminal says so. Nothing is asked of the person.
extension NewSession {

    /// The line a terminal shows above a session started without its mode.
    public static func unofferedNotice(_ mode: Permissions) -> String {
        "LampBoard could not see that this Claude Code offers \(mode.name): the session starts in its own permission mode."
    }

    /// The notice in what a background start printed, which has no terminal yet.
    public static func unoffered(in output: String) -> String? {
        Permissions.allCases.map(unofferedNotice).first { output.contains($0) }
    }

    /// `claude --help` read as it comes: whether `--permission-mode` lists
    /// `word` among its choices. One word of awk between double quotes, with
    /// nothing in it that bash, zsh or fish would expand; it reads to the end,
    /// so that `pipefail` in a person's shell changes nothing.
    static func offers(_ word: String, claude: String) -> String {
        "\(claude) --help </dev/null 2>/dev/null | awk "
            + #""/^ *-/{f=0} /^ *--permission-mode/{f=1} f&&/[^a-zA-Z-]\#(word)[^a-zA-Z-]/{y=1} END{exit 1-y}""#
    }

    /// The shells the check is written for.
    enum ShellKind: CaseIterable {
        case fish, posix

        var names: String {
            switch self {
            case .fish: return "fish"
            case .posix: return "bash|zsh|sh|dash|ksh|mksh|ash"
            }
        }

        /// `line` where the mode is offered, `bare` after the notice where not.
        func choose(_ check: String, _ line: String, _ notice: String, _ bare: String) -> String {
            switch self {
            case .fish: return "if \(check); \(line); else; echo \"\(notice)\"; \(bare); end"
            case .posix: return "if \(check); then \(line); else echo \"\(notice)\"; \(bare); fi"
            }
        }
    }

    /// What `sh` runs to start `start` in the person's own shell, interactive so
    /// that its startup files put `claude` on PATH; `after` follows Claude Code.
    /// A start with no mode of its own is its line, as ever; `nil` for an id
    /// that is not one. No single quote and no backslash in the lines: quoted
    /// once more for tmux, fish would read `\'` as a quote kept.
    static func shellRun(_ start: Start, after: String = "", exec: Bool = false) -> String? {
        guard let line = line(start) else { return nil }
        let run = (exec ? "exec " : "") + #""$SHELL" -ilc "#
        guard let word = start.saidMode, let bare = claudeLine(start, saysMode: false) else {
            return run + shellQuoted(line + after)
        }
        let notice = unofferedNotice(start.permissions)
        let check = offers(word, claude: "claude")
        let arms = ShellKind.allCases.map { "\($0.names)) \(run)\(shellQuoted($0.choose(check, line, notice, bare) + after));;" }
        return #"case "${SHELL##*/}" in "# + arms.joined(separator: " ")
            + " *) echo \"\(notice)\"; \(run)\(shellQuoted(bare + after));; esac"
    }

    /// `claude --bg …` in its mode: no shell of the person's between, so `sh`
    /// asks `claude` itself, its first word, and starts it with the rest.
    static func backgroundRun(_ mode: Permissions, word: String) -> String {
        "if \(offers(word, claude: "\"$0\"")); then exec \"$0\" \"$@\" --permission-mode \(word); "
            + "else echo \"\(unofferedNotice(mode))\"; exec \"$0\" \"$@\"; fi"
    }
}
