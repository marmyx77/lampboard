import Foundation
import LampBoardCore

/// The routines as a screen reads them (`RoutinePayload`), and what is done to many.
extension RoutineDesk {

    static let next = 5

    public func shown(project: String? = nil, filter: RoutinePayload.Filter? = nil) throws -> RoutinePayload.List {
        // A routine put away with its project by Forget (item 106) leaves Routines; its history stays in the store.
        // Forgotten is no team any more and stopped, as `lampd forget` leaves it: an archived routine of any
        // other project is still listed.
        let teams = TeamsConfig.load(paths.teamsFile).projects, switches = RegistroSwitches(paths: paths)
        let kept = try list(project: project).filter {
            $0.state != .archived || teams[$0.project] != nil || !switches.projectStopped($0.project)
        }
        let rows = try kept.map(row).filter { filter?.matches($0) ?? true }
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
        if try triggers(id).contains(where: { try detail(trigger: $0.id).standing }) { history += try silent(routine) }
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
                                  isNotFine: refusedCall || (recent.first?.passedAt == nil && [.failed, .notStarted].contains(recent.first?.word)))
    }

    /// The wakes of its role that ended with nothing said of this check (R18).
    private func silent(_ r: Engine.Routine) throws -> [RoutinePayload.Run] {
        guard let role = r.role, let stand = try triggers(r.id).first(where: { try detail(trigger: $0.id).standing }) else { return [] }
        let (woke, said) = try store.read { tx in
            (try tx.query("SELECT id, startedAt, endedAt FROM runs WHERE project = ? AND role = ? AND endedAt IS NOT NULL AND startedAt >= ? ORDER BY startedAt DESC LIMIT 50",
                          [.text(r.project), .text(role), .text(EngineRowCodec.stamp(stand.createdAt))]),
             try tx.query("SELECT createdAt FROM routineRuns WHERE \"trigger\" = ?", [.text(stand.id)]).compactMap { Self.date($0["createdAt"]) })
        }
        return woke.compactMap { row in
            guard let id = row["id"]?.text, let from = Self.date(row["startedAt"]), let to = Self.date(row["endedAt"]), !said.contains(where: { $0 >= from && $0 <= to }) else { return nil }
            return RoutinePayload.Run(id: "silent-" + id, word: .silent, detail: "It woke and said nothing about it", at: to, due: nil, ended: to, source: Source.standing.rawValue, label: nil, by: "\(r.project)/\(role)",
                                      role: nil, item: nil, into: nil, causedBy: id, payload: nil)
        }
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
                                  item: r.item, into: r.into, causedBy: detail?.causedBy, passedAt: detail?.passedAt, payload: order?.payload,
                                  chain: detail?.causedBy != nil || detail?.source == .api ? ancestry(r.id) : nil)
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

extension RoutineDesk {

    /// A team's recurring task, made a routine with its schedules (F20): paused when
    /// its file says so or nobody does it.
    public func bring(_ r: TeamRoutine, project: String, by: String) throws -> Engine.Routine {
        var made = try create(project: project, title: r.title, text: r.text, role: r.paused ? r.role : r.role, catchUp: r.catchUp, inputs: RoutineInputs(declared: r.variables), by: by)
        var change = Change()
        (change.concurrency, change.priority) = (r.concurrency, r.priority)
        made = try update(made.id, base: nil, change, asker: .person).routine
        for s in r.schedules { _ = try schedule(made.id, cron: s.cron, zone: s.zone, label: s.label) }
        if r.paused, made.state == .active { made = try move(made.id, .pause, by: by) }
        return made
    }

    /// The routines of a project as a team's tasks: what travels with it (F20).
    public func exported(_ project: String) throws -> [(slug: String, text: String)] {
        try list(project: project).filter { $0.state != .archived }.map { r in
            let schedules = try triggers(r.id).compactMap { t -> Schedule? in
                guard t.kind == .schedule, let cron = t.cron, let zone = t.timezone else { return nil }
                return Schedule(cron: cron, zone: zone, label: t.label)
            }
            return (TeamRoutine.slug(r.title), TeamRoutine.task(r, schedules: schedules, project: project))
        }
    }
}
