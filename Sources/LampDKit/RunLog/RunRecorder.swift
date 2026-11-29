import Foundation
import LampBoardCore

/// What a run leaves of itself while it goes: its log, what it is doing now, the
/// row of its log, when it last wrote, who its process is. None of it can fail
/// the run, and none of it holds it up but the log itself.
public final class RunRecorder: RunOutputTap, @unchecked Sendable {

    public let run: RunName
    let paths: LampDPaths
    let writer: RunLogWriter
    private let teller: Teller
    private let store = DispatchQueue(label: "lampboard.run-recorder")
    private let progress: Progress

    /// - Parameters:
    ///   - environment: what the run's process is given: what is secret in it is in nothing that is kept.
    ///   - plain: its output is its own words, not a stream of records.
    public init(_ run: RunName, paths: LampDPaths, environment: [String: String], plain: Bool = false,
                pace: RunLogWriter.Pace = .init(), progressEvery: TimeInterval = 15) {
        self.run = run
        self.paths = paths
        let teller = Teller(run, RunLiveFiles(paths: paths), every: pace.tell, plain: plain)
        let progress = Progress(every: progressEvery)
        self.teller = teller
        self.progress = progress
        writer = RunLogWriter(run, files: RunLogFiles(paths: paths), known: SecretRedaction.secrets(of: environment), pace: pace,
                              told: { teller.told($0) }, heard: { teller.heard($0) }, stuck: { teller.stuck($0) })
    }

    // MARK: the run

    public func start() {
        teller.start { [weak self] in self?.flushProgress() }
        writer.start()
        let attempt = writer.attempt, path = writer.path
        store.async { [self] in
            write { tx in
                if attempt > 0, let path {
                    try tx.save(Engine.RunLog(run: self.run.text, attempt: attempt, path: self.writer.files.relative(path), startedAt: tx.at))
                }
                try self.identify(tx, child: nil)
            }
        }
    }

    public func attached() { teller.attach() }

    public func began(_ invocation: TaskInvocation, pid: pid_t) {
        writer.began(invocation, pid: pid)
        writer.note("Started \((invocation.tool as NSString).lastPathComponent)" + (teller.spawned() > 1 ? ", again" : ""))
        let child = RunIdentity.of(pid)
        store.async { [self] in write { try self.identify($0, child: child) } }
    }

    public func took(_ stream: RunStream, _ bytes: ArraySlice<UInt8>) { writer.took(stream, bytes) }
    public func ended(_ stream: RunStream) { writer.ended(stream) }
    public func note(_ text: String) { writer.note(text) }

    /// The log closed, its row and its event written, what it was doing gone.
    @discardableResult
    public func finish(wait: TimeInterval = 15) -> RunLogWriter.Summary {
        let summary = writer.finish()
        teller.stop()
        flushProgress(force: true)
        store.async { [self] in write { try self.settle($0, summary) } }
        let done = DispatchSemaphore(value: 0)
        store.async { done.signal() }
        _ = done.wait(timeout: .now() + wait)
        return summary
    }

    // MARK: the store

    private func write(_ body: (StoreTransaction) throws -> Void) {
        guard Store.exists(paths), let store = try? Store.open(paths) else { return }
        _ = try? store.write { tx in
            guard try tx.get(Engine.Run.self, self.run.text) != nil else { return }
            try body(tx)
        }
    }

    /// Who runs it: this process, and the process it started.
    private func identify(_ tx: StoreTransaction, child: RunIdentity?) throws {
        let mine = RunIdentity.of(getpid())
        if let child {
            try tx.query("UPDATE runs SET pid = ?, pgid = ?, processStart = ? WHERE id = ?",
                         [.int(Int64(child.pid)), .int(Int64(child.pid)), child.column.map(SQLValue.text) ?? .null, .text(run.text)])
        }
        var payload: [String: Engine.JSON] = ["execPid": .number(Double(mine.pid)), "execStart": mine.column.map(Engine.JSON.string) ?? .null,
                                              "bootId": mine.space.map { .string(String($0.prefix { $0 != "/" })) } ?? .null]
        if let child { payload["pid"] = .number(Double(child.pid)) }
        if let id = ProcessInfo.processInfo.environment["INVOCATION_ID"], !id.isEmpty { payload["invocation"] = .string(id) }
        try tx.note(run: run.text, kind: .invocation, by: "exec", payload: .object(payload))
    }

