import Foundation

/// The projects as a column lists them (§22 of the plan, D195): a project is a heading,
/// and a light belongs to a conversation. Under the heading, the conversations that have
/// something to say; the silent ones fold. What a heading says, what folds and in what
/// order is decided here, for whichever surface draws it.
public enum ProjectColumn {

    // MARK: - What folds

    /// Alive, and nothing of it is for anybody: what a folded project leaves out.
    public static func isSilent(_ session: SessionState) -> Bool { session.status == .idle }

    /// A project with a living session: its heading and the lines under it.
    public struct Group: Equatable, Sendable, Identifiable {
        public let row: ColumnRow
        public let isOpen: Bool
        /// The lines drawn under the heading, the director's first.
        public let lines: [RowSession]
        /// Those left out until it is opened.
        public let folded: [RowSession]
        /// Whether there is anything to fold: the chevron's reason to be there.
        public let canFold: Bool

        public var id: String { row.id }

        /// The lines are the row's own: once is enough to compare them.
        public static func == (a: Group, b: Group) -> Bool {
            a.isOpen == b.isOpen && a.lines.map(\.id) == b.lines.map(\.id) && a.row == b.row
        }

        /// The living ones nobody sees now: the ring's number.
        public var silent: Int { folded.filter { ProjectColumn.isSilent($0.session) }.count }
    }

    /// Every conversation that is not silent has its line, folded or not; with «Only
    /// what's waiting», every one that waits. Open, all of them. The person's own order
    /// under a project, the director's first.
    public static func group(_ row: ColumnRow, isOpen: Bool, directors: Set<String> = [], onlyWaiting: Bool = false) -> Group {
        let director = row.members.first { directors.contains($0.id) }?.id
        let ids = ProjectPage.conversations(row.members.map(\.id), director: director)
        let ordered = ids.compactMap { id in row.members.first { $0.id == id } }
        let speaks = { (member: RowSession) in
            onlyWaiting ? member.session.status.clearsOnFocus : !isSilent(member.session)
        }
        let quiet = ordered.filter { !speaks($0) }
        return Group(row: row, isOpen: isOpen, lines: isOpen ? ordered : ordered.filter(speaks),
                     folded: isOpen ? [] : quiet, canFold: !quiet.isEmpty)
    }

    // MARK: - The list

    /// What this Mac knows of a machine: whether it answered when last asked.
    public enum Sight: Equatable, Sendable {
        case answers
        /// It did not answer: its sessions may be alive.
        case silent
        /// Not asked yet.
        case unknown
    }

    public struct List: Equatable, Sendable {
        /// The projects with a living session, in the person's order.
        public let groups: [Group]
        /// Attached projects on a machine that does not answer: «cannot check» is not «no session».
        public let unchecked: [ProjectList.Entry]
        /// Attached projects on a machine not asked yet, as at launch: neither headings nor «No
        /// session» while the first answer comes, one line that says it is being checked (item 45).
        public var checking: [ProjectList.Entry] = []
        /// Projects with no living session that are headings all the same: one made
        /// from the Hub, or one with a team, is not folded away for lack of a session.
        public var standing: [ProjectList.Entry] = []
        /// The projects with no living session, for the line at the foot.
        public let noSession: [ProjectList.Entry]
        public let hidden: HiddenSummary?
        /// The hidden ones, with a session and without.
        public let hiddenRows: [ColumnRow]
        public let hiddenEmpty: [ProjectList.Entry]
        /// The hidden ones with a session, as the zone «Hidden» draws them once opened (`HiddenZone`).
        public var hiddenGroups: [Group] = []
        /// How many conversations the filter folds that would have a line without it.
        public let filteredOut: Int
        /// Teams a machine still keeps for a project that is not in the column (`loose`).
        public var loose: [LooseTeam] = []

        public var hiddenCount: Int { hiddenRows.count + hiddenEmpty.count }
    }

    /// A team a machine keeps whose project is in no line of the column.
    public struct LooseTeam: Equatable, Sendable, Identifiable {
        public let project: String
        public let host: String
        public let folder: String
        public var id: String { host + "\u{1F}" + project }
        public init(project: String, host: String, folder: String) { self.project = project; self.host = host; self.folder = folder }
    }

    /// The teams of the machines whose project is no entry of the column: removed before Remove
    /// forgot its team, or taken out of Projects some other way. The app is the only place left
    /// to forget them from (real use, 4 December 2026, item 57: prova-squadra stayed in teams.json).
    /// - Parameter anyHost: machines whose teams stand for a folder on any machine (the tests' «test»).
    public static func loose(_ nodes: [String: TeamsWire], entries: [ProjectList.Entry], anyHost: Set<String> = []) -> [LooseTeam] {
        let kept = Set(entries.map { ProjectList.key(path: $0.path, host: $0.host) }), paths = Set(entries.map(\.path))
        return nodes.keys.sorted().flatMap { host in
            (nodes[host]?.teams ?? []).filter { anyHost.contains(host) ? !paths.contains($0.folder) : !kept.contains(ProjectList.key(path: $0.folder, host: host)) }
                .sorted { $0.project < $1.project }
                .map { LooseTeam(project: $0.project, host: host, folder: $0.folder) }
        }
    }

