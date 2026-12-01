import Foundation
import LampBoardCore

/// The teams on the Registro's round (§9, §13 step 8), when the executor is on
/// and only for the projects the configuration names in `teams`:
///
/// - each Org chart director is offered a wake when its digest changed of
///   class; `WakeBrake` decides (`team wake`), and a wake it lets go is started
///   as a task with the digest as its instructions (`task start`); the task's
///   end says `team done`;
/// - a director's session is rotated between wakes, from the handoff note,
///   when `SessionRotation` says so (Claude Code only: it reads the transcript);
/// - the assigned-work invariant runs against the live runs the executor
///   knows: a project's absences are one problem, closed by a passing probe.
///
/// A director whose last start or run was cut short is not woken again by
/// itself: the person resumes it, or «Director not responding» tells them.
public struct TeamWaker {

    public let paths: LampDPaths
    public var executor: TaskExecutor

    public init(paths: LampDPaths, executor: TaskExecutor) {
        self.paths = paths
        self.executor = executor
    }

    /// The live waker, or nil when this machine has no `systemd-run`.
    public static func live(paths: LampDPaths, config: LampDConfig,
                            environment: [String: String] = ProcessInfo.processInfo.environment) -> TeamWaker? {
        // A store that cannot be opened wakes nobody: a wake would be lost in it.
        guard EngineHealth.refusal(paths) == nil, let executor = TaskExecutor.live(paths: paths, config: config, environment: environment) else { return nil }
        return TeamWaker(paths: paths, executor: executor)
    }

    public enum Wake: Equatable, Sendable {
        /// Nothing asked: no new digest, nothing waiting, or a director that cannot be run.
        case none(String)
        /// The brake said skip or hold.
        case verdict(String)
        case started(TaskExecutor.Outcome)
    }

    /// One round for the teams; the Registro's events it makes (the absences).
    public func round(now: Date, enabled: Set<String>, teams: TeamsConfig, stopped: Bool,
                      projectStopped: (String) -> Bool = { _ in false }) -> (wakes: [String: Wake], events: [RegistroEvent]) {
        let wakes = start(now: now, enabled: enabled, teams: teams, stopped: stopped, projectStopped: projectStopped)
        var events: [RegistroEvent] = []
        for (project, team) in teams.projects.sorted(by: { $0.key < $1.key }) where enabled.contains(project) {
            // A project stopped alone wakes nobody; the others go on.
            events += absences(project: project, team: team, now: now, stopped: stopped || projectStopped(project))
        }
        return (wakes, events)
    }

    /// What is due of the engine's, now: the runs a killed process left, the answers
    /// for a task at rest, what was queued and never started, the directors' wakes.
    @discardableResult
    public func start(now: Date, enabled: Set<String>, teams: TeamsConfig, stopped: Bool,
                      projectStopped: (String) -> Bool = { _ in false }) -> [String: Wake] {
        guard !executor.draining() else { return [:] }
        executor.endBroken(now: now)
        executor.proposersTold(now: now)
        executor.reap(now: now)
        _ = try? WakeDesk(paths: paths).takeOver(now: now)
        // The deferred tasks whose answers are all in, before any new wake.
        if !stopped { executor.resumeAnswered(now: now, enabled: enabled, projectStopped: projectStopped) }
        // What was queued and never asked of systemd: the process that had it is gone.
        executor.dispatchDue(now: now, enabled: enabled)
        var wakes: [String: Wake] = [:]
        for (project, team) in teams.projects.sorted(by: { $0.key < $1.key }) where enabled.contains(project) {
            if team.mode == .org, let director = team.director { wakes[project] = wake(project: project, team: team, director: director, now: now) }
        }
        wakes.merge(roles(now: now, enabled: enabled, teams: teams, stopped: stopped, projectStopped: projectStopped)) { director, _ in director }
        executor.recover(now: now, enabled: enabled, teams: teams, stopped: stopped)
        executor.watch(now: now, enabled: enabled, stopped: stopped, projectStopped: projectStopped)
        return wakes
    }
}
