import Foundation
import LampBoardCore
import LampBoardNodeLink
import UIKit

/// A machine the person added, as a source of lights (D175, D176, §2.4 of the mobile plan).
///
/// **The read key first.** A connection with the phone's read key (Keychain,
/// no biometry) asks for `v1`. On a machine with `lampd`, where `lampd devices
/// add` forced that key to `lampd v1-stdio`, the machine is heard as it changes,
/// with no clock and no Face ID; when its service is stopped `lampd` reads the
/// files itself and says so (`hello.mode == files`, the strip says «reading
/// files»), still without Face ID.
///
/// **The action key as the fallback, said.** Where the read key is refused, or
/// gets in and nothing answers `v1` (no `lampd`, or Tailscale SSH on the
/// tailnet's port 22), the machine is read as before W3: one connection with the
/// action key (Secure Enclave, Face ID), `v1` if it serves it, else the Core's
/// own probe every 10 seconds (`V1ProbeSource`, `ProbeLink`). The strip says why
/// (`MachineCondition.limited(ReadFallback)`).
///
/// Either way the rows reach the screen through the same `V1Link` and the same
/// mapping. A machine that stops answering keeps its rows with their age (D21).
@MainActor
final class MachineSource: LightsSource {
    let machine: Machine
    let link: MachineLink?
    let readLink: ReadLink?

    private(set) var condition: MachineCondition = .connecting
    private(set) var rows: [V1Row] = []
    private var stateAt: Date?
    private var feed: AsyncThrowingStream<LightsEvent, Error>.Continuation?
    private var runner: Task<Void, Never>?
    private var v1: V1Link?
    private var probe: ProbeLink?
    /// Why the read key did not serve the lights, once known.
    private(set) var readFallback: ReadFallback?
    /// Stopped trying until the person is back: Face ID was refused, or the
    /// machine refused the key. Trying again on a clock would raise a prompt, or
    /// sign a refused key, over and over.
    private(set) var parked = false
    /// The read key asked again on a clock while the fallback lasts (`ReadRetry`).
    private var readRetryTask: Task<Void, Never>?
    /// `push.register` answers waited for, by request id; one that arrives
    /// before its waiter is kept for it.
    private var pushWaiters: [Int: CheckedContinuation<V1PushAccepted, Error>] = [:]
    private var pushAnswers: [Int: Result<V1PushAccepted, Error>] = [:]
    /// «While you were away», as the machine said it once in `hello`.
    private(set) var away: String?
    /// Transcripts asked for and not yet arrived, by session.
    private var transcripts: [String: [(token: UUID, continuation: CheckedContinuation<V1Transcript, Error>)]] = [:]
    /// Who waits for the machine's Inbox (ADR-69), answered by the next `inbox` or by nothing.
    private var inboxWaiters: [(token: UUID, continuation: CheckedContinuation<RegistroInboxJSON.Payload?, Never>)] = []
    /// Who waits for the day's readings (D4), and the requests asked for them:
    /// a `lampd` that predates them refuses the op, and the wait ends at once.
    private var todayWaiters: [(token: UUID, continuation: CheckedContinuation<TodayJSON.Payload?, Never>)] = []
    private var todayRequests: Set<Int> = []
    /// Pages and pictures of the Inbox asked for, by request: what a request is
    /// answered with, whatever it is.
    private var answerWaiters: [Int: CheckedContinuation<V1Client.Event?, Never>] = [:]
    private var earlyAnswers: [Int: V1Client.Event] = [:]
    /// Requests being sent: an answer may come before its request is known by its id.
    private var asking = 0

    /// How long a machine has to say `hello` before it is read over ssh instead.
    static let helloWait: TimeInterval = 6
    /// How often a live `v1` connection tells the store its state is current.
    static let freshEvery: TimeInterval = 5

    init(machine: Machine) {
        self.machine = machine
        if let pinned = machine.hostKey.flatMap({ try? NodeHostKey(openSSH: $0) }) {
            // A Mac moves on the LAN (DHCP): Bonjour says where it is now (§2.5).
            let extra: MachineRoute.Extra? = machine.isMac ? Self.bonjourAddress(fingerprint: machine.shortFingerprint, user: machine.user) : nil
            let route = MachineRoute(endpoints: machine.endpoints, extra: extra)
            link = MachineLink(route: route, hostKey: pinned, unlock: {
                try await ActionKeyStore.shared.unlocked(reason: "Use this phone's key to reach your machines")
            }, wouldAsk: { ActionKeyStore.shared.wouldAsk })
            readLink = ReadLink(route: route, hostKey: pinned, key: { try ReadKeyStore.shared.key() })
        } else {
            link = nil
            readLink = nil
        }
    }

