import Foundation
import LampBoardCore
#if canImport(Glibc)
import Glibc
#elseif canImport(Musl)
import Musl
#elseif canImport(Darwin)
import Darwin
#endif

/// `lampd mac-link`: what the Mac's tunnel runs on this machine (W5,
/// `MacNodeLink`). Up the connection, every 0.3 s, whether the service is
/// serving from a fresh state — which decides the tunnel's port and who
/// notifies for this machine's rows — and the person's choices about the rows
/// when they change. Down it, the Mac's lines, handed to the service, or carried
/// out on the files while the service is down so that nothing the Mac said is
/// lost to a restart.
///
/// Runs as the account, in a plain ssh session of the Mac's own key; never in
/// the phone's forced command. It ends when the Mac's side closes.
public final class MacLinkClient: @unchecked Sendable {

    private let paths: LampDPaths
    private let write: (String) -> Bool
    private let lock = NSLock()
    private var lastPreferences: Data?
    private var lastInbox: (signature: String, at: Date)?
    private var lastTeams: (signature: String, at: Date)?
    private var lastRoutines: (signature: String, at: Date)?
    private var lastSkills: (signature: String, at: Date)?
    /// `claude /login` sessions this link holds for the person (E-N3); ended with it.
    private lazy var logins = LoginSessions(environment: ProcessInfo.processInfo.environment)
    private var lastToday: (signature: String, at: Date)?
    /// Where the day's readings lie (D4).
    private let readingsFolder: String
    private var ended = false
    /// How what follows from an action runs: apart. The tests run it in place.
    public var follow: (@escaping @Sendable () -> Void) -> Void = { work in LampDThread.start(work) }
    /// Who is at the other end, asked again at each Stop: the one `Caller`, fail closed (D398).
    public var caller: () -> Caller = { .current() }
    /// The person's Stop of a run; nil where no executor can stop one.
    public var stopRun: ((MacRunStop, Date) -> TaskExecutor.Stopped)?
    /// The binary this link runs, and the one the tunnel's command would start now. A link the Mac
    /// opened before an install went on serving the old code for hours: every fix of lampd's Inbox
    /// was there on the machine and never on the Mac (05/12, row 67).
    public var binaries: () -> (own: String?, installed: String?) = { (nil, nil) }
    /// Takes the installed binary up in this very process (`execv`), the Mac's pipe and tunnel kept;
    /// it returns only when that could not be done.
    public var replace: (String) -> Void = { _ in }
    private var lookedForInstall: Date?
    private var refusedInstall: String?

    /// `write` sends one line up (to standard output); `false` ends the link.
    public init(paths: LampDPaths, readingsFolder: String? = nil, write: @escaping (String) -> Bool) {
        self.paths = paths
        self.readingsFolder = readingsFolder ?? NodeToday.folder(paths: paths, config: LampDConfig())
        // Answers come from threads of their own, beside the beats: one line at a time.
        let writing = NSLock()
        self.write = { line in writing.withLock { write(line) } }
    }

    /// Beats until the Mac's side ends; `lines` gives what the Mac writes,
    /// `nil` at its end.
    public func run(lines: @escaping () -> String?) -> Int32 {
        LampDThread.start { [self] in
            while let line = lines() {
                take(line)
            }
            end()
        }
        while !isEnded {
            if !beat(at: Date()) { break }
            takeUpInstall(at: Date())
            Thread.sleep(forTimeInterval: MacNodeLink.heartbeatInterval)
        }
        end()
        // A sign-in the link leaves open ends with it: no terminal of Claude Code's lives on (E-N3).
        lock.withLock { logins }.close()
        return 0
    }

    /// How often the link looks whether lampd was installed again under it.
    static let installEvery: TimeInterval = 5

    /// The installed binary, when it is not the one this link runs: nil while they are the same,
    /// or when either is not known.
    public static func newer(own: String?, installed: String?) -> String? {
        var isFolder: ObjCBool = false
        guard let own, let installed, own != installed, FileManager.default.fileExists(atPath: installed, isDirectory: &isFolder), !isFolder.boolValue,
              FileManager.default.isExecutableFile(atPath: installed) else { return nil }
        return installed
    }

