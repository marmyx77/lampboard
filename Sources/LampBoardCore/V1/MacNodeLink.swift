import Foundation

/// The Mac and a node's `lampd`, on the ssh connection the Mac already opens
/// for its tunnel (§2.3, §2.9, §2.12 of the mobile plan, W5).
///
/// The tunnel's ssh runs `lampd mac-link` on the node instead of nothing. Down
/// that connection the Mac writes what `lampd` keeps for the node's rows and
/// cannot learn by itself: where the person is (Q8), the Mac's settings the
/// phone needs for the node (the permission mode of D169, *Send messages*, the
/// palette), the low-power changes made in the panel to the node's rows, and
/// once, the panel's own copy of those choices (the migration). Up it, `lampd`
/// says every `heartbeatInterval` whether it is serving — which decides the
/// tunnel's port and who notifies for the node's rows — and, when they change,
/// the person's choices about the node's rows, so a row read on the phone reads
/// as read in the panel.
///
/// One JSON object per line each way. Nothing in it runs anything, and nothing
/// goes from the node to the Mac but lights and choices (R2): the node never
/// sends the Mac a command.
public enum MacNodeLink {
    /// What the tunnel runs on the node: `lampd mac-link`, or, where `lampd` is
    /// not installed or not this version, a wait that keeps the forward up and
    /// says nothing. Silence is "no healthy `lampd`".
    public static let command = "mac-link"

    /// The node's command line, for `ssh … host <this>`. `lampd` is looked for
    /// where `Scripts/lampd-install.sh` puts it.
    public static let remoteCommand =
        #"L="$HOME/.local/bin/lampd"; if [ -x "$L" ]; then "$L" mac-link; fi; exec tail -f /dev/null"#

    /// The tunnel's ssh command line: the forward of the hooks' port and, last,
    /// `remoteCommand`. Never `-N`: with it ssh runs no command, so the 2.4.0
    /// tunnel held the port and `lampd` never heard from the Mac.
    public static func tunnelArguments(host: String, remotePort: UInt16, localPort: UInt16,
                                       connectTimeout: Int) -> [String] {
        SSHHardening.options + [
            // A connection of its own, whatever the user's ssh config says: with
            // `ControlMaster auto` and `ControlPersist`, ssh hands the forward to
            // a shared master and exits 0, the tunnel reads as down while the
            // forward lives on in the master, and the next try finds its own
            // port taken (measured on the test VM, whose Lima config does that).
            "-o", "ControlMaster=no",
            "-o", "ControlPath=none",
            "-o", "ExitOnForwardFailure=yes",
            "-o", "ServerAliveInterval=15",
            "-o", "ServerAliveCountMax=2",
            "-o", "ConnectTimeout=\(connectTimeout)",
            "-R", "127.0.0.1:\(remotePort):127.0.0.1:\(localPort)",
            host, remoteCommand,
        ]
    }

    /// How often `lampd mac-link` says how it is (§2.3 point 2: a probe every 0.3 s).
    public static let heartbeatInterval: TimeInterval = 0.3
    /// The tunnel leaves the hooks' port to `lampd` after this many healthy
    /// beats in a row (E2: M = 3)…
    public static let healthyAfter = 3
    /// …and takes it back at the first beat that says `lampd` is not serving,
    /// or after this long without any (N = 1 beat, with a margin for the network).
    public static let silentAfter: TimeInterval = 2

    /// The header `lampd` puts on every hook event it forwards to the Mac (E3):
    /// `<journal>-<n>`. The Mac 2.4 drops one it has already taken, so an event
    /// that arrived both ways during a switch counts once.
    public static let eventHeader = "X-LampBoard-Event"

    /// The tunnel's port on the node when `lampd` holds the hooks' port: the
    /// next one (§2.3 point 4: 31001 next to 31000). `~/.lampboard/port` keeps
    /// the primary, which the hooks always post to.
    public static func secondaryPort(of primary: UInt16) -> UInt16 { primary &+ 1 }

    /// A line in either direction is at most this long; the migration of a
    /// thousand rows fits.
    public static let maxLine = 1 << 20

    public static func encode<T: Encodable>(_ value: T) -> String? {
        let encoder = V1Codec.encoder()
        guard let data = try? encoder.encode(value), data.count < maxLine else { return nil }
        return String(decoding: data, as: UTF8.self)
    }

    public static func decode<T: Decodable>(_ type: T.Type, _ line: String) -> T? {
        guard line.utf8.count < maxLine else { return nil }
        return try? V1Codec.decoder().decode(type, from: Data(line.utf8))
    }
}

