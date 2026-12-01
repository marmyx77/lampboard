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
        var violations = AssignedWork.violations(state, project: project, facts: facts)
        // G12: what was given to a role whose team's roles do not start, kept past the settling time.
        let kept = Self.keptOff(paths, project: project, team: team, state: state, now: now)
        violations += AssignedWork.notStarted(kept, why: RecoveryDesk.notRun(project), besides: violations)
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

    /// The pieces of work given to a role lampd does not start, whose wake has waited `roles_off`
    /// longer than a run takes to settle (`AssignedWork.settlingMost`).
    static func keptOff(_ paths: LampDPaths, project: String, team: TeamsConfig.Team, state: RegistroState, now: Date) -> [(item: String, role: String, title: String)] {
        guard Store.exists(paths), let store = try? Store.open(paths) else { return [] }
        return ((try? store.read { tx -> [(item: String, role: String, title: String)] in
            guard try !tx.runsRoles(project) else { return [] }
            let since = SQLValue.text(EngineRowCodec.stamp(now.addingTimeInterval(-AssignedWork.settlingMost)))
            let rows = try tx.query("""
                SELECT DISTINCT w.item AS item, w.role AS role FROM work w JOIN wakes k ON k.item = w.item AND k.role = w.role AND k.project = w.project
                WHERE w.project = ? AND w.role IS NOT NULL AND w.state IN ('todo', 'in_progress', 'blocked') AND w.run IS NULL
                AND k.state = 'held' AND k.holdReason = ? AND k.requestedAt <= ? ORDER BY w.item
                """, [.text(project), .text(WakeAdmission.Hold.rolesOff.rawValue), since])
            return rows.compactMap { row in
                guard let item = row["item"]?.text, let role = row["role"]?.text, role != team.director || team.mode != .org else { return nil }
                return (item, role, state[item]?.item.title ?? item)
            }
        }) ?? nil) ?? []
    }
}
