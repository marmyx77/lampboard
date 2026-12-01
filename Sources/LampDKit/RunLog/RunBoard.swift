import Foundation
import LampBoardCore

/// The runs as the person sees them: what each does, how long it has written
/// nothing, and what they said of that (E-Q18, E-M1, E-M2). Read from the store
/// and from what the runs write of themselves; nothing here starts or stops one.
public struct RunBoard: Sendable {

    let paths: LampDPaths
    let files: RunLiveFiles

    public init(paths: LampDPaths) {
        self.paths = paths
        files = RunLiveFiles(paths: paths)
    }

    /// A lane's own kind of event: what the person said of a quiet run.
    static let watch = "run.watch"
    static let endedText = 4000

    // MARK: reading

    public func payload(_ query: RunsQuery, now: Date) -> Result<RunsPayload, V1Failure> {
        guard Store.exists(paths) else {
            return query.run == nil ? .success(RunsPayload(asOf: now, runs: [])) : .failure(V1Failure(.notFound, "no run \(query.run ?? "")"))
        }
        do {
            let store = try Store.open(paths)
            let rows = try store.read { tx -> [RunRow]? in
                let runs: [Engine.Run]
                if let name = query.run {
                    guard let run = try tx.get(Engine.Run.self, name) else { return nil }
                    runs = [run]
                } else {
                    let marks = RunState.live.map { _ in "?" }.joined(separator: ", ")
                    runs = try tx.all(Engine.Run.self, where: "state IN (\(marks))", RunState.live.map { .text($0.rawValue) }, order: "createdAt, id")
                }
                return try runs.map { try row($0, tx, now: now) }
            }
            guard let rows else { return .failure(V1Failure(.notFound, "no run \(query.run ?? "")")) }
            return .success(RunsPayload(asOf: now, runs: rows))
        } catch {
            return .failure(V1Failure(.unavailable, "the runs cannot be read: \(error)"))
        }
    }

    private func row(_ run: Engine.Run, _ tx: StoreTransaction, now: Date) throws -> RunRow {
        let execution = try tx.get(Engine.Execution.self, run.execution)
        let tries = try tx.query("SELECT count(*) AS n, coalesce(sum(n <= ?), 0) AS k FROM runs WHERE execution = ?",
                                 [.int(Int64(run.n)), .text(run.execution)]).first
        let live = RunName(run.id).flatMap(files.load)
        let work = try execution?.item.flatMap { try tx.get(Engine.Work.self, $0) }
        let ended = run.state.isEnded
        return RunRow(run: run.id, project: run.project, role: run.role, item: execution?.item, account: run.account, state: run.state.rawValue,
                      attempt: tries?["k"]?.int ?? 1, tries: tries?["n"]?.int ?? 1, startedAt: run.startedAt, endedAt: run.endedAt,
                      live: run.state.isLive ? live.flatMap { $0.isExpired(at: now) ? nil : $0 } : nil,
                      quiet: RunSilence.summary(running: run.state == .running, Self.moments(run, live, made: try ProductDesk.made(by: run.id, tx).last),
                                                standing: RunSilence.standing(try Self.decisions(run.id, tx), at: now),
                                                blocked: work.map { $0.state == .blocked }, at: now),
                      finalText: ended ? final(run) : nil)
    }

    /// From what the run wrote: its own word of it, or its row's, whichever is later.
    /// - Parameter made: when it last put something on its item: no silence either (A-W15).
    static func moments(_ run: Engine.Run, _ live: RunLive?, made: Date? = nil) -> RunSilence.Moments {
        let output = [run.lastOutputAt, live?.lastOutputAt, made].compactMap { $0 }.max()
        return .init(lastOutput: output, started: run.startedAt, created: run.createdAt)
    }

    private func final(_ run: Engine.Run) -> String? {
        guard let data = FileManager.default.contents(atPath: "\(paths.stateDirectory)/task-results/\(run.execution)-\(run.n).json"),
              let result = try? TaskContract.decoder.decode(TaskResult.self, from: data) else { return nil }
        // Cleaned whole, and then cut.
        let text = SecretRedaction.text(result.text, known: []).trimmingCharacters(in: .whitespacesAndNewlines)
        return text.isEmpty ? nil : String(text.prefix(Self.endedText))
    }

    // MARK: what the person said

    static func decisions(_ run: String, _ tx: StoreTransaction) throws -> [RunSilence.Decided] {
        try tx.all(Engine.RunEvent.self, where: "run = ? AND kind = ?", [.text(run), .text(watch)], order: "seq").compactMap { event in
            guard case .object(let payload)? = event.payload, case .string(let said)? = payload["decision"],
                  let decision = RunSilence.Decision(rawValue: said) else { return nil }
            var until: Date?
            if case .string(let text)? = payload["until"] { until = RunLogStamp.date(text) }
            return RunSilence.Decided(decision: decision, at: event.at, until: until, by: event.by)
        }
    }

    /// Written down, of that run and no other, with who said it.
    public func decide(_ quiet: RunQuiet, by: String, now: Date) -> V1Failure? {
        let until: Date?
        switch RunSilence.until(quiet.decision, asked: quiet.until, at: now) {
        case .success(let moment): until = moment
        case .failure: return V1Failure(.badRequest, "that moment has passed")
        }
        guard Store.exists(paths) else { return V1Failure(.notFound, "no run \(quiet.run)") }
        do {
            return try Store.open(paths).write { tx -> V1Failure? in
                guard let run = try tx.get(Engine.Run.self, quiet.run) else { return V1Failure(.notFound, "no run \(quiet.run)") }
                guard run.state == .running else { return V1Failure(.badRequest, "\(quiet.run) is not running: it is \(run.state.rawValue)") }
                var payload: [String: Engine.JSON] = ["decision": .string(quiet.decision.rawValue)]
                if let until { payload["until"] = .string(RunLogStamp.text(until)) }
                try tx.note(run: run.id, kind: Self.watch, by: by, payload: .object(payload))
                return nil
            }
        } catch {
            return V1Failure(.unavailable, "it could not be kept: \(error)")
        }
    }

    // MARK: lampd's own

    /// What runs that died left of themselves, and logs past their days.
    @discardableResult
    public func sweep(now: Date) -> (live: Int, logs: [String]) {
        var going: Set<String>?
        if case .success(let payload) = payload(RunsQuery(), now: now) { going = Set(payload.runs.map(\.run)) }
        // Not known which go: nothing of theirs is touched.
        return (going.map { files.sweep(now: now, live: $0) } ?? 0, RunLogFiles(paths: paths).sweep(now: now))
    }
}