/// Where the person is, as the Mac knows it (Q8).
public enum MacPresence: String, Codable, Sendable, CaseIterable {
    /// At the Mac: the panel shows and its banners ring; the phone stays quiet.
    case here
    /// Said away, or the screen locked long enough (D114): the phone rings.
    case away
    /// The Mac is going to sleep: the phone rings, and its last word said so.
    case asleep
}

/// The Mac's settings a node keeps for the phone (§2.12): the phone reads them
/// from the node, where the Mac wrote them.
public struct MacNodeSettings: Codable, Equatable, Sendable {
    /// The permission mode sessions start in (D169), `NewSession.Permissions`'
    /// raw value. Bypass from the start is offered on the node only when the
    /// Mac's own is Bypass.
    public var permissionMode: String?
    /// *Send messages* (D172): `@name` and «Mention in…» to the node's sessions.
    public var sendMessages: Bool?
    /// The terminal's colours, *Like my VS Code* included: the palette request's
    /// answer, as the Mac gives it to the phone.
    public var palette: String?
    /// The Mac's own language, a BCP-47 tag: what `system` means here.
    public var language: String?

    public init(permissionMode: String? = nil, sendMessages: Bool? = nil, palette: String? = nil, language: String? = nil) {
        self.permissionMode = permissionMode
        self.sendMessages = sendMessages
        self.palette = palette
        self.language = language
    }

    /// The mode a session the phone starts begins in: the Mac's, Auto where
    /// none is known (D202). Bypass is never a default on the phone: it is
    /// chosen there, each time, where the Mac allows it.
    public var startMode: NewSession.Permissions {
        let mode = NewSession.Permissions.named(permissionMode)
        return mode == .bypass ? .auto : mode
    }

    /// Whether a session may start in Bypass on the node.
    public var bypassAllowed: Bool { permissionMode == NewSession.Permissions.bypass.rawValue }
}

/// One line from the Mac to `lampd mac-link`. Exactly one field is set.
public struct MacToNode: Codable, Equatable, Sendable {
    public var presence: MacPresence?
    public var settings: MacNodeSettings?
    /// A low-power change made in the panel to one of the node's rows. The
    /// node applies it as it applies a phone's, the Mac being the peer `mac`.
    public var command: V1Command?
    /// The panel's own choices about the node's rows, with their dates, merged
    /// once into the node's (`RowPreferences.merged(with:)`): the file's shape.
    public var migration: RowPreferencesWire?
    /// What the person did to an item of the node's Registro (ADR-69, D191).
    public var item: RegistroAction?
    /// Stop, resume or wake a team of the node (the project page).
    public var team: TeamAction?
    /// The done items asked for, a picture's piece, and a picture asked for.
    public var done: DoneQuery?
    public var upload: ItemUpload?
    public var fetch: ItemFetch?
    /// A request asked for whole; answered by `piece`.
    public var request: ItemRequestFetch?
    /// What a team page asks (D290), and what a caps or usage page does (D293).
    public var crew: CrewAsk?
    public var spend: SpendAsk?
    /// A run that goes, stopped by the person from the Mac (D398).
    public var stop: MacRunStop?
    /// What the person asks of the machine's recurring work.
    public var routine: RoutineAction?
    /// What the person asks of the machine's skills.
    public var skill: SkillAsk?
    /// What the person does in a project's first conversation.
    public var interview: InterviewAsk?
    /// Whether agents may put the person's cards away, as the person says it here (D420).
    public var tidy: InboxTidy.Policy?
    public var at: Date

    public init(presence: MacPresence? = nil, settings: MacNodeSettings? = nil, command: V1Command? = nil,
                migration: RowPreferencesWire? = nil, item: RegistroAction? = nil, team: TeamAction? = nil,
                done: DoneQuery? = nil, upload: ItemUpload? = nil, fetch: ItemFetch? = nil, request: ItemRequestFetch? = nil, crew: CrewAsk? = nil, spend: SpendAsk? = nil, stop: MacRunStop? = nil, routine: RoutineAction? = nil, skill: SkillAsk? = nil, interview: InterviewAsk? = nil, tidy: InboxTidy.Policy? = nil, at: Date) {
        self.presence = presence
        self.settings = settings
        self.command = command
        self.migration = migration
        self.item = item
        self.team = team
        self.done = done
        self.upload = upload
        self.fetch = fetch
        self.request = request
        self.crew = crew
        self.spend = spend
        self.stop = stop
        self.routine = routine
        self.skill = skill
        self.interview = interview
        self.tidy = tidy
        self.at = at
    }

