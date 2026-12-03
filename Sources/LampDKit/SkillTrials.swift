// Ported from Paperclip (github.com/paperclipai/paperclip),
// server/src/services/company-skills.ts at dadbc495 (`createTestRun`: a hidden task
// with the skill on one version, assigned to an agent that is not paused; the run of
// the same input before it superseded; `cancelTestRun` only while it goes,
// `deleteTestRun` only once over; `completeTestRunForIssue`: its output and cost kept).
// MIT, Copyright (c) 2025 Paperclip AI. Changed: the executor's task with no team, so
// nothing of it reaches a role's conversation or the Registro; the answer is the run's
// own last words. See Ported/PAPERCLIP.md.
// T-S14.
import Foundation
import LampBoardCore

/// «Try it» (T-S14): a skill tried on one of its versions by a role's agent, in a hidden
/// task of its own, and what it came to. Kept beside the shelf, in lampd's own state.
public struct SkillTrials {
    public let paths: LampDPaths
    public var executor: () -> TaskExecutor?
    public var now: () -> Date

    public init(paths: LampDPaths, executor: (() -> TaskExecutor?)? = nil, now: @escaping () -> Date = Date.init) {
        self.paths = paths
        self.executor = executor ?? { TaskExecutor.live(paths: paths, config: LampDConfig.load(paths.configFile).config, environment: ProcessInfo.processInfo.environment) }
        self.now = now
    }

    public struct Refusal: Error, Equatable, CustomStringConvertible {
        public var description: String
        init(_ why: String) { description = why }
    }

    var file: String { SkillStore(paths: paths).directory + "/trials.json" }
    var lockFile: String { SkillStore(paths: paths).directory + "/trials.lock" }
    /// What is kept of each: the newest, a skill at a time.
    static let kept = 20

    // MARK: kept

    func load() -> [SkillTrial] {
        guard let data = FileManager.default.contents(atPath: file) else { return [] }
        let decoder = JSONDecoder()
        decoder.dateDecodingStrategy = .iso8601
        return (try? decoder.decode([SkillTrial].self, from: data)) ?? []
    }

    func change<T>(_ body: (inout [SkillTrial]) throws -> T) throws -> T {
        try LampDPaths.makeDirectory(SkillStore(paths: paths).directory)
        return try FileLock.with(lockFile) {
            var all = load()
            let out = try body(&all)
            let encoder = JSONEncoder()
            encoder.dateEncodingStrategy = .iso8601
            encoder.outputFormatting = [.sortedKeys]
            try encoder.encode(all).write(to: URL(fileURLWithPath: file), options: .atomic)
            return out
        }
    }

    /// A task is a try's only when lampd kept it as one: a task named like one is not.
    public static func trial(_ paths: LampDPaths, task: String) -> SkillTrial? {
        guard task.hasPrefix(SkillTrial.taskId("")) else { return nil }
        return SkillTrials(paths: paths, executor: { nil }).load().first { $0.task == task }
    }

    /// The one skill a try's run is given: the version it is pinned to.
    public static func pinned(_ paths: LampDPaths, task: String) -> RunBundle.Skill? {
        guard let trial = trial(paths, task: task) else { return nil }
        let store = SkillStore(paths: paths)
        guard store.files(trial.hash) != nil else {
            return RunBundle.Skill(name: trial.slug, folder: store.folder(trial.hash), unavailable: "is not what it was on lampd's shelf (version \(trial.version))")
        }
        return RunBundle.Skill(name: trial.slug, folder: store.folder(trial.hash))
    }

    // MARK: asked