    /// Where Bonjour says a paired Mac is now, as an address to try.
    nonisolated static func bonjourAddress(fingerprint: String?, user: String) -> MachineRoute.Extra {
        return { @Sendable () async -> [NodeEndpoint] in
            let found: (host: String, port: Int)? = await MacBrowser.shared.address(forFingerprint: fingerprint)
            guard let found else { return [] }
            return [NodeEndpoint(host: found.host, port: found.port, user: user)]
        }
    }

    var id: String { Self.sourceId(for: machine) }
    var displayName: String { machine.name }
    var kind: SourceKind { machine.isMac || hello?.source.kind == .mac ? .mac : .node }
    private(set) var hello: V1Hello?
    /// The name the source gives itself in `hello`.
    var helloName: String? { hello?.source.name }
    /// The Mac's settings the phone needs for this source (W5): its own for a
    /// Mac, the copy it wrote into a node's `lampd`. `nil` until written.
    var settings: MacNodeSettings? { hello?.settings }
    /// A Mac that refused a terminal or an action because «Terminal and actions
    /// from iPhone & iPad» is off (Q17): said on its rows until the next try.
    private(set) var macActionsOff = false
    /// A Mac whose switch said no (Q17).
    var macSwitchOff: Bool { machine.isMac && macActionsOff }
    private var watchingBonjour = false

    static func sourceId(for machine: Machine) -> String { "machine-" + machine.id.uuidString.lowercased() }

    var terminal: TerminalAvailability {
        switch condition {
        case .live, .readingFiles, .limited: return .available
        default: return .unavailable
        }
    }

    func terminalAvailability(for session: LightSession) -> TerminalAvailability {
        if machine.isMac {
            return Self.macTerminalAvailability(for: session, machine: terminal, switchOff: macActionsOff)
        }
        return Self.terminalAvailability(for: session, machine: terminal)
    }

    /// A Mac's rows (W5): its own sessions open through its bridge, unless its
    /// switch said no (Q17); a row it relays for a node opens nowhere from here
    /// — the phone reaches that node only through the Mac, which takes no
    /// terminal for another machine.
    static func macTerminalAvailability(for session: LightSession, machine: TerminalAvailability,
                                        switchOff: Bool) -> TerminalAvailability {
        guard machine == .available else { return .unavailable }
        if session.relayedFrom != nil { return .elsewhere }
        if switchOff { return .offOnThisMac }
        return terminalAvailability(for: session, machine: machine)
    }

    /// The Mac's switch was found off by a refusal; Try again, or the app's
    /// return, asks again.
    func macSaidOff() {
        guard machine.isMac, !macActionsOff else { return }
        macActionsOff = true
        publishRows()
    }

    /// A session in a tmux pane opens in its terminal, whatever its lamp; one
    /// outside tmux says why; a machine that cannot be reached opens nothing.
    static func terminalAvailability(for session: LightSession, machine: TerminalAvailability) -> TerminalAvailability {
        guard machine == .available else { return .unavailable }
        if session.heldByMac { return .unavailable }
        // In tmux, or in the background: `claude attach` opens it (L.A8).
        return session.terminalTarget == nil && session.jobId == nil ? .notInTmux : .available
    }

    /// A row read over ssh carries no question to answer; one the Mac holds is answered there.
    func canAnswerFromList(_ session: LightSession) -> Bool {
        session.stateBasis == nil && !session.heldByMac && session.terminalTarget != nil
    }

    // MARK: - Running

    func start() {
        guard runner == nil else { return }
        if machine.isMac, !watchingBonjour {
            watchingBonjour = true
            MacBrowser.shared.watch()
        }
        guard let link, let readLink else {
            condition = .unreachable("its host key was never confirmed: remove it and add it again")
            return
        }
        runner = Task { [weak self] in await self?.run(read: readLink, act: link) }
    }

    func stop() {
        if watchingBonjour {
            watchingBonjour = false
            MacBrowser.shared.unwatch()
        }
        runner?.cancel()
        runner = nil
        readRetryTask?.cancel()
        readRetryTask = nil
        parked = false
        for (sessionId, waiting) in transcripts {
            for one in waiting { failTranscript(sessionId, token: one.token, LightsSourceError.unreachable(displayName)) }
        }
        let v1 = v1, probe = probe, link = link, readLink = readLink
        self.v1 = nil
        self.probe = nil
        Task {
            await v1?.stop()
            await probe?.stop()
            await link?.drop()
            await readLink?.drop()
        }
        feed?.finish()
    }

