import Foundation

/// «New project…» (⇧⌘N, §4.7): one sheet in four parts — what it is, who pays
/// and who signs, the rules with a budget in tokens, the team. What it writes
/// is worked out here, the same for this Mac and for a machine over ssh.
public struct NewProject: Sendable, Equatable {

    /// What the agents decide alone; the rest stays the person's.
    public struct Alone: Sendable, Equatable {
        public var merge = true
        public var previews = true
        public var production = false
        public init() {}
    }

    // 1 · What it is
    public var name: String
    /// The folder the project goes in: its parent, absolute.
    public var parent: String
    /// The machine, nil for this Mac.
    public var host: String?
    public var purpose: String
    /// Where it comes from.
    public var origin: String
    /// Who it is for.
    public var audience: String
    /// What it is after: a `- Goal:` line of CLAUDE.md, which the project's page shows.
    public var goal: String
    public var git: Bool
    /// A remote to add, `owner/name` or a URL; not created by LampBoard.
    public var remote: String

    // 2 · Who pays and who signs
    /// The account the team runs on, by its name on the machine (J3): lampd signs its runs in
    /// from the folder `lampd team account` registered for it.
    public var account: String
    /// Where it would go when the account runs out: written down, not active yet.
    public internal(set) var fallback: String?

    // 3 · The rules
    public var alone: Alone
    /// Tokens a week: written down, not active yet.
    public internal(set) var budget: Int?

    // 4 · The team: nil, just the person's conversations.
    public var team: TeamDraft?

    public init(name: String = "", parent: String = "", host: String? = nil, purpose: String = "", origin: String = "",
                audience: String = "", goal: String = "", git: Bool = true, remote: String = "", alone: Alone = Alone(),
                team: TeamDraft? = nil) {
        self.init(name: name, parent: parent, host: host, purpose: purpose, origin: origin, audience: audience, goal: goal, git: git,
                  remote: remote, account: "default", fallback: nil, alone: alone, budget: nil, team: team)
    }

    init(name: String, parent: String, host: String? = nil, purpose: String = "", origin: String = "",
         audience: String = "", goal: String = "", git: Bool = true, remote: String = "", account: String,
         fallback: String? = nil, alone: Alone = Alone(), budget: Int?, team: TeamDraft? = nil) {
        self.name = name
        self.parent = parent
        self.host = host
        self.purpose = purpose
        self.origin = origin
        self.audience = audience
        self.goal = goal
        self.git = git
        self.remote = remote
        self.account = account
        self.fallback = fallback
        self.alone = alone
        self.budget = budget
        self.team = team
    }

    /// What is always the person's, whatever the team (§8).
    public static let alwaysYours = "posts, emails outside, payments, keys, App Store review & external TestFlight, "
        + "client deliveries, data moved between accounts, new roles"

    /// What the two lists of rules are: lines agents read.
    public static let instruction = "a line of CLAUDE.md, an instruction: nothing enforces it"
    /// Which of «always yours» something enforces, and where.
    public static func alwaysYoursHow(_ place: TeamStanding.Place) -> String {
        "an instruction" + (place == .lampd ? "; where its hook is installed, lampd's guard also stops root, store review, mail out, payments and key changes it recognises"
            : ": nothing on this Mac enforces it")
    }

    /// The folder's name: the project's name as a slug.
    public var folderName: String { TeamFormat.slugify(name) }

    /// The folder that will be made, absolute.
    public var folder: String {
        let base = parent.hasSuffix("/") ? String(parent.dropLast()) : parent
        // A parent that is the project's own folder already (a second try, the owner's run of 3
        // December made …/shop/shop): the project goes there, never in a folder of its name.
        if !folderName.isEmpty, (base as NSString).lastPathComponent == folderName { return base }
        return base + "/" + folderName
    }