    // theirs: server/src/services/company-skills.ts#createTestRun at dadbc495
    public func start(skill ref: String, version: Int?, role: String, input: String, template: String? = SkillTrialTemplate.builtIn) throws -> SkillTrial {
        let input = input.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !input.isEmpty else { throw Refusal("Test input content cannot be empty.") }
        guard input.count <= SkillTrial.inputLimit else { throw Refusal("what to ask is too long") }
        let skill = try SkillCommand.kept(try SkillStore(paths: paths).load(), ref)
        let n = version ?? skill.versions.last?.n ?? 1
        guard let pinned = skill.versions.first(where: { $0.n == n }) else { throw Refusal("\(skill.slug) has no version \(n)") }
        guard SkillStore(paths: paths).files(pinned.hash) != nil else { throw Refusal("\(skill.slug)'s version \(n) has no files on lampd's shelf any more") }
        let (project, slug, team, agent) = try whose(role)
        guard let executor = executor() else { throw Refusal("nothing can start a run on this machine: the executor needs systemd --user") }
        let id = String(UUID().uuidString.lowercased().replacingOccurrences(of: "-", with: "").prefix(10))
        let task = SkillTrial.taskId(id)
        let folder = (team.folder ?? "") + "/.lampboard/skill-trials/" + id
        let rendered = try template.map {
            try SkillTrialTemplate.render($0, ["skillName": skill.name, "skillKey": skill.key, "skillInvocation": skill.slug, "skillVersion": "\(n)",
                                                "runId": id, "issueId": task, "outputDocumentKey": "output"]).trimmingCharacters(in: .whitespacesAndNewlines)
        }
        var trial = SkillTrial(id: id, skill: skill.id, slug: skill.slug, version: n, hash: pinned.hash, role: "\(project)/\(slug)", input: input,
                               template: rendered, task: task, folder: folder, at: now())
        do { try FileManager.default.createDirectory(atPath: folder, withIntermediateDirectories: true) } catch {
            throw Refusal("its folder could not be made in \(project)'s")
        }
        var spec = TeamSpec.make(team, agent: agent, id: task, folder: folder, instructions: trial.instructions, session: nil, wake: nil)
        if slug != team.director { (spec.model, spec.effort, spec.settings) = (nil, nil, nil) }
        // Its role's engine and model, the person's words kept by lampd, as the role's own runs have them at
        // their launch (E-E33, E-N6): the try's task has no team, so it is written on its spec here (red 10).
        spec = RoleModels.placed(RoleEngines.placed(spec, paths: paths, team: (project, slug)), paths: paths, team: (project, slug))
        spec = RoleEffortKept.placed(spec, paths: paths, team: (project, slug))
        // The skill's tries before it: superseded, and stopped if they still go (theirs: an input typed
        // in, not a saved one, is the same input as every other typed in).
        let before = try change { all -> [SkillTrial] in
            let earlier = all.filter { $0.skill == trial.skill && $0.superseded != true }
            for i in all.indices where earlier.contains(where: { $0.id == all[i].id }) { all[i].superseded = true }
            all.insert(trial, at: 0)
            all = Self.trimmed(all)
            return earlier.filter { !$0.state.isOver }
        }
        for old in before { _ = try? cancel(old.id, executor: executor, why: "Superseded by newer run") }
        let outcome = executor.start(spec, origin: .person, now: now())
        switch outcome {
        case .launched: trial.state = .running
        case .queued, .parked: trial.state = .queued
        default:
            trial.state = .failed
            trial.error = outcome.line
            trial.endedAt = now()
        }
        let settled = trial
        try change { all in if let i = all.firstIndex(where: { $0.id == settled.id }), !all[i].state.isOver { all[i] = settled } }
        return refreshed(settled)
    }

    /// The role's agent, as its runs are made; a try needs one its skills reach.
    func whose(_ role: String) throws -> (String, String, TeamsConfig.Team, AgentDescriptor) {
        let parts = role.split(separator: "/", maxSplits: 1).map(String.init)
        guard parts.count == 2 else { throw Refusal("a role is project/role") }
        let (project, slug) = (parts[0], parts[1])
        // The role and its agent as its test reads them (RoleCommand, the one reader of its file).
        let config: ProbeConfig
        switch RoleCommand.config(paths: paths, project: project, role: slug) {
        case .success(let found): config = found.config
        case .failure(let error): throw Refusal("\(error)")
        }
        guard let team = TeamsConfig.load(paths.teamsFile).projects[project] else { throw Refusal("\(project) has no team on this machine") }
        let registry = Agents.builtIn.registry
        guard let agent = config.adapter.flatMap({ registry.find($0) }) ?? registry.find(role: config.agent.agent) else {
            throw Refusal("\(slug)'s agent is not one lampd runs")
        }
        // Claude Code is the agent a skill is given to with no role's run (T-S10).
        guard agent.type == .claude else { throw Refusal("\(slug) runs \(agent.label), and a try's skill reaches Claude Code only: choose a role on Claude Code") }
        // theirs: «Paused agents cannot run skill tests.»
        switch RoleGate(paths: paths).ask(project, slug) {
        case .go: break
        case .held(let holds): throw Refusal("\(slug) may not run now: \(RoleHold.sentence(holds) ?? "it is held")")
        case .no(let why): throw Refusal("\(slug) may not run now: \(why)")
        }
        return (project, slug, team, agent)
    }

