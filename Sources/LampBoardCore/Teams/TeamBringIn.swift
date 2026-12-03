import Foundation

/// A team already in a folder, brought in as it is (J7): Attach registers it the way
/// `lampd team apply --folder` does, says what of it lampd will not run (roles kept in
/// tmux, an account the machine does not know), and changes its `.lampboard.yaml` only
/// on the person's click, the diff shown first and the old file kept beside it.
public enum TeamBringIn {

    /// The account the team's roles run on, as the machine knows it.
    public enum Account: Equatable, Sendable {
        /// `default`: the machine's own Claude sign-in.
        case machineDefault
        /// A name with its folder on the machine (`lampd team account`).
        case known(name: String, folder: String)
        /// A name the machine has no folder for: its roles would run on the default sign-in.
        case unknown(String)
    }

    /// What the folder's team is, read before anything is written.
    public struct Reading: Equatable, Sendable {
        public var name: String
        public var roles: [String]
        /// The roles that say `runs: tmux`.
        public var tmux: [String]
        /// nil where nothing keeps accounts (a team of this Mac).
        public var account: Account?
        /// The accounts the machine knows, by name, to pick one.
        public var accounts: [String]
    }

    /// The team in `files`, with what the machine knows of accounts; nil when it does not check.
    /// - Parameter accounts: nil where nothing keeps accounts (this Mac).
    public static func read(files: [String: String], folder: String, accounts: [String: String]?) -> Reading? {
        guard let team = TeamFormat.check(files: files, folder: folder).team else { return nil }
        let account: Account? = accounts.map { known in
            if team.account == "default" { return .machineDefault }
            return known[team.account].map { .known(name: team.account, folder: $0) } ?? .unknown(team.account)
        }
        return Reading(name: team.name, roles: team.roles.map(\.slug), tmux: team.roles.filter { $0.settings.runs == .tmux }.map(\.slug),
                       account: account, accounts: (accounts ?? [:]).keys.sorted())
    }

    /// What Attach says of the team, in the page's words.
    public static func findings(_ r: Reading) -> [AttachFindings.Finding] {
        var out = [AttachFindings.Finding(.ok, "\(r.name): \(r.roles.count) role\(r.roles.count == 1 ? "" : "s") (\(r.roles.joined(separator: ", "))). "
                                               + "Attach registers it as its files say; no role starts until you turn its roles on")]
        if !r.tmux.isEmpty {
            let they = r.tmux.count == 1 ? "it" : "them"
            out.append(.init(.warn, "\(r.tmux.joined(separator: ", ")) \(r.tmux.count == 1 ? "says" : "say") runs: tmux in .lampboard.yaml: "
                             + "lampd does not start or watch \(they). Switch \(they) to lampd tasks below, or keep \(they) as \(they) \(r.tmux.count == 1 ? "is" : "are")"))
        }
        switch r.account {
        case .machineDefault?:
            out.append(.init(.warn, "Account default: the machine's own Claude sign-in, shared with every session there, whatever is left of its limits. "
                             + (r.accounts.isEmpty ? "Register an account below to keep the team apart." : "Pick a registered account below to keep the team apart.")))
        case .unknown(let name)?:
            out.append(.init(.warn, "Account \(name) is not registered on this machine: its roles would run on the default sign-in instead. "
                             + (r.accounts.isEmpty ? "Register \(name) below." : "Pick a registered account, or register \(name) below.")))
        case .known(let name, let folder)?:
            out.append(.init(.ok, "Account \(name): signed in with \(folder)"))
        case nil:
            break
        }
        return out
    }

    /// The sidecar as the person chose, and the lines that change.
    public struct Edit: Equatable, Sendable {
        public var text: String
        public var diff: [String]
        /// What `apply --files -` writes: the sidecar alone.
        public var files: [String: String] { [TeamFormat.sidecar: text] }
        /// The sidecar as it was read; none read, none was there.
        public var base: [String: String] = [:]
        public init(text: String, diff: [String], base: [String: String] = [:]) {
            self.text = text
            self.diff = diff
            self.base = base
        }
    }

    /// The person's choices on the team's files as they were read: the sidecar the Core
    /// writes, with what it was. nil when nothing changes.
    public static func edit(files: [String: String], tasks: Bool, account: String?) -> Edit? {
        guard var out = edit(sidecar: files[TeamFormat.sidecar] ?? "", tasks: tasks, account: account) else { return nil }
        out.base = files[TeamFormat.sidecar].map { [TeamFormat.sidecar: $0] } ?? [:]
        return out
    }