    /// Back from the background, or Try again: look now rather than at the next
    /// tick, and start over where the person was waited for.
    func wake() {
        if macActionsOff {
            macActionsOff = false
            publishRows()
        }
        if parked {
            parked = false
            setCondition(.connecting)
            start()
            return
        }
        let probe = probe
        Task { await probe?.look() }
        if Self.readRetry(after: readFallback) != .never { Task { await self.tryTheReadKeyAgain() } }
    }

    /// When a machine read in the fallback tries the read key again by itself.
    enum ReadRetry: Equatable {
        case never
        /// Each time the app comes back to the front, and with Try again.
        case onWake
        /// Those, and on a clock while the app is in front.
        case onWakeAndEvery(TimeInterval)
    }

    /// A refused key is tried again when the person may have authorised it
    /// (gesture 17): at each return, never on a clock, which would sign a refused
    /// key over and over. A machine that let the key in and served nothing (no
    /// service yet, or stopped and not reading the files) is tried on a clock
    /// too: the service may start at any time, and nobody has anything to do for
    /// it, so nobody would think of coming back (W3b's gap, closed in W3c).
    static func readRetry(after fallback: ReadFallback?) -> ReadRetry {
        switch fallback {
        case nil: return .never
        case .readKeyRefused?: return .onWake
        case .noService?: return .onWakeAndEvery(noServiceRetry)
        }
    }

    /// How often a machine with no service answering the read key is asked again.
    static let noServiceRetry: TimeInterval = 60

    /// A machine read with the action key because the read key did not serve:
    /// has it been authorised since (gesture 17), or has its service started?
    /// Asked with the read key alone, so never a Face ID; if it serves now, the
    /// lights go back to it.
    private func tryTheReadKeyAgain() async {
        guard let why = readFallback, Self.readRetry(after: why) != .never, let readLink, let link else { return }
        guard (try? await readLink.current()) != nil, readFallback == why else { return }
        if case .noService = why {
            // In is not enough: something must answer `v1` there now.
            let trial = V1Link(name: device) { try await readLink.openV1() }
            await trial.start()
            var heard = false
            let deadline = Date().addingTimeInterval(Self.helloWait)
            while Date() < deadline, !Task.isCancelled {
                if await trial.hello != nil { heard = true; break }
                try? await Task.sleep(nanoseconds: 100_000_000)
            }
            await trial.stop()
            guard heard, readFallback == why else {
                await readLink.drop()
                return
            }
        }
        readRetryTask?.cancel()
        readRetryTask = nil
        runner?.cancel()
        let v1 = v1, probe = probe
        self.v1 = nil
        self.probe = nil
        await v1?.stop()
        await probe?.stop()
        readFallback = nil
        parked = false
        setCondition(.connecting)
        runner = Task { [weak self] in await self?.run(read: readLink, act: link) }
    }

    /// Pull-to-refresh: a machine read over ssh looks now, and the store hears the
    /// answer and its age before the gesture lets go.
    func lookNow() async {
        guard let probe else { return }
        await probe.look()
        await checkProbe(probe, source: probe.source)
    }

    private var device: String { UIDevice.current.userInterfaceIdiom == .pad ? "ipad" : "iphone" }

    private func run(read: ReadLink, act: MachineLink) async {
        switch await runWithReadKey(read) {
        case .done:
            return
        case .fallback(let why):
            readFallback = why
            guard !Task.isCancelled else { return }
            if case .onWakeAndEvery(let seconds) = Self.readRetry(after: why) {
                readRetryTask?.cancel()
                readRetryTask = Task { [weak self] in
                    while !Task.isCancelled {
                        try? await Task.sleep(nanoseconds: UInt64(seconds * 1_000_000_000))
                        guard !Task.isCancelled, UIApplication.shared.applicationState != .background else { continue }
                        await self?.tryTheReadKeyAgain()
                    }
                }
            }
            await runWithActionKey(act)
        }
    }

    enum ReadOutcome: Equatable {
        /// Served and followed until the source stopped, or nothing more to try.
        case done
        /// The read key does not serve the lights here: read with the action key.
        case fallback(ReadFallback)
    }

