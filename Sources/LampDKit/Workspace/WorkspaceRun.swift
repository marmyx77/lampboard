// The setup failure's words are ported from Paperclip (github.com/paperclipai/paperclip),
// server/src/services/workspace-setup-command-failure.ts at dadbc495 (`normalize`, `bounded`: the
// command's head and the output's tail, bounded, secrets out first); the order of a run's setup from
// server/src/services/heartbeat/runtime-services.ts (`startHeartbeatRuntimeServices`, the services'
// URLs given to the run) and workspace-runtime.ts (`releaseRuntimeServicesForRun`). MIT, Copyright (c)
// 2025 Paperclip AI. Changed: nothing is kept running for the next run, the person's word, D411. E-K7.
// See Ported/PAPERCLIP.md.
import Foundation
import LampBoardCore
#if canImport(Glibc)
import Glibc
#elseif canImport(Musl)
import Musl
#elseif canImport(Darwin)
import Darwin
#endif

/// A project's setup around one run (E-K7, D411): its provision commands before the agent, its
/// services up on ports of their own and answering, the agent told where they are; at the end every
/// service stopped and proven gone, the teardown commands, every port given back and proven free.
/// Each command and service runs as the run's own process would: `wrap` is the run's wrappers.
public final class WorkspaceRun {
    public let paths: LampDPaths
    public let project: String
    public let role: String
    public let run: String
    public let folder: String
    public let setup: WorkspaceSetup
    let wrap: (TaskInvocation) throws -> TaskInvocation
    let log: WorkspaceLog
    let mark = UUID().uuidString
    /// How long a service is given to go after SIGTERM.
    var grace: TimeInterval = 5

    struct Running { let service: WorkspaceSetup.Service; let port: Int; let process: WorkspaceProcess; let op: Int? }
    private(set) var running: [Running] = []
    private(set) var leased: [Int] = []
    private var ended = false

    public init(paths: LampDPaths, project: String, role: String, run: String, folder: String, setup: WorkspaceSetup,
                wrap: @escaping (TaskInvocation) throws -> TaskInvocation) {
        (self.paths, self.project, self.role, self.run, self.folder, self.setup, self.wrap) = (paths, project, role, run, folder, setup, wrap)
        log = WorkspaceLog(paths: paths)
    }

    public enum Begun: Equatable {
        /// What the agent is given: its variables and the words it reads.
        case ready(environment: [String: String], words: String?)
        case failed(WorkspaceLog.Fault, String)
    }

    /// The run's cause when its setup kept it from starting.
    public static let failedCause = "workspace_setup_failed", changedCause = "workspace_setup_changed"

    var logFolder: String { paths.stateDirectory + "/workspace-logs/" + run.map { $0.isLetter || $0.isNumber || $0 == "-" ? $0 : "_" }.map(String.init).joined() }

    func values(port: Int? = nil) -> WorkspaceSetup.Values { .init(folder: folder, project: project, role: role, run: run, port: port) }

    // MARK: before the agent

    public func begin(now: () -> Date = Date.init) -> Begun {
        for (i, line) in setup.provision.enumerated() {
            if let why = command(.provision, "provision-\(i + 1)", line, now: now) {
                let words = Self.failure("The project's workspace provision command", command: line, why)
                log.fault(project: project, run: run, .setupFailed, words, now: now())
                _ = end(now: now)
                return .failed(.setupFailed, words)
            }
        }
        var environment: [String: String] = [:], lines: [String] = []
        for service in setup.services {
            switch start(service, now: now) {
            case .failure(let refusal):
                log.fault(project: project, run: run, .notReady, refusal.description, now: now())
                _ = end(now: now)
                return .failed(.notReady, refusal.description)
            case .success(let port):
                let key = "LAMPBOARD_SERVICE_" + service.name.uppercased().replacingOccurrences(of: "-", with: "_")
                let url = "http://127.0.0.1:\(port)"
                environment[key + "_URL"] = url
                environment[key + "_PORT"] = String(port)
                if environment["LAMPBOARD_SERVICE_URL"] == nil { environment["LAMPBOARD_SERVICE_URL"] = url }
                lines.append("- \(service.name) at \(url) ($\(key)_URL)")
            }
        }
        let words = lines.isEmpty ? nil : "Running for this run, and stopped when it ends (the project's setup, let by the person):\n" + lines.joined(separator: "\n")
        return .ready(environment: environment, words: words)
    }

