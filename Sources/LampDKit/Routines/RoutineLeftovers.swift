import Foundation
import LampBoardCore

/// Routines of a project this machine no longer knows, put away when lampd starts (entry 114).
///
/// Forget puts a project's routines away with it (item 106), but a project whose folder went to
/// the Trash before that, and whose team was dropped, left its routines in Routines for ever:
/// «Weekly Content Review» of prova-squadra, paused, with no project to run in and nothing in the
/// app to take it out. A routine is a team's: one whose project has no team here and no folder
/// kept in this machine's list is put away and its project stopped, its runs kept, as Forget would have done.
public enum RoutineLeftovers {

    /// The projects whose routines were put away. Nothing is done when teams.json is not there or
    /// cannot be read: an unreadable list knows no project, and would put every routine away.
    @discardableResult
    public static func putAway(paths: LampDPaths, now: Date) -> [String] {
        guard Store.exists(paths),
              let data = FileManager.default.contents(atPath: paths.teamsFile),
              let teams = try? JSONDecoder().decode([String: TeamsConfig.Team].self, from: data),
              let desk = try? RoutineDesk(paths: paths, now: { now }),
              let all = try? desk.list(project: nil) else { return [] }
        let kept = Set(ProjectsStore(paths: paths).list().map { ProjectName.of($0.path) })
        let lost = all.filter { teams[$0.project] == nil && !kept.contains($0.project) }
        let switches = RegistroSwitches(paths: paths)
        var put: Set<String> = []
        for routine in lost where routine.state != .archived
            && (try? desk.move(routine.id, .archive, by: "lampd: \(routine.project) is no longer a project here")) != nil {
            put.insert(routine.project)
        }
        // Forgotten as Forget leaves a project, no team and stopped: only then is an archived routine out of Routines,
        // one put away by the person before included.
        for project in Set(lost.map(\.project)) where !switches.projectStopped(project) {
            if (try? switches.setStopped(project: project, true)) != nil { put.insert(project) }
        }
        return put.sorted()
    }
}
