// The readiness probe follows Paperclip (github.com/paperclipai/paperclip),
// server/src/services/workspace-runtime.ts at dadbc495, `waitForRuntimeServiceReadiness` (a bounded
// probe, the last cause kept, a service that exits first named so) and `allocateRuntimeServicePort`
// (a loopback port the kernel gives, held before it is used, twelve tries). MIT, Copyright (c) 2025
// Paperclip AI. Changed: a raw GET on 127.0.0.1, never a name that resolves elsewhere; the hold is a
// lease in lampd's store, not a map in memory. E-K7. See Ported/PAPERCLIP.md.
import Foundation
import LampBoardCore
#if canImport(Glibc)
import Glibc
#elseif canImport(Musl)
import Musl
#elseif canImport(Darwin)
import Darwin
#endif

/// One process of a project's setup: a command or a service, started at the head of a group of its
/// own with a mark it hands down, its words in a file, stopped whole with what it started.
struct WorkspaceProcess {
    let child: RunSpawn
    let mark: String
    let log: String

    /// Starts what the run's own wrappers made of `/bin/sh -c command` (its grant's confinement, lampd's
    /// secrets hidden): `invocation` is that, as they left it.
    static func start(_ invocation: TaskInvocation, log: String, mark: String) throws -> WorkspaceProcess {
        try LampDPaths.makeDirectory((log as NSString).deletingLastPathComponent)
        _ = FileManager.default.createFile(atPath: log, contents: nil, attributes: [.posixPermissions: 0o600])
        guard !log.contains("'") else { throw WorkspaceSetup.Refusal("a log's path has a quote") }
        // Its words go to the file, from outside whatever confines it: nothing waits on a pipe.
        let argv = ["-c", "exec >>'\(log)' 2>&1 </dev/null; exec \"$@\"", "sh", invocation.tool] + invocation.arguments
        var over = invocation.environment
        for key in over.keys where WorkspaceSetup.isOwnName(key) { over[key] = .some(nil) }
        let environment = RunEnvironment.child(of: WorkspaceSetup.sanitized(ProcessInfo.processInfo.environment), over: over, mark: mark)
        let folder = RunFolder.open(invocation.directory)
        defer { if let folder { close(folder) } }
        guard folder != nil else { throw WorkspaceSetup.Refusal("\(invocation.directory) cannot be opened") }
        let child: RunSpawn
        do { child = try RunSpawn.start("/bin/sh", argv, directory: invocation.directory, folder: folder, environment: environment) } catch let failure as RunSpawn.Failure {
            throw WorkspaceSetup.Refusal("it could not be started: \(String(cString: strerror(failure.code)))")
        }
        [child.input, child.output, child.errors].forEach { close($0) }
        return WorkspaceProcess(child: child, mark: mark, log: log)
    }

    var table: RunProcessTable { RunProcessTable(group: child.pid, mark: mark, proven: true) }

    /// The last of what it said.
    var tail: String {
        guard let data = FileManager.default.contents(atPath: log) else { return "" }
        return String(decoding: data.suffix(WorkspaceLog.outputTail), as: UTF8.self)
    }

    /// Its own end, waited for up to `seconds`; nil when it goes on.
    func wait(_ seconds: TimeInterval) -> RunSpawn.End? {
        let until = Date().addingTimeInterval(seconds)
        repeat {
            if child.hasEnded() { return child.reap() ?? .exited(-1) }
            usleep(50_000)
        } while Date() < until
        return nil
    }

    /// SIGTERM to all of it, the grace, SIGKILL; reaped. - Returns: what was still alive after.
    @discardableResult
    func stop(grace: TimeInterval = 5) -> [pid_t] {
        let table = self.table
        table.signal(SIGTERM)
        let until = Date().addingTimeInterval(grace)
        while Date() < until, !table.alive().isEmpty || !child.hasEnded() { usleep(50_000) }
        if !table.alive().isEmpty || !child.hasEnded() {
            table.signal(SIGKILL)
            usleep(200_000)
        }
        _ = child.hasEnded() ? child.reap() : nil
        return table.alive().map(\.pid)
    }

    static func words(_ end: RunSpawn.End) -> String {
        switch end {
        case .exited(let code): return "exit code \(code)"
        case .signalled(let n): return "signal \(n)"
        }
    }
}

/// Ports on 127.0.0.1: given, looked at, and who holds one.
enum WorkspacePorts {

    static let attempts = 12

    /// Whether something answers on it now.
    static func answers(_ port: Int) -> Bool {
        guard let fd = LoopbackTCP.connect(port: UInt16(port), timeout: 0.5) else { return false }
        close(fd)
        return true
    }

    /// Whether it may be bound now.
    static func free(_ port: Int) -> Bool {
        guard !answers(port), let fd = LoopbackTCP.listen(port: UInt16(port)) else { return false }
        close(fd)
        return true
    }

    // theirs: server/src/services/workspace-runtime.ts#allocateRuntimeServicePort at dadbc495
    /// One the kernel gives and nobody holds, leased by `lease` before it is handed out.
    static func allocate(lease: (Int) -> Bool, probe: () -> Int? = WorkspacePorts.probe) -> Int? {
        for _ in 0..<attempts {
            guard let candidate = probe() else { continue }
            guard lease(candidate) else { continue }
            if free(candidate) { return candidate }
        }
        return nil
    }

