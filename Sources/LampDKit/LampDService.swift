import Foundation
import LampBoardCore
#if canImport(Glibc)
import Glibc
#elseif canImport(Musl)
import Musl
#elseif canImport(Darwin)
import Darwin
#endif

/// The service: one look at the files every few seconds on the main loop, and
/// the `v1` connections the read key's command brings in through a Unix socket.
///
/// The main loop is the only thing that tells systemd it is alive
/// (`WATCHDOG=1`, ADR-65 point 6, E10). A loop that stops — a look that never
/// returns, a lock never released — stops the heartbeat, and systemd kills the
/// process and starts it again; a heartbeat from a thread of its own would keep
/// a frozen service "alive" for ever, which is the failure this machine is known
/// for (`~/AGENTS.md`: alive, on an old state).
///
/// Connections never hold the loop: each has a thread that reads, and a thread
/// that writes from a queue of its own, so a phone on a slow network fills its
/// own queue — and is dropped past a bound, to come back with `since` — rather
/// than the loop's.
public final class LampDService: @unchecked Sendable {

    public let paths: LampDPaths
    public let config: LampDConfig
    public let source: NodeSource
    private let probe: LocalProbe
    private let log: LampDLog
    /// The checks' hooks (`LAMPD_TEST_HOOKS=1`): the file that stops the loop on
    /// purpose, for the watchdog's bite. Never set by the unit in the repository.
    private let testHooks: Bool

    private let state = NSCondition()
    private var stopping = false
    private var lookRequested = false
    private var looks = 0
    private var connections: [ObjectIdentifier: Connection] = [:]
    private var listener: Int32 = -1
    /// The hooks' port in tee (W5): `nil` until the service holds it.
    public private(set) var tee: HookTee?
    /// Why the hooks' port is not held, when it is not: `status` and `doctor` say it.
    public private(set) var hookPortProblem: String?
    /// The port the hooks' listener is bound to, when held.
    public private(set) var hookPort: UInt16?
    private let hookPortOverride: UInt16?

    public init(paths: LampDPaths, config: LampDConfig, version: String, log: LampDLog,
                probeEnvironment: [String: String?] = [:], testHooks: Bool = false, hookPortOverride: UInt16? = nil) {
        self.paths = paths
        self.config = config
        self.log = log
        self.testHooks = testHooks
        self.hookPortOverride = hookPortOverride
        probe = LocalProbe(paths: paths, environment: probeEnvironment)
        source = NodeSource(identity: config.identity, mode: .live, paths: paths, version: version, startedAt: Date(),
                            relay: config.relayClient(), readingsFolder: NodeToday.folder(paths: paths, config: config),
                            log: { [log] in log.write($0) })
    }

    // MARK: - The hooks' port (W5, §2.3)

    /// Takes the hooks' port: the socket `lampd.socket` passed (E1), or, for the
    /// checks only, one bound here. Without either the service still serves the
    /// phone from the files, and says why the hooks are not heard.
    private func takeHookPort() {
        let primary = HookPortFile.primary(paths: paths)
        var fd: Int32?
        if let passed = LoopbackTCP.passedBySystemd() {
            if FileManager.default.fileExists(atPath: paths.releasedFile) {
                close(passed)
                hookPortProblem = "released with lampd release: the hooks' port is the Mac's"
            } else {
                fd = passed
            }
        } else if let port = hookPortOverride {
            fd = LoopbackTCP.listen(port: port)
            if fd == nil { hookPortProblem = "127.0.0.1:\(port) is taken: the Mac's tunnel or another lampd holds it" }
        } else {
            hookPortProblem = "lampd.socket passed no port: \(primary) is the Mac's tunnel's (lampd in the shade)"
        }
        guard let fd, let bound = LoopbackTCP.boundAddress(fd) else { return }
        guard bound.host == "127.0.0.1" else {
            // §6.2, the hooks' port on loopback: anything else is refused, never served.
            close(fd)
            hookPortProblem = "the hooks' port came bound on \(bound.host), not 127.0.0.1: refused"
            log.write(hookPortProblem ?? "")
            return
        }
        let tee = HookTee(hooks: source.hooks, macPort: MacNodeLink.secondaryPort(of: bound.port), tokenFile: paths.hookTokenFile,
                          log: { [log] in log.write($0) }, changed: { [source] in source.changed(at: $0) })
        self.tee = tee
        hookPort = bound.port
        hookPortProblem = nil
        tee.serve(fd)
        log.write("hooks heard on 127.0.0.1:\(bound.port), passed on to the Mac on \(tee.macPort)\(tee.adoptedToken == nil ? "; no token on this machine yet" : ", with the token the hooks already send")")
    }

