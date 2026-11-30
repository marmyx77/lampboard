import Foundation
import LampBoardCore

/// The executor's records of before the contract, as rows of it: what
/// `TaskLedger` reads and writes until lane 2 moves the executor to the runs'
/// own states.
extension TaskRunRecord {

    /// The state a phase is. A phase says less: `finished` is read with the outcome.
    static func state(_ phase: Phase, _ outcome: TaskOutcome?) -> RunState {
        switch phase {
        case .launching: return .launching
        case .launched: return .launched
        case .started: return .running
        case .finished: return outcome == .pass ? .succeeded : .failed
        case .launchFailed: return .failed
        case .launchTimedOut: return .launchUnsure
        case .lost: return .unknown
        }
    }

    static let launchFailedCode = "launch_failed"

    /// The phase an older `lampd` reads for a state; nil for a run it must not see
    /// yet (one that has not been launched).
    static func phase(_ run: Engine.Run) -> Phase? {
        switch run.state {
        case .queued, .scheduled: return nil
        case .launching: return .launching
        case .launched: return .launched
        case .launchUnsure: return .launchTimedOut
        case .running, .stopping, .settling: return .started
        case .failed: return run.errorCode == launchFailedCode ? .launchFailed : .finished
        case .cancelled: return run.launchedAt == nil && run.startedAt == nil ? .launchFailed : .finished
        case .succeeded, .timedOut, .interrupted: return .finished
        case .unknown: return .lost
        }
    }

    /// The record an older `lampd` reads, or nil.
    init?(_ run: Engine.Run) {
        guard let phase = Self.phase(run) else { return nil }
        self.init(task: run.execution, run: run.n, unit: run.unit, phase: phase, at: run.updatedAt, account: run.account,
                  outcome: run.outcome, failure: run.failure, session: run.session, tokens: run.tokens, costUsd: run.costUsd,
                  items: run.items, detail: run.detail)
    }
}

extension TaskRecord {
    init?(_ row: Engine.Execution) {
        guard let status = Status(rawValue: row.status), let origin = Origin(rawValue: row.origin) else { return nil }
        self.init(id: row.id, spec: row.spec, origin: origin,
                  team: row.project.flatMap { project in row.role.map { TeamRef(project: project, role: $0) } },
                  status: status, reason: row.reason, waitingOn: row.waitingOn, rotatedFrom: row.rotatedFrom,
                  instructionsAtStart: row.instructionsAtStart, item: row.item, at: row.updatedAt)
    }
}

extension StoreTransaction {

    /// The origin of an execution only its runs name: its own line was lost.
    static let lostOrigin = "lost"

    /// A task's line: written over, and only when it says something new. One that
    /// calls a task unknown whose runs have all ended is told no, and kept as a loss.
    func write(_ record: TaskRecord, by: String = "executor") throws {
        let known = try get(Engine.Execution.self, record.id)
        // A line that says no item says nothing of it.
        if let known, let seen = TaskRecord(known), seen == record || (record.item == nil && { var r = record; r.item = seen.item; return r == seen }()) { return }
        if let known, record.status == .unknown, by == Self.importer {
            let runs = try all(Engine.Run.self, where: "execution = ?", [.text(record.id)])
            if !runs.isEmpty, runs.allSatisfy(\.state.isEnded) {
                return try refuse("executions", record.id, found: known.status, wanted: record.status.rawValue, by: by)
            }
        }
        var row = known ?? Engine.Execution(id: record.id, origin: record.origin.rawValue, status: record.status.rawValue, spec: record.spec,
                                            version: 0, createdAt: record.at, updatedAt: record.at)
        row.project = record.team?.project
        row.role = record.team?.role
        row.origin = record.origin.rawValue
        row.status = record.status.rawValue
        row.reason = record.reason
        row.waitingOn = record.waitingOn
        row.spec = record.spec
        row.rotatedFrom = record.rotatedFrom
        row.instructionsAtStart = record.instructionsAtStart
        row.item = record.item ?? row.item
        row.version += 1
        row.updatedAt = record.at
        try save(row)
    }

    static let importer = "import"

