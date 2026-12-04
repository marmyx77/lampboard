import Foundation
import LampBoardCore

/// The wakes of this machine (E-W1): each a receipt written before anything runs,
/// what it waits for, the run that has it, and what became of it. A cause is one
/// wake however many times it is seen; a wake is delivered only by a run that read
/// it and ended well.
public struct WakeDesk {

    public let paths: LampDPaths
    public init(paths: LampDPaths) { self.paths = paths }

    /// Whose wakes: a role of a project, or a task of no team.
    public struct Scope: Hashable, Sendable {
        public var project: String
        public var role: String
        public init(project: String, role: String) {
            self.project = project
            self.role = role
        }
        static let taskPrefix = "task:"
        static func task(_ record: TaskRecord) -> Scope { Scope(project: TaskExecutor.project(record), role: taskPrefix + record.id) }
        static func of(_ record: TaskRecord) -> Scope { record.team.map { Scope(project: $0.project, role: $0.role) } ?? task(record) }
        /// The task it is, when it is one.
        var task: String? { role.hasPrefix(Self.taskPrefix) ? String(role.dropFirst(Self.taskPrefix.count)) : nil }
    }

    /// Waiting for a run, in whatever way.
    static let waiting: [WakeState] = [.requested, .held, .returned]

    // MARK: a cause

    /// A wake asked for, written before anything else is done with it. The same key
    /// again is the wake there is, unless that one was skipped or its cause had gone.
    /// - Returns: the wake, and whether this call made it.
    @discardableResult
    static func request(_ tx: StoreTransaction, _ wake: Engine.Wake) throws -> (wake: Engine.Wake, made: Bool) {
        // One team's work reaches another's by no road (D332).
        if wake.actorKind == RewakeThrottle.Actor.role.rawValue, let from = wake.actor.firstIndex(of: "/").map({ String(wake.actor[..<$0]) }), from != wake.project {
            var refused = wake
            refused.state = .skipped
            refused.error = WakeAdmission.Skip.anotherTeam.rawValue
            refused.endedAt = tx.at
            refused.idempotencyKey = nil
            try tx.insert(refused)
            return (refused, false)
        }
        if let key = wake.idempotencyKey,
           let known = try tx.all(Engine.Wake.self, where: "idempotencyKey = ? AND state NOT IN ('skipped', 'cancelled')", [.text(key)]).first {
            return (known, false)
        }
        try tx.insert(wake)
        return (wake, true)
    }

    static func make(_ scope: Scope, _ reason: WakeReason, source: Engine.WakeSource, item: String? = nil, payload: Engine.JSON? = nil,
                     by actor: RewakeThrottle.Actor, _ name: String, key: String? = nil, at: Date) -> Engine.Wake {
        Engine.Wake(id: "w-" + UUID().uuidString.lowercased(), project: scope.project, role: scope.role, source: source, reason: reason.rawValue,
                    item: item, payload: payload, actorKind: actor.rawValue, actor: name, idempotencyKey: key, at: at)
    }

    /// What the Registro says now, each thing of class one wake.
    static func derive(_ tx: StoreTransaction, _ scope: Scope, _ entries: [RegistroDigest.Entry], since: Date?) throws {
        // What stands is always there; what happened is taken from the last run that read it on, in the
        // Registro's second (red 9's rule): an answer in the second that run started is still news.
        for entry in entries where !entry.own && ([.itemBlocked, .problemBroken, .itemPassedOn, .itemGiven].contains(entry.reason) || since.map({ RegistroDigest.after(entry.at, $0) }) ?? true) {
            // A role's own card never wakes that role: no restart by the back door (D329).
            if !entry.persons, entry.author == scope.role { continue }
            // An answer to a request with a form wakes by its continuation, written when it was
            // settled (A-I23): not a second time from the digest.
            if entry.reason == .personAnswered, try tx.get(Engine.Request.self, entry.item) != nil { continue }
            let wake = make(scope, entry.reason, source: .automation, item: entry.item, by: .lampd, entry.lampds ? cardActor : roleCardActor, key: entry.key, at: tx.at)
            // A card lampd wrote, or one about an item whose newest run of this role failed, is kept
            // while nothing starts by itself, and let go when it may (D242, D329). The person's act goes.
            let kept = try entry.automatic || (!entry.persons && failedLast(tx, scope, item: entry.item))
            if kept { _ = try WakeRound.ask(tx, wake, automatic: false) } else { try request(tx, wake) }
        }
    }

    /// Who asks for a wake that one of lampd's own cards caused.
    static let cardActor = "lampd-card"
    /// Who asks for a wake that a role's own card caused: counted under the hour's cap (D329).
    static let roleCardActor = "registro"

