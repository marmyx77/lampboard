import Foundation

/// A proposal made a role: the files it writes into its team, and no others (T-H05).
public enum RoleHire {

    public enum Plan: Equatable, Sendable {
        /// The two files, whole: the role's own and the sidecar.
        case files([String: String])
        /// It is there already, as this proposal would make it.
        case there
        case refused([String])
    }

    /// - Parameters:
    ///   - files: the team's, as they are on the disk.
    ///   - folder: the folder's own name.
    public static func plan(_ proposal: RoleProposal, files: [String: String], folder: String) -> Plan {
        let before = TeamFormat.check(files: files, folder: folder)
        guard let team = before.team else { return .refused(before.problems.map(\.description)) }
        let wanted = proposal.teamRole
        if let found = team.role(proposal.role) { return found == wanted ? .there : .refused(["\(proposal.role) is already a role of \(team.slug)"]) }
        let problems = proposal.problems(joining: team)
        guard problems.isEmpty else { return .refused(problems) }
        // The role's name is free in the team and something else sits in its folder.
        let home = "agents/\(proposal.role)/"
        if let odd = files.keys.sorted().first(where: { $0.hasPrefix(home) }) { return .refused(["\(odd) is there already"]) }
        var whole = team
        whole.roles.append(wanted)
        let entry = "agents/\(proposal.role)/AGENTS.md"
        guard let text = TeamWriter.files(whole)[entry] else { return .refused(["\(entry) could not be written"]) }
        // Added to the sidecar as it is, so that nothing a person wrote in it is lost;
        // written anew only when it cannot be added to.
        var said: [String] = []
        for sidecar in [added(wanted, to: files[TeamFormat.sidecar] ?? ""), TeamWriter.sidecar(whole)] {
            guard let sidecar else { continue }
            var after = files
            after[entry] = text
            after[TeamFormat.sidecar] = sidecar
            let check = TeamFormat.check(files: after, folder: folder)
            guard let made = check.team else { said = check.problems.map(\.description); continue }
            guard made.role(proposal.role) == wanted, made.roles.filter({ $0.slug != proposal.role }) == team.roles,
                  made.mode == team.mode, made.director == team.director, made.account == team.account, made.budget == team.budget else { continue }
            return .files([entry: text, TeamFormat.sidecar: sidecar])
        }
        return .refused(said.isEmpty ? ["the team's \(TeamFormat.sidecar) could not be added to"] : said)
    }

    /// The sidecar with the role's settings at the end of its `roles`.
    package static func added(_ role: TeamRole, to sidecar: String) -> String? {
        let one = TeamPackage(slug: "x", name: "x", description: "x", summary: "", manager: role.slug, roles: [role], mode: .flat, director: nil, account: "x")
        let written = TeamWriter.sidecar(one).components(separatedBy: "\n")
        guard let at = written.firstIndex(of: "roles:") else { return sidecar }
        let block = written[(at + 1)...].filter { !$0.isEmpty }
        var lines = sidecar.components(separatedBy: "\n")
        while lines.last?.trimmingCharacters(in: .whitespaces).isEmpty == true { lines.removeLast() }
        if let roles = lines.firstIndex(where: { $0.hasPrefix("roles:") }) {
            guard lines[roles].dropFirst("roles:".count).trimmingCharacters(in: .whitespaces).isEmpty else { return nil }
            var end = roles + 1
            while end < lines.count, lines[end].hasPrefix(" ") || lines[end].trimmingCharacters(in: .whitespaces).isEmpty { end += 1 }
            while end > roles + 1, lines[end - 1].trimmingCharacters(in: .whitespaces).isEmpty { end -= 1 }
            // Its own step in: two spaces, as this program writes it, or nothing is added.
            if let first = lines[(roles + 1)..<end].first(where: { !$0.trimmingCharacters(in: .whitespaces).isEmpty }),
               first.prefix(while: { $0 == " " }).count != 2 { return nil }
            lines.insert(contentsOf: block, at: end)
        } else {
            lines += ["roles:"] + block
        }
        return lines.joined(separator: "\n") + "\n"
    }
}