    /// The newest of each skill, and nothing of a skill beyond them.
    static func trimmed(_ all: [SkillTrial]) -> [SkillTrial] {
        var count: [String: Int] = [:]
        return all.filter { count[$0.skill, default: 0] += 1; return count[$0.skill]! <= kept || !$0.state.isOver }
    }

    /// A skill's tries, newest first, each as its task stands now.
    public func list(skill ref: String) throws -> [SkillTrial] {
        let skill = try SkillCommand.kept(try SkillStore(paths: paths).load(), ref)
        return load().filter { $0.skill == skill.id }.map(refreshed)
    }

    /// One that goes, as its task says it goes; what is over is what was kept at its end.
    func refreshed(_ trial: SkillTrial) -> SkillTrial {
        guard !trial.state.isOver else { return trial }
        let snapshot = TaskLedger(paths: paths).snapshot()
        guard let record = snapshot.tasks[trial.task] else { return trial }
        var out = trial
        switch record.status {
        case .ready: out.state = snapshot.lastRun(trial.task)?.phase.isLive == true ? .running : .queued
        case .deferred, .suspended: out.state = .queued
        case .done, .failed, .unknown, .dropped:
            // Its end is written by its run (`ended`); a run that never wrote one is said as it is.
            out.state = record.status == .done ? .succeeded : record.status == .dropped ? .cancelled : .failed
            out.error = out.error ?? record.reason
        }
        return out
    }

    // theirs: server/src/services/company-skills.ts#cancelTestRun at dadbc495
    public func cancel(_ id: String) throws -> SkillTrial {
        guard let executor = executor() else { throw Refusal("nothing can stop a run on this machine") }
        return try cancel(id, executor: executor, why: "Cancelled")
    }

    func cancel(_ id: String, executor: TaskExecutor, why: String) throws -> SkillTrial {
        guard let trial = load().first(where: { $0.id == id }) else { throw Refusal("no try \(id)") }
        // theirs: one that is over is said as it is.
        guard !refreshed(trial).state.isOver else { return refreshed(trial) }
        _ = executor.stop(id: trial.task, RunCancellation(source: .operator, expected: true, initiator: .user, by: "the person", reason: why, at: now()), now: now)
        return try change { all in
            guard let i = all.firstIndex(where: { $0.id == id }) else { throw Refusal("no try \(id)") }
            if !all[i].state.isOver { (all[i].state, all[i].error, all[i].endedAt) = (.cancelled, why, now()) }
            return all[i]
        }
    }

    // theirs: server/src/services/company-skills.ts#deleteTestRun at dadbc495
    public func delete(_ id: String) throws {
        try change { all in
            guard let i = all.firstIndex(where: { $0.id == id }) else { throw Refusal("no try \(id)") }
            guard refreshed(all[i]).state.isOver else { throw Refusal("Cancel the run before deleting it.") }
            let gone = all.remove(at: i)
            try? FileManager.default.removeItem(atPath: gone.folder)
        }
    }

    /// The same try again: the same version, input and role (theirs: a re-run pins the viewed run's version).
    public func again(_ id: String) throws -> SkillTrial {
        guard let trial = load().first(where: { $0.id == id }) else { throw Refusal("no try \(id)") }
        return try start(skill: trial.skill, version: trial.version, role: trial.role, input: trial.input)
    }

    // theirs: server/src/services/company-skills.ts#completeTestRunForIssue at dadbc495
    /// Its run ended: what it answered and what it cost, kept once; a try already over stays as it is.
    public func ended(task: String, result: TaskResult, stopped: Bool) {
        _ = try? change { all in
            guard let i = all.firstIndex(where: { $0.task == task }), !all[i].state.isOver else { return }
            all[i].state = stopped ? .cancelled : result.outcome == .pass ? .succeeded : .failed
            all[i].output = String(result.text.prefix(SkillTrial.inputLimit))
            all[i].error = result.outcome == .pass ? nil : result.failure?.detail
            all[i].tokens = result.tokens
            all[i].costUsd = result.costUsd
            all[i].endedAt = now()
        }
    }
}
