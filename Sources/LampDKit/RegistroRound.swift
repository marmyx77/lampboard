import Foundation
import LampBoardCore

/// What the service does for the Registro every two minutes, when the person
/// turned it on (`registro` in the configuration): the net over the new turns,
/// the rules of time (a role proposal left a week becomes «Not now»), and each
/// deadline that fell (held, or run by the minimal executor in the projects of
/// `deadlines`), the answers still to carry to the agents that asked
/// (`AnswerCourier`), and with `executor` on, the teams of `teams` and the
/// deferred tasks whose answers are all in (`TeamWaker`).
public struct RegistroRound {

    public static let every: TimeInterval = 120

    public let paths: LampDPaths
    /// The teams' part of the round, with the executor on; nil builds the
    /// live one (`systemd-run`). Injected by the tests.
    public var waker: TeamWaker?
    public init(paths: LampDPaths, waker: TeamWaker? = nil) {
        self.paths = paths
        self.waker = waker
    }

    /// The events of one round, already appended; the collector's memory saved.
    @discardableResult
    public func run(now: Date) throws -> [RegistroEvent] {
        // What the engine posted and a killed process did not write.
        if Store.exists(paths) { _ = try? Store.open(paths).flush() }
        AgentGrants(paths: paths).seed(now: now)
        let store = RegistroStore(paths: paths)
        let read = store.load()
        let state = RegistroState(events: read.events)
        var open: [String: [(key: String, title: String)]] = [:]
        for entry in state.all where entry.isOpen && entry.item.kind == .problem {
            if let key = entry.item.identityKey { open[entry.item.owner.project, default: []].append((key, entry.item.title)) }
        }
        let teams = TeamsConfig.load(paths.teamsFile)
        CostsCommand.round(paths: paths, teams: teams, now: now)
        BudgetRound.live(paths: paths, waker: waker).run()
        let collector = RegistroCollect(paths: paths)
        let (captured, memory) = collector.scan(now: now, open: open, asked: { state.asked(by: $0, at: $1) }, memory: collector.loadMemory())
        // What the net found goes the way a role's own write goes: in an Org
        // chart team, to the director (finding 10).
        var events = captured.map { event -> RegistroEvent in
            guard case .created(let item) = event.change, let team = teams.projects[item.owner.project] else { return event }
            switch RegistroRouting.admit(item, mode: team.mode, director: team.director) {
            case .accepted(let accepted): return RegistroEvent(at: event.at, .created(accepted))
            case .toDirector(let blocked): return RegistroEvent(at: event.at, .created(blocked))
            }
        }
        events += RegistroUnreadable.events(skipped: read.skipped, newer: read.skipped > 0 ? store.newer() : 0, state: state, now: now)
        events += RegistroSweep.due(state, now: now)
        events += directors(state, teams: teams, now: now)
        events += TaskExecutor.stalled(paths, now: now)
        try store.append(events)
        try collector.save(memory)
        // The answers whose agent had no running session, or whose box refused:
        // carried now if it runs (§7). Looked at here, never polled. Before the
        // teams: an answer a live session took is not carried again by a resume.
        events += AnswerCourier(paths: paths).run(now: now)
        // The requests whose item another road closed.
        _ = try? RequestDesk(paths: paths).reconcile(store.state(), now: now)
        _ = try? RequestDesk(paths: paths).closeWithTask(store.state(), now: now)
        _ = try? RequestDesk(paths: paths).cancelForGone(now: now)
        // A confirmation that only asks to merge, said yes to once its pull requests are (A-I29).
        _ = try? MergedConfirmations.live(paths: paths).sweep(now: now)
        _ = try? RequestDesk(paths: paths).supersede(store.state(), now: now)
        _ = try? RequestDesk(paths: paths).markMoved(store.state())
        _ = try? DecisionDesk(paths: paths).freeWaiting(store.state(), now: now)
        // The choices left half done, and the ones nobody made in time.
        _ = try? DecisionDesk(paths: paths).recover(now: now)
        _ = try? DecisionDesk(paths: paths).sweepAll(now: now)
        // Whether what was delivered was taken up, and what its turn ended on.
        events += ItemPickup(paths: paths).run(now: now)
        ItemFiles(paths: paths).sweep(store.state(), now: now)
        // The roles' lives, but for the test, which spends (D230).
        RoleHireDesk.round(paths: paths, now: now)
        RoleKeeper.round(paths: paths, now: now)
        TeamEdits.round(paths: paths, now: now)
        // Ask-first actions past their hour, or cut while they ran: settled, never run again (A-I30).
        _ = try? AskFirstDesk(paths: paths).seal()
        _ = try? AskFirstDesk(paths: paths).sweep()
        // Old cards move up the ladder, never vanish (A-A06).
        events += AttentionEscalation.round(paths: paths, now: now)
        let config = LampDConfig.load(paths.configFile).config
        let switches = RegistroSwitches(paths: paths)
        // The routines, when the person turned them on; off, it does not look (D300).
        // Before the teams: a run received now is a wake their round takes up now.
        _ = try? RoutineRound.live(paths: paths, config: config, now: { now }).run(now: { now })
        // With the executor on: the deferred tasks whose answers are in, and,
        // only for the projects named in `teams`, the directors' wakes and the
        // invariant over the live runs.
        if config.executor, let waker = waker ?? TeamWaker.live(paths: paths, config: config) {
            let (_, absences) = waker.round(now: now, enabled: config.teams, teams: teams, stopped: switches.stopped,
                                            projectStopped: { switches.projectStopped($0) })
            try store.append(absences)
            events += absences
        }
        // The deadlines last, each against the file and STOP as they are at that
        // moment, its claim written before anything runs (second review, 2–3).
        events += Self.deadlines(now: now, executor: config.executor, enabled: config.deadlines,
                                 current: { store.state() }, stopped: { switches.stopped },
                                 projectStopped: { switches.projectStopped($0) },
                                 write: { try store.append($0) })
        return events
    }