    /// `.lampboard.yaml` with each role's `runs: tmux` made `runs: task` and the team's account
    /// changed, line by line: the person's comments and order stay. nil when nothing changes.
    public static func edit(sidecar: String, tasks: Bool, account: String?) -> Edit? {
        var lines = sidecar.components(separatedBy: "\n")
        var diff: [String] = []
        // Under `roles:`, a role's own line, and the settings indented under it.
        var inRoles = false
        var role: (slug: String, indent: Int)?
        var sawAccount = false
        for (i, line) in lines.enumerated() {
            let indent = line.prefix { $0 == " " }.count
            let body = line.trimmingCharacters(in: .whitespaces)
            if body.isEmpty || body.hasPrefix("#") { continue }
            if indent == 0 { inRoles = body.hasPrefix("roles:"); role = nil }
            if inRoles, indent > 0, role.map({ indent <= $0.indent }) ?? true {
                role = body.range(of: #"^[A-Za-z0-9._-]+:\s*(#.*)?$"#, options: .regularExpression) != nil
                    ? (String(body.prefix { $0 != ":" }), indent) : nil
            }
            if tasks, let role, indent > role.indent, let range = line.range(of: #"^\s*runs:\s*tmux\b"#, options: .regularExpression) {
                lines[i] = line.replacingCharacters(in: range, with: String(repeating: " ", count: indent) + "runs: task")
                diff.append("\(role.slug): − runs: tmux   + runs: task")
            }
            if let account, indent == 0, let range = line.range(of: #"^account:\s*[^\s#]+"#, options: .regularExpression) {
                sawAccount = true
                let was = line[range].dropFirst("account:".count).trimmingCharacters(in: .whitespaces)
                if was != account {
                    lines[i] = line.replacingCharacters(in: range, with: "account: \(account)")
                    diff.append("account: − \(was)   + \(account)")
                }
            }
        }
        if let account, !sawAccount {
            let at = lines.firstIndex { $0.hasPrefix("roles:") } ?? lines.count
            lines.insert("account: \(account)", at: at)
            diff.append("account: + \(account)")
        }
        return diff.isEmpty ? nil : Edit(text: lines.joined(separator: "\n"), diff: diff)
    }

    /// The name the old sidecar is kept under, beside it.
    public static func keptName(_ now: Date) -> String {
        let f = DateFormatter()
        f.locale = Locale(identifier: "en_US_POSIX")
        f.timeZone = TimeZone(identifier: "UTC")
        f.dateFormat = "yyyyMMdd'T'HHmmss'Z'"
        return TeamFormat.sidecar + ".before-" + f.string(from: now)
    }

    /// Add a team… where one is already: refused, with the ways forward, before anything is written.
    public static func overwriting(found: [String: String]?, files: [String: String]) -> String? {
        guard found?[TeamFormat.entry] != nil else { return nil }
        return "This folder already has a team: TEAM.md is there. Adding one would write over it, so nothing is written. "
            + "Bring in the team as it is, or change it with Change team…."
    }

    /// What `lampd team account` prints, read: names and their folders.
    public static func accounts(_ output: String) -> [String: String] {
        var out: [String: String] = [:]
        for line in output.split(separator: "\n") {
            let parts = line.split(separator: " ", maxSplits: 1).map { $0.trimmingCharacters(in: .whitespaces) }
            if parts.count == 2, parts[1].hasPrefix("/"), TeamAction.isName(parts[0]) { out[parts[0]] = parts[1] }
        }
        return out
    }

    // MARK: - On a machine

    static let lampd = "\"$HOME/.local/bin/lampd\""

    /// `lampd team apply --folder`: the team registered as its files say; `exit <code>` last.
    public static func registerScript(folder: String) -> String {
        NewSession.posix("\(lampd) team apply --folder \(NewSession.shellQuoted(folder)) 2>&1; echo \"exit $?\"")
    }

    /// The old sidecar kept beside it, then the change on standard input applied; nothing
    /// is applied when the copy is not made.
    public static func changeScript(folder: String, kept: String) -> String {
        let q = NewSession.shellQuoted
        return NewSession.posix("""
        [ ! -e \(q(folder + "/" + TeamFormat.sidecar)) ] || cp -p \(q(folder + "/" + TeamFormat.sidecar)) \(q(folder + "/" + kept)) || { echo "✗ the old \(TeamFormat.sidecar) could not be kept: nothing written"; echo "exit 1"; exit 0; }
        \(lampd) team apply --folder \(q(folder)) --files - 2>&1; echo "exit $?"
        """)
    }

    /// `lampd team account`: the accounts the machine knows.
    public static let accountsScript = NewSession.posix("exec \(lampd) team account")

    /// `lampd team account --name n --folder f`; `exit <code>` last.
    public static func registerAccountScript(name: String, folder: String) -> String {
        let q = NewSession.shellQuoted
        return NewSession.posix("\(lampd) team account --name \(q(name)) --folder \(q(folder)) 2>&1; echo \"exit $?\"")
    }

    /// On this Mac: the old sidecar copied beside it; nil when kept, else why not.
    public static func keep(folder: String, kept: String) -> String? {
        let from = folder + "/" + TeamFormat.sidecar, to = folder + "/" + kept
        guard FileManager.default.fileExists(atPath: from) else { return nil }
        do { try FileManager.default.copyItem(atPath: from, toPath: to); return nil } catch {
            return "✗ the old \(TeamFormat.sidecar) could not be kept: nothing written (\(error.localizedDescription))"
        }
    }
}
