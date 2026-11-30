import Foundation

/// The mock's controls whose verb lampd has not yet: drawn, off, and each says why on the
/// page, never a button that does nothing (BRIEF-UI rule 3; verifier five on b86f69b5).
/// The integration notes name the lane each one waits for.
public enum CrewOff {
    /// E-X5, E-W23: lane run.
    public static let messages = "Send now, Up and Edit wait for lampd: a message is read in its turn, as it came."
    /// E-T11.
    public static let drop = "Drop it waits for lampd: until then, go on from there or leave it."
    /// E-N3.
    public static func login(_ machine: String) -> String { "Logging in from here waits for lampd: sign in on \(machine) yourself." }
    /// T-C18, T-L30: only the roles lampd runs take a task from here.
    public static func giveTask(_ director: String?) -> String {
        "Give it a task goes to the roles lampd runs" + (director.map { ": \($0) gives this one its work." } ?? ".")
    }
    /// A-M15, E-E10, E-E31, E-M6, E-N6, E-Q3.
    public static let settings = "The model, runs at the same time, where it may write, a missing skill and when it is stopped for silence are not a role's settings in lampd yet."
    /// T-L09: the mock offers one agent more than lampd runs.
    public static let agents = "Only an agent lampd can run is offered here."

    /// Every one, for a case that holds them to what the page may say.
    public static let all: [String] = [messages, drop, login("lab"), giveTask("director"), settings, agents]
}
