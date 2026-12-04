import Foundation
import LampBoardCore

/// One look at a role's wakes: what stands is written, each gate is asked, and
/// those that may go are given to a run that is queued in the same transaction.
extension WakeDesk {

    struct Pass: Equatable {
        /// `run item_blocked`, `hold gathering until …`, as `lampd team wake` says it.
        var line: String
        /// The run they are on, when it waits for its dispatch.
        var run: String?
        var made = false
    }

    /// What the caller knows of the role.
    struct Role {
        var scope: Scope
        var entries: [RegistroDigest.Entry] = []
        var facts = WakeAdmission.Facts()
        var newInput = false
        /// Its next execution, made when a run of its own is due.
        var record: (StoreTransaction) throws -> TaskRecord
        /// A task takes its wakes up at once.
        var gathers = true
        /// Only these of its wakes are looked at: what comes of the person's yes, for a role lampd
        /// does not run by itself (J4). The others stay as they are.
        var only: ((Engine.Wake) -> Bool)?
    }

    /// The wakes of a role that a pass looks at.
    private static func mine(_ tx: StoreTransaction, _ role: Role, _ states: [WakeState] = waiting) throws -> [Engine.Wake] {
        try wakes(tx, role.scope, states).filter { role.only?($0) ?? true }
    }

    /// - Parameter asked: wakes asked for now, written first.
    func pass(_ role: Role, asked: [Engine.Wake] = [], now: Date) throws -> Pass {
        try TaskLedger(paths: paths).transact(now: now) { tx in
            for wake in asked { try Self.request(tx, wake) }
            WorkFault.reach(.receipt)
            return try Self.pass(tx, role)
        }
    }

    static func pass(_ tx: StoreTransaction, _ role: Role) throws -> Pass {
        try release(tx, role.scope)
        if !role.entries.isEmpty { try derive(tx, role.scope, role.entries, since: try lastRead(tx, role.scope)) }
        try letGo(tx, role)
        var role = role
        role.facts.noWork = try !hasNews(tx, role)
        try gate(tx, role)
        let runs = try tx.openRuns(of: role.scope)
        try join(tx, role, runs)
        // One run of a role at a time: what is left waits for the one there is.
        let open = try tx.openRuns(of: role.scope)
        if let first = open.first {
            let waits = Pass(line: first.state.isLive ? "hold running" : "run already queued (\(first.id))", run: first.state == .queued ? first.id : nil)
            // Unless all there is starts by itself and waits for its spacing: it holds no slot against
            // other work, which is a run of its own (E-W25; theirs: the brake defers only that issue's wake).
            guard role.scope.task == nil, try open.allSatisfy({ try $0.state == .queued && TaskExecutor.spaced(tx, $0, alone: true) != nil }) else { return waits }
            let about = Set(try open.compactMap { try tx.get(Engine.Execution.self, $0.execution)?.item })
            let other = try start(tx, role, besides: about)
            return other.made ? other : waits
        }
        return try start(tx, role)
    }

    /// The person's answer, or what came of a request: about no piece of work, never behind one.
    static func isAnswer(_ wake: Engine.Wake) -> Bool { [.personAnswered, .interactionResolved, .decisionResolved].contains(reason(wake)) }

    /// When the last run that read the wakes and ended well started.
    static func lastRead(_ tx: StoreTransaction, _ scope: Scope) throws -> Date? {
        let started = try tx.query("SELECT max(startedAt) AS at FROM runs WHERE project = ? AND role = ? AND state = 'succeeded'",
                                   [.text(scope.project), .text(scope.role)]).first?["at"]?.text.flatMap(EngineRowCodec.date)
        let floor = tx.at.addingTimeInterval(-RegistroState.answerWindow)
        return max(started ?? floor, floor)
    }

    /// Something of class that no run has read: without it, a look at the clock is no wake.
    private static func hasNews(_ tx: StoreTransaction, _ role: Role) throws -> Bool {
        // A role with standing checks has them to do at each wake of its clock (R18).
        var standing: Bool?
        return try mine(tx, role, waiting + [.queued, .claimed]).contains { wake in
            guard hold(wake)?.waitsForAnother != true else { return false }
            if reason(wake) == .timer {
                if standing == nil { standing = try !RoutineDesk.standing(tx, project: role.scope.project, role: role.scope.role).isEmpty }
                if standing == true { return true }
            }
            // A look at one's own piece of work has something to look at; the role's own clock is
            // the person's ask to look, whatever there is (theirs: a timer heartbeat runs unless the
            // policy skips it when there is no work, written when it rang).
            return try ![.digest, .timer, .roleAsked].contains(reason(wake)) || taskKey(tx, wake) != nil || isClock(wake)
        }
    }

    /// A ring of a role's own clock (E-W21), and not a timer somebody else keeps.
    static func isClock(_ wake: Engine.Wake) -> Bool {
        reason(wake) == .timer && wake.actorKind == RewakeThrottle.Actor.lampd.rawValue && wake.actor == WakeRound.clock
    }

