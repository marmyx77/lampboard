import Foundation
import LampBoardCore

/// The real process: standard output and standard error apart — the stream is
/// parsed, and a warning interleaved into a record would break it — each read on
/// its own thread so that neither pipe fills, a deadline, and a stop asked for
/// line by line.
public struct LiveTaskProcess: TaskProcess {

    static let grace: TimeInterval = 2

    final class Box: @unchecked Sendable {
        let lock = NSLock()
        var out = Data()
        var err = Data()
        var stopped = false
    }

    public init() {}

    public func run(_ invocation: TaskInvocation, deadline: TimeInterval, line: @escaping (String) -> Bool) throws -> TaskProcessOutput {
        let process = Process()
        process.executableURL = URL(fileURLWithPath: invocation.tool)
        process.arguments = invocation.arguments
        process.currentDirectoryURL = URL(fileURLWithPath: invocation.directory, isDirectory: true)
        var merged = ProcessInfo.processInfo.environment
        invocation.environment.forEach { merged[$0.key] = $0.value }
        process.environment = merged
        let input = Pipe(), output = Pipe(), errors = Pipe()
        process.standardInput = input
        process.standardOutput = output
        process.standardError = errors

        let box = Box()
        let readers = DispatchGroup()
        let exited = DispatchSemaphore(value: 0)
        process.terminationHandler = { _ in exited.signal() }

        readers.enter()
        DispatchQueue.global(qos: .userInitiated).async {
            let data = errors.fileHandleForReading.readDataToEndOfFile()
            try? errors.fileHandleForReading.close()
            box.lock.lock(); box.err = data; box.lock.unlock()
            readers.leave()
        }
        readers.enter()
        DispatchQueue.global(qos: .userInitiated).async {
            let handle = output.fileHandleForReading
            var pending = Data()
            while true {
                let chunk = handle.availableData
                if chunk.isEmpty { break }
                box.lock.lock(); box.out.append(chunk); box.lock.unlock()
                pending.append(chunk)
                while let newline = pending.firstIndex(of: 0x0A) {
                    let text = String(decoding: pending[pending.startIndex..<newline], as: UTF8.self)
                    pending.removeSubrange(pending.startIndex...newline)
                    if line(text) {
                        box.lock.lock()
                        let first = !box.stopped
                        box.stopped = true
                        box.lock.unlock()
                        if first { process.terminate() }
                    }
                }
            }
            try? handle.close()
            readers.leave()
        }

        do {
            try process.run()
        } catch {
            try? output.fileHandleForWriting.close()
            try? errors.fileHandleForWriting.close()
            try? input.fileHandleForReading.close()
            try? input.fileHandleForWriting.close()
            throw Command.Failure.couldNotStart(tool: invocation.tool, reason: error.localizedDescription)
        }
        let writer = input.fileHandleForWriting
        DispatchQueue.global(qos: .userInitiated).async {
            try? writer.write(contentsOf: invocation.input)
            try? writer.close()
        }

        // The exit is what is waited for, not the pipes' end: a child the agent
        // left running (a tool's background job, the shell of a stopped run)
        // keeps the pipes open. On Linux it keeps Foundation from seeing the
        // exit too — the child stays a zombie, its termination handler silent
        // (seen on a stopped run: 30 s for a `sleep` the shell had started) —
        // so the process table is read as well.
        let pid = process.processIdentifier
        func awaitExit(_ seconds: TimeInterval) -> Int32? {
            let until = Date().addingTimeInterval(seconds)
            repeat {
                if exited.wait(timeout: .now() + 0.2) == .success { return process.terminationStatus }
                if let status = Self.zombieStatus(pid) { return status }
            } while Date() < until
            return nil
        }
        var timedOut = false
        var status = awaitExit(deadline)
        if status == nil {
            timedOut = true
            process.terminate()
            status = awaitExit(Self.grace)
            if status == nil {
                kill(pid, SIGKILL)
                status = awaitExit(Self.grace)
            }
        }
        // What is still in the pipes, within the grace; then what was read.
        _ = readers.wait(timeout: .now() + Self.grace)
        box.lock.lock()
        defer { box.lock.unlock() }
        return TaskProcessOutput(status: status ?? -1,
                                 stdout: String(decoding: box.out, as: UTF8.self), stderr: String(decoding: box.err, as: UTF8.self),
                                 stopped: box.stopped, timedOut: timedOut)
    }

    /// A process that has exited and not been reaped, and its status as a shell
    /// says it (128 + the signal for one killed), from `/proc/<pid>/stat`:
    /// state `Z`, and the wait status in its 52nd field. Nil elsewhere, or alive.
    static func zombieStatus(_ pid: pid_t) -> Int32? {
        guard let text = try? String(contentsOfFile: "/proc/\(pid)/stat", encoding: .utf8) else { return nil }
        return exitStatus(stat: text)
    }

    public static func exitStatus(stat text: String) -> Int32? {
        // The command's name may hold spaces and parentheses: fields count from the last «)».
        guard let close = text.lastIndex(of: ")") else { return nil }
        let fields = text[text.index(after: close)...].split(separator: " ")
        // fields[0] is the state (field 3); field 52 is fields[49].
        guard fields.first == "Z", fields.count >= 50, let wait = Int32(fields[49].trimmingCharacters(in: .whitespacesAndNewlines)) else { return nil }
        return wait & 0x7f == 0 ? (wait >> 8) & 0xff : 128 + (wait & 0x7f)
    }
}
