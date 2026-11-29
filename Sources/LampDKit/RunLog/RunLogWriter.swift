// Ported from Paperclip (github.com/paperclipai/paperclip),
// server/src/services/run-log-store.ts and
// server/src/services/heartbeat/run-output.ts at dadbc495. MIT, Copyright (c)
// 2025 Paperclip AI. Changed: a file of its own per attempt, held while it is
// written; whole lines, cleaned before anything is kept; the wait for a store
// that does not write is bounded, and what was lost in it is in the log. See
// Ported/PAPERCLIP.md.
import Foundation
import LampBoardCore
#if canImport(Glibc)
import Glibc
#elseif canImport(Musl)
import Musl
#elseif canImport(Darwin)
import Darwin
#endif

/// The log of one attempt of a run while it goes (E-E19): what the process
/// writes, cleaned, in the file before anybody is told of it. A file that cannot
/// be written slows the run and never fails it.
public final class RunLogWriter: RunOutputTap, @unchecked Sendable {

    public struct Pace: Sendable {
        /// How long a file that cannot be written holds the run up, each time.
        public var patience: TimeInterval = 60
        /// How often it is tried again after that, the lines in between counted.
        public var retry: TimeInterval = 1
        /// An unended line is put in the log after the stream was still for so long.
        public var still: TimeInterval = 0.25
        /// And again, if it grew, after so long.
        public var again: TimeInterval = 2
        /// What was written is on the disk within this.
        public var sync: TimeInterval = 1
        /// Who tells what the run is doing says it at most this often.
        public var tell: TimeInterval = 1
        /// How long closing waits for a write under way.
        public var drain: TimeInterval = 3
        public init() {}
    }

    public struct Summary: Equatable, Sendable {
        public var path: String?
        public var bytes: Int?
        public var records: Int
        public var sha256: String?
        /// Lines that are not in it, all told.
        public var lost: Int
    }

    public let run: RunName
    let files: RunLogFiles
    let pace: Pace
    /// Told after the records are in the file: the records, and when the process last wrote.
    let told: (@Sendable ([RunLogRecord]) -> Void)?
    /// The process wrote something, a whole line or not.
    let heard: (@Sendable (Date) -> Void)?
    /// Why it cannot be written, or nil when it can again.
    let stuck: (@Sendable (String?) -> Void)?

    private let lock = NSLock()
    private var fd: Int32 = -1
    private(set) var path: String?
    public private(set) var attempt = 0
    private var offset = 0
    private var seq = 0
    private var lines: [RunStream: RunLogLines] = [.out: RunLogLines(), .err: RunLogLines()]
    private var cleaners: [RunStream: RunLogCleaner]
    private var lastByte: [RunStream: Date] = [:]
    private var lastOpen: [RunStream: Date] = [:]
    private var lost = 0
    private var lostEver = 0
    private var impatient = false
    private var tornTail = false
    private var dirty = false
    private var triedAt = Date.distantPast
    private var closing = false
    private let abandon = AbandonFlag()
    private var ticker: Thread?

    final class AbandonFlag: @unchecked Sendable {
        private let lock = NSLock()
        private var on = false
        func set() { lock.lock(); on = true; lock.unlock() }
        var isSet: Bool { lock.lock(); defer { lock.unlock() }; return on }
    }

    /// The log is claimed as the first thing a run does, whether or not it can
    /// be written yet.
    /// - Parameter known: secret values the run was given.
    public init(_ run: RunName, files: RunLogFiles, known: [String] = [], pace: Pace = Pace(),
                clean: (@Sendable (String, [String]) -> String)? = nil,
                told: (@Sendable ([RunLogRecord]) -> Void)? = nil, heard: (@Sendable (Date) -> Void)? = nil,
                stuck: (@Sendable (String?) -> Void)? = nil) {
        self.run = run
        self.files = files
        self.pace = pace
        self.told = told
        self.heard = heard
        self.stuck = stuck
        let forms = RunLogCleaner.forms(known)
        let clean = clean ?? { SecretRedaction.text($0, known: $1) }
        let cleaner = RunLogCleaner(known: forms) { clean($0, forms) }
        cleaners = [.out: cleaner, .err: cleaner]
    }

    deinit { if fd >= 0 { close(fd) } }