    /// A wake whose cause is settled asks for nothing any more.
    private static func letGo(_ tx: StoreTransaction, _ role: Role) throws {
        guard role.scope.task == nil, role.only == nil else { return }
        let standing = Set(role.entries.map(\.key))
        for wake in try wakes(tx, role.scope, waiting) where reason(wake).isDerived {
            guard let key = wake.idempotencyKey, !standing.contains(key) else { continue }
            try cancel(tx, wake, "its cause is gone")
        }
    }

    /// The gates, for each wake that waits (E-W4).
    private static func gate(_ tx: StoreTransaction, _ role: Role) throws {
        for wake in try mine(tx, role) {
            var facts = role.facts
            if try taskKey(tx, wake) != nil { facts.noWork = false }
            if wake.state != .returned, let wait = try CheckoutDesk.waits(tx, wake) {
                if hold(wake)?.waitsForAnother != true { try hold(tx, wake, wait) }
                continue
            }
            if [.dependency, .itemHeld].contains(hold(wake)) { try hold(tx, wake, .gathering) }
            switch WakeAdmission.decide(reason: reason(wake), hasItem: wake.item != nil, facts) {
            case .keep, .admit: break
            case .skip(let why): if wake.state == .returned { try hold(tx, wake, .retryOff) } else { try skip(tx, wake, why) }
            case .hold(let why, let until): if hold(wake)?.waitsForAnother != true { try hold(tx, wake, why, until: until) }
            }
        }
    }

    /// Those that a run already there takes (E-W6, E-W7, E-W13).
    private static func join(_ tx: StoreTransaction, _ role: Role, _ runs: [Engine.Run]) throws {
        guard !runs.isEmpty, role.facts.held == nil else { return }
        // The person's word of now lifts their Stop; nothing else does.
        let lifted = try runs.contains { run in try Self.wakes(tx, of: run.id, [.queued]).contains { isPersons($0) } }
        let targets = runs.map { WakeJoin.Target(id: $0.id, state: $0.state) }
        let about = try runs.map { try tx.get(Engine.Execution.self, $0.execution)?.item }
        for wake in try mine(tx, role) {
            if hold(wake) == .stoppedByPerson, !lifted { continue }
            // A run is about one piece of work, or about none: another's waits for its own.
            let key = try taskKey(tx, wake)
            guard about.allSatisfy({ $0 == key }) || (key == nil && isAnswer(wake)) else {
                if hold(wake)?.waitsForAnother != true, ![.dependency, .itemHeld].contains(hold(wake)) { try hold(tx, wake, .behind) }
                continue
            }
            let manual = reason(wake).isPerson && words(wake) != nil
            switch WakeJoin.target(targets, reason: reason(wake), manual: manual, comment: words(wake) != nil,
                                   interactionAnswered: reason(wake) == .personAnswered) {
            case .join(let run):
                try attach(tx, wake, to: run)
                // The person does not wait for a retry's time.
                if reason(wake).isPerson, try tx.get(Engine.Run.self, run)?.state == .scheduled {
                    _ = try tx.move(Engine.Run.self, run, seen: .scheduled, event: .due, by: "person") { $0.queuedAt = tx.at }
                }
            case .behind: if hold(wake)?.waitsForAnother != true { try hold(tx, wake, manual ? .behind : .running) }
            case .coalesce(let run): try coalesce(tx, wake, into: run)
            case .alone: break
            }
        }
    }