    /// The lights through the read key: never Face ID, whatever happens.
    private func runWithReadKey(_ read: ReadLink) async -> ReadOutcome {
        var wait: TimeInterval = 2
        while !Task.isCancelled {
            do {
                _ = try await read.current()
                break
            } catch {
                switch Self.readFailure(error) {
                case .stop(let condition):
                    setCondition(condition)
                    return .done
                case .fallback(let why):
                    return .fallback(why)
                case .retry(let condition):
                    setCondition(condition)
                    try? await Task.sleep(nanoseconds: UInt64(wait * 1_000_000_000))
                    wait = min(wait * 2, 30)
                }
            }
        }
        guard !Task.isCancelled else { return .done }

        let served = V1Link(name: device) { try await read.openV1() }
        await served.start()
        if await heardHello(served) {
            v1 = served
            setCondition(Self.condition(for: hello))
            let fresh = Task { [weak self] in
                while !Task.isCancelled {
                    try? await Task.sleep(nanoseconds: UInt64(Self.freshEvery * 1_000_000_000))
                    await self?.tellFresh(served)
                }
            }
            await follow(served)
            fresh.cancel()
            await served.stop()
            return .done
        }
        let incompatible: Bool
        if case .incompatible = await served.status { incompatible = true } else { incompatible = false }
        await served.stop()
        await read.drop()
        if incompatible || Task.isCancelled { return .done }
        let used = await read.route.lastGood
        let tailscale = used.map { MachineAddressing.isTailscaleSSH(host: $0.host, port: $0.port) } ?? false
        return .fallback(.noService(tailscaleSSH: tailscale))
    }

    /// What a failure to open the read connection means.
    enum ReadFailure: Equatable {
        /// Nothing more to try: said, and left there.
        case stop(MachineCondition)
        /// The read key will not do here: the action key's way.
        case fallback(ReadFallback)
        /// The machine did not answer: try again later, saying so.
        case retry(MachineCondition)
    }

    static func readFailure(_ error: Error) -> ReadFailure {
        switch MachineFailure.condition(of: error) {
        case .hostKeyChanged(let presented):
            return .stop(.hostKeyChanged(presented: presented))
        case .keyRefused:
            return .fallback(.readKeyRefused)
        case let other:
            return .retry(other)
        }
    }

    /// The condition a `hello` says: `lampd` with its service, or reading the files itself.
    static func condition(for hello: V1Hello?) -> MachineCondition {
        hello?.mode == .files ? .readingFiles : .live
    }

    /// A live connection that has not gone quiet: its state is current now, even
    /// when no row changed (a machine at rest sends pings, not rows).
    private func tellFresh(_ link: V1Link) async {
        guard probe == nil, await link.status == .live, !(await link.isStale), condition == Self.condition(for: hello) else { return }
        stateAt = Date()
        feed?.yield(.condition(condition, stateAt: stateAt))
    }

    /// The lights through the action key, as before W3: `v1` if the machine serves
    /// it to that key, else the probe. Reached only when the read key did not serve.
    private func runWithActionKey(_ link: MachineLink) async {
        var wait: TimeInterval = 2
        while !Task.isCancelled {
            do {
                _ = try await link.current()
                break
            } catch {
                setCondition(MachineFailure.condition(of: error))
                if case .hostKeyChanged = condition { return }
                if Self.waitsForThePerson(error) {
                    guard !Task.isCancelled else { return }
                    parked = true
                    runner = nil
                    return
                }
                try? await Task.sleep(nanoseconds: UInt64(wait * 1_000_000_000))
                wait = min(wait * 2, 30)
            }
        }
        guard !Task.isCancelled else { return }
        let device = self.device

        // `v1` first.
        let direct = V1Link(name: device) { try await link.openV1() }
        await direct.start()
        if await heardHello(direct) {
            v1 = direct
            setCondition(.live)
            await follow(direct)
            await direct.stop()
            return
        }
        await direct.stop()
        guard !Task.isCancelled else { return }

        // No `v1` here: the lights read over ssh.
        let source = V1ProbeSource(identity: V1SourceIdentity(kind: .node, name: machine.name), startedAt: Date(),
                                   journal: UUID().uuidString)
        let probe = ProbeLink(source: source, interval: ProbeTiming.interval) { command in try await link.run(command) }
        self.probe = probe
        await probe.start()
        let local = V1Link(name: device) { probe.channel(device: device) }
        v1 = local
        await local.start()
        let watcher = Task { [weak self] in
            while !Task.isCancelled {
                try? await Task.sleep(nanoseconds: 1_000_000_000)
                await self?.checkProbe(probe, source: source)
            }
        }
        await follow(local)
        // Cancelled, wherever it was: what this run made stops with it, even what
        // `stop()` came too early to see.
        watcher.cancel()
        await local.stop()
        await probe.stop()
    }

    /// A failure only the person can clear: no retry until they are back.
    static func waitsForThePerson(_ error: Error) -> Bool {
        if error is ActionKeyStore.KeyError { return true }
        if case .keyRefused = MachineFailure.condition(of: error) { return true }
        return false
    }