    /// The hooks' port is lampd's: held in tee, or wanted — `lampd.socket`
    /// enabled by `--tee` and never released — while the Mac's tunnel still
    /// holds it, so the tunnel steps aside and the socket's retry takes it.
    /// In the shade, or after `lampd release`, the port stays the Mac's.
    var wantsHookPort: Bool {
        if tee != nil { return true }
        let files = FileManager.default
        return !files.fileExists(atPath: paths.releasedFile) && files.fileExists(atPath: paths.socketEnabledLink)
    }

    /// `lampd release`: the hooks' port goes back to the Mac, and stays its
    /// own until the file is removed (§2.15, the way back).
    func releaseHookPort() {
        try? LampDPaths.makeDirectory(paths.stateDirectory)
        _ = FileManager.default.createFile(atPath: paths.releasedFile, contents: Data(), attributes: [.posixPermissions: 0o600])
        tee?.stop()
        tee = nil
        hookPort = nil
        hookPortProblem = "released with lampd release: the hooks' port is the Mac's"
        log.write("the hooks' port released")
    }

    /// Runs until SIGTERM or SIGINT; the exit code.
    public func run() -> Int32 {
        do {
            try LampDPaths.makeDirectory(paths.stateDirectory)
            try LampDPaths.makeDirectory(paths.runtimeDirectory)
        } catch {
            log.write("cannot prepare its folders: \(error)")
            return 1
        }
        guard let fd = UnixSocket.listen(paths.socket) else {
            log.write("cannot listen on \(paths.socket): \(String(cString: strerror(errno)))")
            return 1
        }
        listener = fd
        takeHookPort()
        stopOnSignals()
        // One look before saying ready, so that the first phone gets rows; the
        // socket is bound before READY=1 (E10).
        lookOnce()
        SystemdNotify.send("READY=1\nSTATUS=serving \(paths.socket)")
        log.write("serving \(paths.socket) as \(config.name)")
        Thread.detachNewThread { [self] in acceptLoop() }
        Thread.detachNewThread { [self] in pollLoop() }
        if config.registro { Thread.detachNewThread { [self] in registroLoop() } }
        if config.allowance { LampDUsage.refresh(paths: paths, name: config.name) }
        mainLoop()
        shutDown()
        return 0
    }

    // MARK: - The main loop

    private func mainLoop() {
        let beat = min(config.probeInterval, (SystemdNotify.watchdogInterval ?? 30) / 3)
        var nextLook = Date().addingTimeInterval(config.probeInterval)
        while true {
            state.lock()
            while !stopping && !lookRequested && Date() < nextLook {
                _ = state.wait(until: min(nextLook, Date().addingTimeInterval(beat)))
                state.unlock()
                // A heartbeat at least every third of the watchdog's interval,
                // from this loop and nowhere else.
                SystemdNotify.send("WATCHDOG=1")
                state.lock()
            }
            if stopping {
                state.unlock()
                return
            }
            lookRequested = false
            state.unlock()
            if testHooks, FileManager.default.fileExists(atPath: paths.blockLoopFile) {
                // The watchdog's bite: the loop stops for ever, the process lives.
                try? FileManager.default.removeItem(atPath: paths.blockLoopFile)
                log.write("the loop stops here on purpose (\(paths.blockLoopFile))")
                while true { sleep(3600) }
            }
            lookOnce()
            SystemdNotify.send("WATCHDOG=1")
            nextLook = Date().addingTimeInterval(config.probeInterval)
        }
    }

