// Ported from Paperclip (github.com/paperclipai/paperclip),
// server/src/services/routines.ts, `tickScheduledTriggers`, `runRoutine` and
// `recordSuppressedAutomaticRun`, at dadbc495. MIT, Copyright (c) 2025 Paperclip AI.
// Changed: received here, carried out apart; a clock that went back is caught up with.
// See Ported/PAPERCLIP.md.
import Foundation
import LampBoardCore

extension RoutineDesk {

    /// What a firing is of, for one time.
    public struct Once: Sendable {
        public var given: [String: RoutineValue] = [:]
        /// Another role, and words beside its own (R17).
        public var role: String?
        public var alsoSay: String?
        public init(given: [String: RoutineValue] = [:], role: String? = nil, alsoSay: String? = nil) {
            self.given = given
            self.role = role
            self.alsoSay = alsoSay
        }
    }

    // MARK: asked for

    /// One asked for: the same key, by the same one, is the same run (R10).
    public func fire(_ id: String, key: String?, once: Once = Once(), source: Source = .manual, by: String, causedBy: String? = nil) throws -> Engine.RoutineRun {
        guard let routine = try routine(id) else { throw Problem("no routine \(id)") }
        guard routine.state != .archived else { throw Problem("an archived routine does not run") }
        if let key, key.isEmpty || key.utf8.count > 200 { throw Problem("a key is one to two hundred letters") }
        let role = once.role ?? routine.role
        try assignable(routine.project, role)
        let at = now()
        // The same request is the same run, whatever it was asked with, and whichever way.
        let kept = key.map { "\(by)\n\($0)" }
        if let kept, let had = try store.read({ try $0.all(Engine.RoutineRun.self, where: "routine = ? AND idempotencyKey = ?", [.text(id), .text(kept)]).first }) { return had }
        var order = try RoutineOrder.make(routine, given: once.given, now: at)
        if let more = once.alsoSay?.trimmingCharacters(in: .whitespacesAndNewlines), !more.isEmpty { order.text = [order.text, more].compactMap { $0 }.joined(separator: "\n\n") }
        var run = Engine.RoutineRun(id: RoutineID.make("run"), routine: id, idempotencyKey: kept, at: at)
        run.payload = order.json
        let made = run
        let detail = RunDetail(source: source, fingerprint: RoutineConcurrency.Work(project: routine.project, role: role, order: order, revision: routine.revision, causedBy: causedBy).fingerprint,
                               revision: routine.revision, role: once.role, by: by, causedBy: causedBy)
        return try store.write { tx in
            if let kept, let had = try tx.all(Engine.RoutineRun.self, where: "routine = ? AND idempotencyKey = ?", [.text(id), .text(kept)]).first { return had }
            try tx.insert(made)
            try Self.put(tx, run: made.id, detail)
            return made
        }
    }

    public func fire(_ id: String, key: String?, given: [String: RoutineValue], by: String) throws -> Engine.RoutineRun {
        try fire(id, key: key, once: Once(given: given), by: by)
    }

    // MARK: by the clock

    public struct Ticked: Equatable, Sendable {
        public var received: [Engine.RoutineRun] = []
        public var skipped: [Engine.RoutineRun] = []
        public var broken: [String] = []
        /// Somebody else had them.
        public var lost: [String] = []
        /// The clock had gone back: they wait for their next moment as it is now.
        public var rearmed: [String] = []
        public init() {}
        public var isEmpty: Bool { self == Ticked() }
    }

    /// Every schedule that is due: claimed, and its runs received, in one
    /// transaction each. Who lost the claim writes nothing. Nothing is started.
    /// - Parameters:
    ///   - only: how many triggers at most; the rest are due at the next look.
    ///   - suppressed: why nothing by the clock is carried out now, when it is not.
    public func tick(only: Int = 100, suppressed: String? = nil, activity: (Engine.Routine, Date) -> [RoutineActivity.Entry] = { _, _ in [] }) throws -> Ticked {
        let at = now()
        var out = Ticked()
        try rearm(at, &out)
        let due = try store.read { tx in
            try tx.all(Engine.RoutineTrigger.self, where: "enabled = 1 AND kind = 'schedule' AND nextAt IS NOT NULL AND nextAt <= ? AND \(Self.kept)",
                       [.text(EngineRowCodec.stamp(at))], order: "nextAt, createdAt, id")
        }
        for trigger in due.prefix(only) {
            guard let routine = try routine(trigger.routine) else { continue }
            let stopped = RegistroSwitches(paths: paths).stopped(project: routine.project)
            switch RoutineTick.decide(routine, trigger, now: at, stopped: stopped || suppressed != nil) {
            case .wait: continue
            case .broken(let why): out.broken.append("\(trigger.id): \(why)")
            case .fire(let ticks, let next, let skipped):
                var reason = skipped == nil ? nil : suppressed ?? "stopped"
                if reason == nil, try quiet(routine, at, activity) { reason = "no_external_activity" }
                try receive(routine, trigger, reason == nil ? ticks : [ticks[0]], next, reason, at, &out)
            }
        }
        return out
    }

