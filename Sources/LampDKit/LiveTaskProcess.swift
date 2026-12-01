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
// theirs: packages/adapter-utils/src/server-utils.ts#runChildProcess at dadbc495
public struct LiveTaskProcess: TappedTaskProcess {

    /// What was asked of this process: the run is stopped and says so, instead of
    /// being left behind. Nil hears nothing.
    public var signals: RunSignals?
    /// Told what is read, before the next read: the run's log.
    public var tap: RunOutputTap?

    /// The program that stops the run when this process is killed outright; nil
    /// for none, as in a test of the process alone.
    public var guardian: String?

    public init(signals: RunSignals? = nil, guardian: String? = nil) {
        self.signals = signals
        self.guardian = guardian
    }

    /// What the threads that read and the one that supervises share.
    final class Shared: @unchecked Sendable {
        private let lock = NSLock()
        private var lastOutput = Date()
        private var resultAt: Date?
        private var over = false
        private var ended = false
        private let signals: RunSignals?
        private let mailbox: RunMailbox?
        /// Its budget against what the stream does not say (R3); asked by the supervision's tick.
        let probe: RunBudgetProbe?
        private(set) var out: OutputTail
        private(set) var err: OutputTail

        init(tail: Int, signals: RunSignals?, mailbox: RunMailbox? = nil, probe: RunBudgetProbe? = nil) {
            self.signals = signals
            self.mailbox = mailbox
            self.probe = probe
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
        var isOver: Bool { with { $0.over } }
        var isEnded: Bool { with { $0.ended } }
        var wasAsked: Int32? { signals?.asked }
        var hears: Bool { signals != nil }
        /// A message written to it has not been taken.
        var hasMail: Bool { (mailbox?.pending ?? 0) > 0 }
        var sawResultAt: Date? { with { $0.resultAt } }
        var lastOutputAt: Date { with { $0.lastOutput } }
        var texts: (out: String, err: String) { with { ($0.out.text, $0.err.text) } }
    }

    public func run(_ invocation: TaskInvocation, deadline: TimeInterval, line: @escaping (String) -> Bool) throws -> TaskProcessOutput {
        let limits = invocation.limits
        // Asked to stop before there was anything to stop: nothing is started.
        if let asked = signals?.asked {
            var output = TaskProcessOutput(status: -1, stdout: "", stderr: "")
            output.asked = asked
            return output
        }
        let mark = UUID().uuidString
        let environment = RunEnvironment.child(of: ProcessInfo.processInfo.environment, over: invocation.environment, mark: mark)
        let child: RunSpawn
        // Opened once, a link at no step: what a look said is what it starts in (verifier three's race).
        let folder = RunFolder.take(invocation.directory) ?? RunFolder.open(invocation.directory)
        defer { if let folder { close(folder) } }
        guard folder != nil || invocation.directory == "/" else {
            throw RunStartFailure(tool: invocation.tool, code: ENOTDIR, directory: invocation.directory, path: environment["PATH"])
        }
        do {
            child = try RunSpawn.start(invocation.tool, invocation.arguments, directory: invocation.directory, folder: folder, environment: environment)
        } catch let failure as RunSpawn.Failure {
            throw RunStartFailure(tool: invocation.tool, code: failure.code, directory: invocation.directory, path: environment["PATH"])
        }
        var held: RunGuard.Held?
        var notes: [String] = []
        if let guardian {
            do { held = try RunGuard.start(guardian, group: child.pid, mark: mark, grace: limits.grace) } catch {
                notes.append("nobody would stop it if lampd were killed: its guard could not start (\((error as? RunSpawn.Failure).map { String(cString: strerror($0.code)) } ?? "\(error)"))")
            }
        }
        defer { held?.dismiss() }
        let shared = Shared(tail: limits.outputTail, signals: signals, mailbox: invocation.mailbox, probe: invocation.budgetProbe)
        // Its identity is written before it reads a word of its instructions (E2).
        tap?.began(invocation, pid: child.pid)
        let readers = Self.read(child, invocation: invocation, shared: shared, tap: tap, line: line)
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
        output.notes = notes
        output.started = invocation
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
            // Whose lines these are: a budget that must stop it freezes it at once (D258).
            Thread.current.threadDictionary[RunPause.key] = child.pid
            var splitter = LineSplitter(limit: limits.lineLimit)
            func take(_ text: String) {
                if limits.endsWithResult {
                    if ClaudeStreamReader.isTerminal(text) { shared.sawResult() } else if shared.sawResultAt != nil, ClaudeStreamReader.isTurn(text) { shared.wentOn() }
                }
                if let mailbox = invocation.mailbox, let id = RunMail.taken(text) { mailbox.took(id) }
                if line(text) { shared.passedBudget() }
            }
            RunPipe.read(child.output, until: { shared.isEnded }) { bytes in
                shared.tookOut(bytes)
                tap?.took(.out, bytes)
                splitter.feed(bytes, take)
                // A last word with no newline after it is a last word.
                if limits.endsWithResult, let pending = splitter.record, ClaudeStreamReader.isTerminal(pending) { shared.sawResult() }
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
        thread(group) {
            if let mailbox = invocation.mailbox { RunPipe.write(child.input, invocation.input, then: mailbox, shared) } else {
                RunPipe.write(child.input, invocation.input, until: { shared.isEnded })
            }
        }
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
}
