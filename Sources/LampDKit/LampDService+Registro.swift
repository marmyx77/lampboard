import Foundation
import LampBoardCore

/// The Registro's rounds.
extension LampDService {

    /// The engine's store, opened and read whole before anything uses it.
    func startEngine() {
        let (problem, said) = EngineHealth.start(paths, executor: config.executor)
        engineProblem = problem
        if let problem { log.write("the engine does nothing: \(problem)") }
        if let said { log.write(said) }
        // Routines a project left behind when it went before Forget put them away (entry 114).
        for project in RoutineLeftovers.putAway(paths: paths, now: Date()) {
            log.write("routines of \(project) put away: it is no longer a project here")
        }
        RunBoard(paths: paths).keep(until: { [weak self] in self?.state.synchronized { self?.stopping ?? true } ?? true }, log: { [log] in log.write($0) })
    }

    /// The Registro's rounds (D191), on a thread of their own: reading the
    /// transcripts must never hold a look or the watchdog's beat.
    func registroLoop() {
        let round = RegistroRound(paths: paths)
        let store = RegistroStore(paths: paths)
        var shown = ItemReach.inbox(paths: paths, state: store.state(), now: Date(), heartbeat: Date())
        var clock = EngineClock(paths: paths)
        while !state.synchronized({ stopping }) {
            // Read at each round: the person's word turns it on without a restart (D404).
            guard LampDConfig.load(paths.configFile).config.registro else { engineWait(&clock); continue }
            do {
                let now = Date()
                let events = try round.run(now: now)
                if !events.isEmpty { log.write("registro: \(events.count) event\(events.count == 1 ? "" : "s")") }
                // Every two minutes the Inbox is read again: what entered Needs
                // you or Broken since — by an agent, an adapter, the clock — rings.
                let inbox = ItemReach.inbox(paths: paths, state: store.state(), now: now, heartbeat: now)
                // Each item's alert is kept as the item is: sent when it enters,
                // replaced in place when it changes, withdrawn when it leaves.
                let fresh = Set(RegistroRound.news(before: shown, after: inbox).map(\.id))
                shown = inbox
                source.registroPushes(RegistroRound.pushLines(inbox), fresh: fresh, at: now)
            } catch {
                log.write("registro: \(error)")
            }
            engineWait(&clock)
        }
    }
}
