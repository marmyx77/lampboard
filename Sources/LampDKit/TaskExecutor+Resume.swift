import Foundation
import LampBoardCore

/// A task started again on its last session, with what the person answered.
extension TaskExecutor {

    /// Starts a deferred, suspended, cut-short or ended task again, on its last
    /// session, told what the person answered meanwhile.
    /// - Parameter onlyIf: start it only if it still stands so when the lock
    ///   is taken: the round's own resume, which two rounds may both try.
    public func resume(id: String, now: Date, onlyIf: TaskRecord.Status? = nil) -> Outcome {
        let snapshot = ledger.snapshot()
        guard let known = snapshot.tasks[id] else { return .refused("no task \(id)") }
        var spec = known.spec
        let next = Self.continuity(snapshot.runs[id] ?? [], prompt: known.spec.appendSystemPrompt)
        if let next {
            // Nil when the last run dropped it: the task starts afresh.
            spec.session = next.resume
            spec.instructions = Self.resumedInstructions(known, state: RegistroStore(paths: paths).state())
        }
        var record = known
        record.spec = spec
        record.status = .ready
        record.reason = nil
        record.waitingOn = []
        record.rotatedFrom = nil
        record.at = now
        return launch(record, now: now) { current in
            guard let onlyIf, current.tasks[id]?.status != onlyIf else { return nil }
            return "\(id) is no longer \(onlyIf.rawValue)"
        }
    }

    /// The deferred tasks whose every item is answered, started again once, on
    /// the round (§10, `defer`): the resume is how the answer reaches a task
    /// with no live process. The answer's other road, `AnswerCourier`, carries
    /// it into a live session's box; so a task is resumed only when no answer
    /// it waits on was delivered or is being delivered, and its session has no
    /// box now. Each answer is claimed for the resume (`delivery` sending)
    /// before the launch, and settled after it, so the courier never sends it too.
    /// - Parameter enabled: the projects whose teams' tasks may resume; the
    ///   person's own tasks always may. A director's never: its next wake does it.
    @discardableResult
    public func resumeAnswered(now: Date, enabled: Set<String>, projectStopped: (String) -> Bool = { _ in false },
                               boxes: SessionBoxes? = nil) -> [String: Outcome] {
        let snapshot = ledger.snapshot()
        let store = RegistroStore(paths: paths)
        let state = store.state()
        let boxes = boxes ?? SessionBoxes(directory: paths.claudeDirectory + "/sessions")
        let teams = TeamsConfig.load(paths.teamsFile)
        var out: [String: Outcome] = [:]
        for record in snapshot.all where record.status == .deferred && !record.waitingOn.isEmpty {
            guard record.team.map({ enabled.contains($0.project) }) ?? (record.origin == .person) else { continue }
            // A director hears the answer in its next digest («The person
            // answered»), and that wake takes its session: not resumed here too.
            if let team = record.team, teams.projects[team.project]?.director == team.role { continue }
            let entries = record.waitingOn.compactMap { state[$0] }
            // A project stopped alone starts nothing again, a task of its team or one that asked in it.
            if record.team.map({ projectStopped($0.project) }) == true || entries.contains(where: { projectStopped($0.item.owner.project) }) { continue }
            guard entries.count == record.waitingOn.count, entries.allSatisfy({ $0.closed?.reason == .answered }),
                  entries.allSatisfy({ !$0.delivery.delivered && !$0.delivery.unknown }) else { continue }
            let session = Self.continuity(snapshot.runs[record.id] ?? [])?.resume
            if let session, boxes.find(session) != nil { continue }
            let road = session ?? "task:\(record.id)"
            let claims = entries.map { RegistroEvent(at: now, .delivery(item: $0.item.id, session: road, outcome: .sending,
                                                                        detail: "carried by the task's resume")) }
            guard (try? store.append(claims)) != nil else { continue }
            let outcome = resume(id: record.id, now: now, onlyIf: .deferred)
            out[record.id] = outcome
            switch outcome {
            case .launched:
                _ = try? store.append(entries.map { RegistroEvent(at: now, .delivery(item: $0.item.id, session: road, outcome: .delivered, detail: nil)) })
            case .refused:
                // Another round took it: its claim, its result.
                break
            default:
                _ = try? store.append(entries.map { RegistroEvent(at: now, .delivery(item: $0.item.id, session: road, outcome: .failed,
                                                                                     detail: "The task's resume did not start: \(outcome.line)")) })
            }
        }
        return out
    }

    static func resumedInstructions(_ record: TaskRecord, state: RegistroState) -> String {
        var lines: [String] = []
        for id in record.waitingOn {
            guard let entry = state[id] else { continue }
            if let answer = entry.answer {
                let said = entry.item.options.first { $0.id == answer }?.label ?? answer
                lines.append("- \(entry.item.title) → the person answered: \(said)")
            } else if entry.isOpen {
                lines.append("- \(entry.item.title) → not answered yet")
            } else {
                lines.append("- \(entry.item.title) → closed (\(entry.closed?.reason.rawValue ?? "?"))")
            }
        }
        let head = lines.isEmpty ? "You were stopped and are started again." : "Since you stopped:\n" + lines.joined(separator: "\n")
        return head + "\n\nGo on from where you stopped. Your task was:\n\n" + record.spec.instructions
    }

    /// A role's deferred tasks, ended: a newer wake carries what they waited for.
    public func supersedeDeferred(project: String, role: String, by id: String, now: Date) {
        let team = TaskRecord.TeamRef(project: project, role: role)
        try? ledger.update { snapshot -> (tasks: [TaskRecord], runs: [TaskRunRecord], value: Void) in
            let ended = snapshot.all.filter { $0.team == team && $0.status == .deferred && $0.id != id }.map { record -> TaskRecord in
                var after = record
                after.status = .done
                after.reason = "carried by the wake \(id)"
                after.at = now
                return after
            }
            return (ended, [], ())
        }
    }
}
