import Foundation
import LampBoardCore

/// The routines of this machine, in the engine's store (docs/11, lane 5). It
/// writes `routines`, `routineTriggers` and `routineRuns`, and starts nothing: a
/// firing is a run received, until somebody's dispatch carries it out.
public struct RoutineDesk {

    public struct Problem: Error, Equatable, CustomStringConvertible {
        public var description: String
        init(_ text: String) { description = text }
    }

    let paths: LampDPaths
    let store: Store
    let now: () -> Date

    public init(paths: LampDPaths, now: @escaping () -> Date = Date.init) throws {
        self.paths = paths
        self.now = now
        store = try Store.open(paths, now: now)
    }

    // MARK: reading

    public func routine(_ id: String) throws -> Engine.Routine? {
        guard RoutineID.isOne(id, "routine") else { return nil }
        return try store.read { try $0.get(Engine.Routine.self, id) }
    }

    public func trigger(_ id: String) throws -> Engine.RoutineTrigger? {
        guard RoutineID.isOne(id, "trigger") else { return nil }
        return try store.read { try $0.get(Engine.RoutineTrigger.self, id) }
    }

    public func list(project: String?) throws -> [Engine.Routine] {
        try store.read { tx in
            try project.map { try tx.all(Engine.Routine.self, where: "project = ?", [.text($0)], order: "createdAt, id") }
                ?? tx.all(Engine.Routine.self, order: "createdAt, id")
        }
    }

    public func triggers(_ routine: String) throws -> [Engine.RoutineTrigger] {
        try store.read { try $0.all(Engine.RoutineTrigger.self, where: "routine = ?", [.text(routine)], order: "createdAt, id") }
    }

    public func runs(_ routine: String, limit: Int = 50) throws -> [Engine.RoutineRun] {
        Array(try store.read { try $0.all(Engine.RoutineRun.self, where: "routine = ?", [.text(routine)], order: "createdAt DESC, dueAt DESC, id") }.prefix(limit))
    }

    /// The next moment a schedule is due, or nil: what a timer would be set to.
    public func nextDue() throws -> Date? {
        try store.read { tx in
            let due = try tx.all(Engine.RoutineTrigger.self, where: "enabled = 1 AND kind = 'schedule' AND nextAt IS NOT NULL", order: "nextAt")
            return try due.first { t in try tx.get(Engine.Routine.self, t.routine).map { $0.state == .active && !$0.isDraft } ?? false }?.nextAt
        }
    }

    // MARK: writing

    /// With no role it is a draft, and paused: it fires for nobody.
    public func create(project: String, title: String, text: String?, role: String?, catchUp: Schedule.CatchUp, inputs: RoutineInputs, by: String) throws -> Engine.Routine {
        let title = title.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !title.isEmpty, title.count <= 200 else { throw Problem("a title is one to two hundred letters") }
        guard TeamAction.isName(project) else { throw Problem("not a project's name: \(project)") }
        for name in inputs.env where !DotEnv.isName(name) { throw Problem("\(name) is not an environment variable's name") }
        let declared = RoutineVariables.synced([title, text], existing: inputs.declared)
        try RoutineVariables.check(declared)
        let at = now()
        var routine = Engine.Routine(id: RoutineID.make("routine"), project: project, title: title, role: role, state: role == nil ? .paused : .active, createdBy: by, at: at)
        routine.description = text
        routine.catchUp = catchUp == .each ? .enqueueMissedWithCap : .skipMissed
        routine.variables = RoutineInputs(declared: declared, env: inputs.env.sorted()).json
        let made = routine
        try store.write { try $0.insert(made) }
        return routine
    }

    /// A schedule for it: read, and refused when it could not run by itself.
    public func schedule(_ id: String, cron: String, zone: String, label: String?) throws -> Engine.RoutineTrigger {
        guard let routine = try routine(id) else { throw Problem("no routine \(id)") }
        guard routine.state != .archived else { throw Problem("an archived routine takes no schedule") }
        try RoutineVariables.checkForSchedule(RoutineInputs(routine.variables).declared)
        let at = now()
        let clock = try CronClock(Cron(cron), zone: zone)
        guard let next = try clock.next(after: at) else { throw Problem("\(cron) never comes") }
        var trigger = Engine.RoutineTrigger(id: RoutineID.make("trigger"), routine: id, kind: .schedule, cron: clock.cron.expression, timezone: zone, nextAt: next, at: at)
        trigger.label = label
        let made = trigger
        try store.write { try $0.insert(made) }
        return trigger
    }

