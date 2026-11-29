import Foundation
import LampBoardCore

/// The machine's recurring work on the Mac's link: what its engine holds, said
/// up when it changes, and what the person asks from the Hub, done through the
/// same `RoutineDesk` as `lampd routine`. It starts nothing: a routine made from
/// the Mac is off until it is turned on, and a run asked for is received and waits.
public struct RoutineLink {

    /// What this machine's engine does when it is asked. A verb that is not here
    /// is drawn off on the screen; the lane that writes it adds it here.
    static let can: [RoutineAction.Verb] = [.list, .history, .create, .reschedule, .pause, .resume, .archive, .restore, .run]
    static let most = 500
    static let history = 50

    let paths: LampDPaths
    let now: () -> Date

    public init(paths: LampDPaths, now: @escaping () -> Date = Date.init) {
        self.paths = paths
        self.now = now
    }

    // MARK: said

    /// What changes when the engine's store does: never opened to look at it.
    public func signature() -> String {
        [Store.file(paths), Store.file(paths) + "-wal", paths.teamsFile, paths.stopFile].map { path -> String in
            let a = try? FileManager.default.attributesOfItem(atPath: path)
            return "\((a?[.size] as? NSNumber)?.intValue ?? -1):\((a?[.modificationDate] as? Date)?.timeIntervalSince1970 ?? 0)"
        }.joined(separator: "|")
    }

    /// The whole, as it is now. A machine whose store was never made has none.
    public func wire() -> RoutinesWire {
        var out = RoutinesWire(at: now(), can: Self.can.map(\.rawValue))
        guard Store.exists(paths) else { return out }
        do {
            let desk = try RoutineDesk(paths: paths, now: now)
            let all = try desk.list(project: nil)
            out.left = max(0, all.count - Self.most)
            out.routines = try all.suffix(Self.most).map { try Self.wire($0, desk) }
            let switches = RegistroSwitches(paths: paths)
            out.stopped = Set(all.map(\.project)).filter { switches.stopped(project: $0) }.sorted()
        } catch {
            out.broken = "\(error)"
        }
        return out
    }

    /// The wire as a line that fits: fewer routines, by half, until it does.
    public func line() -> String? {
        var wire = wire()
        while true {
            if let text = MacNodeLink.encode(NodeToMac(routines: wire, at: wire.at)) { return text }
            guard wire.routines.count > 1 else { return nil }
            let half = wire.routines.count / 2
            wire.left += wire.routines.count - half
            wire.routines = Array(wire.routines.suffix(half))
        }
    }

    static func wire(_ r: Engine.Routine, _ desk: RoutineDesk) throws -> RoutineWire {
        let inputs = RoutineInputs(r.variables)
        let last = try desk.runs(r.id, limit: 20)
        return RoutineWire(
            id: r.id, project: r.project, title: r.title, text: r.description, role: r.role, state: state(r.state),
            catchUp: r.catchUp == .enqueueMissedWithCap ? .each : .skip, busy: busy(r.concurrency),
            gate: r.activityGate == .always ? .always : .project, variables: inputs.declared, env: inputs.env, version: r.version,
            triggers: try desk.triggers(r.id).map { RoutineTriggerWire(id: $0.id, kind: $0.kind.rawValue, on: $0.enabled, cron: $0.cron, zone: $0.timezone, next: $0.nextAt) },
            last: last.first.map(run), live: last.first { $0.state == .itemCreated && $0.endedAt == nil }.map(run))
    }

    static func state(_ s: RoutineState) -> RoutineWire.State {
        switch s {
        case .active: return .active
        case .paused: return .paused
        case .archived: return .archived
        }
    }

    static func busy(_ c: Engine.Routine.Concurrency) -> RoutineWire.Busy {
        switch c {
        case .coalesceIfActive: return .join
        case .skipIfActive: return .skip
        case .alwaysEnqueue: return .another
        }
    }