    private func settle(_ tx: StoreTransaction, _ summary: RunLogWriter.Summary) throws {
        // False is proof: nothing was started (E-E17). Started and silent is no proof either way.
        if let began = teller.began {
            try tx.query("UPDATE runs SET workStarted = ? WHERE id = ?", [.int(began ? 1 : 0), .text(run.text)])
        }
        guard let path = summary.path else { return }
        let known = try tx.get(Engine.RunLog.self, key: [.text(run.text), .int(Int64(writer.attempt))])
        var row = known ?? Engine.RunLog(run: run.text, attempt: writer.attempt, path: path, startedAt: tx.at)
        row.bytes = summary.bytes ?? row.bytes
        row.records = summary.records
        row.sha256 = summary.sha256
        row.finalizedAt = tx.at
        try tx.save(row)
        try tx.note(run: run.text, kind: .log, sourceEvent: "log-\(writer.attempt)", by: "exec", payload: .object([
            "path": .string(path), "bytes": summary.bytes.map { Engine.JSON.number(Double($0)) } ?? .null, "sha256": summary.sha256.map(Engine.JSON.string) ?? .null,
            "lost": .number(Double(summary.lost))]))
    }

    /// When the process last wrote, on its row: now and then while it goes. The
    /// row's own `updatedAt` is when its state last changed, and stays.
    private func flushProgress(force: Bool = false) {
        guard let at = teller.lastOutput, progress.isDue(at, force: force) else { return }
        store.async { [self] in
            write { tx in
                try tx.query("UPDATE runs SET lastOutputAt = ? WHERE id = ? AND (lastOutputAt IS NULL OR lastOutputAt < ?)",
                             [.text(EngineRowCodec.stamp(at)), .text(self.run.text), .text(EngineRowCodec.stamp(at))])
            }
            progress.done()
        }
    }

    /// One write at a time, and not more often than every so much.
    private final class Progress: @unchecked Sendable {
        private let lock = NSLock()
        private let every: TimeInterval
        private var last: Date?
        private var wroteAt = Date.distantPast
        private var busy = false

        init(every: TimeInterval) { self.every = every }

        func isDue(_ at: Date, force: Bool) -> Bool {
            lock.lock()
            defer { lock.unlock() }
            guard at != last else { return false }
            guard force || (!busy && Date().timeIntervalSince(wroteAt) >= every) else { return false }
            last = at
            wroteAt = Date()
            busy = true
            return true
        }

        func done() {
            lock.lock()
            busy = false
            lock.unlock()
        }
    }

    // MARK: what it is doing

    /// Holds what the run is doing and writes it when it changes.
    final class Teller: @unchecked Sendable {
        private let lock = NSLock()
        private var live: RunLive
        private var written: RunLive?
        private let files: RunLiveFiles
        private let run: RunName
        private let every: TimeInterval
        private let plain: Bool
        private var over = false
        private var started = 0
        private var answered = false
        private var watching = false

        init(_ run: RunName, _ files: RunLiveFiles, every: TimeInterval, plain: Bool) {
            self.plain = plain
            self.run = run
            self.files = files
            self.every = every
            live = RunLive(run: run.text, updatedAt: Date())
        }

        var lastOutput: Date? { with { live.lastOutputAt } }

        private func with<T>(_ body: () -> T) -> T {
            lock.lock()
            defer { lock.unlock() }
            return body()
        }

        func spawned() -> Int { with { started += 1; return started } }
        func attach() { with { watching = true } }
        /// The agent answered, or asked for a tool; false when nothing was ever
        /// started; nil is no proof either way.
        var began: Bool? {
            with {
                if answered { return true }
                return watching && started == 0 && live.lastOutputAt == nil ? false : nil
            }
        }
        func heard(_ at: Date) { with { live = live.touched(at: at) } }

        func told(_ records: [RunLogRecord]) {
            for record in records where record.stream != .sys && !record.open && record.text.utf8.count <= 1 << 18 {
                let entries = RunLogEntry.entries(record)
                with {
                    for entry in entries {
                        live = live.told(entry)
                        if [.say, .thinking, .tool].contains(entry.kind) || (plain && entry.kind == .out) { answered = true }
                    }
                }
            }
            if let last = records.last { with { live.seq = max(live.seq, last.seq) } }
        }

        func stuck(_ why: String?) {
            with { live = why.map { live.waits("Its log cannot be written: \($0)", at: Date()) } ?? live.goesOn(at: Date()) }
        }

        func start(also: @escaping () -> Void) {
            flush()
            let thread = Thread { [weak self] in
                while let self, !self.with({ self.over }) {
                    self.flush()
                    also()
                    Thread.sleep(forTimeInterval: self.every)
                }
            }
            thread.stackSize = 1 << 20
            thread.start()
        }

        private func flush() {
            let now = with { live }
            guard !with({ over }), now != written else { return }
            if (try? files.save(now, run)) != nil { written = now }
            // Stopped in between: nothing of it is kept.
            if with({ over }) { files.clear(run) }
        }

        func stop() {
            with { over = true }
            files.clear(run)
        }
    }
}
