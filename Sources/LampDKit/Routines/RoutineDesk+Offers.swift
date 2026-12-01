// Ported from Paperclip (github.com/paperclipai/paperclip),
// server/src/services/routine-suggestions.ts, at dadbc495. MIT, Copyright (c) 2025 Paperclip AI.
// Changed: a task of the executor in place of an issue; taken by compare-and-set.
// See Ported/PAPERCLIP.md.
import Foundation
import LampBoardCore

/// An agent offers once to repeat the task it just finished (R19).
extension RoutineDesk {

    public struct Offer: Codable, Equatable, Sendable {
        public var title: String
        public var instructions: String
        public var message: String?
        public var cadence: RoutineCadence
        public init(title: String, instructions: String, message: String? = nil, cadence: RoutineCadence) {
            (self.title, self.instructions, self.message, self.cadence) = (title, instructions, message, cadence)
        }
    }

    public enum OfferState: String, Sendable { case open, taken, accepted, declined, withdrawn }

    /// The task an offer is of: who did it, and how it ended.
    public struct OfferedTask: Sendable, Equatable {
        public enum End: String, Sendable { case done, open, cancelled }
        public var id: String
        public var project: String
        public var role: String?
        public var end: End
        /// A routine's item it came from, itself or above it.
        public var fromRoutine: Bool
        public var isFirst: Bool
        public init(id: String, project: String, role: String?, end: End, fromRoutine: Bool = false, isFirst: Bool = false) {
            (self.id, self.project, self.role, self.end, self.fromRoutine, self.isFirst) = (id, project, role, end, fromRoutine, isFirst)
        }
    }

    private func refusal(_ task: OfferedTask) -> String? {
        if task.end == .cancelled { return "a cancelled task is not repeated" }
        if task.fromRoutine { return "work a routine made is not offered again" }
        if task.isFirst { return "the first task is not repeated" }
        return nil
    }

    /// Held until the task is done; once, whatever became of the first.
    public func offer(_ task: OfferedTask, _ offer: Offer, asker: RoutineAsker) throws {
        guard case .role(let project, let role) = asker, project == task.project, role == task.role else { throw Problem("only the role that did it offers to repeat it") }
        if let why = refusal(task) ?? RoutineCadence.problem(title: offer.title, instructions: offer.instructions) { throw Problem(why) }
        if let said = offer.message, said.count > 500 { throw Problem("a message is one plain sentence") }
        try store.write { tx in
            guard try tx.query("SELECT 1 FROM routineOffers WHERE item = ?", [.text(task.id)]).isEmpty else { throw Problem("it was offered already") }
            _ = try tx.query("INSERT INTO routineOffers (item, project, role, offer, state, version, createdAt, updatedAt) VALUES (?, ?, ?, ?, 'open', 1, ?, ?)",
                             [.text(task.id), .text(project), .text(role), .text(Self.json(offer)), .text(EngineRowCodec.stamp(tx.at)), .text(EngineRowCodec.stamp(tx.at))])
        }
    }

    private func row(_ tx: StoreTransaction, _ task: String) throws -> (project: String, role: String, offer: Offer, state: OfferState, routine: String?, takenAt: Date?)? {
        guard let r = try tx.query("SELECT * FROM routineOffers WHERE item = ?", [.text(task)]).first, let state = r["state"]?.text.flatMap(OfferState.init),
              let offer = r["offer"]?.text.flatMap({ try? EngineRowCodec.decoder.decode(Offer.self, from: Data($0.utf8)) }) else { return nil }
        return (r["project"]?.text ?? "", r["role"]?.text ?? "", offer, state, r["routine"]?.text, Self.date(r["takenAt"]))
    }

    private func put(_ tx: StoreTransaction, _ task: String, from: OfferState, to: OfferState, routine: String? = nil) throws -> Bool {
        try !tx.query("UPDATE routineOffers SET state = ?, routine = coalesce(?, routine), takenAt = ?, version = version + 1, updatedAt = ? WHERE item = ? AND state = ? RETURNING item",
                      [.text(to.rawValue), Self.text(routine), to == .taken ? .text(EngineRowCodec.stamp(tx.at)) : .null, .text(EngineRowCodec.stamp(tx.at)), .text(task), .text(from.rawValue)]).isEmpty
    }

