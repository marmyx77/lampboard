// Ported from Paperclip (github.com/paperclipai/paperclip),
// server/src/services/routines.ts, `appendRoutineRevision`, `update`, `listRevisions` and
// `restoreRevision`, and server/src/services/routine-tools.ts, at dadbc495.
// MIT, Copyright (c) 2025 Paperclip AI.
// Changed: one transaction for a routine and its schedule; a trigger is never deleted.
// See Ported/PAPERCLIP.md.
import Foundation
import LampBoardCore

extension RoutineDesk {

    public struct Revision: Equatable, Sendable {
        public var n: Int
        public var snapshot: RoutineSnapshot
        public var summary: String
        public var by: String
        public var restoredFrom: Int?
        public var at: Date
    }

    public static let revisionsShown = 100

    // MARK: kept

    static func snapshot(_ tx: StoreTransaction, _ routine: Engine.Routine) throws -> RoutineSnapshot {
        let made = try triggers(tx, routine.id).map { t -> RoutineSnapshot.Trigger in
            let d = try detail(tx, trigger: t.id)
            return RoutineSnapshot.Trigger(id: t.id, kind: t.kind, label: t.label, enabled: t.enabled, cron: t.cron, timezone: t.timezone, publicId: d.publicId, mode: d.mode,
                                           replayWindow: d.replayWindow, testing: d.mode == nil ? nil : d.testing, standing: d.standing ? true : nil)
        }
        return RoutineSnapshot(routine, scope: try scope(tx, routine.id), triggers: made)
    }

    static func revision(_ row: [String: SQLValue]) throws -> Revision {
        Revision(n: row["n"]?.int ?? 0, snapshot: try RoutineSnapshot.read(Data((row["snapshot"]?.text ?? "").utf8)), summary: row["summary"]?.text ?? "", by: row["by"]?.text ?? "",
                 restoredFrom: row["restoredFrom"]?.int, at: date(row["createdAt"]) ?? Date(timeIntervalSince1970: 0))
    }

    /// One for a change that is one; the same thing written again is none.
    /// - Parameter always: what changed is not in the snapshot (a key).
    @discardableResult
    static func append(_ tx: StoreTransaction, _ id: String, _ summary: String, by: String, restoredFrom: Int? = nil, always: Bool = false) throws -> Int {
        guard let routine = try tx.get(Engine.Routine.self, id) else { throw Problem("no routine \(id)") }
        let last = try tx.query("SELECT * FROM routineRevisions WHERE routine = ? ORDER BY n DESC LIMIT 1", [.text(id)]).first
        let now = try snapshot(tx, routine)
        if let last, !always, restoredFrom == nil, try revision(last).snapshot == now { return last["n"]?.int ?? 0 }
        let n = (last?["n"]?.int ?? 0) + 1
        _ = try tx.query("INSERT INTO routineRevisions (routine, n, snapshot, summary, \"by\", restoredFrom, createdAt) VALUES (?, ?, ?, ?, ?, ?, ?)",
                         [.text(id), .int(Int64(n)), .text(String(decoding: now.data, as: UTF8.self)), .text(summary), .text(by), restoredFrom.map { .int(Int64($0)) } ?? .null,
                          .text(EngineRowCodec.stamp(tx.at))])
        _ = try tx.query("UPDATE routines SET revision = ?, updatedAt = ? WHERE id = ?", [.int(Int64(n)), .text(EngineRowCodec.stamp(tx.at)), .text(id)])
        return n
    }

    public func revisions(_ id: String) throws -> [Revision] {
        try store.read { tx in try tx.query("SELECT * FROM routineRevisions WHERE routine = ? ORDER BY n DESC LIMIT \(Self.revisionsShown)", [.text(id)]).map(Self.revision) }
    }

    // MARK: changed

    /// What a change says; what it does not say stays.
    public struct Change: Equatable, Sendable {
        public var title: String?
        public var text: String??
        public var role: String??
        public var priority: String?
        public var concurrency: Engine.Routine.Concurrency?
        public var catchUp: Schedule.CatchUp?
        public var gate: Engine.Routine.ActivityGate?
        public var scope: RoutineActivity.Scope?
        public var declared: [RoutineVariable]?
        public var env: [String]?
        /// Another time, with its zone when that is said; nil inside turns its schedules off.
        public var schedule: Schedule??
        public init() {}
        var isEmpty: Bool { self == Change() }
    }

    public struct Changed: Equatable, Sendable {
        public var routine: Engine.Routine
        public var revision: Int
        /// What changed, and how it goes back.
        public var lines: [String]
        public var undo: String?
    }