    /// Another time for it: what is not said stays; its next moment is worked out again.
    public func reschedule(_ id: String, cron: String, label: String, fallbackZone: String) throws -> Engine.RoutineTrigger {
        guard let seen = try trigger(id) else { throw Problem("no trigger \(id)") }
        let edited = Schedule(cron: seen.cron ?? "", zone: seen.timezone ?? "").edited(cron: cron, label: label, fallbackZone: fallbackZone)
        guard let next = try edited.clock().next(after: now()) else { throw Problem("\(cron) never comes") }
        try store.write { tx in
            let set: [String: SQLValue] = ["cron": .text(edited.cron), "timezone": .text(edited.zone), "label": edited.label.map(SQLValue.text) ?? .null,
                                           "nextAt": .text(EngineRowCodec.stamp(next))]
            guard try tx.claim(Engine.RoutineTrigger.self, id, column: "nextAt", seen: Self.stamp(seen.nextAt), set: set, by: "routine") else { throw Problem("it fired meanwhile: read it again") }
        }
        return try trigger(id)!
    }

    static func stamp(_ date: Date?) -> SQLValue { date.map { .text(EngineRowCodec.stamp($0)) } ?? .null }

    /// On again, a schedule starts from now: what passed while it was off is not missed.
    public func enable(_ id: String, _ on: Bool) throws {
        guard let seen = try trigger(id) else { throw Problem("no trigger \(id)") }
        let next = on ? try seen.cron.map { try CronClock(Cron($0), zone: seen.timezone ?? "").next(after: now()) } ?? nil : seen.nextAt
        try store.write { tx in
            guard try tx.claim(Engine.RoutineTrigger.self, id, column: "nextAt", seen: Self.stamp(seen.nextAt),
                               set: ["enabled": .int(on ? 1 : 0), "nextAt": Self.stamp(next)], by: "routine") else { throw Problem("it fired meanwhile: read it again") }
        }
    }

    public func move(_ id: String, _ event: RoutineState.Event, by: String) throws -> Engine.Routine {
        guard let seen = try routine(id) else { throw Problem("no routine \(id)") }
        if event == .resume, seen.isDraft { throw Problem("a routine with no role is a draft: it fires for nobody") }
        switch try store.write({ try $0.move(Engine.Routine.self, id, seen: seen.state, event: event, by: by) }) {
        case .moved(let row), .same(let row): return row
        case .refused(_, let why): throw Problem(why)
        case .lost: throw Problem("it changed meanwhile: read it again")
        }
    }

    // MARK: firing

    /// One asked for: the same key is the same run.
    public func fire(_ id: String, key: String?, given: [String: RoutineValue], by: String) throws -> Engine.RoutineRun {
        guard let routine = try routine(id) else { throw Problem("no routine \(id)") }
        guard routine.state != .archived else { throw Problem("an archived routine does not run") }
        guard !routine.isDraft else { throw Problem("a routine with no role is a draft: it runs for nobody") }
        let at = now()
        var run = Engine.RoutineRun(id: RoutineID.make("run"), routine: id, idempotencyKey: key, at: at)
        run.payload = try RoutineOrder.make(routine, given: given, now: at).json
        let made = run
        return try store.write { tx in
            guard let key else {
                try tx.insert(made)
                return made
            }
            // The same request is the same run, whatever it was asked with.
            if let had = try tx.all(Engine.RoutineRun.self, where: "routine = ? AND idempotencyKey = ?", [.text(id), .text(key)]).first { return had }
            try tx.insert(made)
            return made
        }
    }

    public struct Ticked: Equatable, Sendable {
        public var received: [Engine.RoutineRun] = []
        public var skipped: [Engine.RoutineRun] = []
        public var broken: [String] = []
        /// Somebody else had them.
        public var lost: [String] = []
        public init() {}
    }