    /// At most every `installEvery`: a newer install is taken up in place. `true` when it was asked.
    @discardableResult
    public func takeUpInstall(at now: Date) -> Bool {
        let due = lock.withLock { () -> Bool in
            if let last = lookedForInstall, now.timeIntervalSince(last) < Self.installEvery { return false }
            lookedForInstall = now
            return true
        }
        guard due else { return false }
        let (own, installed) = binaries()
        guard let path = Self.newer(own: own, installed: installed), lock.withLock({ refusedInstall != path }) else { return false }
        FileHandle.standardError.write(Data("lampd mac-link: lampd was installed again (\(path)): taken up in place\n".utf8))
        // A sign-in the link holds ends with this binary, as it would with the link.
        lock.withLock { logins }.close()
        replace(path)
        // Still here: the new binary could not be taken up. Not asked again for the same install.
        lock.withLock { refusedInstall = path }
        return true
    }

    /// A path with its links followed, as the system has it; nil when it is not there.
    public static func resolved(_ path: String) -> String? {
        guard let real = realpath(path, nil) else { return nil }
        defer { free(real) }
        return String(cString: real)
    }

    /// `lampd mac-link` again, from `path`, in this process: standard input and output stay the Mac's.
    static func exec(_ path: String) {
        var arguments: [UnsafeMutablePointer<CChar>?] = [strdup(path), strdup(MacNodeLink.command), nil]
        _ = execv(path, &arguments)
        FileHandle.standardError.write(Data("lampd mac-link: \(path) could not be taken up (errno \(errno))\n".utf8))
        for argument in arguments { free(argument) }
    }

    private var isEnded: Bool { lock.withLock { ended } }
    private func end() { lock.withLock { ended = true } }

    /// One beat, and the choices when they changed. `false` when the Mac is gone.
    @discardableResult
    public func beat(at now: Date) -> Bool {
        let beat: NodeToMac
        if let answer = LampDStatus.ask(paths.socket, line: "mac-ping", timeout: 1) {
            let words = answer.split(separator: " ").map(String.init)
            if words.first == "ok", words.count == 3 || words.count == 4 {
                beat = NodeToMac(serving: true, journal: words[1], seq: Int(words[2]), hooks: words.count == 4 && words[3] == "hooks",
                                 at: now)
            } else {
                beat = NodeToMac(serving: false, reason: words.dropFirst().joined(separator: " "), at: now)
            }
        } else {
            beat = NodeToMac(serving: false, reason: "lampd is not running", at: now)
        }
        guard let text = MacNodeLink.encode(beat), write(text) else { return false }
        let data = FileManager.default.contents(atPath: paths.preferencesFile) ?? Data()
        let changed = lock.withLock { () -> Bool in
            defer { lastPreferences = data }
            return lastPreferences != data
        }
        if changed {
            let line = NodeToMac(preferences: RowPreferencesWire(RowPreferences.decode(data)), at: now)
            guard let text = MacNodeLink.encode(line), write(text) else { return false }
        }
        if let inbox = inboxDue(at: now) {
            // An Inbox that does not fit a line is not sent; the beat goes on.
            if let text = MacNodeLink.encode(NodeToMac(inbox: inbox, at: now)) {
                guard write(text) else { return false }
            } else {
                FileHandle.standardError.write(Data("lampd mac-link: the Inbox is too large for a line, not sent\n".utf8))
            }
        }
        if let teams = teamsDue(at: now) {
            if let text = MacNodeLink.encode(NodeToMac(teams: teams, at: now)) {
                guard write(text) else { return false }
            } else {
                FileHandle.standardError.write(Data("lampd mac-link: the teams are too large for a line, not sent\n".utf8))
            }
        }
        if let routines = routinesDue(at: now) {
            guard write(routines) else { return false }
        }
        if let skills = skillsDue(at: now) {
            guard write(skills) else { return false }
        }
        if let today = todayDue(at: now) {
            if let text = MacNodeLink.encode(NodeToMac(today: today, at: now)) {
                guard write(text) else { return false }
            } else {
                FileHandle.standardError.write(Data("lampd mac-link: the readings are too large for a line, not sent\n".utf8))
            }
        }
        return true
    }

