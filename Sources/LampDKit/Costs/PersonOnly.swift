import Foundation

/// A word only the person may say: a budget, a price, an account (T-B15). Who is
/// asking is `Caller`'s to read (D232).
public enum PersonOnly {

    /// Why it is refused; nil for the person.
    public static func refusal(_ caller: Caller, to what: String) -> String? {
        guard case .agent(let why) = caller else { return nil }
        return "only the person may \(what), from their app or their own terminal (\(why)); nothing was done"
    }

    /// The verbs through which somebody speaks as the person, whole: the Mac's and the
    /// phone's lines, the brakes let go, the keys. Why it is refused; nil when it is not.
    /// What an agent may ask for itself is refused, or not, where it is carried out.
    public static func gate(_ arguments: [String], caller: () -> Caller) -> String? {
        let what: String
        switch (arguments.first, arguments.dropFirst().first) {
        case ("mac-link", _): what = "speak as their Mac"
        case ("v1-stdio", _) where option("role", arguments) == "action": what = "act as a device"
        case ("devices", "add"), ("devices", "revoke"): what = "give or take away a device's key"
        case ("resume", _): what = "lift a STOP"
        case ("item", "step"): what = "run a card's step"
        case ("item", "drop"): what = "drop a card's task"
        case ("away", _): what = "say where they are"
        default: return nil
        }
        return refusal(caller(), to: what)
    }

    private static func option(_ name: String, _ arguments: [String]) -> String? {
        arguments.firstIndex(of: "--\(name)").flatMap { $0 + 1 < arguments.count ? arguments[$0 + 1] : nil }
    }
}
