import Foundation
import LampBoardCore

/// The machine's recurring work on the Mac's link: what its engine holds, said
/// up when it changes, and what the person asks from the Hub, done through the
/// same `RoutineDesk` as `lampd routine`, by whoever the process is. It starts
/// nothing: a routine made from the Mac is off until it is turned on, and the
/// switch of the clock is not here.
public struct RoutineLink {

    /// What this machine's engine does when it is asked. A verb that is not here
    /// is drawn off on the screen; the lane that writes it adds it here.
    static let can: [RoutineAction.Verb] = [.list, .history, .create, .reschedule, .pause, .resume, .archive, .restore, .run, .edit, .back, .key, .test, .live, .trust, .offer, .pauseAll, .resumeAll, .call, .clock]
    /// Parts of a verb the screen asks for by name.
    static let parts = ["run.once", "create.way"]
    static let most = 500
    static let history = RoutineHistory.limit

    let paths: LampDPaths
    let asker: RoutineAsker
    let now: () -> Date
    /// This machine stops a run the Mac names (`MacToNode.stop`, D334): the screen's «Stop» is on.
    let stops: Bool

    public init(paths: LampDPaths, asker: RoutineAsker? = nil, stops: Bool = false, now: @escaping () -> Date = Date.init) {
        self.paths = paths
        self.stops = stops
        self.asker = asker ?? .current(paths: paths)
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
        var out = RoutinesWire(at: now(), can: (Self.can + (stops ? [.stop] : [])).map(\.rawValue) + Self.parts)
        guard Store.exists(paths) else { return out }
        do {
            let desk = try RoutineDesk(paths: paths, now: now)
            let shown = try desk.shown()
            let all = try desk.list(project: nil)
            out.timer = shown.isOn
            // A run received is carried out by the round, with the executor on (R03).
            let config = LampDConfig.load(paths.configFile).config
            out.carries = config.registro && config.executor
            out.calls = config.routineCalls
            out.left = max(0, all.count - Self.most)
            let kept = Set(all.suffix(Self.most).map(\.id))
            out.routines = try shown.routines.filter { kept.contains($0.id) }.map { try Self.wire($0, desk) }
            out.stopped = Set(shown.routines.filter(\.projectStopped).map(\.project)).sorted()
            out.offers = shown.offers.map { .init(id: $0.task, project: $0.project, role: $0.role, title: $0.title, cron: $0.cron, zone: TimeZone.current.identifier) }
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

    static func wire(_ r: RoutinePayload.Row, _ desk: RoutineDesk) throws -> RoutineWire {
        let recent = try desk.runs(r.id, limit: 20)
        let call = r.triggers.first { $0.address != nil && !$0.archived }
        return RoutineWire(
            id: r.id, project: r.project, title: r.title, text: r.text, role: r.role, state: .init(rawValue: r.state) ?? .paused,
            catchUp: r.catchUp == Engine.Routine.CatchUp.enqueueMissedWithCap.rawValue ? .each : .skip, busy: busy(r.concurrency), gate: gate(r.gate, r.scope),
            variables: r.variables, env: r.env, version: r.revision,
            triggers: r.triggers.filter { !$0.archived && $0.kind == "schedule" }.map { RoutineTriggerWire(id: $0.id, kind: $0.kind, on: $0.enabled, cron: $0.cron, zone: $0.zone, next: try? desk.trigger($0.id)?.nextAt) },
            last: try recent.first { $0.id != r.running?.id }.map { try run($0, desk) }, live: r.running.flatMap { live in recent.first { $0.id == live.id } }.map { try? run($0, desk) } ?? nil,
            hook: try call.map { try hook($0, desk) }, standing: r.triggers.contains { $0.standing && !$0.archived }, refused: r.refused)
    }

    static func busy(_ raw: String) -> RoutineWire.Busy {
        switch Engine.Routine.Concurrency(rawValue: raw) {
        case .skipIfActive?: return .skip
        case .alwaysEnqueue?: return .another
        default: return .join
        }
    }
    static func concurrency(_ b: RoutineWire.Busy) -> Engine.Routine.Concurrency { b == .skip ? .skipIfActive : b == .another ? .alwaysEnqueue : .coalesceIfActive }

    static func gate(_ raw: String, _ scope: String) -> RoutineWire.Gate {
        guard raw == Engine.Routine.ActivityGate.requireExternalActivity.rawValue else { return .always }
        return scope == RoutineActivity.Scope.project.rawValue ? .project : .anywhere
    }

    static let modes: [(RoutineHook.Trust, WebhookAuth.Mode)] = [(.key, .bearer), (.key, .app), (.signature, .hmac), (.github, .github), (.fireflies, .fireflies), (.nothing, .none)]

    static func hook(_ t: RoutinePayload.Trigger, _ desk: RoutineDesk) throws -> RoutineHook {
        let heard = try desk.heard(t.id)
        let test = t.testing ? heard.first { $0.word == .test } : nil
        return RoutineHook(trigger: t.id, address: "/r/\(t.address ?? "")", trust: modes.first { $0.1.rawValue == t.mode }?.0 ?? .signature, test: t.testing, lastCall: t.lastCall?.at,
                           refused: heard.filter { $0.word == .refused }.count, received: test?.at, body: test?.payload.map(body))
    }

    /// A call's values, a line each.
    static func body(_ json: Engine.JSON) -> String {
        guard case .object(let o) = json else { return text(json) }
        return o.sorted { $0.key < $1.key }.map { "\($0.key) = \(text($0.value))" }.joined(separator: "\n")
    }
    private static func text(_ json: Engine.JSON) -> String {
        if case .string(let s) = json { return s }
        return (try? JSONEncoder().encode(json)).map { String(decoding: $0.prefix(4000), as: UTF8.self) } ?? ""
    }

    static func run(_ r: Engine.RoutineRun, _ desk: RoutineDesk) throws -> RoutineRunWire {
        let shown = try desk.run(r)
        var state = state(shown.word)
        // A standing check says what came of it.
        if shown.source == RoutineDesk.Source.standing.rawValue, case .object(let o)? = r.payload, case .string(let said)? = o["outcome"] {
            state = said == StandingCheck.Outcome.acted.rawValue ? .acted : .nothingNeeded
        }
        let values = RoutineOrder(r.payload)?.variables.mapValues(\.words) ?? [:]
        let why = [.finished, .joined].contains(state) ? nil : state == .skipped ? skipped(shown.detail, r.error) : [.acted, .nothingNeeded, .failed, .notStarted].contains(state) ? shown.detail : nil
        return RoutineRunWire(id: r.id, state: state, at: r.dueAt ?? r.createdAt, ended: r.endedAt, why: why, by: r.trigger == nil ? (shown.by.isEmpty ? "hand" : shown.by) : nil, values: values, item: r.item,
                              passed: shown.passedAt, cause: shown.chain.flatMap(RoutineAncestry.words))
    }

    /// The reason alone: the page says «Skipped» beside it.
    private static func skipped(_ detail: String, _ raw: String?) -> String? {
        detail.hasPrefix("Skipped: ") ? RecurringWords.upper(String(detail.dropFirst("Skipped: ".count))) : raw
    }

    static func state(_ w: RoutineHistory.Word) -> RoutineRunWire.State {
        switch w {
        case .waiting: return .received
        case .running: return .running
        case .silent: return .silent
        case .finished: return .finished
        case .joined: return .joined
        case .skipped: return .skipped
        case .failed: return .failed
        case .notStarted: return .notStarted
        case .refused: return .refused
        case .test: return .test
        }
    }

    // MARK: asked

    /// What the person asked for, done, and what came of it.
    public func act(_ action: RoutineAction) -> RoutineAnswer {
        var answer = RoutineAnswer(ask: action.ask, routine: action.routine)
        if let problem = action.problem { answer.why = problem; return answer }
        // Said again, whole, at the link's next beat: nothing is opened to ask for it.
        if action.verb == .list { return answer }
        guard Self.can.contains(action.verb) else { answer.why = "lampd on this machine does not do this yet"; return answer }
        guard action.verb == .history || asker == .person else { answer.why = "only the person does this from the Mac"; return answer }
        do { try act(action, try RoutineDesk(paths: paths, now: now), &answer) } catch { answer.why = "\(error)" }
        return answer
    }

    private func act(_ a: RoutineAction, _ desk: RoutineDesk, _ answer: inout RoutineAnswer) throws {
        let id = a.routine ?? "", trigger = a.trigger ?? ""
        switch a.verb {
        case .history: try history(id, a.limit ?? Self.history, desk, &answer)
        case .create: try create(a, desk, &answer)
        case .edit:
            guard let d = a.draft else { return }
            _ = try desk.update(id, base: a.version, Self.change(d), asker: asker)
        case .back: answer.keys = try desk.restore(id, to: a.version ?? 0, asker: asker).keys.map(\.key).filter { !$0.isEmpty }
        case .reschedule:
            guard let t = try desk.trigger(trigger) else { throw RoutineDesk.Problem("that time is not there any more") }
            answer.routine = t.routine
            // The store keeps seconds, and a line does too: one second apart is the same moment.
            if let seen = a.seen, let next = t.nextAt, abs(seen.timeIntervalSince(next)) > 1 { throw RoutineDesk.Problem("it changed meanwhile: read it again") }
            _ = try desk.reschedule(t.id, cron: a.cron ?? "", label: t.label ?? "", fallbackZone: t.timezone ?? "UTC")
        case .pause, .resume, .archive, .restore:
            guard let event = RoutineState.Event(rawValue: a.verb.rawValue) else { return }
            _ = try desk.move(id, event, by: asker.name)
        case .pauseAll, .resumeAll: answer.moved = try desk.pauseAll(project: nil, a.verb == .pauseAll, by: asker.name).map(\.id)
        case .run:
            let once = RoutineDesk.Once(given: (a.values ?? [:]).mapValues { .text($0) }, role: a.role, alsoSay: a.say)
            // The question's name is the run's key: a line sent twice is one run.
            answer.runs = [try Self.run(try desk.fire(id, key: "mac-" + a.ask, once: once, by: asker.name), desk)]
        case .key: answer.keys = [try desk.rotate(trigger, by: asker.name).key]
        case .test, .live: _ = try desk.test(trigger, a.verb == .test, by: asker.name)
        case .trust:
            guard let mode = Self.modes.first(where: { $0.0 == a.trust })?.1 else { return }
            try desk.rehook(trigger, mode: mode, asker: asker)
        case .offer: try offer(a, desk, &answer)
        // The person's word, from the Mac they came in by (D300): the desk refuses anybody else.
        case .clock: try desk.turn(a.yes == true, by: asker)
        case .call:
            let sent = try desk.sendTest(trigger, asker: asker)
            if sent.status >= 400 { throw RoutineDesk.Problem(sent.body) }
        case .list, .stop: answer.why = "lampd on this machine does not do this yet"
        }
    }

    private func history(_ id: String, _ limit: Int, _ desk: RoutineDesk, _ answer: inout RoutineAnswer) throws {
        var runs = try desk.runs(id, limit: limit + 1).map { try Self.run($0, desk) }
        for t in try desk.triggers(id) where t.kind == .webhook {
            runs += try desk.heard(t.id, limit: limit + 1).enumerated().map { n, h in
                RoutineRunWire(id: "\(t.id)-call-\(n)", state: h.word == .test ? .test : .refused, at: h.at, ended: h.at, why: h.why)
            }
        }
        // A standing check that woke and said nothing: a line of its own, of no run.
        runs += try desk.page(id).history.filter { $0.word == .silent }.map { RoutineRunWire(id: $0.id, state: .silent, at: $0.at, ended: $0.ended, why: $0.detail) }
        runs.sort { ($0.at, $0.id) > ($1.at, $1.id) }
        answer.runs = Array(runs.prefix(limit))
        answer.more = runs.count > limit
        answer.changes = try desk.page(id).revisions.map { r in
            RoutineChange(revision: r.n, what: r.summary, by: r.by, at: r.at, lines: r.changes)
        }
    }

    private func offer(_ a: RoutineAction, _ desk: RoutineDesk, _ answer: inout RoutineAnswer) throws {
        guard let task = a.offer else { return }
        guard a.yes == true else { return try desk.decline(task, asker: asker) }
        guard let offered = desk.task(task) else { throw RoutineDesk.Problem("that task is not there any more") }
        answer.routine = try desk.accept(offered, zone: a.zone ?? "UTC", asker: asker).id
    }

    static func change(_ d: RoutineDraftWire) -> RoutineDesk.Change {
        var c = RoutineDesk.Change()
        c.title = d.title
        c.text = .some(d.text.isEmpty ? nil : d.text)
        c.role = .some(d.role)
        c.concurrency = concurrency(d.busy)
        c.catchUp = d.catchUp
        c.gate = d.gate == .always ? .always : .requireExternalActivity
        c.scope = d.gate == .anywhere ? .everywhere : .project
        c.declared = d.variables
        c.env = d.env
        // One with no time of its own keeps having none: what calls it is not a time.
        if let cron = d.cron { c.schedule = .some(Schedule(cron: cron, zone: d.zone ?? "")) }
        return c
    }

    /// Made whole, and off. Everything is looked at before anything is written;
    /// what is kept when its time could not be is said.
    private func create(_ a: RoutineAction, _ desk: RoutineDesk, _ answer: inout RoutineAnswer) throws {
        guard let d = a.draft else { return }
        if let cron = d.cron {
            let clock = try CronClock(Cron(cron), zone: d.zone ?? "")
            guard try clock.next(after: now()) != nil else { throw RoutineDesk.Problem("\(cron) never comes") }
            try RoutineVariables.checkForSchedule(RoutineVariables.synced([d.title, d.text], existing: d.variables))
        }
        if let role = d.role, let why = try desk.unassignable(d.project, role) { throw RoutineDesk.Problem(why) }
        let made = try desk.create(project: d.project, title: d.title, text: d.text.isEmpty ? nil : d.text, role: d.role, catchUp: d.catchUp,
                                   inputs: RoutineInputs(declared: d.variables, env: d.env), by: asker.name)
        answer.routine = made.id
        if made.state == .active { _ = try desk.move(made.id, .pause, by: asker.name) }
        do {
            if d.busy != .join || d.gate != .always { _ = try desk.update(made.id, base: nil, Self.change(d), asker: asker) }
            else if let cron = d.cron { _ = try desk.schedule(made.id, cron: cron, zone: d.zone ?? "", label: nil) }
        } catch {
            answer.kept = ["text"]
            answer.missing = ["time"]
            answer.why = "\(error)"
        }
    }
}
