import Foundation
import LampBoardCore
import LocalAuthentication
import Observation

/// The project pages of the paired machines (mock 8, D311): read over each one's read
/// key (`crew`, `spend`, `goal` on v1), done by its action key (`lampd ask`), the
/// machine's own Caller deciding. What the engine says is turned into Pocket's facts
/// by `Pocket`'s own functions; a verb with no road is drawn off with why.
@MainActor
@Observable
final class MachinePocket: PocketSource {
    @ObservationIgnored var changed: (() -> Void)?
    @ObservationIgnored private weak var store: LightsStore?
    /// Each machine's projects that have a team, by the machine's id.
    private var lists: [String: [GoalAnswer.Project]] = [:]
    @ObservationIgnored private var loop: Task<Void, Never>?
    /// Each run read on a role's page, by the project it is of: lampd reads a run's log
    /// only under its own project («<run> is not a run of <project>»).
    @ObservationIgnored private var runProjects: [String: String] = [:]
    /// How often the projects are asked again.
    static let pace: UInt64 = 30

    init(store: LightsStore) {
        self.store = store
        loop = Task { [weak self] in
            while !Task.isCancelled {
                await self?.refresh()
                // Soon while nothing is known (a machine still connecting), then at its pace.
                let known = self?.hasProjects ?? false
                try? await Task.sleep(nanoseconds: (known ? Self.pace : 3) * 1_000_000_000)
            }
        }
    }

    deinit { loop?.cancel() }

    var now: Date { Date() }

    /// Whether any machine has a project with a team: without one, no way in is drawn.
    var hasProjects: Bool { lists.values.contains { !$0.isEmpty } }

    func refresh() async {
        guard let store else { return }
        var found: [String: [GoalAnswer.Project]] = [:]
        for source in store.sources where store.states[source.id]?.condition == .live {
            if case .goal(let answer)? = await source.teamRead(.goal(GoalAsk(.list))), answer.ok { found[source.id] = answer.projects ?? [] }
        }
        guard found != lists else { return }
        lists = found
        changed?()
    }

    /// A project's machine: the first that has it.
    private func place(_ name: String) -> (source: any LightsSource, project: GoalAnswer.Project)? {
        for (id, projects) in lists.sorted(by: { $0.key < $1.key }) {
            if let project = projects.first(where: { $0.name == name }), let source = store?.source(id: id) { return (source, project) }
        }
        return nil
    }

    var heads: [PocketHead] {
        guard let store else { return [] }
        let rows = store.rendering.rows + (store.rendering.resting?.rows ?? [])
        return lists.sorted { $0.key < $1.key }.flatMap { id, projects in
            projects.compactMap { project -> PocketHead? in
                // Over the project's own row, found by its folder on that machine.
                guard let row = rows.first(where: { $0.sourceId == id && ($0.project == project.folder || ($0.project as NSString).lastPathComponent == project.name) }) else { return nil }
                return PocketHead(name: project.name, row: row.id, percent: project.goal.map(Pocket.goal).flatMap(Pocket.percent))
            }
        }
    }

    private func machine(_ source: any LightsSource) -> Pocket.Machine {
        let state = store?.states[source.id]
        let heard = state?.stateAt ?? Date()
        let reach: Pocket.Machine.Reach
        switch state?.condition {
        case .live?: reach = .here
        case .unreachable?, .keyRefused?, .hostKeyChanged?: reach = .away(at: heard)
        default: reach = .stale(at: heard)
        }
        return Pocket.Machine(id: source.id, name: source.displayName, mark: String(source.displayName.prefix(1)).uppercased(), reach: reach)
    }

    func project(_ name: String) async -> PocketProject? {
        guard let (source, listed) = place(name) else { return nil }
        let machine = machine(source)
        var project = PocketProject(name: name, about: [source.displayName], machines: [machine], goal: listed.goal.map(Pocket.goal),
                                    team: .failed, usage: .failed, routines: .failed)
        if case .goal(let shown)? = await source.teamRead(.goal(GoalAsk(.show, project: name))), shown.ok { project.goal = shown.goal.map(Pocket.goal) }
        if case .crew(let answer)? = await source.teamRead(.crew(CrewAsk(.team, project: name))), answer.ok, let team = answer.team {
            var roles: [Pocket.Role] = []
            for crew in team.roles {
                var page: CrewRolePage?
                if case .crew(let read)? = await source.teamRead(.crew(CrewAsk(.role, project: name, role: crew.slug))) { page = read.role }
                for run in [page?.role.run, crew.run].compactMap({ $0 }) + (page?.runs ?? []) { runProjects[run.run] = name }
                roles.append(Pocket.role(crew, page: page, boss: listed.bosses[crew.slug], machine: machine, now: now))
            }
            project.team = .ready(PocketTeam(roles: roles))
        }
        if case .spend(let answer)? = await source.teamRead(.spend(SpendAsk(.usage, period: "7d", project: name))), answer.ok, let spent = answer.usage {
            project.usage = .ready(Pocket.usage(spent, period: .week, split: [:], accounts: [], gaps: nil))
        }
        return project
    }

