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
        try store.read { try Self.triggers($0, routine) }
    }

    public func runs(_ routine: String, limit: Int = 50) throws -> [Engine.RoutineRun] {
        Array(try store.read { try $0.all(Engine.RoutineRun.self, where: "routine = ?", [.text(routine)], order: "createdAt DESC, dueAt DESC, id") }.prefix(limit))
    }

    /// The next moment a schedule is due, or nil: what a timer would be set to.
    public func nextDue() throws -> Date? {
        try store.read { tx in
            let due = try tx.all(Engine.RoutineTrigger.self, where: "enabled = 1 AND kind = 'schedule' AND nextAt IS NOT NULL AND \(Self.kept)", order: "nextAt")
            return try due.first { t in try tx.get(Engine.Routine.self, t.routine).map { $0.state == .active && !$0.isDraft } ?? false }?.nextAt
        }
    }

    /// Of a trigger that is not put away.
    static let kept = "id NOT IN (SELECT \"trigger\" FROM routineTriggerDetails WHERE archivedAt IS NOT NULL)"

    // MARK: writing

    /// With no role it is a draft, and paused: it fires for nobody.
    public func create(project: String, title: String, text: String?, role: String?, catchUp: Schedule.CatchUp, inputs: RoutineInputs, by: String) throws -> Engine.Routine {
        let title = try Self.title(title)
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
        try store.write { tx in
            try tx.insert(made)
            try Self.append(tx, made.id, "Created", by: by)
        }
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
        try store.write { tx in
            try tx.insert(made)
            try Self.append(tx, id, "Added a schedule", by: "lampd routine")
        }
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
            try Self.append(tx, seen.routine, "Updated schedule trigger", by: "lampd routine")
        }
        return try trigger(id)!
    }

    static func stamp(_ date: Date?) -> SQLValue { date.map { .text(EngineRowCodec.stamp($0)) } ?? .null }

    /// On again, a schedule starts from now: what passed while it was off is not missed.
    public func enable(_ id: String, _ on: Bool) throws {
        guard let seen = try trigger(id) else { throw Problem("no trigger \(id)") }
        if on, let r = try routine(seen.routine) { try assignable(r.project, r.role) }
        let next = on ? try seen.cron.map { try CronClock(Cron($0), zone: seen.timezone ?? "").next(after: now()) } ?? nil : seen.nextAt
        try store.write { tx in
            guard try tx.claim(Engine.RoutineTrigger.self, id, column: "nextAt", seen: Self.stamp(seen.nextAt),
                               set: ["enabled": .int(on ? 1 : 0), "nextAt": Self.stamp(next)], by: "routine") else { throw Problem("it fired meanwhile: read it again") }
            try Self.append(tx, seen.routine, on ? "Turned a trigger on" : "Turned a trigger off", by: "lampd routine")
        }
    }

    public func move(_ id: String, _ event: RoutineState.Event, by: String) throws -> Engine.Routine {
        guard let seen = try routine(id) else { throw Problem("no routine \(id)") }
        if event == .resume { try assignable(seen.project, seen.role) }
        let out = try store.write { tx -> MoveOutcome<Engine.Routine> in
            let out = try tx.move(Engine.Routine.self, id, seen: seen.state, event: event, by: by)
            if case .moved = out { try Self.append(tx, id, event.rawValue.prefix(1).uppercased() + event.rawValue.dropFirst() + "d", by: by) }
            return out
        }
        switch out {
        case .moved(let row), .same(let row): return row
        case .refused(_, let why): throw Problem(why)
        case .lost: throw Problem("it changed meanwhile: read it again")
        }
    }
}