    /// The teams as they run, when teams.json, the Registro or the engine's
    /// store changed, or a minute has passed; nil when there is no team.
    public func teamsDue(at now: Date) -> TeamsWire? {
        let fm = FileManager.default
        guard fm.fileExists(atPath: paths.teamsFile) else { return nil }
        let signature = [paths.teamsFile, RegistroStore(paths: paths).path, Store.file(paths), Store.file(paths) + "-wal"].map { path -> String in
            let a = try? fm.attributesOfItem(atPath: path)
            return "\((a?[.size] as? NSNumber)?.intValue ?? 0):\((a?[.modificationDate] as? Date)?.timeIntervalSince1970 ?? 0)"
        }.joined(separator: "|")
        let due = lock.withLock { () -> Bool in
            guard let last = lastTeams else { return true }
            return last.signature != signature || now.timeIntervalSince(last.at) >= Self.inboxEvery
        }
        guard due else { return nil }
        let wire = TeamsWire(TeamCommand.live(paths: paths, now: now))
        lock.withLock { lastTeams = (signature, now) }
        return wire
    }

    /// The recurring work when the engine's store changed, at most every three
    /// seconds, or a minute has passed.
    /// Whether this lampd stops a run the Mac names; p-run's merge makes it `stopRun != nil`.
    static let stopsRuns = false

    func routinesDue(at now: Date) -> String? {
        let link = RoutineLink(paths: paths, stops: Self.stopsRuns, now: { now })
        let signature = link.signature()
        let due = lock.withLock { () -> Bool in
            guard let last = lastRoutines else { return true }
            let age = now.timeIntervalSince(last.at)
            return (last.signature != signature && age >= Self.routinesSoonest) || age >= Self.inboxEvery
        }
        guard due else { return nil }
        lock.withLock { lastRoutines = (signature, now) }
        return link.line()
    }
    /// The skills kept, when the shelf changed or a minute has passed.
    func skillsDue(at now: Date) -> String? {
        let link = SkillLink(paths: paths, now: { now })
        let signature = link.signature()
        let due = lock.withLock { () -> Bool in
            guard let last = lastSkills else { return true }
            return last.signature != signature || now.timeIntervalSince(last.at) >= Self.inboxEvery
        }
        guard due else { return nil }
        lock.withLock { lastSkills = (signature, now) }
        return link.line()
    }
    static let routinesSoonest: TimeInterval = 3

    /// How often the readings are sent again unchanged: a Mac that missed a
    /// line has them again within minutes.
    static let todayEvery: TimeInterval = 300

    /// The day's readings when their file changed, the day turned, or five
    /// minutes have passed; a day without a file is sent as no readings.
    func todayDue(at now: Date, timeZone: TimeZone = .current) -> TodayJSON.Payload? {
        let signature = NodeToday.signature(folder: readingsFolder, at: now, timeZone: timeZone)
        let due = lock.withLock { () -> Bool in
            guard let last = lastToday else { return true }
            return last.signature != signature || now.timeIntervalSince(last.at) >= Self.todayEvery
        }
        guard due else { return nil }
        let payload = NodeToday.payload(folder: readingsFolder, at: now, timeZone: timeZone)
        lock.withLock { lastToday = (signature, now) }
        return payload
    }