    func usage(_ period: Pocket.Period) async -> PocketRead<Pocket.Usage> {
        guard let id = lists.keys.sorted().first, let source = store?.source(id: id) else { return .failed }
        guard case .spend(let answer)? = await source.teamRead(.spend(SpendAsk(.usage, period: period.rawValue))), answer.ok, var spent = answer.usage else { return .failed }
        // lampd groups a usage by what is asked (`by`); its `split` is a row opened by model,
        // whatever `by` says (SpendDesk.split): asked as a split, every grouping was the models.
        var split: [Pocket.Grouping: [CostReport.Row]] = [:]
        for (grouping, by) in [(Pocket.Grouping.role, CostGrouping.role), (.project, .project), (.model, .model)] {
            if case .spend(let rows)? = await source.teamRead(.spend(SpendAsk(.usage, period: period.rawValue, by: by))), let report = rows.usage?.report {
                split[grouping] = report.rows
            }
        }
        // Its tasks come with a usage by item alone.
        if case .spend(let items)? = await source.teamRead(.spend(SpendAsk(.usage, period: period.rawValue, by: .item))), let tasks = items.usage?.tasks {
            spent.tasks = tasks
        }
        var accounts: [SpendAccount] = []
        if case .spend(let read)? = await source.teamRead(.spend(SpendAsk(.accounts))) { accounts = read.accounts ?? [] }
        var gaps: CostQuality?
        if case .spend(let read)? = await source.teamRead(.spend(SpendAsk(.gaps, period: period.rawValue))) { gaps = read.gaps }
        return .ready(Pocket.usage(spent, period: period, split: split, accounts: accounts, gaps: gaps))
    }

    func log(_ run: String, earlier: Bool) async -> PocketLog? {
        guard let project = runProjects[run], let source = place(project)?.source else { return nil }
        let query = RunLogQuery(run: run, limit: earlier ? 400 : 100)
        guard case .crew(let answer)? = await source.teamRead(.crew(CrewAsk(.log, project: project, run: run, log: query))), let page = answer.log else { return nil }
        let clock = Pocket.Clock()
        let lines = page.entries.enumerated().map { place, entry in
            PocketLogLine(id: place, time: clock.format(entry.at, "HH:mm:ss"), kind: entry.kind == .error || entry.kind == .stderr ? .error : entry.kind == .tool ? .tool : .words,
                          text: entry.tool.map { "\($0) \(entry.text)" } ?? entry.text)
        }
        return PocketLog(lines: lines, earlier: page.earlier && !earlier, state: page.state == .live ? "Live." : "As of \(clock.hm(page.asOf)).")
    }

    func instructions(_ role: String, in project: String) async -> PocketFile? {
        guard let source = place(project)?.source,
              case .crew(let answer)? = await source.teamRead(.crew(CrewAsk(.file, project: project, role: role, path: "AGENTS.md"))), answer.ok, let text = answer.text else { return nil }
        return PocketFile(text: text, note: "Changed on the Mac.")
    }

    func runs(_ role: String, in project: String) async -> [PocketEntry]? {
        guard let source = place(project)?.source,
              case .crew(let answer)? = await source.teamRead(.crew(CrewAsk(.role, project: project, role: role))), let page = answer.role else { return nil }
        let clock = Pocket.Clock()
        return page.runs.enumerated().map { place, run in
            PocketEntry(id: place, title: run.title, text: run.endedAt.map { clock.past($0, now: now) } ?? "", tag: run.state.rawValue,
                        tone: run.state == .succeeded ? .good : run.cause != nil ? .warn : .plain)
        }
    }

    func changes(_ role: String, in project: String) async -> [PocketEntry]? {
        guard let source = place(project)?.source,
              case .crew(let answer)? = await source.teamRead(.crew(CrewAsk(.history, project: project, role: role))), let history = answer.history else { return nil }
        let clock = Pocket.Clock()
        return history.map { PocketEntry(id: $0.seq, title: $0.summary, text: "\($0.by), \(clock.past($0.at, now: now))") }
    }

    func history(_ routine: String, in project: String) async -> [PocketEntry]? { nil }

    func act(_ verb: Pocket.Verb, words: String, in project: String) async throws {
        if let why = cannot(verb) { throw PocketRefusal(words: why) }
        guard let source = place(project)?.source else { throw PocketRefusal(words: "\(project) is on no machine this phone reaches") }
        let roles = (await self.project(project))?.team.value?.roles ?? []
        guard let ask = Pocket.ask(verb, project: project, roles: roles) else { throw PocketRefusal(words: "Not on this machine's road") }
        let answer = try await source.teamAct(ask)
        guard answer.ok else { throw PocketRefusal(words: answer.words ?? "\(source.displayName) did not take it") }
        changed?()
    }

    func save(_ goal: Pocket.GoalDraft, revision: Int, in project: String) async throws {
        guard let source = place(project)?.source else { throw PocketRefusal(words: "\(project) is on no machine this phone reaches") }
        let answer = try await source.teamAct(Pocket.ask(goal, project: project, revision: revision))
        guard answer.ok else { throw PocketRefusal(words: answer.words ?? "\(source.displayName) did not take it") }
        changed?()
    }

    func cannot(_ verb: Pocket.Verb) -> String? { Pocket.noRoad(verb) }

    /// The person's face, asked each time (c7). On a simulator the UI tests' own
    /// answer, as the action key's: `LAMPBOARD_TEST_FACE_ID_SECONDS`.
    func face() async -> Bool {
        #if targetEnvironment(simulator)
        let seconds = ProcessInfo.processInfo.environment["LAMPBOARD_TEST_FACE_ID_SECONDS"].flatMap(Double.init) ?? 0.3
        try? await Task.sleep(nanoseconds: UInt64(min(30, max(0, seconds)) * 1e9))
        return ProcessInfo.processInfo.environment["LAMPBOARD_TEST_FACE_REFUSED"] == nil
        #else
        let context = LAContext()
        context.localizedCancelTitle = "Not now"
        var problem: NSError?
        guard context.canEvaluatePolicy(.deviceOwnerAuthentication, error: &problem) else { return false }
        return (try? await context.evaluatePolicy(.deviceOwnerAuthentication, localizedReason: "This is yours alone")) ?? false
        #endif
    }
}