    /// Whether a project with no session is a heading all the same (`List.standing`): made in the
    /// Hub, or with a team its machine runs. A team its machine reads nothing of — no role, only
    /// problems: its folder or its files gone — is no reason, and takes a made one's away too: the
    /// project was taken from that machine (Mac round, 04/12).
    public static func stands(made: Bool, team: TeamLive?) -> Bool {
        if let team, team.roles.isEmpty, !team.problems.isEmpty { return false }
        return made || team?.roles.isEmpty == false
    }

    /// - Parameters:
    ///   - stands: which projects with no session are headings all the same (`List.standing`).
    ///   - apart: `Workspace.key`s that are no project of the column (LampMaster's own folder,
    ///     which has its row elsewhere): neither drawn nor counted among the hidden ones.
    ///   - gone: the projects with no session whose folder its machine says is not there: kept in
    ///     the list, drawn nowhere (row 44: a «invoices» whose folder was taken away beside the one that is).
    public static func list(_ state: TrafficLightState, options: ColumnOptions, entries: [ProjectList.Entry],
                            expanded: Set<String>, directors: Set<String> = [], sight: (String) -> Sight = { _ in .answers },
                            stands: (ProjectList.Entry) -> Bool = { _ in false }, apart: Set<String> = [],
                            gone: (ProjectList.Entry) -> Bool = { _ in false }) -> List {
        let state = apart.isEmpty ? state
            : TrafficLightState(sessions: state.sessions.filter { !apart.contains($0.value.workspace.key) }, dismissed: state.dismissed)
        let everything = ColumnLayout.render(state, options: options.everything).rows
        let hidden = options.hidden.isEmpty ? nil : ColumnLayout.render(state, options: options).hidden
        let drawn = everything.filter { !options.hidden.contains($0.workspace.key) }
        let groups = drawn.map { group($0, isOpen: expanded.contains($0.id), directors: directors, onlyWaiting: options.onlyWaiting) }
        let empty = entries.filter { $0.sessionIds.isEmpty && !apart.contains($0.workspaceKey) && !gone($0) }
        let (put, shown) = (empty.filter { options.hidden.contains($0.workspaceKey) }, empty.filter { !options.hidden.contains($0.workspaceKey) })
        let checked = shown.filter { entry in entry.host.map { sight($0) == .answers } ?? true }
        let asking = shown.filter { entry in entry.host.map { sight($0) == .unknown } ?? false }
        var list = List(groups: groups, unchecked: shown.filter { !checked.contains($0) && !asking.contains($0) }, noSession: checked.filter { !stands($0) }, hidden: hidden,
                        hiddenRows: everything.filter { options.hidden.contains($0.workspace.key) }, hiddenEmpty: put,
                        filteredOut: options.onlyWaiting
                            ? groups.flatMap(\.folded).filter { !isSilent($0.session) }.count : 0)
        list.standing = checked.filter(stands)
        list.hiddenGroups = list.hiddenRows.map { group($0, isOpen: expanded.contains($0.id), directors: directors, onlyWaiting: options.onlyWaiting) }
        list.checking = asking
        return list
    }

    /// The projects the search offers by name: those of the list, less the ones with no session
    /// whose folder their machine said is gone, as the column leaves them out (05/12, row 73:
    /// «invoices · Project on box» twice in the search while the column showed it once).
    public static func searchable(_ entries: [ProjectList.Entry], gone: Set<String>) -> [ProjectList.Entry] {
        entries.filter { !($0.sessionIds.isEmpty && gone.contains($0.workspaceKey)) }
    }

    // MARK: - What a heading says

    /// A fact of the project, in the order they are drawn.
    public enum Fact: Equatable, Sendable {
        case stopped
        /// What its conversations ask of the person (`marks`).
        case mark(Mark)
        /// Living and silent, folded under it.
        case silent(Int)
        /// Its alerts are off.
        case muted
        /// Its machine does not answer, and since when it last did.
        case cannotCheck(host: String, since: Date?)
        /// An org chart, and who leads it.
        case team(leader: String)
        /// Where it lives: `nil` is this Mac.
        case machine(String?)
    }

    public struct Mark: Equatable, Sendable {
        public let status: SessionStatus
        public let count: Int

        public init(status: SessionStatus, count: Int) {
            self.status = status
            self.count = count
        }

