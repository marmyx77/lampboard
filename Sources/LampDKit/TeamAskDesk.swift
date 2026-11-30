import Foundation
import LampBoardCore

/// A team page's ask from a phone (mock 8, D311), answered by the machine's own desks:
/// `CrewDesk` for roles and runs, `SpendDesk` for caps and usage, the goal's store for
/// a goal. One road for v1's reads and for `lampd ask`'s acts; who asks is `Caller`'s.
public struct TeamAskDesk {
    public let paths: LampDPaths
    let caller: Caller?
    let now: () -> Date

    /// - Parameter caller: nil reads it from this process, as `lampd` does.
    public init(paths: LampDPaths, caller: Caller? = nil, now: @escaping () -> Date = Date.init) {
        self.paths = paths
        self.caller = caller
        self.now = now
    }

    public func answer(_ ask: TeamAsk) -> TeamAnswer {
        switch ask {
        case .crew(let ask): return .crew(CrewDesk(paths: paths, caller: caller, now: now).answer(ask))
        case .spend(let ask): return .spend(SpendDesk(paths: paths, caller: caller, now: now).answer(ask))
        case .goal(let ask): return .goal(goal(ask))
        }
    }

    func goal(_ ask: GoalAsk) -> GoalAnswer {
        if let problem = ask.problem { return GoalAnswer(id: ask.id, ok: false, words: problem) }
        let store = GoalStore(paths: paths)
        switch ask.verb {
        case .list:
            guard let goals = store.load() else { return GoalAnswer(id: ask.id, ok: false, words: "goals.json cannot be read") }
            let projects = TeamsConfig.load(paths.teamsFile).projects.sorted { $0.key < $1.key }.map { name, team -> GoalAnswer.Project in
                let roles = team.folder.flatMap { TeamFolder.check(folder: $0).team?.roles } ?? []
                return GoalAnswer.Project(name: name, folder: team.folder, roles: roles.map(\.slug),
                                          bosses: Dictionary(uniqueKeysWithValues: roles.compactMap { role in role.reportsTo.map { (role.slug, $0) } }),
                                          goal: goals[name])
            }
            return GoalAnswer(id: ask.id, ok: true, projects: projects)
        case .show:
            guard let goals = store.load() else { return GoalAnswer(id: ask.id, ok: false, words: "goals.json cannot be read") }
            return GoalAnswer(id: ask.id, ok: true, goal: ask.project.flatMap { goals[$0] })
        case .set:
            guard let project = ask.project, let edit = ask.change else { return GoalAnswer(id: ask.id, ok: false, words: "set says what changes") }
            // The command's own rule: the goal is the person's, an agent says only where it stands.
            let said = GoalCommand.set(paths: paths, project: project, edit: edit, caller: caller ?? .current(), now: now())
            return GoalAnswer(id: ask.id, ok: said.code == 0, words: said.text, goal: store.goal(project))
        }
    }

    /// `lampd ask`: one ask as JSON on standard input, its answer as JSON on standard output.
    public static func run(input: Data, paths: LampDPaths, environment: [String: String]) -> (text: String, code: Int32) {
        guard let ask = TeamWire.read(TeamAsk.self, input) else { return ("not an ask: one JSON object, crew, spend or goal", 2) }
        let answer = TeamAskDesk(paths: paths, caller: .current(environment: environment)).answer(ask)
        guard let data = TeamWire.data(answer) else { return ("the answer cannot be written", 1) }
        return (String(decoding: data, as: UTF8.self), answer.ok ? 0 : 1)
    }
}