    /// The Registro's rounds (D191), on a thread of their own: reading the
    /// transcripts must never hold a look or the watchdog's beat.
    private func registroLoop() {
        let round = RegistroRound(paths: paths)
        let store = RegistroStore(paths: paths)
        var shown = RegistroInbox(state: store.state(), context: .init(now: Date(), heartbeat: Date()))
        while !state.synchronized({ stopping }) {
            do {
                let now = Date()
                let events = try round.run(now: now)
                if !events.isEmpty { log.write("registro: \(events.count) event\(events.count == 1 ? "" : "s")") }
                // Every two minutes the Inbox is read again: what entered Needs
                // you or Broken since — by an agent, an adapter, the clock — rings.
                let inbox = RegistroInbox(state: store.state(), context: .init(now: now, heartbeat: now))
                // Each item's alert is kept as the item is: sent when it enters,
                // replaced in place when it changes, withdrawn when it leaves.
                let fresh = Set(RegistroRound.news(before: shown, after: inbox).map(\.id))
                shown = inbox
                source.registroPushes(RegistroRound.pushLines(inbox), fresh: fresh, at: now)
            } catch {
                log.write("registro: \(error)")
            }
            var waited: TimeInterval = 0
            while waited < RegistroRound.every && !state.synchronized({ stopping }) {
                Thread.sleep(forTimeInterval: 1)
                waited += 1
            }
        }
    }

    private func lookOnce() {
        let look = probe.look()
        if let problem = look.problem { log.write("look: \(problem)") }
        source.absorb(look)
        state.lock()
        looks += 1
        state.broadcast()
        state.unlock()
        wakePoller()
    }

    /// Asks the loop for a look now and waits for it, for at most `timeout`.
    func requestLook(timeout: TimeInterval) -> Bool {
        state.lock()
        defer { state.unlock() }
        let target = looks + 1
        lookRequested = true
        state.broadcast()
        let deadline = Date().addingTimeInterval(timeout)
        while looks < target && !stopping {
            if !state.wait(until: deadline) { return false }
        }
        return looks >= target
    }

    // MARK: - Stopping

    private var signalSources: [DispatchSourceSignal] = []

    private func stopOnSignals() {
        for number in [SIGTERM, SIGINT] {
            signal(number, SIG_IGN)
            let source = DispatchSource.makeSignalSource(signal: number, queue: .global())
            source.setEventHandler { [weak self] in self?.stop() }
            source.resume()
            signalSources.append(source)
        }
    }

    public func stop() {
        state.lock()
        stopping = true
        state.broadcast()
        state.unlock()
    }

    /// Every connection is told `bye` and closed (E4, E10: without it a phone
    /// attached held every restart for 90 s), then the socket goes.
    private func shutDown() {
        SystemdNotify.send("STOPPING=1")
        let open = state.synchronized { Array(connections.values) }
        for connection in open { connection.close(reason: "lampd is stopping") }
        let deadline = Date().addingTimeInterval(2)
        for connection in open { connection.waitUntilWritten(before: deadline) }
        tee?.leave()
        if listener >= 0 {
            shutdown(listener, Int32(SHUT_RDWR))
            close(listener)
        }
        unlink(paths.socket)
        log.write("stopped")
    }

    // MARK: - Connections

    private func acceptLoop() {
        while let fd = UnixSocket.accept(listener) {
            Thread.detachNewThread { [self] in handle(fd) }
        }
    }

