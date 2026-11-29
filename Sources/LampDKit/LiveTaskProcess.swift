// The supervision follows Paperclip (github.com/paperclipai/paperclip),
// packages/adapter-utils/src/server-utils.ts at dadbc495, `runChildProcess`: the
// group signalled, the grace, the cleanup after the terminal result. MIT,
// Copyright (c) 2025 Paperclip AI. Changed: a run whose own process is gone ends
// with it and what it left is stopped, the run's mark beside its group, the
// inactivity monitor for every adapter. See Ported/PAPERCLIP.md.
import Foundation
import LampBoardCore
#if canImport(Glibc)
import Glibc
#elseif canImport(Musl)
import Musl
#elseif canImport(Darwin)
import Darwin
#endif

/// The real process (D216): at the head of a group of its own, its streams read
/// as they come and never held whole, stopped whole — with what it started —
/// when its time, its budget or its activity is over, or when it is asked to.
public struct LiveTaskProcess: TappedTaskProcess {

    /// Whether SIGTERM, SIGINT and SIGHUP to this process stop the run and let it
    /// say so, instead of leaving it behind.
    public var stopsOnSignals: Bool
    /// Told what is read, before the next read: the run's log.
    public var tap: RunOutputTap?

    public init(stopsOnSignals: Bool = false) { self.stopsOnSignals = stopsOnSignals }

    /// What the threads that read and the one that supervises share.
    final class Shared: @unchecked Sendable {
        private let lock = NSLock()
        private var lastOutput = Date()
        private var resultAt: Date?
        private var over = false
        private var ended = false
        private var asked: Int32?
        private(set) var out: OutputTail
        private(set) var err: OutputTail

        init(tail: Int) {
            out = OutputTail(cap: tail)
            err = OutputTail(cap: tail)
        }

        func with<T>(_ body: (Shared) -> T) -> T {
            lock.lock()
            defer { lock.unlock() }
            return body(self)
        }

        func tookOut(_ bytes: ArraySlice<UInt8>) { with { $0.out.append(bytes); $0.lastOutput = Date() } }
        func tookErr(_ bytes: ArraySlice<UInt8>) { with { $0.err.append(bytes); $0.lastOutput = Date() } }
        func sawResult() { with { $0.resultAt = Date() } }
        /// A turn began after the last word: there will be another.
        func wentOn() { with { $0.resultAt = nil } }
        func passedBudget() { with { $0.over = true } }
        func end() { with { $0.ended = true } }
        func ask(_ signal: Int32) { with { if $0.asked == nil { $0.asked = signal } } }
        var isOver: Bool { with { $0.over } }
        var isEnded: Bool { with { $0.ended } }
        var wasAsked: Int32? { with { $0.asked } }
        var sawResultAt: Date? { with { $0.resultAt } }
        var lastOutputAt: Date { with { $0.lastOutput } }
        var texts: (out: String, err: String) { with { ($0.out.text, $0.err.text) } }
    }

    public func run(_ invocation: TaskInvocation, deadline: TimeInterval, line: @escaping (String) -> Bool) throws -> TaskProcessOutput {
        let limits = invocation.limits
        let mark = UUID().uuidString
        let environment = RunEnvironment.child(of: ProcessInfo.processInfo.environment, over: invocation.environment, mark: mark)
        let child: RunSpawn
        do {
            child = try RunSpawn.start(invocation.tool, invocation.arguments, directory: invocation.directory, environment: environment)
        } catch let failure as RunSpawn.Failure {
            throw RunStartFailure(tool: invocation.tool, code: failure.code, directory: invocation.directory, path: environment["PATH"])
        }
        let shared = Shared(tail: limits.outputTail)
        tap?.began(invocation, pid: child.pid)
        let readers = Self.read(child, invocation: invocation, shared: shared, tap: tap, line: line)
        let signals = stopsOnSignals ? Self.listen(shared) : []
        defer { Self.unlisten(signals) }

        var supervision = RunSupervision(child: child, table: RunProcessTable(group: child.pid, mark: mark), limits: limits,
                                         deadline: deadline, shared: shared)
        let end = supervision.wait()
        // What is still in the pipes; whoever holds them longer is not waited for.
        _ = readers.wait(timeout: .now() + 0.3)
        shared.end()
        _ = readers.wait(timeout: .now() + 2)
        let texts = shared.texts
        var output = TaskProcessOutput(status: 0, stdout: texts.out, stderr: texts.err, stopped: supervision.stop == .budget,
                                       timedOut: supervision.stop == .deadline)
        switch end {
        case .exited(let code): output.status = code
        case .signalled(let number):
            output.signal = number
            output.status = 128 + number
        }
        output.inactive = supervision.stop == .inactivity
        if supervision.stop == .asked { output.asked = shared.wasAsked }
        output.cleanup = supervision.cleanup
        return output
    }

    /// The two streams and the input, each on a thread of its own: what the line
    /// is told is told before the next read, so a slow reader slows the process
    /// and nothing piles up.
    private static func read(_ child: RunSpawn, invocation: TaskInvocation, shared: Shared, tap: RunOutputTap?,
                             line: @escaping (String) -> Bool) -> DispatchGroup {
        let group = DispatchGroup()
        let limits = invocation.limits
        thread(group) {
            var splitter = LineSplitter(limit: limits.lineLimit)
            func take(_ text: String) {
                if limits.endsWithResult {
                    if ClaudeStreamReader.isTerminal(text) { shared.sawResult() } else if shared.sawResultAt != nil, ClaudeStreamReader.isTurn(text) { shared.wentOn() }
                }
                if line(text) { shared.passedBudget() }
            }
            RunPipe.read(child.output, until: { shared.isEnded }) { bytes in
                shared.tookOut(bytes)
                tap?.took(.out, bytes)
                splitter.feed(bytes, take)
            }
            splitter.finish(take)
            tap?.ended(.out)
        }
        thread(group) {
            RunPipe.read(child.errors, until: { shared.isEnded }) { bytes in
                shared.tookErr(bytes)
                tap?.took(.err, bytes)
            }
            tap?.ended(.err)
        }
        thread(group) { RunPipe.write(child.input, invocation.input, until: { shared.isEnded }) }
        return group
    }

    private static func thread(_ group: DispatchGroup, _ body: @escaping () -> Void) {
        group.enter()
        let thread = Thread {
            body()
            group.leave()
        }
        thread.stackSize = 1 << 20
        thread.start()
    }

    private static func listen(_ shared: Shared) -> [DispatchSourceSignal] {
        [SIGTERM, SIGINT, SIGHUP].map { number in
            signal(number, SIG_IGN)
            let source = DispatchSource.makeSignalSource(signal: number, queue: .global())
            source.setEventHandler {
                // The unit's own: noted for the end it writes.
                if number == SIGTERM { UnitSignal.note() }
                shared.ask(number)
            }
            source.resume()
            return source
        }
    }

    private static func unlisten(_ sources: [DispatchSourceSignal]) {
        guard !sources.isEmpty else { return }
        sources.forEach { $0.cancel() }
        for number in [SIGTERM, SIGINT, SIGHUP] { signal(number, SIG_DFL) }
        UnitSignal.again()
    }
}