    /// Why the folder it goes in will not do, or nil: said where the folder is chosen.
    public var folderProblem: String? {
        !parent.hasPrefix("/") || parent.split(separator: "/").contains("..") ? "The folder goes in an absolute path, on this Mac or on the machine." : nil
    }

    /// What stops Create, one sentence each; empty when it can go.
    public var problems: [String] {
        var out: [String] = []
        if folderName.isEmpty { out.append("The project needs a name with letters or digits.") }
        if let folderProblem { out.append(folderProblem) }
        if account.range(of: #"^[A-Za-z0-9][A-Za-z0-9._@+-]*\z"#, options: .regularExpression) == nil {
            out.append("The account is a name: letters, digits, . _ @ + -")
        }
        if let fallback, fallback == account { out.append("The fallback is another account, or none.") }
        if !remote.isEmpty, remote.contains(where: { $0.isWhitespace || $0 == "'" }) {
            out.append("The remote is owner/name or a URL, with no spaces.")
        }
        if let team { out += team.problems }
        return out
    }

    /// The team's files for the folder, with the account and budget of the sheet.
    public var teamFiles: [String: String]? {
        guard var team else { return nil }
        team.account = account
        team.budget = budget
        return team.files(slug: TeamDraft.slug(folder: folderName))
    }

    /// `CLAUDE.md`: what it is, where it comes from, who it is for (three
    /// lines, ADR-67), its goal when there is one, then the rules every agent here reads.
    public var claudeMD: String {
        func line(_ s: String, _ empty: String) -> String {
            let t = s.trimmingCharacters(in: .whitespacesAndNewlines).replacingOccurrences(of: "\n", with: " ")
            return t.isEmpty ? empty : t
        }
        var decide: [String] = []
        if alone.merge { decide.append("merge to main after green checks and the reviewer's pass") }
        if alone.previews { decide.append("deploy previews") }
        if alone.production { decide.append("deploy to production (it can be rolled back)") }
        var out = "# \(line(name, folderName))\n\n"
        out += "- What it is: \(line(purpose, "to be written"))\n"
        out += "- Where it comes from: \(line(origin, "to be written"))\n"
        out += "- Who it is for: \(line(audience, "to be written"))\n"
        let goal = line(goal, "")
        if !goal.isEmpty { out += "- Goal: \(goal)\n" }
        out += "\n"
        out += "## Rules\n\n"
        out += "- Agents decide alone: \(decide.isEmpty ? "nothing; ask" : decide.joined(separator: "; ")).\n"
        out += "- Always the person's, with a step and a reason: \(Self.alwaysYours).\n"
        // Names and figures kept, with no promise beside them (D220).
        out += "- Account: \(account)" + (fallback.map { ", fallback \($0)" } ?? "") + ".\n"
        if let budget { out += "- Budget: \(TeamChange.tokens(budget)) tokens a week.\n" }
        return out
    }

    public static let gitignore = ".env\n.env.*\n!.env.example\n"

    /// The files written whatever the team: never over one that is there.
    public var baseFiles: [String: String] {
        var out = ["CLAUDE.md": claudeMD]
        if git { out[".gitignore"] = Self.gitignore }
        return out
    }

    /// The script that makes the folder on a machine: the folder, the files
    /// that are not there yet, a git repository with its remote. POSIX sh; the
    /// team goes after it, through `lampd team apply`.
    public var script: String {
        let q = NewSession.shellQuoted
        var lines = ["set -e", "d=\(q(folder))", "mkdir -p \"$d\"", "cd \"$d\""]
        for (path, text) in baseFiles.sorted(by: { $0.key < $1.key }) {
            let data = Data(text.utf8).base64EncodedString()
            lines.append("[ -e \(q(path)) ] || printf '%s' \(q(data)) | base64 -d > \(q(path))")
        }
        if git {
            lines.append("[ -d .git ] || git init -q")
            if !remote.isEmpty {
                lines.append("git remote get-url origin >/dev/null 2>&1 || git remote add origin \(q(Self.remoteURL(remote)))")
            }
        }
        lines.append("echo made")
        return lines.joined(separator: "\n")
    }