    private func handle(_ fd: Int32) {
        // A line from the Mac can carry the panel's choices for a thousand rows.
        guard let header = UnixSocket.readLine(fd, limit: MacNodeLink.maxLine * 2) else { close(fd); return }
        let words = header.split(separator: " ").map(String.init)
        switch words.first {
        case "v1":
            guard words.count >= 3, let role = V1Role(rawValue: words[2]) else { close(fd); return }
            let asked = words.count >= 4 ? String(decoding: Data(base64Encoded: words[3]) ?? Data(), as: UTF8.self) : ""
            serve(fd, peer: V1Peer(device: words[1], role: role), asked: asked)
        case "look":
            let done = requestLook(timeout: 20)
            UnixSocket.sendAll(fd, Array("\(done ? "ok" : "late") \(source.status(at: Date()).seq)\n".utf8))
            close(fd)
        case "mac-ping":
            // `lampd mac-link`'s beat: the Mac's link is up, and the answer
            // says whether this service is serving from a fresh state, and
            // whether the hooks' port is lampd's (the Mac's tunnel moves next
            // to it only then).
            let now = Date()
            source.macLinkSeen(at: now)
            let status = source.status(at: now)
            let age = status.lastProbeAt.map { now.timeIntervalSince($0) } ?? .infinity
            let line = age <= max(3 * config.probeInterval, 15)
                ? "ok \(status.journal) \(status.seq)\(wantsHookPort ? " hooks" : "")" : "stale the last look was \(age.isFinite ? "\(Int(age)) s ago" : "never")"
            UnixSocket.sendAll(fd, Array((line + "\n").utf8))
            close(fd)
        case "mac":
            let now = Date()
            let text = words.count >= 2 ? String(decoding: Data(base64Encoded: words[1]) ?? Data(), as: UTF8.self) : ""
            let answer: String
            if let line = MacNodeLink.decode(MacToNode.self, text) {
                switch source.takeFromMac(line, at: now) {
                case .success: answer = "ok"
                case .failure(let error): answer = "refused \(error)"
                }
            } else {
                answer = "refused not a line from the Mac"
            }
            UnixSocket.sendAll(fd, Array((answer + "\n").utf8))
            close(fd)
        case "rows":
            // The rows as the phone has them, for the checks and for a person
            // asking why a lamp is what it is.
            let data = (try? V1Codec.encoder().encode(source.currentRows)) ?? Data("[]".utf8)
            UnixSocket.sendAll(fd, Array(data) + [0x0A])
            close(fd)
        case "release":
            releaseHookPort()
            UnixSocket.sendAll(fd, Array("ok\n".utf8))
            close(fd)
        case "status":
            let report = LampDStatus.report(source: source, config: config, paths: paths, at: Date(), service: self)
            UnixSocket.sendAll(fd, Array(((try? report.json()) ?? "{}").utf8) + [0x0A])
            close(fd)
        default:
            close(fd)
        }
    }

    private func serve(_ fd: Int32, peer: V1Peer, asked: String) {
        // What the client asked to run, when sshd forced this command instead:
        // a datum, logged and never run (E10).
        log.write("connection device=\(peer.device) role=\(peer.role.rawValue) asked=\(asked.isEmpty ? "-" : asked)")
        DevicesStore(paths: paths).seen(peer.device, at: Date())
        let connection = Connection(fd: fd, service: V1Service(source: source, peer: peer))
        let key = ObjectIdentifier(connection)
        let accepted: Bool = state.synchronized {
            guard !stopping else { return false }
            connections[key] = connection
            return true
        }
        guard accepted else {
            connection.close(reason: "lampd is stopping")
            connection.waitUntilWritten(before: Date().addingTimeInterval(1))
            close(fd)
            return
        }
        Thread.detachNewThread { connection.writeLoop() }
        while let bytes = UnixSocket.readSome(fd) {
            connection.receive(bytes)
            if connection.isClosed { break }
        }
        connection.finish()
        state.synchronized { connections[key] = nil }
        connection.waitUntilWritten(before: Date().addingTimeInterval(1))
        close(fd)
    }

    private let pollSignal = DispatchSemaphore(value: 0)

    private func wakePoller() { pollSignal.signal() }

    /// New events and pings for every connection, ten times a second and at
    /// once after a look.
    private func pollLoop() {
        while !state.synchronized({ stopping }) {
            _ = pollSignal.wait(timeout: .now() + 0.1)
            for connection in state.synchronized({ Array(connections.values) }) { connection.poll() }
        }
    }
}