    /// With no run there: whether one is due, and the wakes it takes.
    private static func start(_ tx: StoreTransaction, _ role: Role, besides: Set<String> = []) throws -> Pass {
        let all = try mine(tx, role).filter { wake in try besides.isEmpty || taskKey(tx, wake).map { !besides.contains($0) } == true }
        let lifted = all.contains { isPersons($0) && hold($0) != .stoppedByPerson }
        let open = all.filter { (lifted || hold($0) != .stoppedByPerson) && ![.dependency, .itemHeld].contains(hold($0)) }
        guard !open.isEmpty else { return Pass(line: "skip no_work") }
        if let held = role.facts.held { return Pass(line: "hold \(held.rawValue)") }
        let verdict = WakeBrake.decide(open.map(pending), try situation(tx, role))
        guard case .run(let reason, let chosen) = verdict else {
            if case .hold(let why, let until) = verdict {
                for wake in open where hold(wake)?.waitsForAnother != true { try hold(tx, wake, why, until: until) }
            }
            return Pass(line: verdict.line)
        }
        if try lostStarts(tx, role.scope) >= startsLostMax {
            for wake in open { try hold(tx, wake, .startLost, until: tx.at.addingTimeInterval(3600)) }
            return Pass(line: "hold start_lost")
        }
        // The person's own words have a run each: the first of them, and nobody else's of the kind.
        // So has each run of a routine, as each is a piece of work of its own (R05).
        let ordered = open.filter { chosen.contains($0.id) }
        let own = { (wake: Engine.Wake) in words(wake) != nil && hold(wake) != .interrupted }
        // A routine's run the person asked for now is the person's (theirs: requestedByUser goes first).
        let asked = { (wake: Engine.Wake) in Self.reason(wake).isPerson || wake.actorKind == RewakeThrottle.Actor.person.rawValue }
        let persons = try inOrder(tx, ordered.filter { (Self.reason($0).isPerson || Self.reason($0) == .routine && asked($0)) && own($0) })
        let routines = ordered.filter { Self.reason($0) == .routine && !asked($0) && own($0) }
        let manual = persons + routines
        // The person's words go first; else what has waited longest, a routine's run or other work:
        // a clock that rings again never starves work given before it (E-W25; theirs: oldest first).
        // An answer about no piece of work rides with whichever run there is: it leads only when nothing else can.
        let rest = ordered.filter { wake in !manual.contains { $0.id == wake.id } }
        let work = try rest.first { try taskKey(tx, $0) != nil } ?? rest.first { !isAnswer($0) } ?? (routines.isEmpty ? rest.first : nil)
        let lead = persons.first ?? [routines.first, work].compactMap { $0 }.min { $0.requestedAt < $1.requestedAt }
        let mine = ordered.filter { wake in !manual.contains { $0.id == wake.id } || wake.id == lead?.id }
        // And of one piece of work: the first of them says which (E-S1).
        let item = try lead.flatMap { try taskKey(tx, $0) }
        // An answer is about no piece of work: it goes with whichever run there is (G8, E-W14).
        let taken = try mine.filter { wake in try taskKey(tx, wake).map { $0 == item } ?? (item == nil || isAnswer(wake)) }
        var record = try role.record(tx)
        record.item = item
        try tx.put(record)
        let run = try TaskExecutor.queue(tx, record, by: "admission")
        for wake in taken { try attach(tx, wake, to: run.id) }
        for wake in ordered where !taken.contains(where: { $0.id == wake.id }) { try hold(tx, wake, .behind) }
        WorkFault.reach(.admitted)
        return Pass(line: "run \(reason.rawValue)" + (taken.count > 1 ? " (\(taken.count) wakes in one)" : ""), run: run.id, made: true)
    }

    private static func situation(_ tx: StoreTransaction, _ role: Role) throws -> WakeBrake.Situation {
        guard role.gathers else { return .init(now: tx.at, gathers: false) }
        let runs = try tx.all(Engine.Run.self, where: "project = ? AND role = ?", [.text(role.scope.project), .text(role.scope.role)], order: "createdAt DESC, n DESC")
            .prefix(40)
        let ended = runs.filter { $0.state.isEnded && $0.endedAt != nil && $0.startedAt != nil }.sorted { $0.endedAt! > $1.endedAt! }.prefix(RewakeThrottle.sample)
        let samples = try ended.map { run in
            RewakeThrottle.Sample(id: run.id, succeeded: run.state == .succeeded, finishedAt: run.endedAt, progress: try tx.moved(run))
        }
        return .init(now: tx.at, lastStart: runs.compactMap { $0.launchedAt ?? $0.startedAt }.max(), runs: samples, newInput: role.newInput)
    }

    /// Starts of the last hour that never came to a run.
    static let startsLostMax = 6
    private static func lostStarts(_ tx: StoreTransaction, _ scope: Scope) throws -> Int {
        try tx.openOrEnded(scope, since: tx.at.addingTimeInterval(-3600)).filter { $0.state == .failed && $0.startedAt == nil }.count
    }
}

extension WakeAdmission.Facts {
    /// What holds every wake of the role.
    var held: WakeAdmission.Hold? {
        if budget != nil { return .budget }
        if paused != nil { return .paused }
        return stopped ? .stopped : dailyCapUntil != nil ? .dailyCap : limitUntil != nil ? .quota : nil
    }
}

extension StoreTransaction {

    func openRuns(of scope: WakeDesk.Scope) throws -> [Engine.Run] {
        if let task = scope.task { return try openRuns(of: task) }
        return try openRuns(project: scope.project, role: scope.role)
    }

    func openOrEnded(_ scope: WakeDesk.Scope, since: Date) throws -> [Engine.Run] {
        let when: SQLValue = .text(EngineRowCodec.stamp(since))
        if let task = scope.task { return try all(Engine.Run.self, where: "execution = ? AND createdAt > ?", [.text(task), when]) }
        return try all(Engine.Run.self, where: "project = ? AND role = ? AND createdAt > ?", [.text(scope.project), .text(scope.role), when])
    }

    static var progressKind: String { "work.progress" }

    /// The run left something anybody can see.
    func moved(_ run: Engine.Run) throws -> Bool {
        if !run.items.isEmpty { return true }
        return try !query("SELECT 1 FROM runEvents WHERE run = ? AND kind = ?", [.text(run.id), .text(Self.progressKind)]).isEmpty
    }
}
