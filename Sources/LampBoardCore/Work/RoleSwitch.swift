import Foundation

/// Whether lampd starts the roles of a team by itself (E-W15): a word in the store, off
/// until the owner decides it, as `RetrySwitch` is.
public enum RoleSwitch {
    public static let name = "rolesRun"
    public static let on = "on"
    public static func isOn(word: String?) -> Bool { word == on }
}