    /// A routine and its schedule, in one change.
    /// - Parameter base: the revision the writer read; an older one is refused.
    public func update(_ id: String, base: Int?, _ change: Change, asker: RoutineAsker) throws -> Changed {
        guard !change.isEmpty else { throw Problem("nothing to change was said") }
        guard let seen = try routine(id) else { throw Problem("no routine \(id)") }
        if case .role(let project, let role) = asker {
            guard seen.project == project, seen.role == role else { throw Problem("\(role) may change its own routines alone") }
            if let other = change.role, other != role { throw Problem("who does it is the person's to say") }
            if change.env != nil { throw Problem("the secrets it may read are the person's to say") }
        } else if asker == .agent { throw Problem("only the person, or the role whose it is, changes a routine") }
        if let base, base != seen.revision { throw Problem("it changed meanwhile: it is at revision \(seen.revision), not \(base). Read it again") }
        let next = try edited(seen, change)
        if let role = change.role, let role, role != seen.role { try assignable(seen.project, role) }
        return try store.write { tx in
            let before = try Self.snapshot(tx, seen)
            try write(tx, seen, next)
            if let scope = change.scope { try Self.put(tx, routine: id, scope: scope) }
            if let schedule = change.schedule { try reschedule(tx, next, schedule) }
            let n = try Self.append(tx, id, "Updated", by: asker.name)
            guard let now = try tx.get(Engine.Routine.self, id) else { throw Problem("no routine \(id)") }
            return Changed(routine: now, revision: n, lines: RoutineSnapshot.changes(from: before, to: try Self.snapshot(tx, now)),
                           undo: n == seen.revision ? nil : "lampd routine restore-to --routine \(id) --revision \(seen.revision)")
        }
    }

    private func edited(_ seen: Engine.Routine, _ change: Change) throws -> Engine.Routine {
        var next = seen
        if let title = change.title { next.title = try Self.title(title) }
        if let text = change.text { next.description = text }
        if let role = change.role { next.role = role }
        if let priority = change.priority { next.priority = priority }
        if let concurrency = change.concurrency { next.concurrency = concurrency }
        if let catchUp = change.catchUp { next.catchUp = catchUp == .each ? .enqueueMissedWithCap : .skipMissed }
        if let gate = change.gate { next.activityGate = gate }
        let inputs = RoutineInputs(seen.variables)
        let declared = RoutineVariables.synced([next.title, next.description], existing: change.declared ?? inputs.declared)
        try RoutineVariables.check(declared)
        for name in change.env ?? [] where !DotEnv.isName(name) { throw Problem("\(name) is not an environment variable's name") }
        next.variables = RoutineInputs(declared: declared, env: (change.env ?? inputs.env).sorted()).json
        return next
    }

    static func title(_ raw: String) throws -> String {
        let title = raw.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !title.isEmpty, title.count <= 200 else { throw Problem("a title is one to two hundred letters") }
        return title
    }

    private func write(_ tx: StoreTransaction, _ seen: Engine.Routine, _ next: Engine.Routine) throws {
        let variables = next.variables.map { SQLValue.text(Self.json($0)) } ?? .null
        let set: [String: SQLValue] = ["title": .text(next.title), "description": Self.text(next.description), "role": Self.text(next.role), "priority": .text(next.priority),
                                       "concurrency": .text(next.concurrency.rawValue), "catchUp": .text(next.catchUp.rawValue), "activityGate": .text(next.activityGate.rawValue),
                                       "variables": variables]
        guard try tx.claim(Engine.Routine.self, seen.id, column: "revision", seen: .int(Int64(seen.revision)), set: set, by: "routine") else { throw Problem("it changed meanwhile: read it again") }
        // A schedule nobody is there for cannot ask.
        if try Self.triggers(tx, seen.id).contains(where: { $0.kind == .schedule && $0.enabled }) { try RoutineVariables.checkForSchedule(RoutineInputs(next.variables).declared) }
    }

    private func reschedule(_ tx: StoreTransaction, _ routine: Engine.Routine, _ wanted: Schedule?) throws {
        let had = try Self.triggers(tx, routine.id).filter { t in try t.kind == .schedule && !Self.detail(tx, trigger: t.id).standing }
        guard let wanted else {
            for t in had where t.enabled { try claim(tx, t, ["enabled": .int(0)]) }
            return
        }
        try RoutineVariables.checkForSchedule(RoutineInputs(routine.variables).declared)
        let first = had.first
        let edited = Schedule(cron: first?.cron ?? "", zone: first?.timezone ?? "").edited(cron: wanted.cron, label: wanted.label ?? first?.label ?? "", fallbackZone: wanted.zone)
        // A zone that is said is the one; one that is not stays.
        let schedule = wanted.zone.isEmpty ? edited : Schedule(cron: edited.cron, zone: wanted.zone, label: edited.label)
        guard !schedule.zone.isEmpty else { throw Problem("a schedule needs its zone") }
        guard let next = try schedule.clock().next(after: now()) else { throw Problem("\(schedule.cron) never comes") }
        guard let first else {
            var made = Engine.RoutineTrigger(id: RoutineID.make("trigger"), routine: routine.id, kind: .schedule, cron: schedule.cron, timezone: schedule.zone, nextAt: next, at: now())
            made.label = schedule.label
            return try tx.insert(made)
        }
        try claim(tx, first, ["cron": .text(schedule.cron), "timezone": .text(schedule.zone), "label": Self.text(schedule.label), "nextAt": .text(EngineRowCodec.stamp(next)), "enabled": .int(1)])
    }

