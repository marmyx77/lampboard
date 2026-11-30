import Foundation
import LampBoardCore

/// A card of `lampd`'s own, its step run from the Mac or the phone (D346): the three verbs the step
/// names, by the same functions as the command line, and never the step's words as a shell line.
extension ItemDesk {

    /// What runs a task again; nil where there is no systemd here. Injected by the tests.
    public typealias Executor = () -> TaskExecutor?

    static func live(_ paths: LampDPaths) -> Executor {
        { TaskExecutor.live(paths: paths, config: LampDConfig.load(paths.configFile).config, environment: ProcessInfo.processInfo.environment) }
    }

    /// Nil when it was done; else why not, said back.
    func step(_ action: RegistroAction, now: Date, executor: Executor? = nil, roleTest: ((String, String) -> TeamCommand.Output)? = nil) -> ItemRefusal? {
        func no(_ code: ItemRefusal.Code, _ why: String) -> ItemRefusal { ItemRefusal(item: action.item, why: why, code: code) }
        if let why = PersonOnly.refusal(caller(), to: "run a card's step") { return no(.invalid, why) }
        guard let entry = RegistroStore(paths: paths).state()[action.item] else { return no(.notFound, "no such item") }
        guard entry.isOpen else { return no(.closed, "\(action.item) is closed already") }
        guard let step = CardStep.of(entry.item) else { return no(.invalid, "\(action.item) has no step lampd runs") }
        switch step {
        case .retry(let task), .resume(let task):
            guard let runner = (executor ?? Self.live(paths))() else { return no(.invalid, "no systemd-run on this machine: nothing can start a run here") }
            if case .retry = step {
                let done = runner.retry(TaskExecutor.RetryRequest(execution: task), now: now)
                return done.exitCode == 0 ? nil : no(.invalid, done.line)
            }
            let done = runner.resume(id: task, now: now, byPerson: true)
            return done.exitCode == 0 ? nil : no(.invalid, done.line)
        case .roleTest(let project, let role):
            let said = (roleTest ?? { RoleCommand.test(paths: paths, project: $0, role: $1, hello: true, json: false, environment: ProcessInfo.processInfo.environment) })(project, role)
            return said.code == 0 ? nil : no(.invalid, said.text.split(separator: "\n").first.map(String.init) ?? "the test did not pass")
        }
    }
}
