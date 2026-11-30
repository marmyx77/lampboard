import Foundation
import LampBoardCore

/// The assigned-work invariant on the round.
extension TeamWaker {

    // MARK: the invariant

    /// The assigned-work invariant for one project: its absences are one problem, failing
    /// while there is any, passing when there is none (D207).
    public func absences(project: String, team: TeamsConfig.Team, now: Date, stopped: Bool) -> [RegistroEvent] {
        let state = RegistroStore(paths: paths).state()
        let desk = RecoveryDesk(paths: paths)
        let facts = desk.facts(project: project, team: team, state: state, stopped: stopped, owner: { RecoveryDesk.owner($0, executor) }, now: now)
        let violations = AssignedWork.violations(state, project: project, facts: facts)
        let key = AssignedWork.key(project)
        var out: [RegistroEvent] = []
        for entry in state.all where entry.isOpen && entry.item.kind == .problem {
            guard let known = entry.item.identityKey else { continue }
            if known == key { out.append(RegistroEvent(at: now, .probe(identityKey: key, ok: violations.isEmpty))) }
            // One for each item, as it was before D207: the project's signal says it now.
            if known.hasPrefix(key + ":") { out.append(RegistroEvent(at: now, .probe(identityKey: known, ok: true))) }
        }
        if !violations.isEmpty, !state.all.contains(where: { $0.isOpen && $0.item.identityKey == key }) {
            out.append(RegistroEvent(at: now, .created(AssignedWork.problem(violations, project: project, account: team.account ?? "default", now: now))))
        }
        return out
    }
}