    /// What can be answered now: the tasks of which are done.
    public func offers(project: String? = nil, ended: (String) -> Bool = { _ in true }) throws -> [RoutinePayload.Offer] {
        let ids = try store.read { try $0.query("SELECT item FROM routineOffers WHERE state = 'open' ORDER BY createdAt, item") }.compactMap { $0["item"]?.text }
        return try ids.filter(ended).compactMap { id in
            guard let r = try store.read({ try row($0, id) }), project == nil || r.project == project else { return nil }
            return RoutinePayload.Offer(task: id, project: r.project, role: r.role, title: r.offer.title, instructions: r.offer.instructions, message: r.offer.message, cron: r.offer.cadence.cron,
                                        words: r.offer.cadence.words)
        }
    }

    /// Accepted once, however many times it is pressed: one routine, with its
    /// clock. When it cannot be made the offer is open again.
    public func accept(_ task: OfferedTask, zone: String, asker: RoutineAsker) throws -> Engine.Routine {
        guard asker.isPerson else { throw Problem("only the person accepts an offer") }
        guard let seen = try store.read({ try row($0, task.id) }) else { throw Problem("nothing was offered for \(task.id)") }
        if seen.state == .accepted, let id = seen.routine, let had = try routine(id) { return had }
        guard task.end == .done else { throw Problem(task.end == .cancelled ? "a cancelled task is not repeated" : "it is not done yet") }
        if let why = refusal(task) { throw Problem(why) }
        // One that was taken and left half way is finished by the next, once it is old.
        let stale = seen.state == .taken && (seen.takenAt ?? now()) < now().addingTimeInterval(-60)
        guard try store.write({ tx in seen.state == .open ? try put(tx, task.id, from: .open, to: .taken) : stale ? try put(tx, task.id, from: .taken, to: .taken) : false }) else {
            throw Problem(seen.state == .taken ? "it is being accepted" : "it was \(seen.state.rawValue)")
        }
        do {
            try assignable(seen.project, seen.role)
            let made = try seen.routine.flatMap { try routine($0) } ?? create(project: seen.project, title: seen.offer.title, text: seen.offer.instructions, role: seen.role, catchUp: .skip,
                                                                              inputs: RoutineInputs(), by: asker.name)
            try store.write { _ = try put($0, task.id, from: .taken, to: .taken, routine: made.id) }
            if try triggers(made.id).isEmpty { _ = try schedule(made.id, cron: seen.offer.cadence.cron, zone: zone, label: seen.offer.cadence.words) }
            guard try store.write({ try put($0, task.id, from: .taken, to: .accepted, routine: made.id) }) else { throw Problem("it changed meanwhile") }
            return made
        } catch {
            try store.write { tx in
                if let half = try row(tx, task.id)?.routine, try Self.triggers(tx, half).isEmpty { _ = try tx.move(Engine.Routine.self, half, seen: .active, event: .archive, by: "offer") }
                _ = try tx.query("UPDATE routineOffers SET state = 'open', routine = NULL, takenAt = NULL WHERE item = ? AND state = 'taken'", [.text(task.id)])
            }
            throw error
        }
    }

    /// Quiet, and final.
    public func decline(_ task: String, asker: RoutineAsker) throws {
        guard asker.isPerson else { throw Problem("only the person declines an offer") }
        guard try store.write({ try put($0, task, from: .open, to: .declined) }) else { throw Problem("there is no open offer for \(task)") }
    }

    /// The tasks with an offer nobody answered yet.
    public func openOffers() throws -> [String] {
        try store.read { try $0.query("SELECT item FROM routineOffers WHERE state = 'open' ORDER BY createdAt, item") }.compactMap { $0["item"]?.text }
    }

    /// The task was cancelled: there is nothing to repeat.
    @discardableResult
    public func withdraw(_ task: String) throws -> Bool { try store.write { try put($0, task, from: .open, to: .withdrawn) } }

    /// A task of a role's, as the executor has it.
    public func task(_ id: String) -> OfferedTask? {
        guard let record = TaskLedger(paths: paths).snapshot().tasks[id], let team = record.team else { return nil }
        let made = (try? store.read { tx in
            try !tx.query("SELECT 1 FROM routineRuns WHERE item = ? OR item IN (SELECT w.id FROM wakes w JOIN runs r ON r.id = w.run WHERE r.execution = ?)", [.text(id), .text(id)]).isEmpty
        }) ?? false
        let end: OfferedTask.End = record.status == .done ? .done : record.status == .failed || record.status == .unknown ? .cancelled : .open
        return OfferedTask(id: id, project: team.project, role: team.role, end: end, fromRoutine: made)
    }
}
