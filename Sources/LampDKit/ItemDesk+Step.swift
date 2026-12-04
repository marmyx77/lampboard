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
        // S1: lampd's name and road are words anybody writes; its seal is not (D346).
        guard CardProof(paths: paths).holds(entry.item) else { return no(.invalid, "\(action.item)'s step carries no proof that lampd wrote it") }
        let owner = entry.item.owner
        switch step {
        case .retry(let task), .resume(let task):
            guard let runner = (executor ?? Self.live(paths))() else { return no(.invalid, "no systemd-run on this machine: nothing can start a run here") }
            // The card's own work, and no other project's or role's (S1).
            guard let record = (try? Store.open(runner.paths).read { try $0.record(task) }) ?? nil else { return no(.notFound, "no task \(task)") }
            guard TaskExecutor.project(record) == owner.project else { return no(.invalid, "\(task) is not a task of \(owner.project)") }
            if let role = owner.role, record.team?.role != role { return no(.invalid, "\(task) is not a task of \(role) of \(owner.project)") }
            if case .retry = step {
                let done = runner.retry(TaskExecutor.RetryRequest(execution: task), now: now)
                return done.exitCode == 0 ? nil : no(.invalid, done.line)
            }
            let done = runner.resume(id: task, now: now, byPerson: true)
            return done.exitCode == 0 ? nil : no(.invalid, done.line)
        case .approve(let id):
            // The person's yes to that call alone, of this card's project and role (A-I30).
            guard let row = try? AskFirstDesk(paths: paths).row(id), row.item == entry.item.id, row.project == owner.project, row.role == owner.role else {
                return no(.invalid, "\(action.item) is not the card of that action")
            }
            do { _ = try AskFirstDesk(paths: paths).approve(row.id, by: "you"); return nil } catch { return no(.invalid, "\(error)") }
        case .roleClear(let project, let role):
            guard project == owner.project, role == owner.role else {
                return no(.invalid, "\(project)/\(role) is not this card's role: \(owner.role ?? "none") of \(owner.project)")
            }
            // The person's word, as `lampd role clear`; the card goes with the error (A-A21).
            let said = RoleClear.run(paths: paths, project: project, role: role, caller: caller(), now: now, executor: executor)
            return said.code == 0 ? nil : no(.invalid, said.text.split(separator: "\n").first.map(String.init) ?? "the error was not cleared")
        case .roleTest(let project, let role):
            guard project == owner.project, role == owner.role else {
                return no(.invalid, "\(project)/\(role) is not this card's role: \(owner.role ?? "none") of \(owner.project)")
            }
            // S2: a hello no cap counts is not spent from a card, however many press it.
            guard step.runs else { return no(.invalid, CardStep.helloWaits) }
            let said = (roleTest ?? { RoleCommand.test(paths: paths, project: $0, role: $1, hello: true, json: false, environment: ProcessInfo.processInfo.environment) })(project, role)
            return said.code == 0 ? nil : no(.invalid, said.text.split(separator: "\n").first.map(String.init) ?? "the test did not pass")
        }
    }

    /// «Drop it» (mock 2): the task of a card of lampd's own, sealed, dropped on the person's word with
    /// who and when; no run starts, the card goes, and nothing starts the task again. Nil when done.
    func drop(_ action: RegistroAction, device: String = "", now: Date) -> ItemRefusal? {
        func no(_ code: ItemRefusal.Code, _ why: String) -> ItemRefusal { ItemRefusal(item: action.item, why: why, code: code) }
        if let why = PersonOnly.refusal(caller(), to: "drop a card's task") { return no(.invalid, why) }
        let registro = RegistroStore(paths: paths)
        guard let entry = registro.state()[action.item] else { return no(.notFound, "no such item") }
        guard entry.isOpen else { return no(.closed, "\(action.item) is closed already") }
        guard let step = CardStep.of(entry.item) else { return no(.invalid, "\(action.item) has no step lampd runs") }
        guard CardProof(paths: paths).holds(entry.item) else { return no(.invalid, "\(action.item)'s step carries no proof that lampd wrote it") }
        if case .approve(let id) = step {
            guard let row = try? AskFirstDesk(paths: paths).row(id), row.item == entry.item.id else { return no(.invalid, "\(action.item) is not the card of that action") }
            do { _ = try AskFirstDesk(paths: paths).decline(row.id, by: "you" + (device.isEmpty ? "" : ", from \(device)")); return nil } catch { return no(.invalid, "\(error)") }
        }
        guard let task = step.task else { return no(.invalid, "\(action.item) has no task to drop") }
        let owner = entry.item.owner, by = "Dropped by the person" + (device.isEmpty ? "" : ", from \(device)")
        do {
            let refused: ItemRefusal? = try Store.open(paths).write { tx in
                guard var record = try tx.record(task) else { return no(.notFound, "no task \(task)") }
                guard TaskExecutor.project(record) == owner.project else { return no(.invalid, "\(task) is not a task of \(owner.project)") }
                if let role = owner.role, record.team?.role != role { return no(.invalid, "\(task) is not a task of \(role) of \(owner.project)") }
                // In the same write: a run that starts meanwhile is seen here, and the task is not dropped under it.
                if let open = try tx.openRuns(of: task).first { return no(.invalid, "\(open.id) is on its way: stop it first, or let it end") }
                record.status = .dropped
                record.reason = by
                record.at = now
                try tx.put(record)
                // What its runs carried and gave back waits for nothing now: cancelled, with why, so that
                // whoever waits on them ends too — a routine's run ends failed (T-R30), as Paperclip ends a
                // routine run whose issue is cancelled.
                for run in try tx.all(Engine.Run.self, where: "execution = ?", [.text(task)], order: "n") {
                    for wake in try RecoveryDesk.read(by: run, tx) where [.requested, .held, .returned].contains(wake.state) {
                        try WakeDesk.cancel(tx, wake, "its task \(task) was dropped by the person")
                    }
                }
                return nil
            }
            if let refused { return refused }
        } catch { return no(.invalid, "the store: \(error)") }
        // Cleared by the person: a problem closes on no other word (RegistroFold).
        try? registro.append([RegistroEvent(at: now, .closed(item: action.item, reason: .archived, by: "you"))])
        return nil
    }
}
