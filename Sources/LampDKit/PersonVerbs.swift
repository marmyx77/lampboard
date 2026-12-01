import Foundation
import LampBoardCore

/// The verbs that answer, settle or do in the person's name (A-D07): each asks who calls, as
/// `Caller` reads it, inside a run or outside one. It is a fence against an agent that does not set
/// out to break it, until the person's commands are signed by their device.
public enum PersonVerbs {

    /// Each closes, hides, hands away or answers a card of the person's.
    static let item: Set<String> = ["answer", "respond", "skip", "dismiss", "did", "undo", "change", "settle", "close", "run", "split", "retry", "tick", "reopen", "join",
                                    "snooze", "wake", "seen", "give", "step", "drop",
                                    // The list's (D350-D352): put away, brought back, kept, marked unread.
                                    "archive", "restore", "keep", "unread"]

    /// Why this command is not an agent's, or nil.
    public static func refusal(_ arguments: [String], caller: () -> Caller) -> String? {
        guard let name = name(arguments), case .agent(let why) = caller() else { return nil }
        return "\(name) is the person's: an agent does not answer or act for them (\(why))"
    }

    /// The person's verb a command is, or nil.
    static func name(_ arguments: [String]) -> String? {
        guard let first = arguments.first else { return nil }
        if first == "mac-link" { return "mac-link" }
        // Where the person's work goes (E-K4): set and taken back by them alone (part D, A-D07).
        if first == "folder", let verb = arguments.dropFirst().first, ["set", "remove"].contains(verb) { return "folder \(verb)" }
        guard first == "item" || first == "voce", let verb = arguments.dropFirst().first else { return nil }
        // Words with a device are the person's words.
        if ["say", "spoke", "withdraw", "decide-by"].contains(verb), arguments.contains("--device") { return "item \(verb) --device" }
        // What the person starred on «Made» (A-W11).
        if verb == "product", arguments.dropFirst(2).first == "star" { return "item product star" }
        return item.contains(verb) ? "item \(verb)" : nil
    }
}