    /// A page that does not fit a line is asked again smaller, by half, until it does.
    private func tooLarge(_ line: MacToNode) {
        guard var query = line.done else { return }
        var limit = min(query.limit ?? 50, DoneQuery.maxLimit)
        while limit > 1 {
            limit /= 2
            query.limit = limit
            if let text = MacNodeLink.encode(NodeToMac(done: ItemReach.done(paths: paths, query, now: line.at), at: line.at)) { _ = write(text); return }
        }
        FileHandle.standardError.write(Data("lampd mac-link: a done item is too large for a line, not sent\n".utf8))
    }

    /// How often the Inbox is sent again unchanged: its phases move with the
    /// clock (a grace ends, a probe is late), not only with the file.
    static let inboxEvery: TimeInterval = 60

    /// The Registro's Inbox when its file changed, or a minute has passed.
    func inboxDue(at now: Date) -> RegistroInboxJSON.Payload? {
        let store = RegistroStore(paths: paths)
        // A machine no team ever wrote to has an Inbox too, with nothing in it: without one the Mac
        // waits for it for ever, and draws a list still loading (J1).
        let attributes = try? FileManager.default.attributesOfItem(atPath: store.path)
        let signature = attributes.map { "\(($0[.size] as? NSNumber)?.intValue ?? 0):\(($0[.modificationDate] as? Date)?.timeIntervalSince1970 ?? 0)" } ?? "none"
        let due = lock.withLock { () -> Bool in
            guard let last = lastInbox else { return true }
            return last.signature != signature || now.timeIntervalSince(last.at) >= Self.inboxEvery
        }
        guard due else { return nil }
        let beat = (try? FileManager.default.attributesOfItem(atPath: paths.rowsFile)[.modificationDate]) as? Date
        let payload = ItemReach.payload(paths: paths, state: store.state(), now: now, heartbeat: beat)
        lock.withLock { lastInbox = (signature, now) }
        return payload
    }