    /// Starts the hand that keeps the unended lines, the disk and the status up
    /// to date.
    public func start() {
        // A disk that is full now is waited for, as at any other moment.
        lock.lock()
        _ = mayTry()
        lock.unlock()
        let thread = Thread { [weak self] in
            while let self, self.tick() { Thread.sleep(forTimeInterval: 0.05) }
        }
        thread.stackSize = 1 << 20
        ticker = thread
        thread.start()
    }

    // MARK: what it is told

    public func attached() {}
    public func began(_ invocation: TaskInvocation, pid: pid_t) {}

    public func took(_ stream: RunStream, _ bytes: ArraySlice<UInt8>) {
        let now = Date()
        heard?(now)
        lock.lock()
        defer { lock.unlock() }
        guard !closing else { return }
        lastByte[stream] = now
        var records: [RunLogRecord] = []
        lines[stream]?.feed(bytes) { records.append(record(stream, $0, at: now)) }
        put(records)
    }

    public func ended(_ stream: RunStream) {
        lock.lock()
        defer { lock.unlock() }
        guard !closing, let line = lines[stream]?.finish() else { return }
        put([record(stream, line, at: Date())])
    }

    /// `lampd`'s own word in the log.
    public func note(_ text: String) {
        lock.lock()
        defer { lock.unlock() }
        guard !closing else { return }
        put([RunLogRecord(seq: 0, at: Date(), stream: .sys, text: text)])
    }

    private func record(_ stream: RunStream, _ line: RunLogLines.Line, at now: Date) -> RunLogRecord {
        let text = cleaners[stream]?.text(line) ?? ""
        return RunLogRecord(seq: 0, at: now, stream: stream, text: text, open: line.open, omitted: line.omitted)
    }

    // MARK: writing, under the lock

    /// In the file, or counted as lost: never half.
    private func put(_ records: [RunLogRecord]) {
        var rest = records[...]
        while !rest.isEmpty {
            guard mayTry() else {
                lose(rest.count)
                return
            }
            // What was lost comes first: it is why the lines before it are not here.
            if lost > 0 {
                writeLost()
                continue
            }
            let written = write(rest)
            guard written > 0 else { continue }
            tell(rest.prefix(written))
            rest = rest.dropFirst(written)
        }
    }

    private func tell(_ records: ArraySlice<RunLogRecord>) {
        let done = records.enumerated().map { index, record -> RunLogRecord in
            var record = record
            record.seq = seq + index + 1
            return record
        }
        seq += records.count
        went()
        told?(done)
    }

    private func writeLost() {
        let words = "\(lost) line\(lost == 1 ? "" : "s") could not be written here" + (problem.map { ": \($0)" } ?? "")
        let record = RunLogRecord(seq: 0, at: Date(), stream: .sys, text: words, lost: lost)
        guard write([record]) == 1 else { return }
        lost = 0
        tell([record])
    }

    private func lose(_ count: Int) {
        lost += count
        lostEver += count
    }

    /// Writes the records, each numbered as it goes; how many are in the file whole.
    private func write(_ records: ArraySlice<RunLogRecord>) -> Int {
        var bytes: [UInt8] = tornTail ? [0x0A] : []
        var ends: [Int] = []
        for (index, record) in records.enumerated() {
            var record = record
            record.seq = seq + index + 1
            bytes += record.encoded()
            ends.append(bytes.count)
            // Not all of a burst in memory twice.
            if bytes.count > 1 << 20 { break }
        }
        let prefix = tornTail ? 1 : 0
        let (sent, problem) = send(bytes)
        let whole = ends.filter { $0 <= sent }.count
        let kept = whole == 0 ? (sent >= prefix ? prefix : 0) : ends[whole - 1]
        if sent >= prefix { tornTail = false }
        offset += kept
        if sent > 0 { dirty = true }
        if sent > kept, ftruncate(fd, off_t(offset)) != 0 {
            // It stays as a line nobody can read, and the next begins after it.
            offset += sent - kept
            tornTail = true
        }
        if let problem { failed(problem) }
        return whole
    }

    private func send(_ bytes: [UInt8]) -> (sent: Int, problem: String?) {
        var sent = 0
        while sent < bytes.count {
            let count = bytes.withUnsafeBytes { posixWrite(fd, $0.baseAddress! + sent, bytes.count - sent) }
            if count < 0, errno == EINTR { continue }
            if count <= 0 { return (sent, count == 0 ? "it takes nothing" : String(cString: strerror(errno))) }
            sent += count
        }
        return (sent, nil)
    }

    private var problem: String?
    private var stuckSince: Date?

    private func failed(_ why: String) {
        problem = why
        if stuckSince == nil {
            stuckSince = Date()
            stuck?(why)
        }
    }

