import Foundation
import LampBoardCore

/// The wakes as they are shown, and the ones of before the store.
extension WakeDesk {

    /// Each role's wakes as the brake's ledgers were: what waits, the run going, the
    /// last runs, the holds and skips.
    public func ledgers() -> [String: WakeBrake.Ledger] {
        guard Store.exists(paths), let store = try? Store.open(paths) else { return before() }
        return (try? store.read { tx in
            var out: [String: WakeBrake.Ledger] = [:]
            for wake in try tx.all(Engine.Wake.self, order: "requestedAt, rowid") where !wake.role.hasPrefix(Scope.taskPrefix) {
                let key = "\(wake.project)/\(wake.role)"
                var ledger = out[key] ?? .init()
                if [.requested, .held, .returned, .queued].contains(wake.state) { ledger.pending.append(.init(Self.trigger(wake), at: wake.requestedAt)) }
                if wake.state == .held, let why = wake.holdReason { Self.say(&ledger, "hold \(why)", at: wake.updatedAt) }
                if wake.state == .skipped, let why = wake.error { Self.say(&ledger, "skip \(why)", at: wake.updatedAt) }
                out[key] = ledger
            }
            for run in try tx.all(Engine.Run.self, where: "role IS NOT NULL", order: "createdAt DESC, n DESC") {
                guard let project = run.project, let role = run.role else { continue }
                let key = "\(project)/\(role)"
                var ledger = out[key] ?? .init()
                let started = run.startedAt ?? run.launchedAt ?? run.createdAt
                if run.state.isLive { ledger.running = ledger.running ?? .init(startedAt: started, fingerprint: "") }
                if run.state.isEnded, run.startedAt != nil, ledger.runs.count < WakeBrake.runSample {
                    ledger.runs.append(.init(startedAt: started, finishedAt: run.endedAt, succeeded: run.state == .succeeded, progress: try tx.moved(run), fingerprint: ""))
                }
                out[key] = ledger
            }
            return out.mapValues { ledger in
                var ledger = ledger
                ledger.skips = Array(ledger.skips.sorted { $0.at > $1.at }.prefix(WakeBrake.skipsKept))
                return ledger
            }
        }) ?? before()
    }

    private static func trigger(_ wake: Engine.Wake) -> WakeBrake.Trigger {
        switch reason(wake) {
        case .personMessage: return .message
        case .itemBlocked: return .blocked
        case .timer: return .timer
        default: return .digest
        }
    }

    /// Wakes held or skipped together are one line.
    private static func say(_ ledger: inout WakeBrake.Ledger, _ reason: String, at: Date) {
        if let i = ledger.skips.firstIndex(where: { $0.reason == reason && abs($0.at.timeIntervalSince(at)) < 1 }) { ledger.skips[i].wakes += 1 }
        else { ledger.skips.append(.init(at: at, reason: reason, wakes: 1)) }
    }

    /// The roles of a project with a wake that will start them with nobody acting.
    func expecting(project: String) -> Set<String> {
        guard Store.exists(paths), let store = try? Store.open(paths) else { return [] }
        let rows = (try? store.read { tx in
            try tx.all(Engine.Wake.self, where: "project = ? AND state IN ('requested', 'held', 'queued', 'returned')", [.text(project)])
        }) ?? []
        return Set(rows.filter { $0.state != .returned && Self.hold($0)?.waitsForAnother != true }.map(\.role))
    }

    // MARK: before the store

    static var beforeFile: String { "team-wakes.json" }
    private static var takenSetting: String { "taken:" + beforeFile }

    /// `team-wakes.json` as an older `lampd` left it: never written any more.
    func before() -> [String: WakeBrake.Ledger] {
        guard let data = FileManager.default.contents(atPath: paths.stateDirectory + "/" + Self.beforeFile) else { return [:] }
        return (try? JSONDecoder().decode([String: WakeBrake.Ledger].self, from: data)) ?? [:]
    }

    /// The wakes that waited there, taken over once: each with a key of its own, and
    /// the moment up to which they were taken in the same transaction. The file stays
    /// as it is. A `lampd` of before, put back, finds it as it left it and adds to it;
    /// what it added after that moment is taken when this one is back (docs/11).
    /// - Returns: how many were taken.
    @discardableResult
    public func takeOver(now: Date) throws -> Int {
        let old = before()
        guard !old.isEmpty else { return 0 }
        // Asked first without a lock: it is so at almost every round.
        if Store.exists(paths), let upTo = try Store.open(paths).read({ try $0.setting(Self.takenSetting) }).flatMap(EngineRowCodec.date),
           !old.values.contains(where: { $0.pending.contains { $0.at > upTo } }) { return 0 }
        return try TaskLedger(paths: paths).transact(now: now) { tx in
            let upTo = try tx.setting(Self.takenSetting).flatMap(EngineRowCodec.date)
            var taken = 0
            for (key, ledger) in old.sorted(by: { $0.key < $1.key }) {
                guard let slash = key.lastIndex(of: "/") else { continue }
                let scope = Scope(project: String(key[..<slash]), role: String(key[key.index(after: slash)...]))
                for wake in ledger.pending where upTo.map({ wake.at > $0 }) ?? true {
                    let one = Self.make(scope, WakeReason(trigger: wake.trigger), source: wake.trigger == .timer ? .timer : .onDemand,
                                        by: wake.trigger == .message ? .person : .adapter, Self.beforeFile,
                                        key: WakeKey.before(key, wake.trigger.rawValue, at: wake.at), at: wake.at)
                    if try Self.request(tx, one).made { taken += 1 }
                }
            }
            try tx.set(Self.takenSetting, to: EngineRowCodec.stamp(now), by: "wakes")
            return taken
        }
    }
}
