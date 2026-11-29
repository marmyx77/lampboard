import Foundation
import LampBoardCore

/// The look at what is not a director's: the roles of a team, when lampd runs them (E-W15).
extension TeamWaker {

    /// Whether lampd runs the roles of a team, and not its director alone. Off, as it has
    /// always been: no verb, no socket and no configuration writes the word (D333).
    static func runsRoles(_ paths: LampDPaths) -> Bool {
        guard Store.exists(paths), let store = try? Store.open(paths) else { return false }
        return (try? store.read { try RoleSwitch.isOn(word: $0.setting(RoleSwitch.name)) }) ?? false
    }

    func roles(now: Date, enabled: Set<String>, teams: TeamsConfig, stopped: Bool, projectStopped: (String) -> Bool) -> [String: Wake] { [:] }
}

extension WakeDesk {
    /// The next moment a role's timer is due.
    static func nextTimer(_ tx: StoreTransaction, after: Date) throws -> Date? { nil }
}