    /// `owner/name` as GitHub's ssh address; a URL as it is.
    public static func remoteURL(_ remote: String) -> String {
        remote.contains(":") || remote.hasPrefix("/") ? remote : "git@github.com:\(remote).git"
    }

    /// What Create will do, in the sheet's words.
    public var plan: [String] {
        var out = ["Folder \(folder)\(host.map { " on \($0)" } ?? " on this Mac")"
                   + (git ? ", a git repository" + (remote.isEmpty ? "" : " with the remote \(Self.remoteURL(remote))") : "")
                   + ", a .gitignore that keeps out .env files."]
        out.append("CLAUDE.md with three lines (what it is, where it comes from, who it is for)"
                   + (goal.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty ? "" : ", its goal") + " and the rules above.")
        if let team {
            let on = team.on
            out.append("\(on.count) role\(on.count == 1 ? "" : "s"), \(TeamChange.shape(team.mode).lowercased()): "
                       + on.map(\.name).joined(separator: ", ")
                       + ", written as files; nothing starts. Checked with `lampd team check`" + (host == nil ? "'s rules here" : " there") + ".")
        } else {
            out.append("No team: your conversations only. Add a team later from the project.")
        }
        out.append("The project is added to Projects.")
        return out
    }
}

extension TeamFolder {
    /// `lampd team apply` on a machine, the change on its standard input; what
    /// it said, then `exit <code>` on a line of its own, whatever the code.
    public static func applyScript(folder: String) -> String {
        NewSession.posix("\"$HOME/.local/bin/lampd\" team apply --folder \(NewSession.shellQuoted(folder)) --files - 2>&1; echo \"exit $?\"")
    }

    /// `lampd team files`: the folder's team files, as JSON.
    public static func filesScript(folder: String) -> String {
        NewSession.posix("exec \"$HOME/.local/bin/lampd\" team files --folder \(NewSession.shellQuoted(folder))")
    }

    /// What a run of `applyScript` said, and whether it passed.
    public static func applied(_ output: String) -> (passed: Bool, text: String) {
        var lines = output.split(separator: "\n", omittingEmptySubsequences: false).map(String.init)
        while lines.last == "" { lines.removeLast() }
        guard let last = lines.last, last.hasPrefix("exit ") else { return (false, output.isEmpty ? "No answer from lampd." : output) }
        lines.removeLast()
        return (last == "exit 0", lines.joined(separator: "\n"))
    }

    /// The result of writing a team into its folder.
    public struct Applied: Sendable, Equatable {
        /// The team as the disk now says it; nil when it does not check.
        public var team: TeamPackage?
        public var problems: [String]
        public var notes: [String]
        /// Whether anything was written.
        public var wrote: Bool
    }

    /// The new files checked before anything is written, written, then the
    /// folder checked from the disk. `files` nil: only the check.
    public static func apply(folder: String, files: [String: String]?, removing: [String] = [], keep: String? = nil,
                             skills: Set<String>? = nil, now: Date = Date()) -> Applied {
        let name = (folder as NSString).lastPathComponent
        if let files {
            let before = TeamFormat.check(files: files, folder: name, skills: skills, audited: files.filter { $0.key.hasPrefix("skills/") }.mapValues { Data($0.utf8) })
            guard before.isValid else { return Applied(team: nil, problems: before.problems.map(\.description), notes: [], wrote: false) }
            do {
                try write(files, to: folder, removing: removing, keep: keep, now: now)
            } catch {
                return Applied(team: nil, problems: ["not written: \(error)"], notes: [], wrote: false)
            }
        }
        let checked = check(folder: folder, skills: skills)
        return Applied(team: checked.team, problems: checked.problems.map(\.description), notes: checked.notes.map(\.description),
                       wrote: files != nil)
    }

