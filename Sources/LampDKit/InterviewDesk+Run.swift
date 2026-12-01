import Foundation
import LampBoardCore

/// Which first task a run serves, and what its run may do of the accepted scope (T-O14).
extension InterviewDesk {

    /// The first task a run serves, read as Paperclip reads a run's issue: the execution's own,
    /// else the piece of work it carries, else the one its first wake is about. Only the role
    /// whose first task it is serves it: another role's run about it serves none.
    /// - Parameter execution: the execution's id, `<task>` of `<task>#<n>`.
    // theirs: server/src/services/onboarding-first-task-admission.ts#runIssueId at dadbc495
    public static func served(by execution: String, paths: LampDPaths) -> Interview? {
        guard Store.exists(paths), let desk = try? InterviewDesk(paths: paths) else { return nil }
        if let own = try? desk.interview(execution) { return own }
        guard let read = try? desk.store.read({ tx -> (item: String, project: String?, role: String?)? in
            guard let row = try tx.get(Engine.Execution.self, execution) else { return nil }
            if let item = row.item { return (item, row.project, row.role) }
            guard let run = try tx.all(Engine.Run.self, where: "execution = ?", [.text(execution)], order: "n DESC LIMIT 1").first,
                  let woke = try tx.all(Engine.Wake.self, where: "run = ? AND item IS NOT NULL", [.text(run.id)], order: "requestedAt, rowid LIMIT 1").first?.item else { return nil }
            return (woke, row.project ?? run.project, row.role ?? run.role)
        }), let found = try? desk.interview(read.item), found.project == read.project, found.role == read.role else { return nil }
        return found
    }

    /// The execution of a run's id.
    static func execution(ofRun id: String) -> String { String(id.split(separator: "#", maxSplits: 1).first ?? Substring(id)) }

    /// The work verbs that are a team's director's, as a first task's run asks them.
    enum Direct: Equatable {
        case assign(item: String, to: String)
        case depends(item: String, on: [String])
        case part(item: String, of: String?)
    }

    enum Admission: Equatable { case notFirst, admitted, refused(String) }

    /// What the run of a first task may do of its accepted scope though it is no director: give the
    /// work it made to its own role, make it part of the first task, and make the first task wait
    /// for it, as the skill's handoff does with `create_task` (assigned to itself, a child of the
    /// onboarding task) and `set_dependencies` (on the onboarding task). Giving work to another
    /// role stays the director's, as everywhere in lampd.
    // theirs: server/src/services/onboarding-first-task-admission.ts#assertOnboardingFirstTaskCreationAllowed at dadbc495
    // theirs: server/src/services/onboarding-first-task-admission.ts#assertOnboardingFirstTaskDependenciesAllowed at dadbc495
    static func admits(_ paths: LampDPaths, run: String, project: String, role: String, _ what: Direct) -> Admission {
        guard let i = served(by: execution(ofRun: run), paths: paths), i.project == project, i.role == role,
              let desk = try? InterviewDesk(paths: paths), let context = try? desk.context(i.task) else { return .notFirst }
        guard FirstTaskGate.decision(context) == .accepted else { return .refused(FirstTaskGate.acceptanceRequired) }
        let state = RegistroStore(paths: paths).state()
        let work = (try? desk.store.read { tx in try tx.all(Engine.Work.self, where: "project = ?", [.text(project)]) }) ?? []
        // Made by its role, open, and nobody else's work yet.
        func made(_ id: String) -> Bool {
            guard id != i.task, let entry = state[id], entry.isOpen, entry.item.owner.project == project, entry.item.owner.role == role else { return false }
            return work.first { $0.item == id }.map { $0.role == nil || $0.role == role } ?? true
        }
        switch what {
        case .assign(let item, let to):
            guard to == role, made(item) else { return .refused("the run of \(i.task) gives the work it made to \(role) alone; to another role, the director gives it") }
        case .depends(let item, let on):
            if let why = FirstTaskGate.dependency(of: i.task, waitsFor: on) { return .refused(why) }
            guard item == i.task || made(item) else { return .refused("the run of \(i.task) makes \(i.task), or the work it made, wait; nothing else") }
        case .part(let item, let of):
            guard made(item), of == i.task else { return .refused("the run of \(i.task) makes the work it made part of \(i.task); nothing else") }
        }
        return .admitted
    }

    /// The child a first task's run made and gave to its own role is woken, as Paperclip's
    /// `create_task` wakes a child made ready with an assignee, itself included: a checkout of its own
    /// work by a run wakes nothing, a piece of work made new does.
    // theirs: server/src/services/native-runtime/paperclip-runner-tool-authority.ts at dadbc495 (`created-child:<id>`)
    static func childWoken(_ tx: StoreTransaction, _ row: Engine.Work, by actor: String) throws {
        guard let role = row.role, row.state == .todo else { return }
        let wake = WakeDesk.make(.init(project: row.project, role: role), .assigned, source: .assignment, item: row.item, by: .role, actor, key: "created-child:\(row.item)", at: tx.at)
        _ = try WakeRound.ask(tx, wake, automatic: RetrySwitch.isOn(word: tx.setting(RetrySwitch.name)))
    }

    /// The person's yes, said to the role with what they said yes to: the plan's words fenced
    /// as data, and the commands its run may use, its own role named where it is no director.
    func yesWords(_ i: Interview, _ p: FirstTaskProposal, chosen: String) -> String {
        let director = WakeDesk.isDirector(paths, .init(project: i.project, role: i.role))
        let to = director ? "<role>" : i.role
        var text = "The person accepted proposal \(p.n), «\(Untrusted.line(p.title))»" + (chosen.isEmpty ? "" : ": \(Untrusted.line(chosen))") + ". "
        // Only the plan they said yes to: one changed since, or never proposed, is not told as theirs.
        if let plan = i.plan, (try? context(i.task)).flatMap({ $0 }).flatMap(FirstTaskGate.approvedPlan) != nil {
            text += "The plan they accepted, as it was saved:\n" + Untrusted.fence(plan) + "\n"
        }
        text += "Carry out the accepted scope now: make each piece of work it names (lampd item new --kind decided --project \(i.project) --role \(i.role) --title …), "
            + "make it part of this first task (lampd work part --item <child> --of \(i.task)), give it (lampd work assign --item <child> --to \(to))"
            + (director ? "" : ", yours to do: another role's work the director gives") + ", "
            + "and make this first task wait for it (lampd work depends --item \(i.task) --on <child>). Never make the child wait for \(i.task). "
            + "lampd interview show --task \(i.task) shows the plan and the proposals."
        return text
    }
}
