import Foundation
import LampBoardCore
#if canImport(Glibc)
import Glibc
#elseif canImport(Musl)
import Musl
#elseif canImport(Darwin)
import Darwin
#endif

/// A run's log read: while it is written, after, and when its writer is gone.
/// The file is what is read; the store only says which tries there were.
public struct RunLogReader: Sendable {

    let paths: LampDPaths
    let files: RunLogFiles

    public init(paths: LampDPaths) {
        self.paths = paths
        files = RunLogFiles(paths: paths)
    }

    /// What the store knows of the run's work.
    struct Known {
        var runs: [Engine.Run] = []
        var logs: [Engine.RunLog] = []
    }

    static let triesLimit = 20

    func known(_ execution: String) -> Known {
        guard Store.exists(paths), let store = try? Store.open(paths) else { return Known() }
        return (try? store.read { tx in
            let runs = try tx.all(Engine.Run.self, where: "execution = ?", [.text(execution)], order: "n")
            let logs = try tx.all(Engine.RunLog.self, where: "run IN (SELECT id FROM runs WHERE execution = ?)", [.text(execution)], order: "attempt")
            return Known(runs: runs, logs: logs)
        }) ?? Known()
    }

    public func page(_ query: RunLogQuery, now: Date) -> Result<RunLogPage, V1Failure> {
        guard let name = RunName(query.run) else { return .failure(V1Failure(.badRequest, "not a run")) }
        let known = known(name.execution)
        let there = files.attempts(name)
        let run = known.runs.first { $0.n == name.n }
        guard run != nil || !there.isEmpty else { return .failure(V1Failure(.notFound, "no run \(query.run)")) }
        let indexed = known.logs.filter { $0.run == name.text }
        let attempt = query.attempt ?? max(there.last ?? 1, indexed.last?.attempt ?? 1)
        let tries = tries(known, but: name, there)
        var page = RunLogPage(run: name.text, attempt: attempt, state: .none, asOf: now, keptDays: RunLogFiles.keptDays, tries: tries)
        guard there.contains(attempt) else {
            page.state = indexed.contains { $0.attempt == attempt } ? .gone : .none
            return .success(page)
        }
        do {
            let (part, state) = try read(files.path(name, attempt: attempt), query)
            page.state = state
            page.entries = part.entries
            page.unfinished = part.unfinished
            page.start = part.start
            page.next = part.next
            page.earlier = part.earlier
            page.more = part.more
            page.gaps = part.gaps
            page.damaged = part.damaged
            page.torn = state == .live ? 0 : part.rest
            page.lastAt = part.lastAt
            return .success(page)
        } catch {
            return .failure(V1Failure(.unavailable, "the log of \(query.run) cannot be read: \(error)"))
        }
    }

    private func read(_ path: String, _ query: RunLogQuery) throws -> (RunLogPager.Part, RunLogState) {
        let fd = RunLogFiles.openRead(path)
        guard fd >= 0 else { throw LampDError.io(String(cString: strerror(errno))) }
        defer { close(fd) }
        // Whether it is held before how long it is: one that is let go in between
        // is read to its end and said live once more, never the other way round.
        let held = RunLogFiles.isHeld(fd)
        var info = stat()
        guard fstat(fd, &info) == 0 else { throw LampDError.io(String(cString: strerror(errno))) }
        let part = try RunLogPager(size: Int(info.st_size)) { try posixRead(fd, at: $0, $1) }.page(query)
        // A file nobody wrote in and nobody holds is one that is being begun, or never was.
        return (part, part.closed ? .complete : held ? .live : info.st_size == 0 ? .none : .cut)
    }

    /// Every try of the same work, the last ones when they are many.
    private func tries(_ known: Known, but name: RunName, _ there: [Int]) -> [RunTry] {
        guard !known.runs.isEmpty else {
            return there.map { RunTry(run: name.text, attempt: $0, state: RunState.unknown.rawValue, log: state(name, $0, []), startedAt: nil, endedAt: nil) }
        }
        return known.runs.suffix(Self.triesLimit).flatMap { run -> [RunTry] in
            guard let each = RunName(run.id) else { return [] }
            let indexed = known.logs.filter { $0.run == run.id }
            let attempts = Set(files.attempts(each) + indexed.map(\.attempt)).sorted()
            return (attempts.isEmpty ? [1] : attempts).map { attempt in
                RunTry(run: run.id, attempt: attempt, state: run.state.rawValue, log: state(each, attempt, indexed),
                       startedAt: indexed.first { $0.attempt == attempt }?.startedAt ?? run.startedAt, endedAt: run.endedAt)
            }
        }
    }

    private func state(_ run: RunName, _ attempt: Int, _ indexed: [Engine.RunLog]) -> RunLogState {
        let path = files.path(run, attempt: attempt)
        guard RunLogFiles.exists(path) else { return indexed.contains { $0.attempt == attempt } ? .gone : .none }
        return (try? read(path, RunLogQuery(run: run.text, limit: 1)).1) ?? .unknown
    }

    /// The records as they are, for `--raw`: from a place, whole ones only.
    public func raw(_ name: RunName, attempt: Int?, from: Int, _ take: ([UInt8]) -> Bool) -> Bool {
        guard let attempt = attempt ?? files.attempts(name).last else { return false }
        let fd = RunLogFiles.openRead(files.path(name, attempt: attempt))
        guard fd >= 0 else { return false }
        defer { close(fd) }
        var at = max(0, from)
        var held: [UInt8] = []
        while let bytes = try? posixRead(fd, at: at, 1 << 18), !bytes.isEmpty {
            at += bytes.count
            held += bytes
            guard let newline = held.lastIndex(of: 0x0A) else { continue }
            if !take(Array(held[...newline])) { return true }
            held.removeFirst(newline + 1)
        }
        return true
    }
}