    /// `true` once the machine says `hello`; `false` when its channel fails or
    /// stays silent for `helloWait`.
    private func heardHello(_ link: V1Link) async -> Bool {
        let deadline = Date().addingTimeInterval(Self.helloWait)
        while Date() < deadline, !Task.isCancelled {
            if let hello = await link.hello {
                self.hello = hello
                return true
            }
            if case .waiting = await link.status { return false }
            if case .incompatible(let why) = await link.status {
                setCondition(.unreachable("it needs another version of this app: \(why)"))
                return false
            }
            try? await Task.sleep(nanoseconds: 100_000_000)
        }
        return false
    }

    private func follow(_ link: V1Link) async {
        for await event in link.events {
            switch event {
            case .changed:
                rows = await link.rows
                if probe == nil { stateAt = Date() }
                publishRows()
            case .hello(let hello):
                self.hello = hello
                if let line = hello.away { away = line }
                if probe == nil, condition == .live || condition == .readingFiles {
                    setCondition(Self.condition(for: hello))
                }
            case .transcript(let transcript):
                finishTranscripts(with: transcript)
            case .pushAccepted(let re, let accepted):
                if let re { answerPush(re, .success(accepted)) }
            case .refused(let re?, let failure) where pushWaiters[re] != nil:
                answerPush(re, .failure(PushRefused(message: failure.message)))
            case .refused(let re?, _) where todayRequests.contains(re):
                todayRequests.remove(re)
                answerToday(nil)
            case .today(let today):
                answerToday(today)
            case .stale:
                if probe == nil { setCondition(.unreachable("it stopped answering")) }
            case .inbox(let inbox):
                let waiting = inboxWaiters
                inboxWaiters = []
                for waiter in waiting { waiter.continuation.resume(returning: inbox) }
            case .donePage(let re?, _), .piece(let re?, _), .team(let re?, _):
                answer(re, event)
            case .refused(let re?, _) where answerWaiters[re] != nil:
                answer(re, nil)
            case .bye, .reconnect, .incompatible, .refused, .done, .donePage, .piece, .runs, .runLog, .team:
                break
            }
            if probe == nil, await link.status == .live, condition != Self.condition(for: hello), !(await link.isStale) {
                setCondition(Self.condition(for: hello))
            }
        }
    }

    /// The probe's verdict on the machine: answered, or why not.
    private func checkProbe(_ probe: ProbeLink, source: V1ProbeSource) async {
        let verdict = Self.probeVerdict(error: await probe.lastError, looks: await probe.looks,
                                        answeredAt: source.answeredAt, condition: condition, told: stateAt,
                                        limited: .limited(readFallback))
        stateAt = source.answeredAt
        guard verdict.tells else { return }
        condition = verdict.condition
        feed?.yield(.condition(condition, stateAt: stateAt))
    }

    /// What one check of the probe says, and whether the store must hear it.
    ///
    /// Every new answer is told, even when the condition stays `limited` and no
    /// row changed: the store dates the machine's state by what it is told, and
    /// a quiet machine (sessions at rest, so the same rows at every look) was
    /// otherwise told nothing, read as a minute stale, faded, and its terminals
    /// refused: the yellow rows of the first build that would not open.
    static func probeVerdict(error: String?, looks: Int, answeredAt: Date?, condition: MachineCondition,
                             told: Date?, limited: MachineCondition = .limited(nil)) -> (condition: MachineCondition, tells: Bool) {
        var next = condition
        if let error, looks > 0 {
            next = .unreachable(reason(error))
        } else if answeredAt != nil {
            next = limited
        }
        return (next, next != condition || answeredAt != told)
    }

    private static func reason(_ text: String) -> String {
        if text.contains("hostKeyMismatch") || text.contains("host key mismatch") { return "its host key changed" }
        if text.contains("could not be read") { return "its answer could not be read (is python3 there?)" }
        if text.contains("took longer") { return "it did not answer in time" }
        return "the connection failed"
    }

    private func setCondition(_ new: MachineCondition) {
        guard new != condition else { return }
        condition = new
        feed?.yield(.condition(new, stateAt: stateAt))
    }

    private func publishRows() {
        feed?.yield(.replace(sessions: sessions, at: stateAt))
        feed?.yield(.condition(condition, stateAt: stateAt))
    }

    /// The rows as the column draws them, relayed rows said as such.
    private var sessions: [LightSession] {
        rows.map { LightSession(row: $0, sourceId: id, servedBy: hello?.source) }
    }

    // MARK: - LightsSource

