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
    public var git: Bool
    /// A remote to add, `owner/name` or a URL; not created by LampBoard.
    public var remote: String

    // 2 · Who pays and who signs
    public var account: String
    /// Where it goes when the account runs out: nil, the project stops and says so.
    public var fallback: String?

    // 3 · The rules
    public var alone: Alone
    /// Tokens a week.
    public var budget: Int?

    // 4 · The team: nil, just the person's conversations.
    public var team: TeamDraft?

    public init(name: String = "", parent: String = "", host: String? = nil, purpose: String = "", origin: String = "",
                audience: String = "", git: Bool = true, remote: String = "", account: String = "default",
                fallback: String? = nil, alone: Alone = Alone(), budget: Int? = nil, team: TeamDraft? = nil) {
        self.name = name
        self.parent = parent
        self.host = host
        self.purpose = purpose
        self.origin = origin
        self.audience = audience
        self.git = git
        self.remote = remote
        self.account = account
        self.fallback = fallback
        self.alone = alone
        self.budget = budget
        self.team = team
    }

    /// What is always the person's, whatever the team (§8).
    public static let alwaysYours = "posts, emails outside, payments, keys, App Store review and external TestFlight, "
        + "client deliveries, data moved between accounts, new roles"

    /// The folder's name: the project's name as a slug.
    public var folderName: String { TeamFormat.slugify(name) }

    /// The folder that will be made, absolute.
    public var folder: String {
        let base = parent.hasSuffix("/") ? String(parent.dropLast()) : parent
        return base + "/" + folderName
    }

    /// What stops Create, one sentence each; empty when it can go.
    public var problems: [String] {
        var out: [String] = []
        if folderName.isEmpty { out.append("The project needs a name with letters or digits.") }
        if !parent.hasPrefix("/") || parent.split(separator: "/").contains("..") {
            out.append("The folder goes in an absolute path, on this Mac or on the machine.")
        }
        if account.range(of: #"^[A-Za-z0-9][A-Za-z0-9._@+-]*$"#, options: .regularExpression) == nil {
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
    /// lines, ADR-67), then the rules every agent here reads.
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
        out += "- Who it is for: \(line(audience, "to be written"))\n\n"
        out += "## Rules\n\n"
        out += "- Agents decide alone: \(decide.isEmpty ? "nothing; ask" : decide.joined(separator: "; ")).\n"
        out += "- Always the person's, with a step and a reason: \(Self.alwaysYours).\n"
        out += "- Account: \(account)" + (fallback.map { ", then \($0) when it runs out" } ?? ", no fallback: a limit stops the work and says so") + ".\n"
        if let budget { out += "- Budget: \(TeamChange.tokens(budget)) tokens a week. A task parks at 80% of the window and never stops halfway.\n" }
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
        out.append("CLAUDE.md with three lines (what it is, where it comes from, who it is for) and the rules above.")
        if let team {
            let on = team.on
            out.append("\(on.count) role\(on.count == 1 ? "" : "s"), \(TeamChange.shape(team.mode).lowercased()): "
                       + on.map { "\($0.name) (\(TeamChange.wake($0.settings)))" }.joined(separator: ", ")
                       + ". Checked with `lampd team check`" + (host == nil ? "'s rules here" : " there") + ".")
        } else {
            out.append("No team: your conversations only. Add a team later from the project.")
        }
        out.append("The project is added to Projects.")
        return out
    }
}

extension TeamFolder {
    /// `lampd team apply` on a machine, with the change on its standard input.
    public static func applyScript(folder: String) -> String {
        NewSession.posix("exec \"$HOME/.local/bin/lampd\" team apply --folder \(NewSession.shellQuoted(folder)) --files -")
    }

    /// `lampd team live`: the machine's teams as they run, as JSON.
    public static let liveScript = NewSession.posix("exec \"$HOME/.local/bin/lampd\" team live")
}
