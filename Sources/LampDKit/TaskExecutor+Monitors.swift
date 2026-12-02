// The sweep of the monitors ported from Paperclip (github.com/paperclipai/paperclip),
// server/src/services/heartbeat/scheduling.ts (`tickDueIssueMonitors`) at dadbc495.
// MIT, Copyright (c) 2025 Paperclip AI. Changed: a monitor's check is a wake of its role's,
// asked as any other that lampd makes by itself (held while nothing starts by itself), and
// its end is the owner woken or a card to the person. See Ported/PAPERCLIP.md.
import Foundation
import LampBoardCore

/// The monitors looked at (E-M4, E-M5, A-M23): at every look, the ones whose time came, each
/// once. A check is its role woken about its item; a check that cannot be now waits longer
/// each time, or is parked while STOP or a pause holds its role.
extension TaskExecutor {

    @discardableResult
    func watch(now: Date, enabled: Set<String>, stopped: Bool, projectStopped: (String) -> Bool) -> MonitorDesk.Pass {
        guard Store.exists(paths), let store = try? Store.open(paths) else { return .init() }
        let desk = MonitorDesk(paths: paths)
        let state = RegistroStore(paths: paths).state()
        let automatic = retriesOn(store)
        let halted = Set(MonitorDesk(paths: paths).all().map(\.project).filter(projectStopped))
        let hold: (ItemMonitor) -> MonitorHold? = { monitor in
            if stopped { return MonitorHold(id: "stop", since: .distantPast) }
            if halted.contains(monitor.project) { return MonitorHold(id: "stop:\(monitor.project)", since: .distantPast) }
            guard let role = monitor.role, let paused = ((try? store.read { try $0.pause(of: .init(project: monitor.project, role: role)) }) ?? nil) else { return nil }
            return MonitorHold(id: "pause:\(monitor.project)/\(role):\(paused)", since: .distantPast)
        }
        // The watchdogs' stops (A-M12), at the same look.
        defer { WatchdogDesk(paths: paths).tick(now: now, enabled: enabled, automatic: automatic) }
        return (try? desk.sweep(now: now, hold: hold) { monitor, due in
            // Held: parked until what holds it changes (E-M5).
            if let held = hold(monitor) { return .later("held: \(held.id)", held) }
            return self.look(monitor, due, state: state, enabled: enabled, automatic: automatic, now: now)
        }) ?? .init()
    }

    /// One monitor whose time came: told, put off, or over for good.
    // theirs: server/src/services/heartbeat/scheduling.ts#tickDueIssueMonitors at dadbc495
    private func look(_ monitor: ItemMonitor, _ due: ItemMonitor.Due, state: RegistroState, enabled: Set<String>, automatic: Bool, now: Date) -> MonitorDesk.Looked {
        // Never on work that is over (A-M23).
        guard let entry = state[monitor.item], entry.isOpen else { return .never("its item is over") }
        // Whoever has the work now is woken, as theirs wakes the assignee; the item's role only when nobody has it (red 15).
        // theirs: server/src/services/heartbeat/scheduling.ts#tickDueIssueMonitors (the issue's assignee) at dadbc495
        let holder = ((try? Store.open(paths).read { try $0.get(Engine.Work.self, monitor.item)?.role }) ?? nil)
        guard let role = holder ?? monitor.role else { return .never("its item is nobody's") }
        guard enabled.contains(monitor.project) else { return .later("its team does not run here", nil) }
        let scope = WakeDesk.Scope(project: monitor.project, role: role)
        let looked: MonitorDesk.Looked? = try? ledger.transact(now: now) { tx -> MonitorDesk.Looked in
            if let why = try tx.notInvokable(scope) { return .never("\(role) cannot be woken: \(why)") }
            // Its role is at it now: looked at again when that run is over.
            if try !tx.openRuns(project: monitor.project, role: role).filter({ $0.state.isLive }).isEmpty { return .later("a run of \(role)'s is going on", nil) }
            // Retries off, its role's last run on it failed: woken by itself it is a retry; it waits for the word (red 6, D410).
            // theirs: server/src/services/heartbeat/issue-monitor-deferral.ts (parked while its issue is held for recovery) at dadbc495
            if !automatic, try tx.lastFailed(monitor.item, role: role) { return .later("retries are off and \(role)'s last run on it failed", nil) }
            switch due {
            case .no: return .later("not due", nil)
            case .check:
                _ = try WakeRound.ask(tx, Self.monitorWake(monitor, scope, over: nil, at: tx.at), automatic: automatic)
            case .over(let reason):
                switch monitor.atTheEnd {
                case .wakeOwner: _ = try WakeRound.ask(tx, Self.monitorWake(monitor, scope, over: reason, at: tx.at), automatic: automatic)
                case .raiseProblem, .askPerson: try tx.post(RegistroEvent(at: tx.at, .created(Self.monitorCard(monitor, entry, reason: reason, at: tx.at))))
                }
            }
            return .told
        }
        return looked ?? .later("the store could not be written", nil)
    }

    static let monitorActor = "monitor"

    /// Its check, as a wake of its role's about its item, once for each time it was due.
    static func monitorWake(_ monitor: ItemMonitor, _ scope: WakeDesk.Scope, over: String?, at: Date) -> Engine.Wake {
        var payload: [String: Engine.JSON] = ["text": .string(monitorWords(monitor, over: over))]
        if let service = monitor.service { payload["service"] = .string(service) }
        if let over { payload["over"] = .string(over) }
        return WakeDesk.make(scope, .monitorDue, source: .timer, item: monitor.item, payload: .object(payload), by: .lampd, monitorActor,
                             key: WakeKey.monitor("item:\(monitor.item)", due: monitor.nextAt), at: at)
    }

    /// What its role reads of it.
    static func monitorWords(_ monitor: ItemMonitor, over: String?) -> String {
        var out = "The check you set on \(monitor.item) is due"
        if let service = monitor.service { out += " (\(service))" }
        out += monitor.note.isEmpty ? "." : ": \(monitor.note)"
        if let over { out += " It was the last one: \(over). Settle \(monitor.item), or set another check with lampd item monitor." }
        else { out += " Look, and say what you found on the item; set another check if it still needs watching." }
        return out
    }

    /// The person told that a watch is over and nobody was woken for it.
    static func monitorCard(_ monitor: ItemMonitor, _ entry: RegistroState.Entry, reason: String, at: Date) -> RegistroItem {
        var card = RegistroItem(id: "monitor-\(monitor.item)-\(Int(at.timeIntervalSince1970))", kind: monitor.atTheEnd == .askPerson ? .question : .problem,
                                title: "The watch on «\(entry.item.title)» is over",
                                detail: "\(reason). \(monitor.note.isEmpty ? "" : "It was set for: \(monitor.note). ")Nobody was woken for it.",
                                owner: ItemOwner(project: monitor.project, role: monitor.role), account: "", author: "lampd",
                                source: ItemSource(text: reason, via: ItemSource.executor), createdAt: at, identityKey: "monitor:over:\(monitor.item)")
        card.edition = 1
        return card
    }

    /// When the next monitor is due, for the engine's clock.
    static func monitorMoments(_ tx: StoreTransaction, after: Date) throws -> [Date] {
        try tx.query("SELECT min(nextAt) AS at FROM itemMonitors WHERE nextAt > ?", [.text(EngineRowCodec.stamp(after))]).compactMap { $0["at"]?.text.flatMap(EngineRowCodec.date) }
    }
}