    /// The line that says a team, as `lampd team check` and `apply` begin.
    public static func summary(_ team: TeamPackage, project: String) -> String {
        "✓ \(team.name) (\(project)): \(team.roles.count) role\(team.roles.count == 1 ? "" : "s"), "
            + (team.mode == .org ? "org chart, director \(team.director ?? "?")" : "flat") + ", account \(team.account)"
    }
}

/// «Attach a project…» (§4.7): what LampBoard finds in a folder that exists,
/// shown before anything happens. It never moves or renames the folder.
public enum AttachFindings {

    public enum Mark: String, Sendable, Equatable { case ok, warn, info }

    public struct Finding: Sendable, Equatable {
        public var mark: Mark
        public var text: String
        public init(_ mark: Mark, _ text: String) {
            self.mark = mark
            self.text = text
        }
    }

    /// The look, read only, as `key=value` lines; the same here and over ssh.
    public static func script(folder: String) -> String {
        let q = NewSession.shellQuoted(folder)
        return """
        d=\(q)
        [ -d "$d" ] || { echo "folder=0"; exit 0; }
        echo "folder=1"
        cd "$d" || exit 0
        if git rev-parse --is-inside-work-tree >/dev/null 2>&1; then
          echo "git=1"
          echo "remote=$(git remote get-url origin 2>/dev/null | head -1)"
          echo "branch=$(git symbolic-ref --short -q HEAD 2>/dev/null || git rev-parse --short HEAD 2>/dev/null)"
          [ -n "$(git ls-files -- '.env' '.env.*' 2>/dev/null | grep -v '.env.example' | head -1)" ] && echo "envTracked=1"
        else
          echo "git=0"
        fi
        [ -f CLAUDE.md ] && echo "claude=1"
        [ -f TEAM.md ] && echo "team=1"
        [ -f AGENTS.md ] && echo "agents=1"
        exit 0
        """
    }

    /// What the look found, in the page's words; `conversations` from the
    /// transcripts, read apart.
    public static func parse(_ output: String, conversations: Int) -> [Finding] {
        var v: [String: String] = [:]
        for line in output.split(separator: "\n") {
            let parts = line.split(separator: "=", maxSplits: 1, omittingEmptySubsequences: false).map(String.init)
            if parts.count == 2 { v[parts[0]] = parts[1] }
        }
        guard v["folder"] == "1" else { return [Finding(.warn, "No folder there: choose one that exists, or use New project…")] }
        var out: [Finding] = []
        if v["git"] == "1" {
            let remote = v["remote"].flatMap { $0.isEmpty ? nil : $0 }
            out.append(Finding(.ok, "Git repository" + (remote.map { " · remote \($0)" } ?? " · no remote") + (v["branch"].map { " · branch \($0)" } ?? "")))
        } else {
            out.append(Finding(.warn, "Not a git repository: LampBoard does not make one here"))
        }
        if v["envTracked"] == "1" { out.append(Finding(.warn, "A .env file is tracked by git: keys may be in its history")) }
        out.append(v["claude"] == "1" ? Finding(.ok, "CLAUDE.md present") : Finding(.warn, "No CLAUDE.md: agents work here without the project's brief"))
        if conversations > 0 {
            out.append(Finding(.ok, "\(conversations) past conversation\(conversations == 1 ? "" : "s"): each can be resumed from the project"))
        } else {
            out.append(Finding(.info, "No past conversations"))
        }
        out.append(v["team"] == "1" ? Finding(.ok, "A team: TEAM.md is there; Attach registers it as its files say, and nothing starts")
                                    : Finding(.info, "No team yet: no TEAM.md. Add one after attaching, or never"))
        if v["agents"] == "1" { out.append(Finding(.info, "An AGENTS.md of the project's own: not a team role, left alone")) }
        out.append(Finding(.info, "The folder stays where it is: LampBoard never moves or renames it"))
        return out
    }
}
