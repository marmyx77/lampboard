import Foundation

/// Whether lampd starts the roles of a team by itself (E-W15, D404): a word in the store for
/// each team, written by the person's gesture alone (`lampd team roles on`, the team page's
/// switch). Off, a team's director runs and its other roles' wakes wait (D333). The word with
/// no team, `rolesRun`, is the one of before, for every team.
public enum RoleSwitch {
    public static let name = "rolesRun"
    public static let on = "on"
    public static let off = "off"
    /// The word for one team.
    public static func name(project: String) -> String { "\(name):\(project)" }
    public static func isOn(word: String?) -> Bool { word == on }
    /// The team's own word, or the word for all.
    public static func isOn(all: String?, team: String?) -> Bool { isOn(word: team) || isOn(word: all) }
}