    /// Why the line cannot be taken, or `nil`.
    public var problem: String? {
        let set = [presence != nil, settings != nil, command != nil, migration != nil, item != nil, team != nil,
                   done != nil, upload != nil, fetch != nil, request != nil, crew != nil, spend != nil, stop != nil, routine != nil, skill != nil, interview != nil, tidy != nil].filter { $0 }.count
        if set != 1 { return "a line from the Mac carries exactly one thing" }
        if let command, let problem = command.problem { return problem }
        if command?.action == .focus { return "focus is a device's, not the Mac's" }
        if let item, let problem = item.problem { return problem }
        if let team, let problem = team.problem { return problem }
        if let problem = routine?.problem ?? skill?.problem ?? interview?.problem { return problem }
        if let problem = done?.problem ?? upload?.problem ?? fetch?.problem ?? request?.problem ?? crew?.problem ?? spend?.problem ?? stop?.problem { return problem }
        return nil
    }
}

/// The person's Stop of a run, from the Mac: the task whose open run it is, and why.
public struct MacRunStop: Codable, Equatable, Sendable {
    public var task: String
    public var reason: String?
    public init(task: String, reason: String? = nil) { (self.task, self.reason) = (task, reason) }

    public var problem: String? {
        let allowed = CharacterSet(charactersIn: "abcdefghijklmnopqrstuvwxyzABCDEFGHIJKLMNOPQRSTUVWXYZ0123456789._-")
        if task.isEmpty || task.utf8.count > 128 || task.unicodeScalars.contains(where: { !allowed.contains($0) }) { return "a stop names a task by its id" }
        if let reason, reason.utf8.count > 500 { return "a stop's reason is at most 500 bytes" }
        return nil
    }
}

/// What became of the person's Stop: said back, so the page never shows «stopping» for nothing.
public struct MacRunStopped: Codable, Equatable, Sendable {
    public var task: String
    /// `stopped`, `stopping`, `never` (it had not started), `nothing` (no run open), `refused`.
    public var outcome: String
    public var words: String
    public init(task: String, outcome: String, words: String) { (self.task, self.outcome, self.words) = (task, outcome, words) }
}

/// One line from `lampd mac-link` to the Mac.
public struct NodeToMac: Codable, Equatable, Sendable {
    /// Whether the service answered this beat. Present on every heartbeat.
    public var serving: Bool?
    /// The service's journal and last event, when serving.
    public var journal: String?
    public var seq: Int?
    /// Why not, when not serving: "not running", "no answer in 1 s"…
    public var reason: String?
    /// Whether the hooks' port is `lampd`'s: held in tee, or wanted
    /// (`lampd.socket` enabled by `--tee`, never released) while the Mac's
    /// tunnel still holds it. A service serving the phone without it (in the
    /// shade, or after `lampd release`) owns the node's rows, yet the hooks'
    /// port stays the Mac's tunnel's: nobody else would hear the hooks.
    public var hooks: Bool?
    /// The person's choices about the node's rows, when they changed and once
    /// at the start of the link.
    public var preferences: RowPreferencesWire?
    /// The Registro's Inbox, when it changed and once a minute (ADR-69, D191).
    /// A Mac that predates it ignores the field.
    public var inbox: RegistroInboxJSON.Payload?
    /// The machine's teams as they run, when they changed and once a minute
    /// (§4.3, §9). A Mac that predates it ignores the field.
    public var teams: TeamsWire?
    /// The day's readings, when they changed and every few minutes (D4). A Mac
    /// that predates them ignores the field.
    public var today: TodayJSON.Payload?
    /// An action on an item this machine did not take, and why: the page says
    /// it. A Mac that predates it ignores the field.
    public var refused: ItemRefusal?
    /// The page asked for, and what became of a picture.
    public var done: DonePage?
    public var piece: ItemPiece?
    /// The answer to a team page's ask, and to a usage page's.
    public var crew: CrewAnswer?
    public var spend: SpendAnswer?
    /// What became of a Stop the Mac asked for. A Mac that predates it ignores the field.
    public var stopped: MacRunStopped?
    /// The machine's recurring work, when it changed and once a minute, and what
    /// came of what the person asked of it. A Mac that predates them ignores both.
    public var routines: RoutinesWire?
    public var routine: RoutineAnswer?
    /// The skills it keeps, and what came of what was asked of them.
    public var skills: SkillsWire?
    public var skill: SkillAnswer?
    public var interview: InterviewAnswer?
    public var at: Date

