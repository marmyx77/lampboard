import Foundation
import LampBoardCore

/// The assigned-work invariant on the round.
extension TeamWaker {

    // MARK: the invariant

    /// The assigned-work invariant for one project: its absences are one problem,
    /// failing while there is any, passing when there is none (D207).
    public func absences(project: String, team: TeamsConfig.Team, now: Date, stopped: Bool) -> [RegistroEvent] {
        let state = RegistroStore(paths: paths).state()
        var intents: [String: AssignedWork.Intent] = [:]
        for (key, ledger) in TeamCommand.Ledgers(paths: paths).load() where key.hasPrefix(project + "/") && !ledger.pending.isEmpty {
            intents[String(key.dropFirst(project.count + 1))] = .queuedWake
        }
        let facts = AssignedWork.Facts(now: now, liveRuns: executor.liveRuns(project: project), intents: intents, stopped: stopped,
                                       directed: directed(project: project, team: team))
        let violations = AssignedWork.violations(state, project: project, facts: facts)
        let key = AssignedWork.key(project)
        var out: [RegistroEvent] = []
        for entry in state.all where entry.isOpen && entry.item.kind == .problem {
            guard let known = entry.item.identityKey else { continue }
            if known == key { out.append(RegistroEvent(at: now, .probe(identityKey: key, ok: violations.isEmpty))) }
            // One for each item, as it was until 2.6.1: the project's signal says it now.
            if known.hasPrefix(key + ":") { out.append(RegistroEvent(at: now, .probe(identityKey: known, ok: true))) }
        }
        if !violations.isEmpty, state.current(identity: key)?.isOpen != true {
            out.append(RegistroEvent(at: now, .created(AssignedWork.problem(violations, project: project, account: team.account ?? "default", now: now))))
        }
        return out
    }

    /// Whether what is blocked here goes to a director that is started for it, and
    /// whose last run did not fail: a run cut short or failed is not tried again by itself.
    func directed(project: String, team: TeamsConfig.Team) -> Bool {
        guard team.mode == .org, let director = team.director, team.folder != nil else { return false }
        switch executor.latest(project: project, role: director)?.status {
        case .failed, .unknown: return false
        default: return true
        }
    }
}