    /// One line from the Mac: to the service when it answers, else on the files.
    public func take(_ text: String) {
        let trimmed = text.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !trimmed.isEmpty else { return }
        guard let line = MacNodeLink.decode(MacToNode.self, trimmed) else {
            FileHandle.standardError.write(Data("lampd mac-link: a line that is not one of the Mac's, dropped\n".utf8))
            return
        }
        if let problem = line.problem {
            FileHandle.standardError.write(Data("lampd mac-link: refused: \(problem)\n".utf8))
            return
        }
        // The Registro is a file of appends under its own lock: written here,
        // whether or not the service answers.
        if let action = line.item {
            let desk = ItemDesk(paths: paths)
            do {
                if let refused = try desk.take(action, device: "mac", now: line.at) {
                    FileHandle.standardError.write(Data("lampd mac-link: \(action.verb.rawValue) refused: \(refused.why)\n".utf8))
                    // Said back, so that the page never shows «sent» for something refused.
                    if let text = MacNodeLink.encode(NodeToMac(refused: refused, at: line.at)) { _ = write(text) }
                    return
                }
                // A star is a row of the store, not of the Registro's file: the next beat carries it.
                if action.verb == .star { lock.withLock { lastInbox = nil } }
                // Then what follows — the agent's message, the check, the act —
                // apart: the link's next line never waits on it (§7).
                let paths = self.paths
                follow { ItemDesk(paths: paths).follow(action, device: "mac", now: line.at) }
            } catch {
                FileHandle.standardError.write(Data("lampd mac-link: not kept: \(error)\n".utf8))
            }
            return
        }
        // The done items and the pictures: read and kept here, answered on the link.
        // Apart, so that a picture never holds a beat.
        if line.done != nil || line.upload != nil || line.fetch != nil || line.request != nil {
            let files = ItemFiles(paths: paths)
            var answer = NodeToMac(at: line.at)
            if let query = line.done { answer.done = ItemReach.done(paths: paths, query, now: line.at) }
            if let upload = line.upload { answer.piece = files.take(upload) }
            // A product's preview is asked by its id, and given of what this machine kept (A-W13).
            if let fetch = line.fetch { answer.piece = fetch.product == nil ? files.give(fetch) : ProductBytes(paths: paths).give(fetch) }
            if let fetch = line.request { answer.piece = RequestDesk(paths: paths).give(fetch) }
            if let text = MacNodeLink.encode(answer) { _ = write(text) } else { tooLarge(line) }
            return
        }
        // A team page's ask: answered apart, so that a Stop waited for never holds a beat.
        // Signing Claude Code in (E-N3): a session this link holds, a page to open, then the person's code.
        if let ask = line.crew, ask.verb == .login {
            let at = line.at, sessions = lock.withLock { logins }, write = self.write
            let refused = ask.problem ?? PersonOnly.refusal(caller(), to: "sign Claude Code in here")
            follow {
                if let refused {
                    if let text = MacNodeLink.encode(NodeToMac(crew: CrewAnswer(id: ask.id, ok: false, words: refused), at: at)) { _ = write(text) }
                    return
                }
                let login = sessions.answer(LoginAsk(ask))
                var answer = CrewAnswer(id: ask.id, ok: login.state != .failed, words: login.words)
                answer.login = login
                if let text = MacNodeLink.encode(NodeToMac(crew: answer, at: at)) { _ = write(text) }
            }
            return
        }
        if let ask = line.crew {
            let paths = self.paths, write = self.write
            follow {
                var answer = CrewDesk(paths: paths).answer(ask)
                if MacNodeLink.encode(NodeToMac(crew: answer, at: line.at)) == nil { answer = CrewAnswer(id: ask.id, ok: false, words: "the answer does not fit a line") }
                if let text = MacNodeLink.encode(NodeToMac(crew: answer, at: line.at)) { _ = write(text) }
            }
            return
        }
        if let ask = line.spend {
            let paths = self.paths, write = self.write
            follow {
                var answer = SpendDesk(paths: paths).answer(ask)
                if MacNodeLink.encode(NodeToMac(spend: answer, at: line.at)) == nil { answer = SpendAnswer(id: ask.id, ok: false, words: "the answer does not fit a line: ask for less") }
                if let text = MacNodeLink.encode(NodeToMac(spend: answer, at: line.at)) { _ = write(text) }
            }
            return
        }
        // The recurring work: done in the engine's store, and answered on the link,
        // with what it is like now.
        if let action = line.routine {
            let link = RoutineLink(paths: paths)
            if let text = MacNodeLink.encode(NodeToMac(routine: link.act(action), at: line.at)) { _ = write(text) }
            if action.verb != .history { lock.withLock { lastRoutines = nil } }
            return
        }
        // A project's first conversation: its first task's run is started apart, and holds no beat.
        if let ask = line.interview {
            let at = line.at
            follow { [self] in
                if let text = MacNodeLink.encode(NodeToMac(interview: InterviewLink(paths: paths).act(ask), at: at)) { _ = write(text) }
            }
            return
        }
        // The skills: an address takes as long as it takes, apart, and holds no beat.
        if let ask = line.skill {
            let at = line.at
            follow { [self] in
                if let text = MacNodeLink.encode(NodeToMac(skill: SkillLink(paths: paths).act(ask), at: at)) { _ = write(text) }
                lock.withLock { lastSkills = nil }
            }
            return
        }
        // A run stopped by the person: theirs only, said back whatever became of it (D398).
        if let stop = line.stop {
            let answer = stopped(stop, at: line.at)
            FileHandle.standardError.write(Data("lampd mac-link: stop \(stop.task): \(answer.words)\n".utf8))
            if let text = MacNodeLink.encode(NodeToMac(stopped: answer, at: line.at)) { _ = write(text) }
            return
        }
        // Whether agents may put the person's cards away: the person's word, from their Mac (D420).
        if let policy = line.tidy {
            if let why = PersonOnly.refusal(caller(), to: "say whether agents may put their cards away") {
                FileHandle.standardError.write(Data("lampd mac-link: tidy refused: \(why)\n".utf8))
                return
            }
            do {
                if let why = try TidyDesk(paths: paths).set(policy, by: "mac", now: line.at) { FileHandle.standardError.write(Data("lampd mac-link: tidy not kept: \(why)\n".utf8)) }
            } catch { FileHandle.standardError.write(Data("lampd mac-link: tidy not kept: \(error)\n".utf8)) }
            // Said back on the next beat.
            lock.withLock { lastInbox = nil }
            return
        }
        // A team stopped, resumed or woken from the project page: files, as the command line writes them.
        if let team = line.team {
            let output = TeamCommand.act(paths: paths, team, now: line.at)
            lock.withLock { lastRoutines = nil }
            FileHandle.standardError.write(Data("lampd mac-link: team \(team.verb.rawValue) \(team.project): \(output.text.split(separator: "\n").first ?? "")\n".utf8))
            return
        }
        let encoded = Data(trimmed.utf8).base64EncodedString()
        if let answer = LampDStatus.ask(paths.socket, line: "mac \(encoded)", timeout: 5) {
            if answer != "ok" { FileHandle.standardError.write(Data("lampd mac-link: \(answer)\n".utf8)) }
            return
        }
        if case .failure(let error) = MacLines.apply(line, paths: paths) {
            FileHandle.standardError.write(Data("lampd mac-link: not kept: \(error)\n".utf8))
        }
    }

