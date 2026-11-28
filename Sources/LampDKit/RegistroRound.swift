import Foundation
import LampBoardCore

/// What the service does for the Registro every two minutes, when the person
/// turned it on (`registro` in the configuration): the net over the new turns,
/// the rules of time (a role proposal left a week becomes «Not now»), and each
/// deadline that fell. A deadline runs nothing yet: the executor does not exist
/// (§13 step 6), so a fallen one is recorded as held and stays with the person.
public struct RegistroRound {

    public static let every: TimeInterval = 120

    public let paths: LampDPaths
    public init(paths: LampDPaths) { self.paths = paths }

    /// The events of one round, already appended; the collector's memory saved.
    @discardableResult
    public func run(now: Date) throws -> [RegistroEvent] {
        let store = RegistroStore(paths: paths)
        let state = store.state()
        var open: [String: [(key: String, title: String)]] = [:]
        for entry in state.all where entry.isOpen && entry.item.kind == .problem {
            if let key = entry.item.identityKey { open[entry.item.owner.project, default: []].append((key, entry.item.title)) }
        }
        // Sessions that asked properly in the last half hour: their last words
        // are not caught a second time (finding 1).
        var asked: Set<String> = []
        for entry in state.all where entry.isOpen && entry.item.source.via != "net"
            && (entry.item.kind == .question || entry.item.kind == .onlyYou)
            && now.timeIntervalSince(entry.item.createdAt) <= 30 * 60 {
            entry.item.owner.chain.forEach { asked.insert($0) }
        }
        let teams = TeamsConfig.load(paths.teamsFile)
        let collector = RegistroCollect(paths: paths)
        let (captured, memory) = collector.scan(now: now, open: open, asked: asked, memory: collector.loadMemory())
        // What the net found goes the way a role's own write goes: in an Org
        // chart team, to the director (finding 10).
        var events = captured.map { event -> RegistroEvent in
            guard case .created(let item) = event.change, let team = teams.projects[item.owner.project] else { return event }
            switch RegistroRouting.admit(item, mode: team.mode, director: team.director) {
            case .accepted(let accepted): return RegistroEvent(at: event.at, .created(accepted))
            case .toDirector(let blocked): return RegistroEvent(at: event.at, .created(blocked))
            }
        }
        events += RegistroSweep.due(state, now: now)
        events += directors(state, teams: teams, now: now)
        let config = LampDConfig.load(paths.configFile).config
        events += Self.deadlines(state, now: now, stopped: RegistroSwitches(paths: paths).stopped,
                                 executor: config.executor, enabled: config.deadlines)
        try store.append(events)
        try collector.save(memory)
        return events
    }

    /// What the person is told of, after a round: the items that entered Needs
    /// you or Broken since the last Inbox — each once, by its id.
    public static func news(before: RegistroInbox, after: RegistroInbox) -> [(title: String, body: String)] {
        let had = Set(before.rows.filter { $0.section == .needsYou || $0.section == .broken }.map(\.id))
        return after.rows.filter { ($0.section == .needsYou || ($0.section == .broken && $0.phase != .back)) && !had.contains($0.id) }
            .map { row in
                let head = row.section == .broken ? "Broken" : "Needs you"
                return ("\(head) · \(row.project)", row.title)
            }
    }

    /// How long blocked items may wait on a silent director (Q8).
    public static let directorLimit: TimeInterval = 30 * 60

    /// For each Org chart team: the director silent for its limit with blocked
    /// items waiting is one problem, «Director not responding»; it hears again,
    /// and the problem gets a passing probe — it closes by itself (Q8).
    public func directors(_ state: RegistroState, teams: TeamsConfig, now: Date) -> [RegistroEvent] {
        var out: [RegistroEvent] = []
        for (project, team) in teams.projects.sorted(by: { $0.key < $1.key }) where team.mode == .org {
            guard let director = team.director, let session = team.directorSession else { continue }
            let waiting = state.all.filter {
                $0.isOpen && $0.item.kind == .blocked && $0.item.owner.project == project && $0.directorNote == nil
            }
            // The director's conversation as it is now: after /clear or a
            // rotation the chain in the Registro names its newer ids (finding 14).
            var sessions = [session]
            for entry in state.all where entry.item.owner.chain.contains(session) {
                sessions += entry.item.owner.chain
            }
            let lastHeard = Set(sessions).compactMap { Self.lastWritten(session: $0, claude: paths.claudeDirectory) }.max()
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

    /// Each fallen deadline's outcome. With the executor off, «held»; with it on,
    /// in an enabled project, a reversible act runs after its preconditions are
    /// checked again by their own commands — and a part that fails makes it «to
    /// check» (P9).
    public static func deadlines(_ state: RegistroState, now: Date, stopped: Bool, executor: Bool = false,
                                 enabled: Set<String> = [],
                                 run: (FrozenAct) -> ActRunner.Outcome = ActRunner.run,
                                 holds: @escaping @Sendable (ActPrecondition) -> Bool? = ActRunner.holds) -> [RegistroEvent] {
        let situation = RegistroDeadline.Situation(now: now, enabledProjects: executor ? enabled : [], brakeReady: executor,
                                                   stopped: stopped, seqNow: nil, precondition: holds)
        return state.all.compactMap { entry in
            guard var outcome = RegistroDeadline.decide(entry, situation) else { return nil }
            if outcome == .executed, let act = entry.item.act, case .failed = run(act) { outcome = .toCheck }
            return RegistroEvent(at: now, .deadline(item: entry.item.id, outcome: outcome))
        }
    }
}
