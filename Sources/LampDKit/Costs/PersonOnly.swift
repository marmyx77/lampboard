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
        case ("team", "roles") where arguments.contains("on") || arguments.contains("off"): what = "say whether a team's roles start by themselves"
        case ("item", "step"): what = "run a card's step"
        case ("item", "drop"): what = "drop a card's task"
        case ("action", let verb?) where ["approve", "decline", "forget"].contains(verb): what = "approve or decline an agent's action"
        case ("away", _): what = "say where they are"
        case ("retries", let verb?) where verb == "on" || verb == "off": what = "let lampd try work again by itself"
        case ("item", "watchdog"): what = "set who watches a piece of work"
        case ("places", let verb?) where verb != "list": what = "change where an agent's files may come from"
        case ("answers", let verb?) where verb != "list": what = "change who may answer a project's requests"
        // Whether agents may put the person's cards away is the person's word (D420).
        case ("item", "tidy") where arguments.dropFirst(2).first == "policy" && arguments.contains("--mode"): what = "say whether agents may put their cards away"
        default: return nil
        }
        return refusal(caller(), to: what)
    }

    /// The item verbs by which somebody acts for the person: an agent does none of them, by any
    /// road, `item respond --from-word` among them (A-I22 is out: no agent writes the person's answer).
    static let itemVerbs: Set<String> = ["answer", "respond", "skip", "dismiss", "did", "undo", "change", "settle", "close", "run", "split", "retry", "tick", "reopen", "join", "spoke"]

    /// Whether a device's word needs its door. Off until two things are there (D267): the
    /// person's word on what a terminal of theirs with no door may do (a tmux pane), and a door
    /// the suites can show with the real binary (eighty cases of theirs speak as the phone; a
    /// variable would open it for an agent too). Until then an agent's `--device` is refused by
    /// `Caller`, fail closed, and a terminal's is taken as before.
    public static let doorRequired = false

    /// `lampd item …` (D267): a device's word only through its door, a login from another
    /// machine; the person's verbs never from an agent. Why it is refused; nil when it is not.
    public static func item(_ arguments: [String], caller: () -> Caller, door: () -> Caller.Door) -> String? {
        guard ["item", "voce"].contains(arguments.first ?? ""), let verb = arguments.dropFirst().first else { return nil }
        if let device = option("device", arguments) {
            if case .agent(let why) = caller() { return "--device is the person's: only the person speaks as a device, from their app (\(why)); nothing was done" }
            if doorRequired, case .none(let why) = door() {
                return "--device \(device) is a device's word, taken only from a login from another machine until devices sign (\(why)); nothing was done"
            }
            return nil
        }
        guard itemVerbs.contains(verb) else { return nil }
        guard case .agent(let why) = caller() else { return nil }
        return "item \(verb) is the person's, from their app or their own terminal (\(why)); nothing was done"
    }

    private static func option(_ name: String, _ arguments: [String]) -> String? {
        arguments.firstIndex(of: "--\(name)").flatMap { $0 + 1 < arguments.count ? arguments[$0 + 1] : nil }
    }
}