    func stopped(_ stop: MacRunStop, at: Date) -> MacRunStopped {
        if let why = PersonOnly.refusal(caller(), to: "stop a run") { return MacRunStopped(task: stop.task, outcome: "refused", words: why) }
        guard let stopRun else { return MacRunStopped(task: stop.task, outcome: "refused", words: "no executor on this machine: nothing was stopped") }
        let outcome = stopRun(stop, at)
        let word: String
        switch outcome {
        case .done: word = "stopped"
        case .pending: word = "stopping"
        case .never: word = "never"
        case .already, .nothing: word = "nothing"
        }
        return MacRunStopped(task: stop.task, outcome: word, words: outcome.line)
    }

    /// The link `lampd mac-link` runs: up on standard output, with the executor of this
    /// machine for the person's Stop, and who asks read again at each.
    public static func live(paths: LampDPaths, config: LampDConfig, environment: [String: String]) -> MacLinkClient {
        let client = MacLinkClient(paths: paths, readingsFolder: NodeToday.folder(paths: paths, config: config)) { line in
            UnixSocket.sendAll(1, Array((line + "\n").utf8))
        }
        client.caller = { Caller.current(environment: environment) }
        // Where the tunnel's command looks for lampd (`MacNodeLink.remoteCommand`), against this process's own binary.
        client.binaries = { (resolved("/proc/self/exe"), resolved(paths.home + "/.local/bin/lampd")) }
        client.replace = { exec($0) }
        if let runner = TaskExecutor.live(paths: paths, config: config, environment: environment) {
            client.stopRun = { stop, at in runner.stop(id: stop.task, request(stop, at: at)) }
        }
        return client
    }

    /// The Stop of the person's Mac: from the operator, named as the Mac.
    public static func request(_ stop: MacRunStop, at: Date) -> RunCancellation {
        .requested(by: .user, id: "the Mac", reason: stop.reason?.nilIfEmpty ?? "Stop", at: at)
    }

    /// Standard input, a line at a time, at most `MacNodeLink.maxLine` long.
    public static func standardInputLines() -> () -> String? {
        var buffer: [UInt8] = []
        var finished = false
        return {
            while true {
                if let newline = buffer.firstIndex(of: 0x0A) {
                    let line = String(decoding: buffer[..<newline], as: UTF8.self)
                    buffer.removeSubrange(...newline)
                    return line
                }
                if finished {
                    guard !buffer.isEmpty else { return nil }
                    defer { buffer = [] }
                    return String(decoding: buffer, as: UTF8.self)
                }
                guard let bytes = UnixSocket.readSome(0) else { finished = true; continue }
                buffer += bytes
                if buffer.count > MacNodeLink.maxLine * 2 { buffer = []; finished = true }
            }
        }
    }
}
