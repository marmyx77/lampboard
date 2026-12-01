// Ported from Paperclip (github.com/paperclipai/paperclip),
// server/src/services/routines.ts, `createTrigger`, `updateTrigger`, `rotateTriggerSecret` and
// `assertAgentWebhookAuthenticated`, at dadbc495. MIT, Copyright (c) 2025 Paperclip AI.
// Changed: put away, never deleted; a key is a file. See Ported/PAPERCLIP.md.
import Foundation
import LampBoardCore

extension RoutineDesk {

    private func open(_ id: String) throws -> (Engine.Routine, Engine.RoutineTrigger) {
        guard let t = try trigger(id), let r = try routine(t.routine) else { throw Problem("no trigger \(id)") }
        return (r, t)
    }

    // MARK: put away

    func archive(_ tx: StoreTransaction, _ t: Engine.RoutineTrigger, _ at: Date) throws {
        var d = try Self.detail(tx, trigger: t.id)
        guard d.archivedAt == nil else { return }
        d.archivedAt = at
        try Self.put(tx, trigger: t.id, d)
    }

    /// Put away it is in no list and fires for nothing; brought back it goes on from now (R31).
    public func archive(_ id: String, _ away: Bool, by: String) throws -> Engine.RoutineTrigger {
        let (routine, seen) = try open(id)
        guard routine.state != .archived else { throw Problem("the routine is put away: bring that back first") }
        return try store.write { tx in
            var d = try Self.detail(tx, trigger: id)
            let plan = TriggerPlan.make(archived: away, kind: seen.kind.rawValue, isTesting: d.testing, last: d.lastDelivery)
            if away {
                try archive(tx, seen, now())
            } else if d.archivedAt != nil {
                d.archivedAt = nil
                try Self.put(tx, trigger: id, d)
                let next = try seen.cron.flatMap { try CronClock(Cron($0), zone: seen.timezone ?? "").next(after: now()) }
                try claim(tx, seen, ["nextAt": Self.stamp(next)])
            }
            try Self.append(tx, routine.id, plan.action == "trigger_removed" ? "Put a trigger away" : "Brought a trigger back", by: by)
            return try tx.get(Engine.RoutineTrigger.self, id) ?? seen
        }
    }

    // MARK: a call from outside

    public struct Hooked: Equatable, Sendable {
        public var trigger: Engine.RoutineTrigger
        public var key: NewKey
    }

    /// An address a call comes in by. It starts in test: nothing runs until it is said live.
    public func hook(_ id: String, mode: WebhookAuth.Mode, label: String?, window: Int = WebhookAuth.window, testing: Bool = true, asker: RoutineAsker) throws -> Hooked {
        guard let routine = try routine(id) else { throw Problem("no routine \(id)") }
        guard routine.state != .archived else { throw Problem("a routine put away takes no trigger") }
        guard (30...86_400).contains(window) else { throw Problem("a call's window is 30 seconds to a day") }
        if mode == .none, !asker.isPerson { throw Problem("only the person lets a call in with no key") }
        let at = now()
        var t = Engine.RoutineTrigger(id: RoutineID.make("trigger"), routine: id, kind: .webhook, at: at)
        t.label = label
        var d = TriggerDetail()
        (d.publicId, d.mode, d.replayWindow, d.testing, d.createdBy) = (RoutineKeys.address(), mode, window, testing, asker.name)
        let made = t, detail = d, key = mode == .none ? "" : RoutineKeys.make()
        if mode != .none { try RoutineKeys(paths: paths).write(t.id, key) }
        try store.write { tx in
            try tx.insert(made)
            try Self.put(tx, trigger: made.id, detail)
            try Self.append(tx, id, "Added a call from outside", by: asker.name)
        }
        return Hooked(trigger: made, key: NewKey(trigger: made.id, publicId: detail.publicId!, key: key))
    }

    /// Another way of trusting a call, or another window.
    public func rehook(_ id: String, mode: WebhookAuth.Mode? = nil, window: Int? = nil, asker: RoutineAsker) throws {
        let (routine, _) = try open(id)
        if mode == WebhookAuth.Mode.none, !asker.isPerson { throw Problem("only the person lets a call in with no key") }
        if let window, !(30...86_400).contains(window) { throw Problem("a call's window is 30 seconds to a day") }
        if let mode, mode != .none, RoutineKeys(paths: paths).read(id) == nil { try RoutineKeys(paths: paths).write(id, RoutineKeys.make()) }
        try store.write { tx in
            var d = try Self.detail(tx, trigger: id)
            guard d.publicId != nil else { throw Problem("\(id) is no call from outside") }
            d.mode = mode ?? d.mode
            d.replayWindow = window ?? d.replayWindow
            try Self.put(tx, trigger: id, d)
            try Self.append(tx, routine.id, "Updated webhook trigger", by: asker.name)
        }
    }

    /// In test, or live: ending a test gives back the last real call there was (R09).
    public func test(_ id: String, _ on: Bool, by: String) throws -> TriggerPlan {
        let (routine, seen) = try open(id)
        return try store.write { tx in
            var d = try Self.detail(tx, trigger: id)
            guard d.publicId != nil, d.archivedAt == nil else { throw Problem("\(id) is no call from outside") }
            if on, routine.state != .active || !seen.enabled { throw Problem("only a call that is on, of a routine that is on, goes back to test") }
            let plan = TriggerPlan.make(testing: on, kind: "webhook", isTesting: d.testing, last: d.lastDelivery)
            // A test starts without the last test's result; a real call stays where it is.
            if plan.startsTesting, let last = d.lastDelivery, last.test { d.lastDelivery = last.previous }
            if plan.restores { d.lastDelivery = plan.restored }
            d.testing = on
            try Self.put(tx, trigger: id, d)
            try Self.append(tx, routine.id, plan.summary, by: by)
            return plan
        }
    }

