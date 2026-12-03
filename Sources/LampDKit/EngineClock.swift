import Foundation
import LampBoardCore

/// When the engine next has something to do (E-W25): the earliest of what waits for
/// a moment, read again from the store, so that a restart loses none of it; and
/// whether anybody wrote since. The round stays as the backstop.
public struct EngineClock {

    /// Two looks are never closer than this, however much is written.
    public static let apart: TimeInterval = 5

    public let paths: LampDPaths
    var signature = ""
    var lookedAt = Date.distantPast

    public init(paths: LampDPaths) { self.paths = paths }

    /// The next moment after one already looked at; nil for nothing. What has no
    /// moment is found by the write that made it.
    public func next(after: Date) -> Date? {
        guard Store.exists(paths), let store = try? Store.open(paths) else { return nil }
        let engine = (try? store.read { tx in try Self.next(tx, after: after, paths: paths) }) ?? nil
        return [engine, Self.routineDue(paths, after: after)].compactMap { $0 }.min()
    }

    /// A routine's next moment, when the person turned the routines on (R03): the
    /// round is the backstop, this is its exact time.
    static func routineDue(_ paths: LampDPaths, after: Date) -> Date? {
        guard let desk = try? RoutineDesk(paths: paths), (try? desk.switchState().isOn) == true else { return nil }
        return (try? desk.nextDue()).flatMap { $0 }.flatMap { $0 > after ? $0 : nil }
    }

    static func next(_ tx: StoreTransaction, after: Date, built: Set<RetrySwitch.Brake> = RetrySwitch.built, paths: LampDPaths? = nil) throws -> Date? {
        var out: [Date] = []
        func earliest(_ sql: String) throws {
            if let at = try tx.query(sql, [.text(EngineRowCodec.stamp(after))]).first?["at"]?.text.flatMap(EngineRowCodec.date) { out.append(at) }
        }
        try earliest("SELECT min(holdUntil) AS at FROM wakes WHERE state = 'held' AND holdUntil > ?")
        // Retries off, a scheduled run is nobody's deadline.
        if RetrySwitch.isOn(word: try tx.setting(RetrySwitch.name), built: built) { try earliest("SELECT min(notBefore) AS at FROM runs WHERE state = 'scheduled' AND notBefore > ?") }
        out += try TaskExecutor.recoveryMoments(tx, after: after, built: built)
        if let at = try RetryDesk.next(tx, after: after) { out.append(at) }
        if let at = try WakeDesk.nextTimer(tx, after: after, paths: paths) { out.append(at) }
        return out.min()
    }

    /// Whether to look now: something is due, or somebody wrote.
    public mutating func isDue(now: Date) -> Bool {
        guard now.timeIntervalSince(lookedAt) >= Self.apart else { return false }
        let seen = Self.signature(paths)
        let due = seen != signature || next(after: lookedAt).map { $0 <= now } == true
        if due {
            signature = seen
            lookedAt = now
        }
        return due
    }

    /// What a write leaves: the sizes and the moments of what is written to.
    static func signature(_ paths: LampDPaths) -> String {
        [RegistroStore(paths: paths).path, Store.file(paths), Store.file(paths) + "-wal", paths.stopFile, paths.stateDirectory + "/stop-projects"].map { path in
            let a = try? FileManager.default.attributesOfItem(atPath: path)
            return "\((a?[.size] as? NSNumber)?.intValue ?? -1):\((a?[.modificationDate] as? Date)?.timeIntervalSince1970 ?? 0)"
        }.joined(separator: "|")
    }

    /// What the engine does at a moment that is due: the Registro's round when it is on, and a
    /// project's first chat whatever the switches say (J2). A fresh lampd has no config.json, so
    /// its Registro is off; the person's first chat goes on all the same, and nothing else does.
    public static func due(_ paths: LampDPaths, now: Date, executor: TaskExecutor? = nil) {
        let config = LampDConfig.load(paths.configFile).config
        guard config.registro else {
            if let executor = executor ?? TaskExecutor.live(paths: paths, config: config, environment: ProcessInfo.processInfo.environment) {
                InterviewRound.run(paths, executor: executor, now: now)
            }
            return
        }
        tick(paths, now: now, waker: executor.map { TeamWaker(paths: paths, executor: $0) })
    }

    /// The engine's part of a round, between two rounds. Nothing with the executor off.
    public static func tick(_ paths: LampDPaths, now: Date, waker: TeamWaker? = nil) {
        let config = LampDConfig.load(paths.configFile).config
        // A project's first conversation goes on the person's word, the executor on or off (J2).
        if let executor = waker?.executor ?? TaskExecutor.live(paths: paths, config: config, environment: ProcessInfo.processInfo.environment) {
            InterviewRound.run(paths, executor: executor, now: now)
        }
        guard config.executor, let waker = waker ?? TeamWaker.live(paths: paths, config: config) else { return }
        let switches = RegistroSwitches(paths: paths)
        // A routine due now is received, and its wake given to a run in the same look.
        _ = try? RoutineRound.live(paths: paths, config: config, now: { now }).run(now: { now })
        waker.start(now: now, enabled: config.teams, teams: TeamsConfig.load(paths.teamsFile), stopped: switches.stopped,
                    projectStopped: { switches.projectStopped($0) })
    }
}

extension LampDService {
    /// Waits for the next round, looking at the engine when it has something due.
    func engineWait(_ clock: inout EngineClock) {
        var waited: TimeInterval = 0
        while waited < RegistroRound.every && !state.synchronized({ stopping }) {
            Thread.sleep(forTimeInterval: 1)
            waited += 1
            if clock.isDue(now: Date()) { EngineClock.due(paths, now: Date()) }
        }
    }
}