    /// What the person is told of, after a round: the items that entered Needs
    /// you or Broken since the last Inbox — each once, by its id. A problem that
    /// showed «back» and broke again is news again: its alert was withdrawn.
    public static func news(before: RegistroInbox, after: RegistroInbox) -> [RegistroPushLine] {
        let had = Set(pushLines(before).map(\.id))
        return pushLines(after).filter { !had.contains($0.id) }
    }

    /// Every item the phone may carry an alert for (§4.5): Needs you, and
    /// Broken while it is broken — never a problem that is back, never green.
    public static func pushLines(_ inbox: RegistroInbox) -> [RegistroPushLine] {
        inbox.rows.filter { $0.section == .needsYou || ($0.section == .broken && $0.phase != .back) }
            .map { row in
                // An agent wrote back: its words, in an alert of its own, so that each
                // reply rings once; the question's own alert goes as it comes.
                if let reply = RegistroInboxJSON.row(row).reply {
                    return RegistroPushLine(id: row.id + "#" + reply.id, title: row.title,
                                            body: NotificationText.clipped(reply.text.isEmpty ? "A new reply" : reply.text), item: row.id)
                }
                // An answer that did not arrive is told once, as what it is.
                let head = row.delivery?.kind == .stuck ? "Your answer did not arrive" : row.section == .broken ? "Broken" : "Needs you"
                // Asked again is said as the Hub says it, and replaces the alert.
                let again = row.count > 1 && row.delivery?.kind != .stuck ? " · ×\(row.count)" : ""
                return RegistroPushLine(id: row.id, title: "\(head) · \(row.project)\(again)", body: row.title, item: row.id)
            }
            // A message or a gift that did not arrive, on an item that has an alert of
            // its own already: one more, with an id of its own, so that it rings once.
            + inbox.rows.filter { $0.facts?.trip?.kind == .stuck && $0.delivery?.kind != .stuck }
            .map { RegistroPushLine(id: $0.id + "#sent", title: "Your message did not arrive · \($0.project)", body: $0.title, item: $0.id) }
    }

    /// How long blocked items may wait on a silent director (Q8).
    public static let directorLimit: TimeInterval = 30 * 60

