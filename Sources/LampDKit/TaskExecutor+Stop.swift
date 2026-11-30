import Foundation
import LampBoardCore

extension RunCancellation {
    /// Asked at a terminal: by the person, or by the agent it is.
    public static func asked(of caller: Caller, session: String?, reason: String?, at: Date) -> RunCancellation {
        if case .agent = caller { return .requested(by: .agent, id: session?.nilIfEmpty ?? "an agent", reason: reason ?? "Stop", at: at) }
        return .requested(by: .user, id: "lampd task stop", reason: reason ?? "Stop", at: at)
    }
}

/// Stop (E-X1, E-X2): written first, with who and why; then the unit; and called
/// done only when nothing of it is alive. A second Stop joins the first.
extension TaskExecutor {

    public enum Stopped: Equatable, Sendable {
        /// It had not started: nothing of it ran, nothing will.
        case never(String)
        /// Nothing of it is alive.
        case done(String)
        /// Asked, and not proven yet: what was asked stands, and may be asked again.
        case pending(String)
        /// It had ended by itself.
        case already(String, RunState)
        case nothing(String)

        public var line: String {
            switch self {
            case .never(let run): return "\(run) was stopped before it started"
            case .done(let run): return "\(run) is stopped: nothing of it is alive"
            case .pending(let run): return "the stop of \(run) is written and its process is not proven gone yet: lampd task stop again, or lampd task list"
            case .already(let run, let state): return "\(run) had ended: \(state.rawValue)"
            case .nothing(let why): return why
            }
        }

        public var exitCode: Int32 {
            switch self {
            case .never, .done: return 0
            case .pending: return 3
            case .already, .nothing: return 1
            }
        }
    }

    /// The open run of a task stopped, or of a role.
    /// - Parameters:
    ///   - patience: how long the proof is waited for.
    public func stop(id: String, _ request: RunCancellation, now: () -> Date = Date.init, patience: TimeInterval = TransientUnit.stopSeconds + 5,
                     nap: () -> Void = { usleep(200_000) }) -> Stopped {
        let asked: (run: Engine.Run, ended: Bool)?
        do {
            asked = try ledger.transact(now: now()) { tx in try Self.askStop(tx, id, request) }
        } catch let already as AlreadyEnded {
            return .already(already.run, already.state)
        } catch {
            return .nothing("\(error)")
        }
        guard let asked else { return .nothing("no run of \(id) is open") }
        if asked.ended { return .never(asked.run.id) }
        _ = control.stop(asked.run.unit)
        let until = now().addingTimeInterval(patience)
        repeat {
            if proven(asked.run, now: now()) { return .done(asked.run.id) }
            nap()
        } while now() < until
        return proven(asked.run, now: now()) ? .done(asked.run.id) : .pending(asked.run.id)
    }

    /// The open run of a role.
    public func openExecution(project: String, role: String) -> String? {
        ((try? Store.open(paths).read { try $0.openRuns(project: project, role: role).first?.execution }) ?? nil)
    }

    struct AlreadyEnded: Error { let run: String; let state: RunState }

    /// The request in the row, with its event. Asked again it is the same request.
    static func askStop(_ tx: StoreTransaction, _ id: String, _ request: RunCancellation) throws -> (run: Engine.Run, ended: Bool)? {
        guard let run = try tx.openRuns(of: id).last else {
            if let last = try tx.all(Engine.Run.self, where: "execution = ?", [.text(id)], order: "n").last { throw AlreadyEnded(run: last.id, state: last.state) }
            return nil
        }
        return try askStop(tx, run: run, request)
    }

    static func askStop(_ tx: StoreTransaction, run: Engine.Run, _ request: RunCancellation) throws -> (run: Engine.Run, ended: Bool)? {
        let id = run.execution
        let waiting = run.state == .queued || run.state == .scheduled
        let outcome = try tx.move(Engine.Run.self, run.id, seen: run.state, event: .stop, by: "stop") {
            $0.stopRequestedAt = request.at
            $0.stopBy = request.by ?? request.initiator.rawValue
            $0.stopSource = request.source.rawValue
            $0.stopReason = request.reason
            if waiting {
                $0.endedAt = tx.at
                $0.workStarted = false
            }
        }
        guard let won = outcome.won else { return (run, false) }
        try tx.note(run: won.id, kind: .stopAsked, by: "stop", payload: .object([
            "by": .string(won.stopBy ?? "?"), "source": .string(request.source.rawValue), "reason": .string(request.reason)]))
        if waiting {
            try CheckoutDesk.stoppedWaiting(tx, won)
            for wake in try WakeDesk.wakes(tx, of: won.id, [.queued]) { try WakeDesk.hold(tx, wake, WakeDesk.after(won)) }
            if var record = try tx.record(id) {
                record.status = .suspended
                record.reason = "stopped by \(won.stopBy ?? "?") before it started"
                record.at = tx.at
                try tx.put(record)
            }
        } else {
            try tx.tell(won)
        }
        return (won, waiting)
    }

    /// Nothing of the run is alive, and its end is written: by its own exec, or here
    /// with the proof. Never on a guess.
    private func proven(_ run: Engine.Run, now: Date) -> Bool {
        guard let store = try? Store.open(paths), let row = (try? store.read { try $0.get(Engine.Run.self, run.id) }) ?? nil else { return false }
        guard case .dead = proof(row) else { return false }
        return row.state.isEnded || settle(live: row, now: now)
    }
}
