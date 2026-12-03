import Foundation
import LampBoardCore

/// A project's first conversation on the Mac's link (mock 7, D308): read by
/// anybody's link, done only for the person (D307), through `InterviewDesk` as
/// `lampd interview` does it. Its first task's run is asked of the executor as the
/// command line asks it.
public struct InterviewLink {
    let paths: LampDPaths
    let asker: RoutineAsker
    let launch: InterviewDesk.Launch
    /// Starts a held first task again, after its account changed (J7); the executor's resume.
    let resume: (String) -> Void
    let now: () -> Date

    public init(paths: LampDPaths, asker: RoutineAsker? = nil, launch: InterviewDesk.Launch? = nil, resume: ((String) -> Void)? = nil, now: @escaping () -> Date = Date.init) {
        self.paths = paths
        self.asker = asker ?? .current(paths: paths)
        self.launch = launch ?? InterviewDesk.launch({ TaskExecutor.live(paths: paths, config: LampDConfig.load(paths.configFile).config, environment: ProcessInfo.processInfo.environment) })
        self.now = now
        self.resume = resume ?? { task in
            _ = TaskExecutor.live(paths: paths, config: LampDConfig.load(paths.configFile).config, environment: ProcessInfo.processInfo.environment)?.resume(id: task, now: now())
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
