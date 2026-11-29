import Foundation
import LampBoardCore

/// The assigned-work invariant on the round.
extension TeamWaker {

    // MARK: the invariant

    /// The assigned-work invariant for one project: each absence one problem,
    /// failing while it lasts, passing when it is gone.
    public func absences(project: String, team: TeamsConfig.Team, now: Date, stopped: Bool) -> [RegistroEvent] {
        let state = RegistroStore(paths: paths).state()
        let desk = RecoveryDesk(paths: paths)
        let facts = desk.facts(project: project, team: team, state: state, stopped: stopped, owner: { RecoveryDesk.owner($0, executor) }, now: now)
        let violations = AssignedWork.violations(state, project: project, facts: facts)
        var out: [RegistroEvent] = []
        var found = Set<String>()
        for finding in violations {
            let key = "\(project):absence:\(finding.item)"
            found.insert(key)
            if state.all.contains(where: { $0.isOpen && $0.item.identityKey == key }) {
                out.append(RegistroEvent(at: now, .probe(identityKey: key, ok: false)))
            } else {
                out.append(RegistroEvent(at: now, .created(AssignedWork.problem(finding, project: project,
                                                                                 account: team.account ?? "default", now: now))))
            }
        }
        for entry in state.all where entry.isOpen && entry.item.kind == .problem {
            guard let key = entry.item.identityKey, key.hasPrefix("\(project):absence:"), !found.contains(key) else { continue }
            out.append(RegistroEvent(at: now, .probe(identityKey: key, ok: true)))
        }
        return out
    }
}
