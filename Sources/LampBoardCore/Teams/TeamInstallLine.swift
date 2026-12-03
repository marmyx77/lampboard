import Foundation

/// A ready-made team put into a project of a machine by that machine's own
/// `lampd team preview|install`, over the ssh the Hub already opens: what is
/// asked, and what came back. The plan is the engine's (`TeamInstallPlan`).
public struct TeamInstallLine: Sendable, Equatable {

    /// When a role of the same name is there already: the engine's choice, one for all.
    public enum Same: String, Sendable, CaseIterable { case rename, skip }

    public var team: String
    public var folder: String
    /// The roles that join; nil, all of them.
    public var roles: Set<String>?
    public var same: Same
    public var paused: Bool
    /// The account the team runs on, by its name on the machine (J3); nil, the team's own.
    public var account: String?

    public init(team: String, folder: String, roles: Set<String>? = nil, same: Same = .rename, paused: Bool = true, account: String? = nil) {
        self.team = team; self.folder = folder; self.roles = roles; self.same = same; self.paused = paused; self.account = account
    }

    /// Why it cannot be asked, or nil: nothing in it may read as an option.
    public var problem: String? {
        if !TeamAction.isName(team) { return "not a ready-made team's name" }
        if !folder.hasPrefix("/") || folder.split(separator: "/").contains("..") { return "a project is an absolute folder" }
        if roles?.isEmpty == true { return "no role is ticked" }
        if (roles ?? []).contains(where: { !TeamAction.isName($0) }) { return "not a role's name" }
        if let account, !TeamAction.isName(account) { return "not an account's name" }
        return nil
    }

    /// The words after `lampd`.
    public func words(install: Bool) -> [String] {
        var out = ["team", install ? "install" : "preview", team, "--folder", folder, "--conflict", same.rawValue]
        for role in (roles ?? []).sorted() { out += ["--role", role] }
        if let account { out += ["--account", account] }
        if paused { out.append("--paused") }
        out.append(install ? "--apply" : "--json")
        return out
    }

    public static let lampd = "$HOME/.local/bin/lampd"

    /// The script for the machine: its exit is said on the last line, whatever ssh does.
    public func script(install: Bool, lampd: String = Self.lampd) -> String {
        let line = words(install: install).map(NewSession.shellQuoted).joined(separator: " ")
        return "L=\"\(lampd)\"; [ -x \"$L\" ] || { echo 'lampd is not on this machine'; echo 'exit 127'; exit 0; }; \"$L\" \(line) 2>&1; echo \"exit $?\""
    }

    /// What came back: the text, and whether it was done.
    public static func read(_ out: String?) -> (text: String, done: Bool) {
        guard let out else { return ("The machine did not answer. Nothing was written.", false) }
        var lines = out.split(separator: "\n", omittingEmptySubsequences: false).map(String.init)
        while lines.last?.isEmpty == true { lines.removeLast() }
        guard let last = lines.last, last.hasPrefix("exit ") else { return ("The machine's answer ended half way. Look at the project before trying again.", false) }
        lines.removeLast()
        return (lines.joined(separator: "\n"), last == "exit 0")
    }

    /// The plan, when the preview gave one; a refusal is its words.
    public static func plan(_ out: String?) -> (plan: TeamInstallPlan.Payload?, why: String?) {
        let said = read(out)
        if let data = said.text.data(using: .utf8), let plan = try? JSONDecoder().decode(TeamInstallPlan.Payload.self, from: data) { return (plan, plan.errors.first) }
        return (nil, said.text.isEmpty ? "No plan came back." : said.text)
    }

    /// A step as the page says it.
    public static func said(_ s: TeamInstallPlan.Step) -> String {
        switch s.action {
        case .create: return "Joins, tested before it starts"
        case .rename: return "There is one already: joins as \(s.becomes)"
        case .skip: return "There is one already: yours stays"
        case .reuse: return "There is one already: yours is used"
        case .replace: return "Replaces yours"
        }
    }
}