        /// Its words on hover.
        public var words: String {
            switch status {
            case .failed: return "\(count) failed"
            case .awaiting: return "\(count) waiting for you"
            case .ready: return "\(count) with an answer you have not read"
            case .working: return "\(count) working"
            case .waiting: return "\(count) waiting on something"
            case .idle: return "\(count) silent"
            }
        }
    }

    /// The coloured marks of a heading, from what its sessions say, the same in the Hub
    /// and in the panel: red and orange win over everything, both when both are there;
    /// of the others only the most urgent, in the app's own order.
    public static func marks(of sessions: [SessionState]) -> [Mark] {
        let count = Dictionary(grouping: sessions, by: \.status).mapValues(\.count)
        func mark(_ status: SessionStatus) -> Mark? { count[status].map { Mark(status: status, count: $0) } }
        let hot = [SessionStatus.failed, .awaiting].compactMap(mark)
        guard hot.isEmpty else { return hot }
        return count.keys.filter { $0 != .idle }.min { $0.urgencyRank < $1.urgencyRank }.flatMap(mark).map { [$0] } ?? []
    }

    /// What is known of a project besides its sessions.
    public struct Project: Equatable, Sendable {
        public var stopped = false
        /// The org chart's director, when it has one.
        public var leader: String?
        /// A team with nobody at its head.
        public var flatTeam = false
        public var muted = false
        public var host: String?
        public var cannotCheck = false
        public var lastAnswer: Date?
        public var account: String?
        public var path = ""
        public var needsYou = 0
        public var broken = 0

        public init() {}
    }

    public static func facts(_ project: Project, group: Group?) -> [Fact] {
        var facts: [Fact] = []
        if project.stopped { facts.append(.stopped) }
        if let group {
            facts += marks(of: group.row.sessions).map(Fact.mark)
            if group.silent > 0 { facts.append(.silent(group.silent)) }
        }
        if project.muted { facts.append(.muted) }
        if project.cannotCheck, let host = project.host { facts.append(.cannotCheck(host: host, since: project.lastAnswer)) }
        if let leader = project.leader { facts.append(.team(leader: leader)) }
        facts.append(.machine(project.host))
        return facts
    }

    /// The states in the order a heading's card counts them.
    static let counted: [(SessionStatus, String)] = [(.failed, "failed"), (.awaiting, "needs you"), (.ready, "ready"),
                                                     (.working, "working"), (.waiting, "waiting"), (.idle, "silent")]

    /// The heading's card: the project's, never one conversation's.
    public static func card(name: String, _ project: Project, group: Group?, now: Date, calendar: Calendar = .current) -> String {
        let sessions = group?.row.sessions ?? []
        var lines = [name, project.path + " · " + (project.host ?? "This Mac")]
        // Only what is known: an account is said by the team's own machine.
        let team = [project.account.map { "Account " + $0 }, project.leader.map { "org chart, director " + $0 } ?? (project.flatTeam ? "team" : nil),
                    project.stopped ? "stopped by you" : nil].compactMap { $0 }
        if !team.isEmpty { lines.append(team.joined(separator: " · ")) }
        if sessions.isEmpty {
            lines.append(project.cannotCheck ? "\(project.host ?? "Its machine") does not answer: whether a session runs there cannot be checked"
                                             : "No session running")
        } else {
            let by = counted.compactMap { status, word -> String? in
                let count = sessions.filter { $0.status == status }.count
                return count == 0 ? nil : "\(count) \(word)"
            }
            lines.append("\(sessions.count) live: " + by.joined(separator: ", "))
            if project.cannotCheck { lines.append("\(project.host ?? "Its machine") does not answer: they may have changed") }
        }
        let inbox = [project.broken > 0 ? "\(project.broken) broken" : nil, project.needsYou > 0 ? "\(project.needsYou) need you" : nil].compactMap { $0 }
        lines.append("Inbox: " + (inbox.isEmpty ? "nothing" : inbox.joined(separator: ", ")))
        if let last = sessions.map(\.updatedAt).max() { lines.append("Last activity " + RelativeTime.spelled(for: last, now: now, calendar: calendar)) }
        if project.muted { lines.append("Alerts are off for this project.") }
        if let slot = group?.row.slot { lines.append("Slot \(slot) · lampboard open \(slot)") }
        lines.append(sessions.isEmpty ? "Click: the project page, to start one" : "Click: the project page · double click: its most urgent conversation")
        if !sessions.isEmpty { lines.append("⌘ it in the Hub · ⌥ without reading it" + (project.host == nil ? " · ⇧ its folder" : "")) }
        return lines.joined(separator: "\n")
    }
}

extension ProjectList.Entry {
    /// Its folder's key, as a row's workspace has it.
    public var workspaceKey: String { Workspace(path: path, host: host).key }
}
