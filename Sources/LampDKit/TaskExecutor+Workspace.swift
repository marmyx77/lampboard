import Foundation
import LampBoardCore

/// A role's run with its project's setup around it (E-K7, D411) and its home (E-K6): what is made
/// ready before the agent, and undone after.
extension TaskExecutor {

    /// What a run is given by its project's setup, or why it is not started.
    struct Surroundings {
        var workspace: WorkspaceRun?
        var home: (home: AgentHome, held: AgentHome.Held)?
        var environment: [String: String] = [:]
        var words: [String] = []
        var barred: (why: String, cause: String)?
    }

    /// Off unless the person let the project's setup. A setup changed since is not run, and neither is
    /// the run; one that fails keeps the run from starting. Every command runs as the run would: the
    /// same wrappers, its grant, lampd's secrets out of sight (`wrap`).
    func surroundings(_ record: TaskRecord, spec: TaskSpec, run n: Int, home: String, bundle: RunBundle, now: @escaping () -> Date) -> Surroundings {
        guard let team = record.team else { return Surroundings() }
        let id = Engine.Run.id(record.id, n)
        switch WorkspaceSetups(paths: paths).check(project: team.project, folder: spec.folder) {
        case .off: return Surroundings()
        case .changed(let why):
            WorkspaceLog(paths: paths).fault(project: team.project, run: id, .changed, why, now: now())
            return Surroundings(barred: (why + ": the run was not started; lampd workspace allow --project \(team.project) lets it as it is now", WorkspaceRun.changedCause))
        case .run(let setup):
            var out = Surroundings()
            if setup.agentHome, let home = AgentHome(paths: paths, project: team.project, role: team.role) {
                // Its claim is made: it attaches, and waits in its own process for its home (E-T17).
                guard let held = try? AgentHomeBusy.prepare({ () throws -> AgentHome.Held in
                    guard let held = home.take() else { throw AgentHomeBusy.Busy() }
                    return held
                }, wait: AgentHomeBusy.reattachWait, now: now) else {
                    return Surroundings(barred: ("\(AgentHomeBusy.Deferral().description): \(team.role)'s home stayed busy for \(Int(AgentHomeBusy.reattachWait)) s", AgentHomeBusy.code))
                }
                do {
                    let said = try home.prepare(run: id, folder: spec.folder, now: now())
                    out.home = (home, held)
                    out.environment[AgentHome.variable] = home.root
                    out.words = said.map { "Before this run: \($0)." } + [home.words]
                } catch {
                    held.release()
                    return Surroundings(barred: ("\(team.role)'s home could not be made ready: \(error)", WorkspaceRun.failedCause))
                }
            }
            let wrap: (TaskInvocation) throws -> TaskInvocation = { [self] invocation in
                let capture = CapturedProcess()
                let (process, scratch) = told(capture, record: record, run: n, home: home, bundle: bundle, now: now())
                defer { scratch?.clean(root: scratchRoot) }
                _ = try process.run(invocation, deadline: 0) { _ in false }
                guard let seen = capture.seen else { throw WorkspaceSetup.Refusal("the run's wrappers gave nothing to start") }
                return seen
            }
            let workspace = WorkspaceRun(paths: paths, project: team.project, role: team.role, run: id, folder: spec.folder, setup: setup, wrap: wrap)
            switch workspace.begin(now: now) {
            case .failed(_, let why):
                out.home?.held.release()
                return Surroundings(barred: (why, WorkspaceRun.failedCause))
            case .ready(let environment, let words):
                out.workspace = workspace
                out.environment.merge(environment) { $1 }
                out.words += words.map { [$0] } ?? []
                return out
            }
        }
    }
}

extension TaskExecutor {

    /// A role's home, when its project's setup, let by the person, gives it one (E-K6).
    func homeOf(_ team: TaskRecord.TeamRef) -> AgentHome? {
        guard WorkspaceSetups(paths: paths).allowed(team.project)?.setup.agentHome == true else { return nil }
        return AgentHome(paths: paths, project: team.project, role: team.role)
    }

    /// Everything a run's surroundings left, undone: its services and ports (proven), its home's copy
    /// saved back, its lock let go. - Returns: what is red, a line each, and what is said.
    func undo(_ surround: Surroundings, folder: String, now: @escaping () -> Date) -> (red: [String], said: [String]) {
        var red = surround.workspace?.end(now: now) ?? [], said: [String] = []
        if let (home, held) = surround.home {
            let collected = home.collect(folder: folder, now: now())
            held.release()
            if collected.isRed { red.append(collected.words) } else { said.append(collected.words) }
            if collected.isRed, let w = surround.workspace { w.log.fault(project: w.project, run: w.run, .changed, collected.words, now: now()) }
        }
        return (red, said)
    }
}

/// What the run's wrappers make of an invocation, kept and not started: a command of the setup is
/// started by `WorkspaceProcess` as they left it.
final class CapturedProcess: TaskProcess, @unchecked Sendable {
    private(set) var seen: TaskInvocation?

    func run(_ invocation: TaskInvocation, deadline: TimeInterval, line: @escaping (String) -> Bool) throws -> TaskProcessOutput {
        seen = invocation
        return TaskProcessOutput(status: 0, stdout: "", stderr: "")
    }
}

/// The agent's process given its setup's variables (where its services are) and its home.
struct SurroundedProcess: TaskProcess {
    let inner: TaskProcess
    let variables: [String: String]

    func run(_ invocation: TaskInvocation, deadline: TimeInterval, line: @escaping (String) -> Bool) throws -> TaskProcessOutput {
        var told = invocation
        for (key, value) in variables { told.environment[key] = value }
        return try inner.run(told, deadline: deadline, line: line)
    }
}