    func hello() async throws -> SourceHello {
        guard let hello else { throw LightsSourceError.unreachable(displayName) }
        return SourceHello(protocolVersion: hello.protocol, minClient: hello.minClient,
                           serverVersion: hello.version, stateAge: hello.stateAge.seconds ?? 0)
    }

    func snapshot() async throws -> LightsSnapshot {
        start()
        let reachable: Bool
        switch condition {
        case .live, .readingFiles, .limited, .connecting: reachable = true
        default: reachable = false
        }
        return LightsSnapshot(seq: 0, sessions: sessions,
                              stateAt: stateAt ?? Date(), reachable: reachable,
                              unreachableSince: reachable ? nil : stateAt)
    }

    func events(since seq: UInt64) -> AsyncThrowingStream<LightsEvent, Error> {
        feed?.finish()
        let (stream, continuation) = AsyncThrowingStream.makeStream(of: LightsEvent.self)
        feed = continuation
        continuation.yield(.condition(condition, stateAt: stateAt))
        return stream
    }

    func transcript(_ sessionId: String, last: Int) async throws -> TranscriptSlice {
        guard let v1, probe == nil else {
            throw TranscriptUnavailable.readOverSSH
        }
        let token = UUID()
        let transcript = try await withCheckedThrowingContinuation { (continuation: CheckedContinuation<V1Transcript, Error>) in
            transcripts[sessionId, default: []].append((token, continuation))
            Task { [weak self] in
                do {
                    _ = try await v1.send(.transcript(session: sessionId, limit: last))
                } catch {
                    self?.failTranscript(sessionId, token: token, error)
                    return
                }
                try? await Task.sleep(nanoseconds: 15_000_000_000)
                self?.failTranscript(sessionId, token: token, LightsSourceError.unreachable(self?.displayName ?? "The machine"))
            }
        }
        let messages = transcript.messages.enumerated().map { index, message in
            TranscriptMessage(id: index, role: message.role == "user" ? .user : .assistant, text: message.text, at: message.at)
        }
        return TranscriptSlice(messages: messages, omitted: transcript.notSent)
    }

    /// A transcript names its session: every request for it is answered.
    private func finishTranscripts(with transcript: V1Transcript) {
        for waiting in transcripts.removeValue(forKey: transcript.session) ?? [] {
            waiting.continuation.resume(returning: transcript)
        }
    }

    /// The Registro's Inbox, asked of the machine; nil when it has none, or no answer
    /// came in ten seconds (an older `lampd` refuses the request as unknown).
    func inbox() async -> RegistroInboxJSON.Payload? {
        guard let v1, probe == nil else { return nil }
        let token = UUID()
        return await withCheckedContinuation { (continuation: CheckedContinuation<RegistroInboxJSON.Payload?, Never>) in
            inboxWaiters.append((token, continuation))
            Task { [weak self] in
                _ = try? await v1.send(.inbox)
                try? await Task.sleep(nanoseconds: 10_000_000_000)
                self?.giveUpInbox(token)
            }
        }
    }

    /// The day's readings, asked of the machine; nil when it keeps none, its
    /// `lampd` predates them, or no answer came in ten seconds.
    func today() async -> TodayJSON.Payload? {
        guard let v1, probe == nil else { return nil }
        let token = UUID()
        return await withCheckedContinuation { (continuation: CheckedContinuation<TodayJSON.Payload?, Never>) in
            todayWaiters.append((token, continuation))
            Task { [weak self] in
                if let id = try? await v1.send(.today) { self?.todayRequests.insert(id) }
                try? await Task.sleep(nanoseconds: 10_000_000_000)
                self?.giveUpToday(token)
            }
        }
    }

    /// One request of the Inbox and what it is answered with; nil when it is
    /// refused (an older `lampd`), or nothing came in fifteen seconds.
    private func ask(_ request: V1Request) async -> V1Client.Event? {
        guard let v1, probe == nil else { return nil }
        asking += 1
        let sent = try? await v1.send(request)
        asking -= 1
        let early = sent.flatMap { earlyAnswers.removeValue(forKey: $0) }
        if asking == 0 { earlyAnswers = [:] }
        guard let id = sent, early == nil else { return early }
        return await withCheckedContinuation { continuation in
            answerWaiters[id] = continuation
            Task {
                try? await Task.sleep(nanoseconds: 15_000_000_000)
                self.answer(id, nil)
            }
        }
    }

    private func answer(_ id: Int, _ event: V1Client.Event?) {
        if let waiter = answerWaiters.removeValue(forKey: id) {
            waiter.resume(returning: event)
        } else if let event, asking > 0 {
            earlyAnswers[id] = event
        }
    }