    /// Another key: the one there was is refused at once (R13).
    public func rotate(_ id: String, by: String) throws -> NewKey {
        let (routine, _) = try open(id)
        let d = try detail(trigger: id)
        guard let address = d.publicId, let mode = d.mode, mode != .none else { throw Problem("only a call with a key has another") }
        let key = RoutineKeys.make()
        try RoutineKeys(paths: paths).write(id, key)
        try store.write { tx in
            var d = try Self.detail(tx, trigger: id)
            (d.rotatedAt, d.lastDelivery) = (now(), nil)
            try Self.put(tx, trigger: id, d)
            try Self.append(tx, routine.id, "Another key for a call from outside", by: by, always: true)
        }
        return NewKey(trigger: id, publicId: address, key: key)
    }

    // MARK: a standing check (R18)

    /// It has no clock: its role does it at each wake.
    public func stand(_ id: String, label: String?, by: String) throws -> Engine.RoutineTrigger {
        guard let routine = try routine(id) else { throw Problem("no routine \(id)") }
        guard routine.state != .archived else { throw Problem("a routine put away takes no trigger") }
        var t = Engine.RoutineTrigger(id: RoutineID.make("trigger"), routine: id, kind: .manual, at: now())
        t.label = label
        let made = t
        var d = TriggerDetail()
        (d.standing, d.createdBy) = (true, by)
        let detail = d
        return try store.write { tx in
            if try Self.triggers(tx, id).contains(where: { try Self.detail(tx, trigger: $0.id).standing }) { throw Problem("it is a standing check already") }
            try tx.insert(made)
            try Self.put(tx, trigger: made.id, detail)
            try Self.append(tx, id, "Made a standing check", by: by)
            return made
        }
    }

    /// The checks a role does at each wake, with what each last came to.
    public func standing(project: String, role: String) throws -> [StandingCheck] {
        try store.read { try Self.standing($0, project: project, role: role) }
    }

    /// The same, in a transaction of the caller's: a timer's wake reads them in its prompt.
    static func standing(_ tx: StoreTransaction, project: String, role: String) throws -> [StandingCheck] {
        let rows = try tx.all(Engine.Routine.self, where: "project = ? AND role = ? AND state = 'active'", [.text(project), .text(role)], order: "title, id").filter { r in
            try Self.triggers(tx, r.id).contains { t in try t.enabled && Self.detail(tx, trigger: t.id).standing }
        }
        return try rows.map { r in
            let last = try tx.query("SELECT r.createdAt AS at, r.payload AS payload FROM routineRuns r JOIN routineRunDetails d ON d.run = r.id WHERE r.routine = ? AND d.source = 'standing' ORDER BY r.createdAt DESC, r.id DESC LIMIT 1",
                                    [.text(r.id)]).first
            return StandingCheck(routine: r.id, title: r.title, instructions: r.description, last: last.flatMap(Self.last))
        }
    }

    private static func last(_ row: [String: SQLValue]) -> StandingCheck.Last? {
        guard let at = date(row["at"]), case .object(let o)? = row["payload"]?.text.flatMap({ try? JSONDecoder().decode(Engine.JSON.self, from: Data($0.utf8)) }),
              case .string(let said)? = o["outcome"], let outcome = StandingCheck.Outcome(rawValue: said) else { return nil }
        var note: String?
        if case .string(let n)? = o["note"] { note = n }
        return StandingCheck.Last(at: at, outcome: outcome, note: note)
    }

    /// What a role found: a run that is over as it is written, and no task.
    public func report(_ id: String, _ outcome: StandingCheck.Outcome, note: String?, asker: RoutineAsker, run causedBy: String? = nil) throws -> Engine.RoutineRun {
        guard let routine = try routine(id) else { throw Problem("no routine \(id)") }
        guard case .role(let project, let role) = asker, project == routine.project, role == routine.role else { throw Problem("only the role that does this check says what came of it") }
        if let why = StandingCheck.problem(outcome, note: note) { throw Problem(why) }
        let at = now()
        return try store.write { tx in
            guard let t = try Self.triggers(tx, id).first(where: { try Self.detail(tx, trigger: $0.id).standing }) else { throw Problem("this routine is no standing check") }
            guard routine.state == .active, t.enabled else { throw Problem("this check is paused or put away: there is nothing to say") }
            var run = Engine.RoutineRun(id: RoutineID.make("run"), routine: id, trigger: t.id, at: at)
            run.payload = .object(["outcome": .string(outcome.rawValue), "note": note.map(Engine.JSON.string) ?? .null])
            try tx.insert(run)
            try Self.put(tx, run: run.id, RunDetail(source: .standing, fingerprint: "", revision: routine.revision, role: nil, by: asker.name, causedBy: causedBy))
            _ = try tx.move(Engine.RoutineRun.self, run.id, seen: .received, event: .complete, by: asker.name) { $0.endedAt = at }
            let result = outcome == .acted ? "acted: \(note ?? "")" : "nothing needed"
            try claim(tx, t, ["lastFiredAt": .text(EngineRowCodec.stamp(at)), "lastResult": .text(result)])
            _ = try tx.query("UPDATE routines SET lastTriggeredAt = ? WHERE id = ?", [.text(EngineRowCodec.stamp(at)), .text(id)])
            return try tx.get(Engine.RoutineRun.self, run.id) ?? run
        }
    }
}
