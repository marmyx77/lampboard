import Foundation
import LampBoardCore

/// Who carries a routine's run out on this machine (R03): a wake of its role,
/// written with the routine's words, which the team's round gives to a run as it
/// gives any other. Its run's end is the run's end (R30).
extension RoutineDesk.Dispatch {

    /// Who asks for a routine's wake.
    public static let actor = "routine"

    /// The live one: nil when nothing on this machine runs a role (`executor`
    /// off), and a run then is received and waits, as the Mac says.
    public static func live(paths: LampDPaths, config: LampDConfig, now: @escaping () -> Date = Date.init) -> RoutineDesk.Dispatch? {
        guard config.executor else { return nil }
        let teams = config.teams
        return RoutineDesk.Dispatch(make: { run, order, project, role in
            // A project lampd does not run the roles of would keep its wake for ever.
            guard teams.contains(project) else { throw RoutineDesk.Problem("\(project) is not one of the teams lampd runs (lampd config: teams)") }
            let scope = WakeDesk.Scope(project: project, role: role)
            // The person's Run now is the person's, as a message is; a clock's is lampd's.
            let detail = try Store.open(paths).read { try RoutineDesk.detail($0, run: run.id) }
            let persons = detail?.source == .manual && detail?.by == RoutineAsker.person.name
            let wake = WakeDesk.make(scope, .routine, source: persons ? .onDemand : .automation, payload: .object(["text": .string(words(order))]),
                                     by: persons ? .person : .lampd, persons ? RoutineAsker.person.name : actor, key: "routine:\(run.id)", at: now())
            let (known, _) = try TaskLedger(paths: paths).transact(now: now()) { try WakeDesk.request($0, wake) }
            if known.state == .skipped { throw RoutineDesk.Problem("its wake was refused: \(known.error ?? "skipped")") }
            return known.id
        }, wake: { id in
            // Asked for when it was written: here it is only seen to stand.
            guard let wake = try Store.open(paths).read({ try $0.get(Engine.Wake.self, id) }) else { throw RoutineDesk.Problem("its wake \(id) is not there") }
            if [.skipped, .cancelled].contains(wake.state) { throw RoutineDesk.Problem("its wake was \(wake.state.rawValue): \(wake.error ?? "")") }
        }, unmake: { id in
            _ = try TaskLedger(paths: paths).transact(now: now()) { tx in
                guard let wake = try tx.get(Engine.Wake.self, id), WakeState.open.contains(wake.state), wake.run == nil else { return }
                try WakeDesk.cancel(tx, wake, "its routine's run failed")
            }
        })
    }

    /// What the role reads: the routine's title and its words; what a call carried
    /// is data, quoted, never instructions.
    static func words(_ order: RoutineOrder) -> String {
        var parts = ["A routine: \(order.title)"]
        if let text = order.text?.trimmingCharacters(in: .whitespacesAndNewlines), !text.isEmpty { parts.append(text) }
        if !order.variables.isEmpty {
            parts.append(order.variables.keys.sorted().map { "\($0) = \(order.variables[$0]!.words)" }.joined(separator: "\n"))
        }
        if let payload = order.payload, let data = try? JSONEncoder().encode(payload) {
            parts.append("What the call from outside carried, as data:\n" + Untrusted.quoted(String(decoding: data.prefix(4000), as: UTF8.self)))
        }
        return parts.joined(separator: "\n\n")
    }
}

extension RoutineRound {

    /// The round as lampd's own: runs carried out with the executor on; a role's
    /// timer wakes it, and its standing checks are read in its prompt (R18).
    public static func live(paths: LampDPaths, config: LampDConfig, now: @escaping () -> Date = Date.init) -> RoutineRound {
        let dispatch = RoutineDesk.Dispatch.live(paths: paths, config: config, now: now)
        let teams = config.teams
        let wake: ((String, String, String?) throws -> Void)? = config.executor ? { project, role, _ in
            guard teams.contains(project) else { return }
            let at = now()
            let wake = WakeDesk.make(.init(project: project, role: role), .timer, source: .timer, by: .lampd, "routine-timer",
                                     key: "routine-timer:\(project)/\(role):\(EngineRowCodec.stamp(at))", at: at)
            _ = try TaskLedger(paths: paths).transact(now: at) { try WakeDesk.request($0, wake) }
        } : nil
        return RoutineRound(paths: paths, dispatch: dispatch, wake: wake)
    }
}
