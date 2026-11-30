import Foundation

/// What a request was bound to when it was asked, as the store keeps it beside the payload
/// its author wrote (A-I09): each target at its version, and whether its bytes were kept.
public struct RequestBound: Sendable, Equatable {
    public struct Row: Sendable, Equatable {
        public var place: String
        public var target: ItemTarget
        public var isKept: Bool
        /// The file's size and time then: the same is not read again by a round.
        public var stamp: String?
        /// It is at another version now, as the last round saw it.
        public var isChanged: Bool
        /// Changed: the version it is at now, nil when it is gone; and its size and time then (A-U01's
        /// «was → now»).
        public var now: String?
        public var nowStamp: String?

        public init(place: String, target: ItemTarget, isKept: Bool = false, stamp: String? = nil, isChanged: Bool = false, now: String? = nil, nowStamp: String? = nil) {
            self.place = place
            self.target = target
            self.isKept = isKept
            self.stamp = stamp
            self.isChanged = isChanged
            self.now = now
            self.nowStamp = nowStamp
        }
    }

    public var rows: [Row]
    public init(rows: [Row]) { self.rows = rows }

    public var whole: Row? { rows.first { $0.place == PlacedTarget.whole } }
    public func thing(_ id: String) -> Row? { rows.first { $0.place == PlacedTarget.thing(id) } }

    public var json: Engine.JSON {
        .array(rows.map { row in
            var out: [String: Engine.JSON] = ["place": .string(row.place), "target": row.target.json]
            if row.isKept { out["kept"] = .bool(true) }
            if let stamp = row.stamp { out["stamp"] = .string(stamp) }
            if row.isChanged { out["changed"] = .bool(true) }
            if let now = row.now { out["now"] = .string(now) }
            if let stamp = row.nowStamp { out["nowStamp"] = .string(stamp) }
            return .object(out)
        })
    }

    public init?(_ json: Engine.JSON?) {
        guard case .array(let items)? = json else { return nil }
        rows = items.compactMap { item in
            guard case .object(let fields) = item, case .string(let place)? = fields["place"], let target = fields["target"].flatMap(ItemTarget.read) else { return nil }
            func text(_ name: String) -> String? { if case .string(let value)? = fields[name] { return value }; return nil }
            return Row(place: place, target: target, isKept: fields["kept"] == .bool(true), stamp: text("stamp"), isChanged: fields["changed"] == .bool(true), now: text("now"), nowStamp: text("nowStamp"))
        }
    }
}
