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
    let now: () -> Date

    public init(paths: LampDPaths, asker: RoutineAsker? = nil, launch: InterviewDesk.Launch? = nil, now: @escaping () -> Date = Date.init) {
        self.paths = paths
        self.asker = asker ?? .current(paths: paths)
        self.launch = launch ?? { spec, team in
            let config = LampDConfig.load(paths.configFile).config
            return TaskExecutor.live(paths: paths, config: config, environment: ProcessInfo.processInfo.environment)?.start(spec, origin: .person, team: team, now: Date()).line
                ?? InterviewCommand.waits(spec, team)
        }
        self.now = now
    }

    public func act(_ ask: InterviewAsk) -> InterviewAnswer {
        var out = InterviewAnswer(ask: ask.ask)
        if let problem = ask.problem { out.why = problem; return out }
        if ask.action != nil, asker != .person { out.why = "only the person does this from the Mac"; return out }
        do {
            let desk = try InterviewDesk(paths: paths, now: now)
            if let action = ask.action {
                out.wire = try desk.apply(action, asker: asker, launch: launch)
            } else if let task = ask.task {
                out.wire = try desk.wire(task)
            }
        } catch {
            out.why = "\(error)"
        }
        return out
    }
}
