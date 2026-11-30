import Foundation
import LampBoardCore

/// The monitors, a row each, one for an item (E-M4). A sweep takes up what is due
/// and asks its caller; nothing here starts an agent, and no timer calls it yet.
public struct MonitorDesk {
    public let paths: LampDPaths
    public init(paths: LampDPaths) { self.paths = paths }

    public enum Looked: Equatable, Sendable {
        /// Whoever was to look was told.
        case told
        /// It could not be now: why, and what holds it when something does.
        case later(String, MonitorHold?)
        /// It never can: its item is over, its role is gone.
        case never(String)
    }

    public struct Pass: Equatable, Sendable {
        public var told: [String] = []
        public var over: [String] = []
        public var later: [String] = []
        public var dropped: [String] = []
    }

    /// Set, or put in the place of the one it had: the new check is another.
    public func set(_ monitor: ItemMonitor, now: Date) throws -> String? {
        if let problem = monitor.problem(now: now) { return problem }
        try Store.open(paths).write { tx in try Self.put(tx, monitor) }
        return nil
    }

    @discardableResult
    public func clear(_ item: String) throws -> Bool {
        try Store.open(paths).write { tx in
            let had = try Self.read(tx, item) != nil
            try tx.query("DELETE FROM itemMonitors WHERE item = ?", [.text(item)])
            return had
        }
    }

    public func of(_ item: String) -> ItemMonitor? {
        guard Store.exists(paths), let store = try? Store.open(paths) else { return nil }
        return (try? store.read { try Self.read($0, item) }) ?? nil
    }

    public func all() -> [ItemMonitor] {
        guard Store.exists(paths), let store = try? Store.open(paths) else { return [] }
        return (try? store.read { tx in try tx.query("SELECT monitorJson FROM itemMonitors ORDER BY nextAt, item").compactMap { Self.decode($0["monitorJson"]?.text) } }) ?? []
    }

    /// The next moment anything is due, or nil; parked ones have none of their own.
    public func nextAt(hold: (ItemMonitor) -> MonitorHold?) -> Date? {
        all().compactMap { monitor in
            if let parked = monitor.deferral, parked.retryAt == nil, let held = hold(monitor), held.id == parked.hold { return monitor.atTheEnd == .wakeOwner ? nil : monitor.timeoutAt }
            return [monitor.nextAt, monitor.deferral?.retryAt, monitor.claimedAt?.addingTimeInterval(ItemMonitor.claimFor)].compactMap { $0 }.max()
        }.min()
    }

    /// What is due is taken up by one sweep alone; those put off are passed over, so
    /// that fifty of them hide no other. A change made while it was looked at stays.
    /// - Parameter look: told of a check, or that its checks are over.
    public func sweep(now: Date, limit: Int = 20, hold: (ItemMonitor) -> MonitorHold? = { _ in nil }, look: (ItemMonitor, ItemMonitor.Due) -> Looked) throws -> Pass {
        guard Store.exists(paths) else { return Pass() }
        let store = try Store.open(paths)
        var pass = Pass()
        for known in all() {
            if pass.told.count + pass.over.count + pass.later.count + pass.dropped.count >= limit { break }
            guard known.due(now: now, hold: hold(known)) != .no else { continue }
            let claimed = try store.write { tx -> (ItemMonitor, ItemMonitor.Due)? in
                guard var monitor = try Self.read(tx, known.item) else { return nil }
                let due = monitor.due(now: now, hold: hold(monitor))
                guard due != .no else { return nil }
                monitor.claimedAt = now
                try Self.put(tx, monitor)
                // As it was kept: a second is the finest it is kept at.
                return try Self.read(tx, known.item).map { ($0, due) }
            }
            guard let (monitor, due) = claimed else { continue }
            let looked = look(monitor, due)
            try store.write { tx in
                // Replaced while it was looked at: the new one is not touched.
                guard let current = try Self.read(tx, monitor.item), current == monitor else { return }
                switch looked {
                case .told:
                    try tx.query("DELETE FROM itemMonitors WHERE item = ?", [.text(monitor.item)])
                case .later(let reason, let held):
                    try Self.put(tx, monitor.deferred(reason: reason, now: now, hold: held))
                case .never:
                    try tx.query("DELETE FROM itemMonitors WHERE item = ?", [.text(monitor.item)])
                }
            }
            switch (looked, due) {
            case (.told, .over): pass.over.append(monitor.item)
            case (.told, _): pass.told.append(monitor.item)
            case (.later, _): pass.later.append(monitor.item)
            case (.never, _): pass.dropped.append(monitor.item)
            }
        }
        return pass
    }

    private static func decode(_ text: String?) -> ItemMonitor? { text.flatMap { try? TaskLedger.decoder.decode(ItemMonitor.self, from: Data($0.utf8)) } }

    private static func read(_ tx: StoreTransaction, _ item: String) throws -> ItemMonitor? {
        decode(try tx.query("SELECT monitorJson FROM itemMonitors WHERE item = ?", [.text(item)]).first?["monitorJson"]?.text)
    }

    private static func put(_ tx: StoreTransaction, _ monitor: ItemMonitor) throws {
        let json = String(decoding: try TaskLedger.encoder.encode(monitor), as: UTF8.self)
        try tx.query("INSERT INTO itemMonitors (item, nextAt, monitorJson) VALUES (?, ?, ?) ON CONFLICT(item) DO UPDATE SET nextAt = excluded.nextAt, monitorJson = excluded.monitorJson",
                     [.text(monitor.item), .text(EngineRowCodec.stamp(monitor.nextAt)), .text(json)])
    }
}