    /// The newest run of this role about the item failed, or was cut short (D329).
    static func failedLast(_ tx: StoreTransaction, _ scope: Scope, item: String) throws -> Bool {
        let last = try tx.query("""
            SELECT r.state AS state FROM runs r WHERE r.project = ? AND r.role = ?
            AND (EXISTS (SELECT 1 FROM executions x WHERE x.id = r.execution AND x.item = ?)
                 OR EXISTS (SELECT 1 FROM runEvents e, json_each(e.payload, '$.items') j WHERE e.run = r.id AND e.kind = ? AND j.value = ?))
            ORDER BY r.createdAt DESC, r.n DESC LIMIT 1
            """, [.text(scope.project), .text(scope.role), .text(item), .text(TaskExecutor.aboutKind), .text(item)]).first?["state"]?.text
        return [RunState.failed, .timedOut, .interrupted].map(\.rawValue).contains(last ?? "")
    }

    // MARK: reading

    static func wakes(_ tx: StoreTransaction, _ scope: Scope, _ states: [WakeState]) throws -> [Engine.Wake] {
        try tx.all(Engine.Wake.self, where: "project = ? AND role = ? AND state IN (\(states.map { "'\($0.rawValue)'" }.joined(separator: ", ")))",
                   [.text(scope.project), .text(scope.role)], order: "requestedAt, rowid")
    }

    static func wakes(_ tx: StoreTransaction, of run: String, _ states: [WakeState]) throws -> [Engine.Wake] {
        try tx.all(Engine.Wake.self, where: "run = ? AND state IN (\(states.map { "'\($0.rawValue)'" }.joined(separator: ", ")))",
                   [.text(run)], order: "requestedAt, rowid")
    }

    /// The items a run's wakes were about.
    static func items(of run: Engine.Run, _ tx: StoreTransaction) throws -> [String] {
        try tx.all(Engine.Wake.self, where: "run = ?", [.text(run.id)], order: "requestedAt, rowid").compactMap(\.item)
    }

    static func reason(_ wake: Engine.Wake) -> WakeReason { WakeReason(rawValue: wake.reason) ?? .digest }
    static func hold(_ wake: Engine.Wake) -> WakeAdmission.Hold? { wake.holdReason.flatMap(WakeAdmission.Hold.init) }

    /// The words a wake brings, when somebody wrote them.
    static func words(_ wake: Engine.Wake) -> String? {
        guard case .object(let fields)? = wake.payload, case .string(let text)? = fields["text"] else { return nil }
        return text.trimmed.nilIfEmpty ?? (pictures(wake).isEmpty ? nil : "(pictures, no words)")
    }

    /// What a run reads of a wake's words: the words, and where the pictures sent with them are
    /// (row 47: a picture sent in a chat was kept and said delivered, and the role read only the words).
    static func said(_ wake: Engine.Wake) -> String? {
        let pictures = Self.pictures(wake)
        guard !pictures.isEmpty else { return words(wake) }
        return (words(wake).map { $0 + "\n" } ?? "") + "Pictures the person sent with it (open each file to see it): " + pictures.joined(separator: ", ")
    }

    /// The pictures a wake carries, by their paths on this machine.
    static func pictures(_ wake: Engine.Wake) -> [String] {
        guard case .object(let fields)? = wake.payload, case .array(let list)? = fields["pictures"] else { return [] }
        return list.compactMap { if case .string(let path) = $0 { return path } else { return nil } }
    }

    static func pending(_ wake: Engine.Wake) -> WakeBrake.Pending {
        WakeBrake.Pending(id: wake.id, reason: reason(wake), at: wake.requestedAt, comment: words(wake) != nil || (reason(wake) == .assigned && wake.actorKind == RewakeThrottle.Actor.person.rawValue),
                          actor: RewakeThrottle.Actor(rawValue: wake.actorKind) ?? .lampd, held: wake.state == .held ? hold(wake) : nil)
    }

    /// The person's own, asked for by them: not what something calls theirs.
    static func isPersons(_ wake: Engine.Wake) -> Bool { reason(wake).isPerson && wake.actorKind == RewakeThrottle.Actor.person.rawValue }

    // MARK: moving

