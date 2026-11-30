import Foundation
import LampBoardCore

/// A team's roles as they stand: the folder's, with each one's life.
public enum RoleMembers {

    public static func of(_ project: String, paths: LampDPaths, kept: [RoleStanding]) -> [RoleChain.Member] {
        let lives = Dictionary(kept.filter { $0.project == project }.map { ($0.role, $0.status) }, uniquingKeysWith: { first, _ in first })
        guard let team = TeamsConfig.load(paths.teamsFile).projects[project], let folder = team.folder,
              let roles = TeamFolder.check(folder: folder).team?.roles else { return [] }
        // In the folder and not in teams.json, it is nobody's role.
        let known = TeamsConfig.load(paths.teamsFile).projects[project]?.roles
        return roles.filter { known?.contains($0.slug) ?? true }.map { RoleChain.Member(slug: $0.slug, name: $0.name, status: lives[$0.slug] ?? .idle, reportsTo: $0.reportsTo, check: $0.settings.check) }
            // Over, and no longer in the folder: still who a role may answer to in words.
            + lives.filter { life in !roles.contains { $0.slug == life.key } && life.value == .terminated }.keys.sorted()
            .map { RoleChain.Member(slug: $0, status: .terminated) }
    }

    /// The same, read now. A life that cannot be read is an unknown one; a folder that
    /// cannot be read leaves the names teams.json has, with nobody above them.
    public static func live(_ project: String, paths: LampDPaths) -> [RoleChain.Member] {
        let names = TeamsConfig.load(paths.teamsFile).projects[project]?.roles ?? []
        do {
            let kept = Store.exists(paths) ? try EngineRoleStore(Store.open(paths)).all() : []
            let found = of(project, paths: paths, kept: kept)
            guard found.isEmpty else { return found }
            let lives = Dictionary(kept.filter { $0.project == project }.map { ($0.role, $0.status) }, uniquingKeysWith: { first, _ in first })
            return names.map { .init(slug: $0, status: lives[$0] ?? .idle) }
        } catch {
            let found = of(project, paths: paths, kept: [])
            return (found.isEmpty ? names.map { RoleChain.Member(slug: $0) } : found).map { .init(slug: $0.slug, name: $0.name, status: nil, reportsTo: $0.reportsTo) }
        }
    }
}
