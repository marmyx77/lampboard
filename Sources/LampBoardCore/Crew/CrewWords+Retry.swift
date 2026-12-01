import Foundation

/// What a role's page says of a run that is tried again by itself (E-T1…T18, E-T14).
extension CrewWords {

    /// «Tried again at 14:05 — it failed for a moment (try 2)».
    public static func retry(lane: String?, attempt: Int, at: Date, clock: Clock = Clock()) -> String {
        "Tried again at \(clock.hm(at)) — \(why(lane)) (try \(attempt))"
    }

    static func why(_ lane: String?) -> String {
        switch lane {
        case "transient": return "it failed for a moment"
        case "quota": return "after the account's limit resets"
        case "max_turns": return "it ran out of turns and goes on"
        case "restart": return "the machine restarted under it"
        case "preparation": return "it never started"
        case "workspace_busy": return "its folder was busy"
        case "storage": return "the disk was full"
        case "monitor": return "a check asked for it"
        default: return "by itself"
        }
    }
}