    /// Every schedule that is due: claimed, and its runs received, in one
    /// transaction each. Who lost the claim writes nothing. Nothing is started.
    /// - Parameter only: how many triggers at most; the rest are due at the next look.
    public func tick(only: Int = 100) throws -> Ticked {
        let at = now()
        var out = Ticked()
        let due = try store.read { tx in
            try tx.all(Engine.RoutineTrigger.self, where: "enabled = 1 AND kind = 'schedule' AND nextAt IS NOT NULL AND nextAt <= ?",
                       [.text(EngineRowCodec.stamp(at))], order: "nextAt, createdAt, id")
        }
        for trigger in due.prefix(only) {
            guard let routine = try routine(trigger.routine) else { continue }
            let stopped = RegistroSwitches(paths: paths).stopped(project: routine.project)
            switch RoutineTick.decide(routine, trigger, now: at, stopped: stopped) {
            case .wait: continue
            case .broken(let why): out.broken.append("\(trigger.id): \(why)")
            case .fire(let ticks, let next, let skipped): try receive(routine, trigger, ticks, next, skipped, at, &out)
            }
        }
        return out
    }

    private func receive(_ routine: Engine.Routine, _ trigger: Engine.RoutineTrigger, _ ticks: [Date], _ next: Date?, _ skipped: String?, _ at: Date, _ out: inout Ticked) throws {
        let runs = ticks.map { due -> Engine.RoutineRun in
            var run = Engine.RoutineRun(id: RoutineID.make("run"), routine: routine.id, trigger: trigger.id, dueAt: due, at: at)
            do { run.payload = try RoutineOrder.make(routine, now: due).json } catch { run.error = "\(error)" }
            return run
        }
        let won = try store.write { tx -> Bool in
            let set: [String: SQLValue] = ["nextAt": Self.stamp(next), "lastFiredAt": Self.stamp(at), "lastResult": .text(skipped.map { "skipped: \($0)" } ?? "received \(runs.count)")]
            guard try tx.claim(Engine.RoutineTrigger.self, trigger.id, column: "nextAt", seen: Self.stamp(trigger.nextAt), set: set, by: "tick") else { return false }
            for run in runs {
                try tx.insert(run)
                if skipped != nil || run.error != nil {
                    _ = try tx.move(Engine.RoutineRun.self, run.id, seen: .received, event: skipped != nil ? .skip : .fail, by: "tick") {
                        $0.error = skipped ?? $0.error
                        $0.endedAt = at
                    }
                }
            }
            _ = try tx.query("UPDATE routines SET lastTriggeredAt = ?, updatedAt = ?, version = version + 1 WHERE id = ?",
                             [.text(EngineRowCodec.stamp(at)), .text(EngineRowCodec.stamp(at)), .text(routine.id)])
            return true
        }
        guard won else {
            out.lost.append(trigger.id)
            return
        }
        for run in runs { if skipped != nil || run.error != nil { out.skipped.append(run) } else { out.received.append(run) } }
    }

    // MARK: dispatch

    /// Who carries a run out: makes its item, and wakes whose it is. Lane 2's.
    public struct Dispatch {
        public var make: (Engine.RoutineRun, RoutineOrder) throws -> String
        public var wake: (_ item: String) throws -> Void
        public var unmake: (_ item: String) throws -> Void
        public init(make: @escaping (Engine.RoutineRun, RoutineOrder) throws -> String, wake: @escaping (String) throws -> Void,
                    unmake: @escaping (String) throws -> Void) {
            self.make = make
            self.wake = wake
            self.unmake = unmake
        }
    }

    /// A received run carried out: it is `item_created` only after the wake is
    /// queued; when it cannot be, its item is taken back and the run has failed.
    public func dispatch(_ id: String, _ d: Dispatch) throws -> Engine.RoutineRun {
        guard RoutineID.isOne(id, "run"), let run = try store.read({ try $0.get(Engine.RoutineRun.self, id) }) else { throw Problem("no run \(id)") }
        guard run.state == .received, let order = RoutineOrder(run.payload) else { throw Problem("a \(run.state.rawValue) run is not dispatched") }
        var item: String?
        do {
            let made = try d.make(run, order)
            item = made
            try d.wake(made)
            return try settle(run, .create) { $0.item = made }
        } catch {
            if let item { try? d.unmake(item) }
            return try settle(run, .fail) {
                $0.error = "\(error)"
                $0.endedAt = now()
            }
        }
    }

    private func settle(_ run: Engine.RoutineRun, _ event: RoutineRunState.Event, _ change: (inout Engine.RoutineRun) -> Void) throws -> Engine.RoutineRun {
        switch try store.write({ try $0.move(Engine.RoutineRun.self, run.id, seen: run.state, event: event, by: "dispatch", change: change) }) {
        case .moved(let row), .same(let row): return row
        case .refused(_, let why): throw Problem(why)
        case .lost: throw Problem("it changed meanwhile")
        }
    }
}