    func teamRead(_ ask: TeamAsk) async -> TeamAnswer? {
        guard ask.isRead, ask.problem == nil, case .team(_, let answer)? = await self.ask(.team(ask)) else { return nil }
        return answer
    }

    func inboxPage(_ query: DoneQuery) async -> DonePage? {
        guard query.problem == nil, case .donePage(_, let page)? = await ask(.done(query)) else { return nil }
        return page
    }

    func picture(item: String, file: ItemFile) async -> Data? {
        var data = Data()
        while data.count < ItemFile.maxBytes {
            let fetch = ItemFetch(item: item, file: file.id, offset: data.count)
            guard fetch.problem == nil, case .piece(_, let piece)? = await ask(.fetch(fetch)), piece.file?.id == file.id,
                  piece.offset == data.count, let bytes = piece.data.flatMap({ Data(base64Encoded: $0) }), !bytes.isEmpty else { return nil }
            data.append(bytes)
            if piece.last == true { return data }
        }
        return nil
    }

    private func answerToday(_ today: TodayJSON.Payload?) {
        let waiting = todayWaiters
        todayWaiters = []
        for waiter in waiting { waiter.continuation.resume(returning: today) }
    }

    private func giveUpToday(_ token: UUID) {
        guard let index = todayWaiters.firstIndex(where: { $0.token == token }) else { return }
        todayWaiters.remove(at: index).continuation.resume(returning: nil)
    }

    private func giveUpInbox(_ token: UUID) {
        guard let index = inboxWaiters.firstIndex(where: { $0.token == token }) else { return }
        inboxWaiters.remove(at: index).continuation.resume(returning: nil)
    }

    private func failTranscript(_ sessionId: String, token: UUID, _ error: Error) {
        guard var waiting = transcripts[sessionId], let index = waiting.firstIndex(where: { $0.token == token }) else { return }
        let gone = waiting.remove(at: index)
        transcripts[sessionId] = waiting.isEmpty ? nil : waiting
        gone.continuation.resume(throwing: error)
    }

    func send(_ command: LightsCommand) async throws {
        // The low-power actions (§2.2) go to the machine as `cmd`, through whatever
        // key reads the lights: `lampd` keeps them for every device, with their
        // dates for the Mac 2.4's merge (§2.12). The phone keeps its own copy too,
        // so the column is arranged at once and on a machine read over ssh, which
        // keeps nothing.
        guard let v1, probe == nil else {
            if case .dismiss = command {
                throw LightsSourceError.unreachable("\(displayName) keeps no list from here: its LampBoard service does not answer")
            }
            return
        }
        for one in Self.commands(command, rows: rows, sourceId: id, servedBy: hello?.source) {
            _ = try? await v1.send(.command(one))
        }
    }

    /// A phone's command as the machine's `cmd`s: the row is a project here, a
    /// session there, so a choice about a row is sent for each of its sessions.
    static func commands(_ command: LightsCommand, rows: [V1Row], sourceId: String,
                         servedBy: V1SourceIdentity? = nil) -> [V1Command] {
        func sessions(_ key: String) -> [String] {
            rows.filter {
                LightSession.key(sourceId: sourceId, relayedFrom: LightSession.relayed($0, servedBy: servedBy),
                                 project: $0.session.path) == key
            }.map(\.id)
        }
        switch command {
        case .markSeen(let ids):
            return ids.map { V1Command(action: .markSeen, session: $0) }
        case .markUnread(let id):
            return [V1Command(action: .markUnread, session: id)]
        case .rename(let key, let name):
            return sessions(key).map { V1Command(action: .rename, session: $0, name: name ?? "") }
        case .hide(let key, let hidden):
            return sessions(key).map { V1Command(action: .hide, session: $0, on: hidden) }
        case .mute(let key, let muted):
            return sessions(key).map { V1Command(action: .mute, session: $0, on: muted) }
        case .calmBlink(let key, let calm):
            return sessions(key).map { V1Command(action: .calmBlink, session: $0, on: calm) }
        case .dismiss(let key):
            return sessions(key).map { V1Command(action: .dismiss, session: $0) }
        case .focus:
            return [V1Command(action: .focus)]
        case .presence(let session):
            // The app in front (Q5), in this machine's session when one is open.
            let mine = session.flatMap { id in rows.contains { $0.id == id } ? id : nil }
            return [V1Command(action: .focus, session: mine)]
        case .order(let keys):
            let ids = keys.flatMap(sessions)
            return ids.isEmpty ? [] : [V1Command(action: .order, ids: Array(ids.prefix(V1Command.maxIds)))]
        case .language(let value):
            return [V1Command(action: .language, name: value)]
        }
    }

