import Foundation
import LampBoardCore

/// The person's action in the command's words.
extension RegistroCommand {

    /// The person's action on an item in the command's words (`give`, `did`, `say`
    /// with a device…), or nil when the verb is another kind.
    public static func action(_ args: [String], inSession: Bool = false) -> (action: RegistroAction, device: String)? {
        let o = Options(Array(args.dropFirst()))
        // `settle` is the person's `close`; `close` is 2.6's, with a reason.
        let review = ItemReview.commandWords.first { $0.value == args.first }?.key.rawValue
        let name = args.first == "settle" ? "close" : args.first == "close" ? nil : args.first == "decide-by" ? "decide_by" : review ?? args.first
        guard let verb = name.flatMap(RegistroAction.Verb.init(rawValue:)), let item = o.value("item") else { return nil }
        let files = o.values("file")
        switch verb {
        case .give, .did, .undo, .run, .split, .wake, .reopen, .change, .retry, .join, .close, .tick, .step, .drop, .restore, .keep, .unread: break
        // Putting away is the person's: an agent proposes, and does not.
        case .archive, .withdraw: guard o.value("device") != nil, !inSession else { return nil }
        // A verdict is the person's, from their device, in their words (A-A18); `--text` is the note.
        case .approve, .requestChanges, .sendBack: guard o.value("device") != nil, !inSession, ItemReview.commandWords[verb] == args.first else { return nil }
        case .decideBy: guard o.value("by") != nil else { return nil }
        // Words with a device are the person's, from outside a conversation; an
        // agent's are `item say` without one.
        case .say, .spoke: guard o.value("device") != nil, !inSession else { return nil }
        // An answer is the desk's (D206); one without its words is refused by `voce`.
        case .answer: guard o.value("device") != nil, !files.isEmpty || o.value("option") != nil || o.value("text") != nil else { return nil }
        default: return nil
        }
        // The words of a gift are the person's: never a conversation's.
        let text = verb == .give && (inSession || o.value("device") == nil) ? nil : o.value("text")
        return (RegistroAction(item: item, verb: verb, option: o.value("option"), text: text,
                               to: verb == .decideBy ? o.value("by") : o.value("to"),
                               seq: o.value("seq").flatMap(Int.init), files: files.isEmpty ? nil : files,
                               step: o.value("step").flatMap(Int.init), on: o.flag("off") ? false : nil,
                               version: o.value("version").flatMap(Int.init), holder: verb == .give ? o.value("holder") : nil),
                verb == .decideBy && (inSession || o.value("device") == nil) ? ItemActor.agentPrefix + (o.value("as") ?? "an agent") : o.value("device") ?? "lampd item")
    }

    /// The id an action names when no item has it.
    public static func missingItem(_ events: [RegistroEvent], in state: RegistroState) -> String? {
        for event in events {
            let id: String?
            switch event.change {
            case .answered(let item, _, _, _, _, _), .resolved(let item, _, _), .withdrawn(let item, _), .snoozed(let item, _),
                 .given(let item, _), .seen(let item, _), .closed(let item, _, _), .directorNote(let item, _),
                 .deadline(let item, _), .rescheduled(let item, _), .delivery(let item, _, _, _), .handed(let item, _, _, _, _),
                 .did(let item, _), .checked(let item, _), .ran(let item, _, _, _), .split(let item, _), .reopened(let item, _),
                 .said(let item, _, _), .carried(let item, _, _, _, _), .picked(let item, _), .nudged(let item, _), .settled(let item, _),
                 .ticked(let item, _, _, _), .woken(let item, _), .changed(let item, _), .retried(let item, _, _), .spoke(let item, _),
                 .archived(let item, _), .restored(let item, _), .kept(let item, _), .triaged(let item, _, _), .unread(let item, _), .tidied(let item, _, _, _, _):
                id = item
            case .ownerGone(let owner, _):
                // An owner with nothing open is a name mistyped, not a success.
                if !state.all.contains(where: { $0.isOpen && RegistroState.owned($0.item, by: owner) }) { return owner }
                id = nil
            default:
                id = nil
            }
            if let id, state[id] == nil { return id }
        }
        return nil
    }

    /// Why a write was dropped by its idempotency key, when it was not the same write.
    public static func dropped(_ events: [RegistroEvent], in state: RegistroState) -> String? {
        guard case .created(let item)? = events.first?.change, let key = item.idempotencyKey,
              let (entry, saying) = state.written(under: key), saying != item.saying else { return nil }
        let said = key.hasPrefix(item.owner.project + ":") ? String(key.dropFirst(item.owner.project.count + 1)) : key
        return "not written: --idempotency \(said) already wrote \(entry.item.id) «\(PlainText.line(entry.item.title))», which says something else. "
            + "Write it with another key; to ask the same question anew, with the same --identity."
    }

    /// The id the person or the agent should use: the new item's, or the one
    /// it merged into by its identity or idempotency key.
    public static func storedId(_ events: [RegistroEvent], echo: String, in state: RegistroState) -> String {
        guard case .created(let item)? = events.first?.change, state[item.id] == nil else { return echo }
        let match = state.all.last { entry in
            (item.idempotencyKey != nil && entry.item.idempotencyKey == item.idempotencyKey)
                || (item.identityKey != nil && entry.item.identityKey == item.identityKey)
        }
        guard let entry = match else { return echo }
        let id = entry.item.id
        // Already answered: the agent gets the answer, not a new question (P16)
        // — by the fold's own rule, so the two never disagree (finding 8).
        if RegistroState.answerStands(entry, again: item, at: item.createdAt), let answer = entry.agentAnswer {
            return "\(id) already answered: \(answer)" + (entry.answeredTo(item.createdAt).map { "\n" + $0 } ?? "")
        }
        return echo.hasSuffix("(to the director)") ? "\(id) (to the director)" : id
    }
}
