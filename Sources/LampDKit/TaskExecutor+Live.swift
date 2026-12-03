import Foundation
import LampBoardCore

extension TaskExecutor {
    /// The executor of this machine: `systemd-run`, this binary, the caps of the
    /// configuration, the account's windows read as `lampd usage` reads them.
    /// Nil without `systemd-run`.
    public static func live(paths: LampDPaths, config: LampDConfig, environment: [String: String]) -> TaskExecutor? {
        guard let tool = SystemdRunLauncher.locate(environment: environment) else { return nil }
        let me = (try? FileManager.default.destinationOfSymbolicLink(atPath: "/proc/self/exe"))
            ?? URL(fileURLWithPath: CommandLine.arguments[0]).standardizedFileURL.path
        var executor = TaskExecutor(paths: paths, launcher: SystemdRunLauncher(tool: tool), selfPath: me, settings: config.caps,
                                    windows: ExecutorWindows.reader(paths: paths, name: config.name), environment: passed(environment))
        if let systemctl = SystemctlControl.locate(environment: environment) { executor.control = SystemctlControl(tool: systemctl) }
        executor.invocation = environment["INVOCATION_ID"].flatMap { $0.isEmpty ? nil : $0 }
        executor.history = { session in RegistroCollect(paths: paths).handoff(session: session).flatMap { SessionHandoff.hasHistory($0) ? $0 : nil } }
        executor.agents = AgentFolders.load(paths)
        executor.origins = config.agentOrigins
        executor.circuit()
        return executor
    }

    /// What a run waits for when it was written by a process that is not the service.
    public static let handedOver = "lampd's service starts it"

    /// The executor of a process that is not lampd's service (the Mac's link, a command line):
    /// it writes runs and their receipts with every gate of a start, and starts no unit; the
    /// service's look does (`InterviewRound`, `dispatchDue`). Needs no systemd of its own.
    public static func handingOver(paths: LampDPaths, config: LampDConfig, environment: [String: String]) -> TaskExecutor {
        var executor = TaskExecutor(paths: paths, launcher: NoLauncher(), selfPath: "", settings: config.caps,
                                    windows: ExecutorWindows.reader(paths: paths, name: config.name), environment: passed(environment))
        executor.dispatches = false
        executor.agents = AgentFolders.load(paths)
        executor.origins = config.agentOrigins
        executor.circuit()
        return executor
    }

    /// What the other lanes say of a role and of a run, asked by the engine.
    public mutating func circuit() {
        let paths = self.paths
        spawned = { RunIdentity($0)?.verdict() }
        // A role's skills, from lampd's shelf (E-E10): what it was given, each on its version.
        // E-E7: a role of teams.json has the skills its AGENTS.md names that its team's folder ships;
        // what lampd's shelf gave it, on its version, goes first, and a name it gives is not taken twice.
        skills = { record in
            // A try of a skill (T-S14) is given that skill on its version, and nothing else.
            if let pinned = SkillTrials.pinned(paths, task: record.id) { return [pinned] }
            // A director starts with a director's skills, once (T-S11); the person may take them away.
            if let team = record.team, TeamsConfig.load(paths.teamsFile).projects[team.project]?.director == team.role {
                _ = try? SkillStore(paths: paths).update { $0.startDirector("\(team.project)/\(team.role)") }
            }
            // T-O04: a first task's run has the skill its brief tells it to follow.
            let given = SkillStore(paths: paths).runSkills(record) + [InterviewDesk.skill(paths: paths, task: record.spec.id)].compactMap { $0 }
            let names = Set(given.map(\.name))
            return given + Self.teamSkills(paths, record).filter { !names.contains($0.name) }
        }
        // STOP is asked by itself, and a run waits for it; the rest is the role's life.
        roleGate = { project, role in
            switch RoleGate(paths: paths).ask(project, role) {
            case .go: return nil
            case .held(let holds):
                let own = holds.filter { $0 != .stop && $0 != .projectStop }
                return own.isEmpty ? nil : RoleHold.sentence(own)
            case .no(let why): return why
            }
        }
        preamble = { record in
            guard let team = record.team, let text = RoleFiles(folder: record.spec.folder, role: team.role)?.preamble() else { return nil }
            // Whole or not at all: what is cut says something else.
            return SystemPrompt.problem(text) == nil ? text
                : "Before anything else, read agents/\(team.role)/\(RoleBundle.entry) in \(record.spec.folder): it says who you are. It is too long to be given to you here."
        }
        goal = { GoalStore(paths: paths).goal($0)?.line }
        itemGoal = { GoalStore(paths: paths).taskGoal($0) }
        RecoveryDesk.allowance = Self.recoveryAllowance(brakes: brakes)
        // A plan a run writes first is asked about when the run begins and when it ends (A-I43).
        let review = PlanReview(paths: paths, planFile: { $0.planFile })
        plan = RunPlan(began: { try review.began($0, run: $1, spec: $2) },
                       ended: { end, spec in _ = try review.ended(end.execution, run: end.run, spec: spec, project: end.project, role: end.role, session: end.session, now: end.at) })
        history = { session in RegistroCollect(paths: paths).handoff(session: session).flatMap { SessionHandoff.hasHistory($0) ? $0 : nil } }
    }

    /// What the executor sets on a run's unit, of the environment it runs in.
    static func passed(_ environment: [String: String]) -> [String: String] {
        ["HOME", "PATH", "LANG", AppConfig.homeOverrideVariable, ClaudeEngine.machineVariable].reduce(into: [:]) { out, key in
            if let value = environment[key], !value.isEmpty { out[key] = value }
        }
    }

    /// The skills of a role's run (E-E7, lane roles' reading): the names in its AGENTS.md header that
    /// are skills of its team's own folder (`skills/<name>/SKILL.md`), for a role of teams.json only.
    static func teamSkills(_ paths: LampDPaths, _ record: TaskRecord) -> [RunBundle.Skill] {
        guard let team = record.team, let entry = TeamsConfig.load(paths.teamsFile).projects[team.project], let folder = entry.folder,
              entry.director == team.role || (entry.roles ?? []).contains(team.role),
              let package = TeamFolder.check(folder: folder).team, let role = package.role(team.role) else { return [] }
        // One LampBoard carries is given from its text (T-S02); one that is neither is given nothing, and said.
        let store = SkillStore(paths: paths)
        return role.skills.map { name in
            if package.localSkills.contains(name) { return RunBundle.Skill(name: name, folder: folder + "/skills/" + name) }
            return store.carried(name) ?? RunBundle.Skill(name: name, folder: folder + "/skills/.not-shipped/" + name)
        }
    }
}
