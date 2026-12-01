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
    let probe: LocalProbe
    let log: LampDLog
    /// The checks' hooks (`LAMPD_TEST_HOOKS=1`): the file that stops the loop on
    /// purpose, for the watchdog's bite. Never set by the unit in the repository.
    private let testHooks: Bool

    let state = NSCondition()
    var stopping = false
    private var lookRequested = false
    private var looks = 0
    var connections: [ObjectIdentifier: Connection] = [:]
    var listener: Int32 = -1
    let pollSignal = DispatchSemaphore(value: 0)
    /// The hooks' port in tee (W5): `nil` until the service holds it.
    public internal(set) var tee: HookTee?
    /// Why the hooks' port is not held, when it is not: `status` and `doctor` say it.
    public internal(set) var hookPortProblem: String?
    /// The port the hooks' listener is bound to, when held.
    public internal(set) var hookPort: UInt16?
    /// The road for routines' calls from outside, when the person opened one (R08).
    public internal(set) var routineDoor: RoutineDoor?
    let hookPortOverride: UInt16?
    /// Why the engine does nothing, when it does not: `status` and `doctor` say it. The lights do not wait for it.
    public internal(set) var engineProblem: String?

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
        openRoutineDoor()
        startEngine()
        stopOnSignals()
        // One look before saying ready, so that the first phone gets rows; the
        // socket is bound before READY=1 (E10).
        lookOnce()
        SystemdNotify.send("READY=1\nSTATUS=serving \(paths.socket)")
        log.write("serving \(paths.socket) as \(config.name)")
        LampDThread.start { [self] in acceptLoop() }
        LampDThread.start { [self] in pollLoop() }
        // Always there: it looks at the configuration at each round (D404).
        LampDThread.start { [self] in registroLoop() }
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

    private func lookOnce() {
        // What runs asked first since the last look, sealed with lampd's key and carded (A-I30).
        _ = try? AskFirstDesk(paths: paths).seal()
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
        // Before anything is let go: nothing of the queue starts from here on (E-Q12).
        EngineDrain.begin()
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
        routineDoor?.shut()
        if listener >= 0 {
            shutdown(listener, Int32(SHUT_RDWR))
            close(listener)
        }
        unlink(paths.socket)
        log.write("stopped")
    }
}
