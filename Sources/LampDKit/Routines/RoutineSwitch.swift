import Foundation
import LampBoardCore

/// Whether anything of a routine starts by itself on this machine: a clock, or a
/// call from outside. Off until the person turns it on, and nobody else does: it
/// is in lampd's own state, never in a file of a project (D300).
public struct RoutineSwitch: Sendable, Equatable {
    public var isOn: Bool
    public var by: String?
    public var at: Date?

    static let name = "clock"

    static func read(_ tx: StoreTransaction) throws -> RoutineSwitch {
        guard let row = try tx.query("SELECT * FROM routineSwitches WHERE name = ?", [.text(name)]).first else { return RoutineSwitch(isOn: false) }
        return RoutineSwitch(isOn: row["isOn"]?.int == 1, by: row["by"]?.text, at: RoutineDesk.date(row["at"]))
    }

    static func set(_ tx: StoreTransaction, _ on: Bool, by: String) throws {
        _ = try tx.query("INSERT OR REPLACE INTO routineSwitches (name, isOn, \"by\", at) VALUES (?, ?, ?, ?)", [.text(name), .int(on ? 1 : 0), .text(by), .text(EngineRowCodec.stamp(tx.at))])
    }
}
