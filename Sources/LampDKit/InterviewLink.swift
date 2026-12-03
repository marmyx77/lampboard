import Foundation
import LampBoardCore

/// A project's first conversation on the Mac's link (mock 7, D308): read by
/// anybody's link, done only for the person (D307), through `InterviewDesk` as
/// `lampd interview` does it. Its first task's runs are written here and started by
/// lampd's service (J2): the link is an ssh command, often with no XDG_RUNTIME_DIR, and
/// a unit asked from it may never start.
public struct InterviewLink {
    let paths: LampDPaths
    let asker: RoutineAsker
    let launch: InterviewDesk.Launch
    /// Starts a held first task again, after its account changed (J7); the executor's resume.
    let resume: (String) -> Void
    /// «Try again» on a run that failed (J2): lampd's retry of it; nil, or why not.
    let again: (String) -> String?
    let now: () -> Date

    public init(paths: LampDPaths, asker: RoutineAsker? = nil, launch: InterviewDesk.Launch? = nil, resume: ((String) -> Void)? = nil,
                again: ((String) -> String?)? = nil, environment: [String: String] = ProcessInfo.processInfo.environment, now: @escaping () -> Date = Date.init) {
        self.paths = paths
        self.asker = asker ?? .current(paths: paths)
        let executor = { TaskExecutor.handingOver(paths: paths, config: LampDConfig.load(paths.configFile).config, environment: environment) }
        self.launch = launch ?? InterviewDesk.launch({ executor() }, now: now)
        self.now = now
        self.resume = resume ?? { task in _ = executor().resume(id: task, now: now()) }
        self.again = again ?? { task in Self.again(executor(), task, now: now()) }
    }

    /// lampd's retry of the first task's last run, as `lampd task retry` asks it; a task with no
    /// run yet is started again as it was.
    static func again(_ executor: TaskExecutor, _ task: String, now: Date) -> String? {
        let runs = ((try? Store.open(executor.paths).read { try $0.all(Engine.Run.self, where: "execution = ?", [.text(task)], order: "n") }) ?? nil) ?? []
        if runs.isEmpty {
            if case .refused(let why) = executor.resume(id: task, now: now), why != TaskExecutor.handedOver { return why }
            return nil
        }
        switch executor.retry(.init(execution: task), now: now) {
        case .refused(let why): return why
        case .started, .already: return nil
        }
    }

    public func act(_ ask: InterviewAsk) -> InterviewAnswer {
        var out = InterviewAnswer(ask: ask.ask)
        if let problem = ask.problem { out.why = problem; return out }
        if ask.action != nil, asker != .person { out.why = "only the person does this from the Mac"; return out }
        do {
            let desk = try InterviewDesk(paths: paths, now: now)
            if let action = ask.action {
                if action.verb == .account, let task = action.task {
                    // On its new account, what its old one's quota held goes on now (J7).
                    try desk.account(task, name: action.words ?? "", asker: asker).forEach(resume)
                    out.wire = try desk.wire(task)
                } else if action.verb == .retry, let task = action.task {
                    try desk.mayTryAgain(task, asker: asker)
                    if let why = again(task) { out.why = why }
                    out.wire = try desk.wire(task)
                } else {
                    out.wire = try desk.apply(action, asker: asker, launch: launch)
                }
            } else if let task = ask.task {
                out.wire = try desk.wire(task)
            }
        } catch {
            out.why = "\(error)"
        }
        return out
    }
}