/// One `v1` connection: its service, and what is waiting to be written.
final class Connection: @unchecked Sendable {
    /// Past this much unwritten, the client is dropped: it comes back with
    /// `since` and loses nothing, and the service keeps no unbounded queue.
    static let maxQueued = 8 * 1024 * 1024

    let fd: Int32
    private var service: V1Service
    private let condition = NSCondition()
    private var queue: [[UInt8]] = []
    private var queued = 0
    private var ending = false
    private var writerDone = false

    init(fd: Int32, service: V1Service) {
        self.fd = fd
        self.service = service
    }

    var isClosed: Bool { condition.synchronized { service.isClosed } }

    func receive(_ bytes: [UInt8]) {
        condition.lock()
        let out = service.receive(bytes, at: Date())
        enqueue(out)
        if service.isClosed { ending = true }
        condition.broadcast()
        condition.unlock()
    }

    func poll() {
        condition.lock()
        guard !ending else { condition.unlock(); return }
        enqueue(service.poll(at: Date()))
        condition.broadcast()
        condition.unlock()
    }

    func close(reason: String) {
        condition.lock()
        enqueue(service.close(reason: reason))
        ending = true
        condition.broadcast()
        condition.unlock()
    }

    /// The reader saw the end: nothing more is written.
    func finish() {
        condition.lock()
        ending = true
        condition.broadcast()
        condition.unlock()
    }

    /// Under the lock.
    private func enqueue(_ bytes: [UInt8]) {
        guard !bytes.isEmpty else { return }
        for piece in V1Frame.pieces(bytes) {
            queue.append(piece)
            queued += piece.count
        }
        if queued > Self.maxQueued {
            queue = []
            queued = 0
            ending = true
            shutdown(fd, Int32(SHUT_RDWR))
        }
    }

    func writeLoop() {
        while true {
            condition.lock()
            while queue.isEmpty && !ending { condition.wait() }
            let pieces = queue
            queue = []
            queued = 0
            let end = ending
            condition.unlock()
            for piece in pieces where !UnixSocket.sendAll(fd, piece) {
                condition.synchronized { ending = true }
                break
            }
            if end && condition.synchronized({ queue.isEmpty }) { break }
        }
        shutdown(fd, Int32(SHUT_RDWR))
        condition.synchronized {
            writerDone = true
            condition.broadcast()
        }
    }

    func waitUntilWritten(before deadline: Date) {
        condition.lock()
        while !writerDone {
            if !condition.wait(until: deadline) { break }
        }
        condition.unlock()
    }
}

extension NSCondition {
    func synchronized<T>(_ body: () throws -> T) rethrows -> T {
        lock()
        defer { unlock() }
        return try body()
    }
}

/// Where `lampd` says what it did: standard error for the service (systemd
/// keeps it in the journal), a file in its state folder for the forced command,
/// whose standard error would go to the phone.
public struct LampDLog: Sendable {
    public let file: String?

    public init(file: String?) { self.file = file }

    public func write(_ line: String) {
        let stamp = ISO8601DateFormatter().string(from: Date())
        let text = "\(stamp) lampd[\(getpid())]: \(line)\n"
        guard let file else {
            FileHandle.standardError.write(Data(text.utf8))
            return
        }
        // Kept small: a forced command runs on every connection of every phone.
        if let size = (try? FileManager.default.attributesOfItem(atPath: file))?[.size] as? Int, size > 1_048_576 {
            try? FileManager.default.removeItem(atPath: file + ".1")
            try? FileManager.default.moveItem(atPath: file, toPath: file + ".1")
        }
        if !FileManager.default.fileExists(atPath: file) {
            _ = FileManager.default.createFile(atPath: file, contents: nil, attributes: [.posixPermissions: 0o600])
        }
        guard let handle = FileHandle(forWritingAtPath: file) else { return }
        defer { try? handle.close() }
        _ = try? handle.seekToEnd()
        try? handle.write(contentsOf: Data(text.utf8))
    }
}