    /// One command, to its end. Nil when it went well; why not otherwise.
    private func command(_ kind: WorkspaceLog.Kind, _ name: String, _ command: String, now: () -> Date) -> String? {
        let op = log.begin(project: project, run: run, kind, name: name, command: command, now: now())
        let process: WorkspaceProcess
        do {
            let invocation = try wrap(TaskInvocation(tool: "/bin/sh", arguments: ["-c", command], directory: folder, environment: [:], input: Data()))
            process = try WorkspaceProcess.start(invocation, log: "\(logFolder)/\(name).log", mark: mark)
        } catch {
            log.end(op, "failed", detail: "\(error)", now: now())
            return "\(error)"
        }
        guard let end = process.wait(TimeInterval(setup.commandTimeoutSec)) else {
            process.stop(grace: grace)
            log.end(op, "failed", detail: "timed out after \(setup.commandTimeoutSec) s", output: process.tail, now: now())
            return "timed out after \(setup.commandTimeoutSec) s"
        }
        // What it left behind is stopped with it: a command is over when it ends.
        let left = process.table.alive().map(\.pid)
        if !left.isEmpty {
            let still = process.stop(grace: 1)
            log.fault(project: project, run: run, .leftRunning, "\(name) left \(left.count) process(es) behind: " + (still.isEmpty ? "stopped" : "\(still.count) could not be stopped"), now: now())
        }
        guard end == .exited(0) else {
            log.end(op, "failed", detail: WorkspaceProcess.words(end), output: process.tail, now: now())
            return "failed with \(WorkspaceProcess.words(end))" + Self.tail(process.tail)
        }
        log.end(op, "ok", output: process.tail, now: now())
        return nil
    }

    /// A service up and answering, on its port.
    private func start(_ service: WorkspaceSetup.Service, now: () -> Date) -> Result<Int, WorkspaceSetup.Refusal> {
        let at = now()
        let lease = { (port: Int) in self.log.lease(port, project: self.project, run: self.run, service: service.name, mark: self.mark, now: at) }
        let port: Int
        if let fixed = service.port {
            guard lease(fixed) else { return .failure(.init("\(service.name)'s port \(fixed) is held by another run")) }
            guard WorkspacePorts.free(fixed) else {
                // Never this run's: given back at once, and nothing of it is said to be.
                log.release(port: fixed, run: run, now: at)
                return .failure(.init("\(service.name)'s port \(fixed) is held by another process"))
            }
            leased.append(fixed)
            port = fixed
        } else {
            guard let given = WorkspacePorts.allocate(lease: { lease($0) ? true : false }) else {
                return .failure(.init("Could not allocate a free loopback port for \(service.name) after \(WorkspacePorts.attempts) attempts"))
            }
            leased.append(given)
            port = given
        }
        let values = values(port: port)
        let command = WorkspaceSetup.render(service.command, values)
        let op = log.begin(project: project, run: run, .service, name: service.name, command: command, now: now())
        var environment: [String: String?] = ["PORT": String(port), "HOST": "127.0.0.1"]
        for (key, value) in service.env { environment[key] = WorkspaceSetup.render(value, values) }
        let process: WorkspaceProcess
        do {
            let invocation = try wrap(TaskInvocation(tool: "/bin/sh", arguments: ["-c", command], directory: folder, environment: environment, input: Data()))
            process = try WorkspaceProcess.start(invocation, log: "\(logFolder)/\(service.name).log", mark: mark)
        } catch {
            log.end(op, "failed", detail: "\(error)", now: now())
            return .failure(.init("\(service.name) could not be started: \(error)"))
        }
        log.started(port: port, pid: process.child.pid)
        running.append(Running(service: service, port: port, process: process, op: op))
        let path = service.readiness.urlTemplate.flatMap { Self.loopbackPath(WorkspaceSetup.render($0, values), port: port) } ?? service.readiness.path ?? "/"
        switch WorkspaceHealth.wait(service, port: port, path: path, alive: { process.child.hasEnded() ? (process.child.reap() ?? .exited(-1)) : nil }) {
        case .ready:
            log.end(op, "running", detail: "ready at http://127.0.0.1:\(port)", now: now())
            return .success(port)
        case .notYet(let why):
            log.end(op, "failed", detail: why, output: process.tail, now: now())
            return .failure(.init(why + Self.tail(process.tail)))
        }
    }

