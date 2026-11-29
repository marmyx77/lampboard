import Foundation
import LampBoardCore

/// The routines as a screen reads them (`RoutinePayload`), and what is done to many.
extension RoutineDesk {

    static let next = 5

    public func shown(project: String? = nil, filter: RoutinePayload.Filter? = nil) throws -> RoutinePayload.List {
        let rows = try list(project: project).map(row).filter { filter?.matches($0) ?? true }
        return RoutinePayload.List(isOn: try switchState().isOn, at: now(), routines: rows, offers: try offers(project: project))
    }

    public func page(_ id: String) throws -> RoutinePayload.Page {
        guard let routine = try routine(id) else { throw Problem("no routine \(id)") }
        var history = try runs(id).map(run)
        for t in try triggers(id) where t.kind == .webhook {
            history += try heard(t.id).enumerated().map { n, h in
                RoutinePayload.Run(id: "\(t.id)-call-\(n)", word: h.word, detail: h.word == .test ? "Received, nothing started" : h.why ?? "", at: h.at, due: nil, ended: h.at, source: Source.webhook.rawValue,
                                   label: RoutineHistory.label(t.label, kind: t.kind.rawValue), by: "call", role: nil, item: nil, into: nil, causedBy: nil, payload: h.payload)
            }
        }
        history = Array(history.sorted { ($0.at, $0.id) > ($1.at, $1.id) }.prefix(RoutineHistory.limit))
        let all = try revisions(id)
        let shown = all.enumerated().map { i, r in
            RoutinePayload.Revision(n: r.n, summary: r.summary, by: r.by, at: r.at, restoredFrom: r.restoredFrom,
                                    changes: RoutineSnapshot.changes(from: i + 1 < all.count ? all[i + 1].snapshot : nil, to: r.snapshot))
        }
        return RoutinePayload.Page(isOn: try switchState().isOn, at: now(), routine: try row(routine), history: history, revisions: shown)
    }

    // MARK: the pieces

    func row(_ r: Engine.Routine) throws -> RoutinePayload.Row {
        let at = now()
        let (triggers, scope) = try store.read { tx in
            (try Self.triggers(tx, r.id).map { ($0, try Self.detail(tx, trigger: $0.id)) }, try Self.scope(tx, r.id))
        }
        let shown = triggers.map { t, d -> RoutinePayload.Trigger in
            let moments = t.kind == .schedule ? (try? CronClock(Cron(t.cron ?? ""), zone: t.timezone ?? "").next(Self.next, after: at)) ?? [] : []
            return RoutinePayload.Trigger(t, archived: d.archivedAt != nil, next: moments, standing: d.standing, address: d.publicId, mode: d.mode?.rawValue, window: d.replayWindow,
                                          testing: d.testing, lastCall: d.lastDelivery)
        }
        let kind: RoutinePayload.Kind = triggers.contains { $0.0.kind == .schedule } ? .time : triggers.contains { $0.1.publicId != nil } ? .call : triggers.contains { $0.1.standing } ? .standing : .none
        let recent = try runs(r.id, limit: 20).map(run)
        let stopped = RegistroSwitches(paths: paths).stopped(project: r.project)
        let fires = r.state == .active && !r.isDraft && !stopped
        let next = fires ? triggers.filter { $0.0.enabled && $0.0.kind == .schedule }.compactMap { $0.0.nextAt.map { max($0, at) } }.min() : nil
        let refusedCall = triggers.contains { $0.1.lastDelivery?.status == .rejected }
        return RoutinePayload.Row(r, kind: kind, refused: r.isDraft ? nil : try unassignable(r.project, r.role), projectStopped: stopped, scope: scope, triggers: shown, next: next,
                                  last: recent.first { $0.word != .running }, running: recent.first { $0.word == .running },
                                  isNotFine: refusedCall || [.failed, .notStarted].contains(recent.first?.word))
    }

    func run(_ r: Engine.RoutineRun) throws -> RoutinePayload.Run {
        let (detail, trigger, live, variables) = try store.read { tx in
            (try Self.detail(tx, run: r.id), try r.trigger.flatMap { try tx.get(Engine.RoutineTrigger.self, $0) }, try r.item.map { try Self.item(tx, $0) == .live } ?? false,
             RoutineInputs(try tx.get(Engine.Routine.self, r.routine)?.variables).declared)
        }
        let order = RoutineOrder(r.payload)
        var line = RoutineHistory.subtitle(state: r.state, reason: r.error, values: order?.variables, variables: variables)
        if detail?.source == .standing, case .object(let o)? = r.payload {
            if case .string(let note)? = o["note"] { line = note } else if case .string(let said)? = o["outcome"] { line = said.replacingOccurrences(of: "_", with: " ") }
        }
        return RoutinePayload.Run(id: r.id, word: RoutineHistory.word(r.state, item: r.item, live: live), detail: line, at: r.createdAt, due: r.dueAt, ended: r.endedAt,
                                  source: (detail?.source ?? .manual).rawValue, label: RoutineHistory.label(trigger?.label, kind: trigger?.kind.rawValue), by: detail?.by ?? "", role: detail?.role,
                                  item: r.item, into: r.into, causedBy: detail?.causedBy, payload: order?.payload)
    }

    // MARK: many at once (R25)

    /// Every one that is on paused, or every one this paused on again: one the
    /// person paused alone stays paused.
    public func pauseAll(project: String?, _ pause: Bool, by: String) throws -> [Engine.Routine] {
        let mark = "all"
        let rows = try list(project: project)
        let byAll = try store.read { tx in Set(try tx.query("SELECT name FROM routineSwitches WHERE name LIKE 'all:%' AND isOn = 1").compactMap { $0["name"]?.text?.dropFirst(mark.count + 1) }.map(String.init)) }
        var out: [Engine.Routine] = []
        for r in rows where pause ? r.state == .active : (r.state == .paused && byAll.contains(r.id)) {
            guard let moved = try? move(r.id, pause ? .pause : .resume, by: by) else { continue }
            out.append(moved)
            try store.write { tx in
                _ = try tx.query("INSERT OR REPLACE INTO routineSwitches (name, isOn, \"by\", at) VALUES (?, ?, ?, ?)", [.text("\(mark):\(r.id)"), .int(pause ? 1 : 0), .text(by), .text(EngineRowCodec.stamp(tx.at))])
            }
        }
        return out
    }

    /// A copy, paused and with no trigger: it is the person's to turn on.
    public func duplicate(_ id: String, by: String) throws -> Engine.Routine {
        guard let r = try routine(id) else { throw Problem("no routine \(id)") }
        let made = try create(project: r.project, title: String((r.title + ", copy").prefix(200)), text: r.description, role: r.role, catchUp: r.catchUp == .enqueueMissedWithCap ? .each : .skip,
                              inputs: RoutineInputs(r.variables), by: by)
        return try move(made.id, .pause, by: by)
    }
}