    static func probe() -> Int? {
        guard let fd = LoopbackTCP.listen(port: 0) else { return nil }
        defer { close(fd) }
        return LoopbackTCP.boundAddress(fd).map { Int($0.port) }
    }

    /// The processes that listen on `port`, by the socket's inode in `/proc`: empty where it cannot be read.
    static func holders(_ port: Int) -> [pid_t] {
        #if os(Linux)
        var inodes = Set<String>()
        for table in ["/proc/net/tcp", "/proc/net/tcp6"] {
            guard let text = RunProcessTable.read(table) else { continue }
            for line in text.split(separator: "\n").dropFirst() {
                let f = line.split(separator: " ", omittingEmptySubsequences: true)
                guard f.count > 9, f[3] == "0A", let colon = f[1].lastIndex(of: ":"), Int(f[1][f[1].index(after: colon)...], radix: 16) == port else { continue }
                inodes.insert("socket:[\(f[9])]")
            }
        }
        guard !inodes.isEmpty, let pids = RunProcessTable.pids() else { return [] }
        return pids.filter { pid in
            guard let fds = try? FileManager.default.contentsOfDirectory(atPath: "/proc/\(pid)/fd") else { return false }
            return fds.contains { (try? FileManager.default.destinationOfSymbolicLink(atPath: "/proc/\(pid)/fd/\($0)")).map(inodes.contains) ?? false }
        }
        #else
        return []
        #endif
    }

    /// Whether a process carries a run's mark, or is in this process's own control group (a unit's).
    static func ours(_ pid: pid_t, mark: String) -> Bool {
        if let environ = RunProcessTable.read("/proc/\(pid)/environ"),
           environ.split(separator: "\0").contains(where: { $0 == "\(RunEnvironment.mark)=\(mark)" }) { return true }
        guard let mine = RunProcessTable.read("/proc/self/cgroup"), mine.contains(".service"),
              let theirs = RunProcessTable.read("/proc/\(pid)/cgroup") else { return false }
        return mine == theirs
    }
}

/// Whether a service answers (E-K7): its kind of check, until its time is over.
enum WorkspaceHealth {

    // theirs: server/src/services/workspace-runtime.ts#RUNTIME_SERVICE_READINESS_PROBE_TIMEOUT_MS at dadbc495
    static let probeSeconds: TimeInterval = 5

    enum Answer: Equatable { case ready, notYet(String) }

    /// One look: a GET answered 2xx or 3xx, a connection taken.
    static func look(_ readiness: WorkspaceSetup.Readiness, port: Int, path: String) -> Answer {
        switch readiness.type {
        case "tcp": return WorkspacePorts.answers(port) ? .ready : .notYet("nothing answers on 127.0.0.1:\(port)")
        case "http":
            guard let fd = LoopbackTCP.connect(port: UInt16(port), timeout: probeSeconds) else { return .notYet("connection refused on 127.0.0.1:\(port)") }
            defer { close(fd) }
            LoopbackTCP.setTimeouts(fd, seconds: probeSeconds)
            let request = Array("GET \(path) HTTP/1.0\r\nHost: 127.0.0.1:\(port)\r\nConnection: close\r\n\r\n".utf8)
            guard request.withUnsafeBytes({ systemWrite(fd, $0.baseAddress!, request.count) }) == request.count else { return .notYet("the request could not be written") }
            let head = String(decoding: LoopbackTCP.readAll(fd, limit: 512).prefix(64), as: UTF8.self)
            let parts = head.split(separator: " ")
            guard parts.count >= 2, parts[0].hasPrefix("HTTP/"), let code = Int(parts[1]) else { return .notYet("no HTTP answer") }
            return (200..<400).contains(code) ? .ready : .notYet("received HTTP \(code)")
        default: return .ready
        }
    }

    // theirs: server/src/services/workspace-runtime.ts#waitForRuntimeServiceReadiness at dadbc495
    /// Waited for: ready, or why not, with how many looks over how long.
    static func wait(_ service: WorkspaceSetup.Service, port: Int, path: String, alive: () -> RunSpawn.End?, now: () -> Date = Date.init,
                     sleep: (TimeInterval) -> Void = { usleep(useconds_t($0 * 1_000_000)) }) -> Answer {
        let timeout = TimeInterval(WorkspaceSetup.readinessTimeout(service))
        let interval = max(0.1, TimeInterval(service.readiness.intervalMs ?? 500) / 1000)
        let started = now(), deadline = started.addingTimeInterval(timeout)
        var last = "service did not become ready", probes = 0
        while now() < deadline {
            if let end = alive() { return .notYet("\(service.name) exited before readiness (\(WorkspaceProcess.words(end)))") }
            probes += 1
            switch look(service.readiness, port: port, path: path) {
            case .ready: return .ready
            case .notYet(let why): last = why
            }
            if now() >= deadline { break }
            sleep(min(interval, max(0, deadline.timeIntervalSince(now()))))
        }
        let ms = Int(now().timeIntervalSince(started) * 1000)
        return .notYet("Readiness check failed for 127.0.0.1:\(port)\(path): \(last) (\(probes) probes over \(ms)ms)")
    }
}

@inline(__always)
private func systemWrite(_ fd: Int32, _ buffer: UnsafeRawPointer, _ count: Int) -> Int { write(fd, buffer, count) }