    /// The machine's clock was ahead and went back: what waits for a moment worked
    /// out then would wait for ever. It waits for the next one as the clock is now;
    /// what ran already does not run twice (its moment and its trigger are one run).
    private func rearm(_ at: Date, _ out: inout Ticked) throws {
        let ahead = try store.read { tx in
            try tx.all(Engine.RoutineTrigger.self, where: "enabled = 1 AND kind = 'schedule' AND nextAt IS NOT NULL AND lastFiredAt > ? AND \(Self.kept)",
                       [.text(EngineRowCodec.stamp(at.addingTimeInterval(60)))])
        }
        for t in ahead {
            guard let seen = t.nextAt, let cron = t.cron, let next = (try? CronClock(Cron(cron), zone: t.timezone ?? "").next(after: at)) ?? nil, next < seen else { continue }
            let won = try store.write { tx in
                try tx.claim(Engine.RoutineTrigger.self, t.id, column: "nextAt", seen: Self.stamp(seen), set: ["nextAt": Self.stamp(next), "lastFiredAt": Self.stamp(at), "lastResult": .text("the clock went back")], by: "tick")
            }
            if won { out.rearmed.append(t.id) }
        }
    }

    /// It fires only when something happened, and nothing did (R06).
    private func quiet(_ routine: Engine.Routine, _ at: Date, _ activity: (Engine.Routine, Date) -> [RoutineActivity.Entry]) throws -> Bool {
        guard routine.activityGate == .requireExternalActivity else { return false }
        let (last, own, scope) = try store.read { tx in
            // The last one carried out, or still to be: a skipped one, and one that joined, open no new window.
            (try tx.all(Engine.RoutineRun.self, where: "routine = ? AND state NOT IN ('skipped', 'coalesced')", [.text(routine.id)], order: "createdAt DESC, id DESC").first?.createdAt,
             Set(try tx.query("SELECT item FROM routineRuns WHERE routine = ? AND item IS NOT NULL", [.text(routine.id)]).compactMap { $0["item"]?.text }), try Self.scope(tx, routine.id))
        }
        guard let last else { return false }
        return !RoutineActivity.gate(last: last, now: at, project: routine.project, scope: scope, own: own, role: routine.role, activity(routine, last)).fire
    }

    private func receive(_ routine: Engine.Routine, _ trigger: Engine.RoutineTrigger, _ ticks: [Date], _ next: Date?, _ skipped: String?, _ at: Date, _ out: inout Ticked) throws {
        let runs = ticks.map { due -> (run: Engine.RoutineRun, detail: RunDetail) in
            var run = Engine.RoutineRun(id: RoutineID.make("run"), routine: routine.id, trigger: trigger.id, dueAt: due, at: at)
            var fingerprint = ""
            do {
                let order = try RoutineOrder.make(routine, now: due)
                run.payload = order.json
                fingerprint = RoutineConcurrency.Work(project: routine.project, role: routine.role, order: order, revision: routine.revision).fingerprint
            } catch { run.error = "\(error)" }
            return (run, RunDetail(source: .schedule, fingerprint: fingerprint, revision: routine.revision, role: nil, by: "routine", causedBy: nil))
        }
        var written: [Engine.RoutineRun] = []
        var paused = false
        let won = try store.write { tx -> Bool in
            written = []
            // Paused or put away since it was read: its moment is not taken (T-R03).
            guard try tx.get(Engine.Routine.self, routine.id)?.state == .active else {
                paused = true
                return false
            }
            let set: [String: SQLValue] = ["nextAt": Self.stamp(next), "lastFiredAt": Self.stamp(at), "lastResult": .text(skipped.map { "skipped: \($0)" } ?? "received \(runs.count)")]
            guard try tx.claim(Engine.RoutineTrigger.self, trigger.id, column: "nextAt", seen: Self.stamp(trigger.nextAt), set: set, by: "tick") else { return false }
            for (run, detail) in runs {
                // A moment this trigger had already: the clock went back over it.
                guard try tx.query("SELECT 1 FROM routineRuns WHERE \"trigger\" = ? AND dueAt = ?", [.text(trigger.id), Self.stamp(run.dueAt)]).isEmpty else { continue }
                try tx.insert(run)
                try Self.put(tx, run: run.id, detail)
                written.append(run)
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
            if !paused { out.lost.append(trigger.id) }
            return
        }
        for run in written { if skipped != nil || run.error != nil { out.skipped.append(run) } else { out.received.append(run) } }
    }
}