    /// Held, with its reason; the same reason again only moves the moment.
    static func hold(_ tx: StoreTransaction, _ wake: Engine.Wake, _ reason: WakeAdmission.Hold, until: Date? = nil) throws {
        if wake.state == .held {
            guard wake.holdReason != reason.rawValue || wake.holdUntil != until else { return }
            let untilValue: SQLValue = until.map { .text(EngineRowCodec.stamp($0)) } ?? .null
            _ = try tx.claim(Engine.Wake.self, wake.id, column: "holdReason", seen: wake.holdReason.map { .text($0) } ?? .null,
                             set: ["holdReason": .text(reason.rawValue), "holdUntil": untilValue], by: "wakes")
            return
        }
        _ = try tx.move(Engine.Wake.self, wake.id, seen: wake.state, event: .hold, by: "wakes") {
            $0.holdReason = reason.rawValue
            $0.holdUntil = until
            $0.run = nil
            $0.claimedAt = nil
        }
    }

    static func attach(_ tx: StoreTransaction, _ wake: Engine.Wake, to run: String) throws {
        _ = try tx.move(Engine.Wake.self, wake.id, seen: wake.state, event: .queue, by: "wakes") {
            $0.run = run
            $0.holdReason = nil
            $0.holdUntil = nil
            $0.claimedAt = nil
        }
    }

    static func cancel(_ tx: StoreTransaction, _ wake: Engine.Wake, _ why: String) throws {
        _ = try tx.move(Engine.Wake.self, wake.id, seen: wake.state, event: .cancel, by: "wakes") {
            $0.error = why
            $0.endedAt = tx.at
        }
    }

    static func skip(_ tx: StoreTransaction, _ wake: Engine.Wake, _ why: WakeAdmission.Skip) throws {
        _ = try tx.move(Engine.Wake.self, wake.id, seen: wake.state, event: .skip, by: "wakes") {
            $0.error = why.rawValue
            $0.endedAt = tx.at
        }
    }

    /// It brings nothing a run going has not: that run is its answer, and it says so.
    static func coalesce(_ tx: StoreTransaction, _ wake: Engine.Wake, into run: String) throws {
        guard let first = try wakes(tx, of: run, [.queued, .claimed]).first else { return }
        let moved = try tx.move(Engine.Wake.self, wake.id, seen: wake.state, event: .coalesce, by: "wakes") {
            $0.into = first.id
            $0.run = run
            $0.endedAt = tx.at
        }
        guard moved.won != nil else { return }
        try tx.query("UPDATE wakes SET coalescedCount = coalescedCount + 1, version = version + 1, updatedAt = ? WHERE id = ?",
                     [.text(EngineRowCodec.stamp(tx.at)), .text(first.id)])
    }

    /// The wakes of runs that ended without saying it, or that never started: given
    /// back, or let go of, so that nothing holds a wake that nobody has (E-Q16).
    static func release(_ tx: StoreTransaction, _ scope: Scope) throws {
        for wake in try wakes(tx, scope, [.queued, .claimed]) {
            let run = try wake.run.flatMap { try tx.get(Engine.Run.self, $0) }
            guard run == nil || run?.state.isEnded == true else { continue }
            if wake.state == .claimed {
                guard let back = try tx.move(Engine.Wake.self, wake.id, seen: .claimed, event: .giveBack, by: "wakes").won else { continue }
                try hold(tx, back, after(run))
            } else {
                try hold(tx, wake, after(run))
            }
        }
        for wake in try wakes(tx, scope, [.returned]) {
            try hold(tx, wake, after(try wake.run.flatMap { try tx.get(Engine.Run.self, $0) }))
        }
    }

    /// What a wake waits for after its run: nothing more when the run never reached
    /// it, the person when they stopped it, another cause when it failed.
    static func after(_ run: Engine.Run?) -> WakeAdmission.Hold {
        guard let run else { return .gathering }
        if run.errorCode == TaskExecutor.retriesOffCode { return .retryOff }
        // The cap's, or its role's: it goes on when they do.
        if run.stopBy == BudgetBook.stopBy, run.state == .cancelled { return .budget }
        if run.stopBy == RoleDriverLive.stopBy { return .paused }
        if run.stopSource == RunCancellation.Source.queuedMessage.rawValue { return .interrupted }
        // Nothing read it: it goes again by itself, as what never happened.
        if run.stopRequestedAt != nil { return TaskExecutor.stoppedByPerson(run) ? .stoppedByPerson : .retryOff }
        // Begun and failed, whatever its agent got to (one that could not start among them): what
        // it carried goes again only by a retry, the person's word (E-W19, D410). Given back at once,
        // the person's own assignment went again at every look (13 runs in two minutes).
        if run.startedAt != nil, run.state == .failed || run.state == .timedOut { return .retryOff }
        return run.startedAt == nil || run.workStarted == false ? .gathering : .retryOff
    }
}