    // MARK: - Notifications (W4)

    /// A machine whose `v1` answers here takes a push registration (`lampd`; the
    /// Mac from 2.4). One read over ssh does not: nothing there would send.
    var servesPush: Bool { v1 != nil && probe == nil && hello != nil }

    /// What the relay last said to this machine, from its `hello`.
    var relayHealth: V1RelayHealth? { hello?.relay }

    /// «While you were away» is said once.
    func takeAway() -> String? {
        defer { away = nil }
        return away
    }

    struct PushRefused: LocalizedError {
        let message: String
        var errorDescription: String? { message }
    }

    /// `push.register` on the live channel; the machine's half of the envelope
    /// key, or why not.
    func registerPush(_ registration: V1PushRegistration) async -> Result<V1PushAccepted, Error> {
        guard let v1, probe == nil else { return .failure(LightsSourceError.unreachable(displayName)) }
        do {
            let id = try await v1.send(.pushRegister(registration))
            if let early = pushAnswers.removeValue(forKey: id) { return early }
            let accepted = try await withCheckedThrowingContinuation { continuation in
                pushWaiters[id] = continuation
                Task { [weak self] in
                    try? await Task.sleep(nanoseconds: 15_000_000_000)
                    self?.answerPush(id, .failure(LightsSourceError.unreachable(self?.displayName ?? "the machine")))
                }
            }
            return .success(accepted)
        } catch {
            return .failure(error)
        }
    }

    private func answerPush(_ id: Int, _ result: Result<V1PushAccepted, Error>) {
        if let waiter = pushWaiters.removeValue(forKey: id) {
            waiter.resume(with: result)
        } else if pushAnswers.count < 16 {
            pushAnswers[id] = result
        }
    }

    /// «Don't alert me» from a notification: the row's mute, by its session id,
    /// even before the rows are read again.
    func silence(session: String) async {
        guard let v1, probe == nil else { return }
        _ = try? await v1.send(.command(V1Command(action: .mute, session: session, on: true)))
    }

    func makeTerminal(for sessionId: String) -> TerminalTransport? {
        guard let link, let session = sessions.first(where: { $0.id == sessionId }),
              terminalAvailability(for: session) == .available else { return nil }
        if machine.isMac {
            let target: MacTerminalTarget
            if let tmux = session.terminalTarget { target = .tmux(session: tmux) } else if let job = session.jobId { target = .job(job) } else { return nil }
            return macTerminal(link: link, target: target)
        }
        if let target = session.terminalTarget {
            return NodeTerminalTransport(link: link, session: target, name: machine.name)
        }
        // A background session: `claude attach`, one at a time (D130, L.A8).
        guard let job = session.jobId else { return nil }
        return CommandTerminalTransport(link: link, kind: .background(job: job), machineName: machine.name)
    }

    func makeTerminal(_ target: LiveTerminal.Kind) -> TerminalTransport? {
        guard let link, terminal == .available else { return nil }
        if machine.isMac {
            guard !macActionsOff else { return nil }
            switch target {
            case .tmux(let name): return macTerminal(link: link, target: .tmux(session: name))
            case .shell(let root): return macTerminal(link: link, target: .shell(root: root))
            }
        }
        switch target {
        case .tmux(let name):
            return NodeTerminalTransport(link: link, session: name, name: machine.name)
        case .shell(let root):
            return CommandTerminalTransport(link: link, kind: .shell(root: root), machineName: machine.name)
        }
    }

    /// The actions on this machine, with the action key (W3): what its link can do.
    private(set) lazy var actions: MachineActions? = link.map { link in
        let actions = MachineActions(machineName: machine.name, link: link, isMac: machine.isMac,
                                     settings: { [weak self] in self?.settings })
        actions.onMacOff = { [weak self] in self?.macSaidOff() }
        return actions
    }

    /// A terminal through a Mac's bridge (§2.6), with the action key: Face ID.
    private func macTerminal(link: MachineLink, target: MacTerminalTarget) -> TerminalTransport {
        let transport = CommandTerminalTransport(link: link, mac: target, machineName: machine.name)
        transport.onMacOff = { [weak self] in self?.macSaidOff() }
        return transport
    }
}

/// Why a row read over ssh has no transcript to show.
enum TranscriptUnavailable: LocalizedError {
    case readOverSSH

    var errorDescription: String? {
        "This machine is read over ssh until LampBoard's service runs there: its conversations cannot be read from the phone yet. Open the terminal instead."
    }
}