    /// The path of a readiness URL, only when it is this port on 127.0.0.1 or localhost.
    static func loopbackPath(_ url: String, port: Int) -> String? {
        guard let u = URL(string: url), u.scheme == "http", ["127.0.0.1", "localhost"].contains(u.host ?? ""), (u.port ?? 80) == port else { return nil }
        return u.path.isEmpty ? "/" : u.path + (u.query.map { "?" + $0 } ?? "")
    }

    // MARK: after the agent

    /// Everything stopped and given back, and proven so. - Returns: what is red, a line each.
    @discardableResult
    public func end(now: () -> Date = Date.init) -> [String] {
        guard !ended else { return [] }
        ended = true
        var red: [String] = []
        func fault(_ f: WorkspaceLog.Fault, _ words: String) {
            log.fault(project: project, run: run, f, words, now: now())
            red.append(words)
        }
        for one in running.reversed() {
            let left = one.process.stop(grace: grace)
            log.end(one.op, "stopped", detail: "stopped at the end of its run", output: one.process.tail, now: now())
            if !left.isEmpty { fault(.leftRunning, "\(one.service.name): \(left.count) process(es) still alive after SIGKILL (\(left.map(String.init).joined(separator: ", ")))") }
            if WorkspacePorts.answers(one.port) {
                let holders = WorkspacePorts.holders(one.port)
                let ours = holders.filter { WorkspacePorts.ours($0, mark: mark) }
                ours.forEach { kill($0, SIGKILL) }
                fault(.leftRunning, "\(one.service.name) still answered on port \(one.port) after it was stopped"
                      + (ours.isEmpty ? (holders.isEmpty ? "" : " (pid \(holders.map(String.init).joined(separator: ", ")), not this run's: left alone)")
                         : " (pid \(ours.map(String.init).joined(separator: ", ")), stopped now)"))
            }
        }
        for (i, line) in setup.teardown.enumerated() {
            if let why = command(.teardown, "teardown-\(i + 1)", line, now: now) {
                red.append(Self.failure("The project's workspace teardown command", command: line, why))
            }
        }
        for port in leased {
            log.release(port: port, run: run, now: now())
            if !WorkspacePorts.free(port), !Self.settles(port) { fault(.portLeaked, "port \(port) is still held after its run gave it back") }
        }
        return red
    }

    /// A port given back may take a moment to be free.
    static func settles(_ port: Int) -> Bool {
        for _ in 0..<20 {
            if WorkspacePorts.free(port) { return true }
            usleep(100_000)
        }
        return false
    }

    // MARK: words

    // theirs: server/src/services/workspace-setup-command-failure.ts#normalize at dadbc495
    static let commandChars = 200, outputChars = 300

    static func failure(_ setting: String, command: String, _ why: String) -> String {
        "\(setting) \"\(bounded(SecretRedaction.command(command), commandChars, head: true))\" \(bounded(why, outputChars + 40, head: true))"
    }

    // theirs: server/src/services/workspace-setup-command-failure.ts#bounded at dadbc495
    /// Secrets out first, then the controls, then cut: a cut never keeps a fragment of one.
    static func bounded(_ text: String, _ max: Int, head: Bool, secrets: [String] = []) -> String {
        let clean = SecretRedaction.text(text, known: secrets)
            .unicodeScalars.filter { !(($0.value < 0x20 && $0 != "\n" && $0 != "\t") || (0x7f...0x9f).contains($0.value)
                || (0x202a...0x202e).contains($0.value) || (0x2066...0x2069).contains($0.value)) }
        let s = String(String.UnicodeScalarView(clean)).trimmingCharacters(in: .whitespacesAndNewlines)
        guard s.count > max else { return s }
        return head ? String(s.prefix(max - 1)) + "…" : "…" + String(s.suffix(max - 1))
    }

    /// The secrets of lampd's environment, as the run's own words are kept without them.
    static var secrets: [String] { SecretRedaction.secrets(of: ProcessInfo.processInfo.environment) }

    static func tail(_ output: String, secrets: [String] = WorkspaceRun.secrets) -> String {
        let t = bounded(output, outputChars, head: false, secrets: secrets)
        return t.isEmpty ? "" : ": " + t
    }
}