    /// For each Org chart team: the director silent for its limit with blocked
    /// items waiting is one problem, «Director not responding»; it hears again,
    /// and the problem gets a passing probe — it closes by itself (Q8).
    public func directors(_ state: RegistroState, teams: TeamsConfig, now: Date) -> [RegistroEvent] {
        var out: [RegistroEvent] = []
        let ran = TaskLedger(paths: paths).snapshot()
        for (project, team) in teams.projects.sorted(by: { $0.key < $1.key }) where team.mode == .org {
            guard let director = team.director else { continue }
            // A director the executor runs is heard when its run ends.
            let ranAt = ran.all.filter { $0.team == TaskRecord.TeamRef(project: project, role: director) }
                .compactMap { ran.runs[$0.id]?.last(where: { $0.phase == .finished })?.at }.max()
            guard team.directorSession != nil || ranAt != nil else { continue }
            let line = Escalations(paths: paths, teams: teams)
            let waiting = state.all.filter {
                $0.isOpen && $0.item.kind == .blocked && $0.item.owner.project == project && $0.directorNote == nil
                    && (line.place($0, now: now).map { $0.ladder.contains(director) } ?? true)
            }
            // The director's conversation as it is now: after /clear or a
            // rotation the chain in the Registro names its newer ids (finding 14).
            var sessions: [String] = []
            if let session = team.directorSession {
                sessions = [session]
                for entry in state.all where entry.item.owner.chain.contains(session) { sessions += entry.item.owner.chain }
            }
            let lastHeard = (Set(sessions).compactMap { Self.lastWritten(session: $0, claude: paths.claudeDirectory) } + [ranAt].compactMap { $0 }).max()
            let silent = lastHeard.map { now.timeIntervalSince($0) > Self.directorLimit } ?? true
            let key = "director-down:\(project)"
            let alarm = state.all.first { $0.item.identityKey == key && $0.isOpen }
            if silent, let oldest = waiting.map(\.openedAt).min(), now.timeIntervalSince(oldest) > Self.directorLimit {
                if alarm == nil {
                    out.append(RegistroEvent(at: now, .created(RegistroRouting.directorDown(
                        project: project, director: director, account: team.account ?? "default",
                        since: lastHeard ?? oldest, waiting: waiting.count))))
                } else {
                    out.append(RegistroEvent(at: now, .probe(identityKey: key, ok: false)))
                }
            } else if alarm != nil, !silent || waiting.isEmpty {
                // Heard again, or nothing waits on it any more: a passing check.
                out.append(RegistroEvent(at: now, .probe(identityKey: key, ok: true)))
            }
        }
        return out
    }

    /// When the conversation's file was last written, wherever it lives.
    static func lastWritten(session: String, claude: String) -> Date? {
        let projects = claude + "/projects"
        guard let folders = try? FileManager.default.contentsOfDirectory(atPath: projects) else { return nil }
        for folder in folders {
            let path = "\(projects)/\(folder)/\(session).jsonl"
            if let date = (try? FileManager.default.attributesOfItem(atPath: path))?[.modificationDate] as? Date { return date }
        }
        return nil
    }

    /// Each fallen deadline's outcome, written as it is decided. With the
    /// executor off, «held»; with it on, in an enabled project, a reversible act
    /// runs after its preconditions are checked again by their own commands.
    ///
    /// Before an act runs, the state and STOP are read again, and a claim — «to
    /// check» — is written: if the run is cut short, or its result cannot be
    /// written, the item stays «to check» and never runs a second time. The
    /// result follows the claim (P9; second review, findings 2 and 3).
    @discardableResult
    public static func deadlines(now: Date, executor: Bool = false, enabled: Set<String> = [],
                                 current: () -> RegistroState, stopped: () -> Bool,
                                 projectStopped: (String) -> Bool = { _ in false },
                                 write: ([RegistroEvent]) throws -> Void,
                                 run: (FrozenAct) -> ActRunner.Outcome = ActRunner.run,
                                 holds: @escaping @Sendable (ActPrecondition) -> Bool? = ActRunner.holds) -> [RegistroEvent] {
        var out: [RegistroEvent] = []
        for id in current().all.map(\.item.id) {
            let state = current()
            guard let entry = state[id] else { continue }
            // The global STOP, or the item's project's own.
            func halted() -> Bool { stopped() || projectStopped(entry.item.owner.project) }
            let situation = RegistroDeadline.Situation(now: now, enabledProjects: executor ? enabled : [], brakeReady: executor,
                                                       stopped: halted(), seqNow: nil, precondition: holds)
            guard let outcome = RegistroDeadline.decide(entry, situation) else { continue }
            if outcome != .executed {
                let event = RegistroEvent(at: now, .deadline(item: id, outcome: outcome))
                guard (try? write([event])) != nil else { continue }
                out.append(event)
                continue
            }
            let claim = RegistroEvent(at: now, .deadline(item: id, outcome: .toCheck))
            guard let act = entry.item.act, (try? write([claim])) != nil else { continue }
            out.append(claim)
            guard !halted(), case .ran = run(act) else { continue }
            let done = RegistroEvent(at: now, .deadline(item: id, outcome: .executed))
            if (try? write([done])) != nil { out.append(done) }
        }
        return out
    }
}

/// One Registro item as its alert says it (§4.5): the item's id, which names
/// the alert on the phone (`PushCollapse`), and the two lines it shows.
public struct RegistroPushLine: Equatable, Sendable {
    public let id: String
    public let title: String
    public let body: String
    /// The item its tap opens.
    public let item: String

    public init(id: String, title: String, body: String, item: String? = nil) {
        self.id = id
        self.title = title
        self.body = body
        self.item = item ?? id
    }

    /// What the phone shows: a change of it replaces the alert in place.
    var shown: String { title + "\u{1F}" + body }
}