    func claim(_ tx: StoreTransaction, _ t: Engine.RoutineTrigger, _ set: [String: SQLValue]) throws {
        guard try tx.claim(Engine.RoutineTrigger.self, t.id, column: "nextAt", seen: Self.stamp(t.nextAt), set: set, by: "routine") else { throw Problem("it fired meanwhile: read it again") }
    }

    // MARK: restored

    public struct Restored: Equatable, Sendable {
        public var routine: Engine.Routine
        public var revision: Int
        /// The keys made anew, shown once: the trigger, its address, its key.
        public var keys: [NewKey]
    }

    /// An older one, written again as a new one: the runs there were stay.
    public func restore(_ id: String, to n: Int, asker: RoutineAsker) throws -> Restored {
        guard let seen = try routine(id) else { throw Problem("no routine \(id)") }
        guard n != seen.revision else { throw Problem("it is at revision \(n) already") }
        guard let old = try store.read({ try $0.query("SELECT * FROM routineRevisions WHERE routine = ? AND n = ?", [.text(id), .int(Int64(n))]).first }).map(Self.revision) else { throw Problem("no revision \(n) of \(id)") }
        let words = old.snapshot.routine
        if case .role(let project, let role) = asker {
            guard seen.project == project, seen.role == role, words.role == role else { throw Problem("\(role) may bring back its own routines alone") }
        } else if asker == .agent { throw Problem("only the person, or the role whose it is, brings a revision back") }
        if let role = words.role { try assignable(words.project, role) }
        var change = Change()
        (change.title, change.text, change.role, change.priority, change.concurrency) = (words.title, .some(words.description), .some(words.role), words.priority, words.concurrency)
        (change.catchUp, change.gate, change.declared, change.env) = (words.catchUp == .enqueueMissedWithCap ? .each : .skip, words.activityGate, words.variables, words.env)
        let next = try edited(seen, change)
        var keys: [NewKey] = []
        let out = try store.write { tx -> (Engine.Routine, Int) in
            try write(tx, seen, next)
            try Self.put(tx, routine: id, scope: words.activityScope)
            keys = try bringBack(tx, id, old.snapshot.triggers, asker)
            let revision = try Self.append(tx, id, "Restored revision \(n)", by: asker.name, restoredFrom: n)
            guard let now = try tx.get(Engine.Routine.self, id) else { throw Problem("no routine \(id)") }
            return (now, revision)
        }
        for key in keys { try RoutineKeys(paths: paths).write(key.trigger, key.key) }
        return Restored(routine: out.0, revision: out.1, keys: keys)
    }

    /// The triggers as they were: one put away comes back, one made since is put away.
    private func bringBack(_ tx: StoreTransaction, _ id: String, _ wanted: [RoutineSnapshot.Trigger], _ asker: RoutineAsker) throws -> [NewKey] {
        var keys: [NewKey] = []
        let at = now()
        for t in try Self.triggers(tx, id) where !wanted.contains(where: { $0.id == t.id }) { try archive(tx, t, at) }
        for w in wanted {
            guard let t = try tx.get(Engine.RoutineTrigger.self, w.id) else { continue }
            var d = try Self.detail(tx, trigger: w.id)
            if w.mode == WebhookAuth.Mode.none, d.mode != WebhookAuth.Mode.none, !asker.isPerson { throw Problem("only the person lets a call in with no key") }
            if d.archivedAt != nil, w.kind == .webhook {
                // Its address was given up: it comes back with another, and another key.
                d.publicId = RoutineKeys.address()
                if let mode = w.mode, mode != .none { keys.append(NewKey(trigger: w.id, publicId: d.publicId!, key: RoutineKeys.make())) }
            }
            (d.archivedAt, d.mode, d.replayWindow, d.standing) = (nil, w.mode, w.replayWindow, w.standing ?? false)
            try Self.put(tx, trigger: w.id, d)
            let next = try w.cron.flatMap { try CronClock(Cron($0), zone: w.timezone ?? "").next(after: at) }
            try claim(tx, t, ["label": Self.text(w.label), "enabled": .int(w.enabled ? 1 : 0), "cron": Self.text(w.cron), "timezone": Self.text(w.timezone), "nextAt": Self.stamp(next)])
        }
        return keys
    }
}