    static func run(_ r: Engine.RoutineRun) -> RoutineRunWire {
        let state: RoutineRunWire.State
        switch r.state {
        case .received: state = .received
        case .coalesced: state = .joined
        case .skipped: state = .skipped
        case .itemCreated: state = r.endedAt == nil ? .running : .finished
        case .completed: state = .finished
        case .failed: state = r.item == nil ? .notStarted : .failed
        }
        let values = RoutineOrder(r.payload)?.variables.mapValues(\.words) ?? [:]
        return RoutineRunWire(id: r.id, state: state, at: r.dueAt ?? r.createdAt, ended: r.endedAt, why: r.error,
                              by: r.trigger == nil ? "hand" : nil, values: values, item: r.item)
    }

    // MARK: asked

    /// What the person asked for, done, and what came of it.
    public func act(_ action: RoutineAction) -> RoutineAnswer {
        var answer = RoutineAnswer(ask: action.ask, routine: action.routine)
        if let problem = action.problem { answer.why = problem; return answer }
        // Said again, whole, at the link's next beat: nothing is opened to ask for it.
        if action.verb == .list { return answer }
        guard Self.can.contains(action.verb) else { answer.why = "lampd on this machine does not do this yet"; return answer }
        do { try act(action, try RoutineDesk(paths: paths, now: now), &answer) } catch { answer.why = "\(error)" }
        return answer
    }

    private func act(_ a: RoutineAction, _ desk: RoutineDesk, _ answer: inout RoutineAnswer) throws {
        let id = a.routine ?? ""
        switch a.verb {
        case .history:
            let limit = a.limit ?? Self.history
            let runs = try desk.runs(id, limit: limit + 1)
            answer.runs = runs.prefix(limit).map(Self.run)
            answer.more = runs.count > limit
        case .create: try create(a, desk, &answer)
        case .reschedule:
            guard let t = try desk.trigger(a.trigger ?? "") else { throw RoutineDesk.Problem("that time is not there any more") }
            answer.routine = t.routine
            // The store keeps seconds, and a line does too: one second apart is the same moment.
            if let seen = a.seen, let next = t.nextAt, abs(seen.timeIntervalSince(next)) > 1 { throw RoutineDesk.Problem("it changed meanwhile: read it again") }
            _ = try desk.reschedule(t.id, cron: a.cron ?? "", label: t.label ?? "", fallbackZone: t.timezone ?? "UTC")
        case .pause, .resume, .archive, .restore:
            guard let event = RoutineState.Event(rawValue: a.verb.rawValue) else { return }
            _ = try desk.move(id, event, by: "you")
        case .run:
            let given = (a.values ?? [:]).mapValues { RoutineValue.text($0) }
            // The question's name is the run's key: a line sent twice is one run.
            answer.runs = [Self.run(try desk.fire(id, key: "mac-" + a.ask, given: given, by: "you"))]
        case .list: break
        case .edit, .stop, .back, .key, .test, .live, .call, .offer: answer.why = "lampd on this machine does not do this yet"
        }
    }

    /// Made whole, and off. Everything is looked at before anything is written;
    /// what is kept when its time could not be is said.
    private func create(_ a: RoutineAction, _ desk: RoutineDesk, _ answer: inout RoutineAnswer) throws {
        guard let d = a.draft else { return }
        let inputs = RoutineInputs(declared: d.variables, env: d.env)
        if let cron = d.cron {
            let clock = try CronClock(Cron(cron), zone: d.zone ?? "")
            guard try clock.next(after: now()) != nil else { throw RoutineDesk.Problem("\(cron) never comes") }
            try RoutineVariables.checkForSchedule(RoutineVariables.synced([d.title, d.text], existing: d.variables))
        }
        let made = try desk.create(project: d.project, title: d.title, text: d.text.isEmpty ? nil : d.text, role: d.role, catchUp: d.catchUp, inputs: inputs, by: "you")
        answer.routine = made.id
        if made.state == .active { _ = try desk.move(made.id, .pause, by: "you") }
        guard let cron = d.cron else { return }
        do {
            _ = try desk.schedule(made.id, cron: cron, zone: d.zone ?? "", label: nil)
        } catch {
            answer.kept = ["text"]
            answer.missing = ["time"]
            answer.why = "\(error)"
        }
    }
}