    public init(serving: Bool? = nil, journal: String? = nil, seq: Int? = nil, reason: String? = nil,
                hooks: Bool? = nil, preferences: RowPreferencesWire? = nil, inbox: RegistroInboxJSON.Payload? = nil,
                teams: TeamsWire? = nil, today: TodayJSON.Payload? = nil, refused: ItemRefusal? = nil,
                done: DonePage? = nil, piece: ItemPiece? = nil, crew: CrewAnswer? = nil, spend: SpendAnswer? = nil, stopped: MacRunStopped? = nil, routines: RoutinesWire? = nil,
                routine: RoutineAnswer? = nil, skills: SkillsWire? = nil, skill: SkillAnswer? = nil, interview: InterviewAnswer? = nil, at: Date) {
        self.serving = serving
        self.journal = journal
        self.seq = seq
        self.reason = reason
        self.hooks = hooks
        self.preferences = preferences
        self.inbox = inbox
        self.teams = teams
        self.today = today
        self.refused = refused
        self.done = done
        self.piece = piece
        self.crew = crew
        self.spend = spend
        self.stopped = stopped
        self.routines = routines
        self.routine = routine
        self.skills = skills
        self.skill = skill
        self.interview = interview
        self.at = at
    }
}

/// `RowPreferences` as it travels: the preferences file's own bytes, so the
/// Mac, the node and the file read one shape.
public struct RowPreferencesWire: Codable, Equatable, Sendable {
    public let json: String

    public init(_ preferences: RowPreferences) {
        json = (try? preferences.encoded()).map { String(decoding: $0, as: UTF8.self) } ?? "{}"
    }

    public var preferences: RowPreferences { RowPreferences.decode(Data(json.utf8)) }
}

/// What the tunnel does with the heartbeats it reads (§2.3 points 2–3): the
/// port to hold, decided from the beats alone, so the rule is tested without
/// ssh and without a clock.
public struct MacNodeLinkWatch: Equatable, Sendable {
    public enum Port: Equatable, Sendable {
        /// The hooks' port: no healthy `lampd`, the Mac receives the hooks.
        case primary
        /// The next one: `lampd` holds the hooks' port and forwards.
        case secondary
    }

    public private(set) var port: Port
    public private(set) var healthyInARow = 0
    public private(set) var lastBeat: Date?

    public init(port: Port = .primary) { self.port = port }

    /// Whether `lampd` is to be treated as healthy now: it owns the node's rows
    /// (§2.9) and the Mac stops notifying them.
    public func lampdHealthy(at now: Date) -> Bool {
        guard let lastBeat, now.timeIntervalSince(lastBeat) <= MacNodeLink.silentAfter else { return false }
        return healthyInARow >= MacNodeLink.healthyAfter
    }

    /// A beat read. Returns the port the tunnel should hold after it.
    @discardableResult
    public mutating func beat(_ line: NodeToMac, at now: Date) -> Port {
        guard let serving = line.serving else { return port }
        lastBeat = now
        if serving {
            healthyInARow += 1
            // Healthy owns the rows; the port moves only to a `lampd` that
            // holds or wants it in tee, and comes back the beat it says it does not.
            port = healthyInARow >= MacNodeLink.healthyAfter && line.hooks == true ? .secondary : .primary
        } else {
            healthyInARow = 0
            port = .primary
        }
        return port
    }

    /// Time passing without beats: past `silentAfter`, the port goes back.
    @discardableResult
    public mutating func tick(at now: Date) -> Port {
        if let lastBeat, now.timeIntervalSince(lastBeat) > MacNodeLink.silentAfter {
            healthyInARow = 0
            port = .primary
        } else if lastBeat == nil {
            port = .primary
        }
        return port
    }
}

extension MacNodeLink {
    /// The Mac says where the person is at least this often, even when it has
    /// not changed: a node cannot tell a Mac that is still there from one that
    /// vanished without a word (power cut, a connection that died half-way)…
    public static let presenceRefresh: TimeInterval = 60
    /// …so a `here` older than this is taken for away, and the phone rings
    /// again (Q8): a lost Mac must never keep the phone quiet.
    public static let presenceStaleAfter: TimeInterval = 600
    /// A `here` stays good this long after the last `lampd mac-link` of the
    /// Mac went (a tunnel moving between ports, a reconnection); past it, away.
    public static let linkGrace: TimeInterval = 60
}
