import Foundation
import LampBoardCore

/// Where each blocked item of an Org chart team stands on its role's reporting line (T-C15):
/// the team's roles and who they answer to, from its folder, and whether each can work now,
/// from the store. Read once for a round, a wake or an Inbox.
public final class Escalations: @unchecked Sendable {

    let paths: LampDPaths
    let teams: TeamsConfig
    private var members: [String: [RoleChain.Member]] = [:]
    private let lock = NSLock()

    public init(paths: LampDPaths, teams: TeamsConfig? = nil) {
        self.paths = paths
        self.teams = teams ?? TeamsConfig.load(paths.teamsFile)
    }

    /// An Org chart team's roles as they stand: who each answers to, and whether it can work.
    /// The director answers to nobody: it is the team's root.
    func members(_ project: String) -> [RoleChain.Member]? {
        // A manager takes what is passed up only when lampd runs the team's roles (D404); else the director
        // alone, as Q8 has it.
        guard let team = teams.projects[project], team.mode == .org, TeamWaker.runsRoles(paths, project: project) else { return nil }
        lock.lock(); defer { lock.unlock() }
        if let known = members[project] { return known }
        // Who answers to whom, and each one's life, as the roles' own door reads them (RoleMembers).
        var out = RoleMembers.live(project, paths: paths).map { member -> RoleChain.Member in
            var member = member
            if member.slug == team.director { member.reportsTo = nil }
            return member
        }
        if let director = team.director, !out.contains(where: { $0.slug == director }) { out.append(RoleChain.Member(slug: director)) }
        members[project] = out
        return out
    }

    /// Where a role's blocked item is now: nil when it is not one passed up (no Org chart, no
    /// role, closed, or a manager already said its word).
    public func place(_ entry: RegistroState.Entry, now: Date) -> EscalationLine.Place? {
        guard entry.isOpen, entry.item.kind == .blocked, entry.directorNote == nil, let role = entry.item.owner.role,
              let team = teams.projects[entry.item.owner.project], let members = members(entry.item.owner.project) else { return nil }
        let ladder = EscalationLine.ladder(from: role, among: members, director: team.director)
        // No manager between the role and the director: the director alone is the filter, as Q8 has it.
        guard ladder.contains(where: { $0 != team.director }) else { return nil }
        return EscalationLine.place(ladder, openedAt: entry.openedAt, now: now)
    }

    /// Whether the item is this role's to answer now. A director keeps what no line reaches.
    public func isFor(_ role: String, _ entry: RegistroState.Entry, now: Date) -> Bool {
        guard let place = place(entry, now: now) else {
            return teams.projects[entry.item.owner.project]?.director == role
        }
        return place.role == role
    }
}