    /// What the contract does not let a line of before say: kept, and nothing changed.
    private func refuse(_ table: String, _ key: String, found: String, wanted: String, by: String) throws {
        try query("INSERT INTO casLosses (at, tableName, rowKey, expected, found, wanted, by) VALUES (?, ?, ?, ?, ?, ?, ?)",
                  [.text(EngineRowCodec.stamp(at)), .text(table), .text(key), .text("a state that has not ended"), .text(found), .text(wanted), .text(by)])
    }

    /// A run's line, the same way; a change of state is an event of the run. A run
    /// that has ended is not ended again, nor opened, by a line: whoever writes it.
    func write(_ record: TaskRunRecord, by: String) throws {
        let execution = try get(Engine.Execution.self, record.task)
        if execution == nil {
            let spec = TaskSpec(id: record.task, adapter: .command, folder: "/", instructions: "its line was lost")
            try insert(Engine.Execution(id: record.task, origin: Self.lostOrigin, status: TaskRecord.Status.unknown.rawValue,
                                        spec: spec, createdAt: record.at, updatedAt: record.at))
        }
        let known = try get(Engine.Run.self, Engine.Run.id(record.task, record.run))
        if let known, var seen = TaskRunRecord(known) {
            seen.evidence = try evidence(known.id)
            if seen == record { return }
        }
        let next = TaskRunRecord.state(record.phase, record.outcome)
        if let known, known.state.isEnded, known.state != next {
            return try refuse("runs", known.id, found: known.state.rawValue, wanted: next.rawValue, by: by)
        }
        var row = known ?? Engine.Run(execution: record.task, n: record.run, project: execution?.project, role: execution?.role,
                                      state: .launching, unit: record.unit, account: record.account, at: record.at)
        let before = known?.state
        row.state = next
        row.unit = record.unit
        row.account = record.account
        row.outcome = record.outcome
        row.failure = record.failure
        row.session = record.session
        row.tokens = record.tokens
        row.costUsd = record.costUsd
        row.items = record.items
        row.detail = record.detail
        row.errorCode = record.phase == .launchFailed ? TaskRunRecord.launchFailedCode : record.failure?.code?.rawValue
        row.errorFamily = record.failure?.family.rawValue
        row.cause = record.failure?.cause
        // Its cap stopped it: said where a Stop says who asked. One asked before stands.
        if let by = record.evidence?.stoppedBy, row.stopRequestedAt == nil {
            row.stopRequestedAt = record.at
            row.stopBy = by
            row.stopSource = "exec"
            row.stopReason = record.failure?.detail
        }
        var record = record
        if record.phase == .finished, let stopBy = row.stopBy, record.evidence != nil, record.evidence?.stoppedBy == nil {
            // A Stop somebody asked for by name: the row knows who.
            record.evidence?.stopReason = RunStopReason.infer(outcome: record.outcome, code: record.failure?.code, stopBy: stopBy)
        }
        if let liveness = record.evidence?.liveness { row.liveness = liveness.state.rawValue }
        switch record.phase {
        case .launching: break
        case .launched: row.launchedAt = record.at
        case .started: row.startedAt = record.at
        case .finished, .launchFailed: row.endedAt = record.at
        case .launchTimedOut, .lost: break
        }
        if known != nil { row.version += 1 }
        row.updatedAt = record.at
        try save(row)
        try save(record.evidence, run: row.id)
        if before != row.state {
            try note(run: row.id, kind: .state, by: by,
                     payload: .object(["from": before.map { .string($0.rawValue) } ?? .null, "to": .string(row.state.rawValue),
                                       "event": .string("phase \(record.phase.rawValue)")]))
        }
    }

    /// Every task and every run as `TaskLedger` has always said them.
    func tasks() throws -> TaskLedger.Snapshot {
        var out = TaskLedger.Snapshot()
        for row in try all(Engine.Execution.self, order: "rowid") where row.origin != Self.lostOrigin {
            guard let record = TaskRecord(row) else { continue }
            out.tasks[row.id] = record
            out.taskOrder.append(row.id)
        }
        let evidences = try self.evidences()
        for row in try all(Engine.Run.self, order: "execution, n") {
            guard var record = TaskRunRecord(row) else { continue }
            record.evidence = evidences[row.id]
            out.runs[row.execution, default: []].append(record)
        }
        return out
    }
}
