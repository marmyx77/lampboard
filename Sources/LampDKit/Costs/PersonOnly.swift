import Foundation

/// A word only the person may say: a budget, a price, an account (T-B15). Who is
/// asking is `Caller`'s to read (D232).
public enum PersonOnly {

    /// Why it is refused; nil for the person.
    public static func refusal(_ caller: Caller, to what: String) -> String? {
        guard case .agent(let why) = caller else { return nil }
        return "only the person may \(what), from their app or their own terminal (\(why)); nothing was done"
    }
}