    private func went() {
        guard stuckSince != nil || problem != nil else { return }
        stuckSince = nil
        problem = nil
        impatient = false
        stuck?(nil)
    }

    /// Whether a record may be tried now. A file that does not write is waited
    /// for, the run with it, as long as the patience lasts; after that it is
    /// tried once in a while and nobody waits.
    private func mayTry() -> Bool {
        if abandon.isSet { return false }
        if fd >= 0, problem == nil { return true }
        if impatient {
            guard Date().timeIntervalSince(triedAt) >= pace.retry else { return false }
            triedAt = Date()
            return fd >= 0 || claim()
        }
        while !abandon.isSet {
            if let stuckSince {
                if Date().timeIntervalSince(stuckSince) >= pace.patience {
                    impatient = true
                    triedAt = Date()
                    return false
                }
                Thread.sleep(forTimeInterval: min(0.1, pace.patience))
                if abandon.isSet { return false }
            }
            if fd >= 0 || claim() { return true }
        }
        return false
    }

    /// A file of its own, held.
    private func claim() -> Bool {
        do { try LampDPaths.makeDirectory(files.folder) } catch {
            failed("\(error)")
            return false
        }
        for attempt in 1...9999 {
            let path = files.path(run, attempt: attempt)
            let fd = RunLogFiles.openFile(path, O_WRONLY | O_CREAT | O_EXCL | O_APPEND | O_NOFOLLOW | O_CLOEXEC)
            if fd < 0 {
                // Another attempt's: never touched.
                if errno == EEXIST { continue }
                failed(String(cString: strerror(errno)))
                return false
            }
            // Somebody who only looks holds it for an instant.
            while flock(fd, LOCK_EX) != 0 {
                if errno == EINTR { continue }
                break
            }
            self.fd = fd
            self.path = path
            self.attempt = attempt
            return true
        }
        failed("too many attempts of one run")
        return false
    }

    // MARK: the hand

    private var syncedAt = Date()

    /// False when the log is closed.
    private func tick() -> Bool {
        guard !abandon.isSet else { return false }
        lock.lock()
        if closing {
            lock.unlock()
            return false
        }
        let now = Date()
        for stream in [RunStream.out, .err] { unfinished(stream, at: now) }
        // Nothing comes, and lines are owed: the log says so as soon as it can.
        if lost > 0, impatient, mayTry() { writeLost() }
        var due: Int32 = -1
        if dirty, now.timeIntervalSince(syncedAt) >= pace.sync, fd >= 0 {
            dirty = false
            syncedAt = now
            due = fd
        }
        lock.unlock()
        if due >= 0 { _ = fsync(due) }
        return true
    }

    private func unfinished(_ stream: RunStream, at now: Date) {
        guard let last = lastByte[stream], now.timeIntervalSince(last) >= pace.still,
              now.timeIntervalSince(lastOpen[stream] ?? .distantPast) >= pace.again, problem == nil,
              let line = lines[stream]?.unfinished() else { return }
        lastOpen[stream] = now
        let record = record(stream, line, at: last)
        guard !record.text.isEmpty else { return }
        put([record])
    }

    // MARK: the end

    /// What was accepted is written, the file says it is over, and nothing is
    /// added to it after. A write that does not come back is not waited for past
    /// `drain`: the size and the hash are then not known.
    public func finish() -> Summary {
        guard lock.lock(before: Date().addingTimeInterval(pace.drain)) else {
            abandon.set()
            return Summary(path: nil, bytes: nil, records: 0, sha256: nil, lost: 0)
        }
        defer { lock.unlock() }
        if closing { return done }
        if problem != nil { impatient = true }
        triedAt = .distantPast
        for stream in [RunStream.out, .err] {
            if let line = lines[stream]?.finish() { put([record(stream, line, at: Date())]) }
        }
        triedAt = .distantPast
        put([RunLogRecord(seq: 0, at: Date(), stream: .sys, text: "", end: true)])
        closing = true
        abandon.set()
        var sum: String?
        if fd >= 0 {
            _ = fsync(fd)
            sum = path.flatMap { RunLogHash.file($0) }
            close(fd)
            fd = -1
        }
        done = Summary(path: path.map(files.relative), bytes: path == nil ? nil : offset, records: seq, sha256: sum, lost: lostEver)
        return done
    }

    private var done = Summary(path: nil, bytes: nil, records: 0, sha256: nil, lost: 0)
}
