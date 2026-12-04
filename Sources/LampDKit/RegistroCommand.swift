import Foundation
import LampBoardCore

/// `lampd item` (or `voce`), `lampd inbox`, `lampd guard`, `lampd stop|resume`: the
/// Registro from the command line, the way agents, adapters and scripts write
/// to it (`lampd item`) and the hook reads the brake (`lampd guard`).
///
///   lampd item new --kind <k> --project <p> --title <t> [--role r] [--session id]
///                  [--account a] [--author a] [--detail d] [--identity k] [--idempotency k]
///                  [--deadline <ISO-8601>|+<n>m] [--option id=label] [--recommended id]
///                  [--only-you-option id] [--act <json>] [--seq n] [--via v] [--every s]
///                  [--waiting reason] [--gesture] [--verified] [--proposal <json>]
///                  [--why <why only the person>] [--step <command>] [--check <command, exit 0 when done>]
///                  [--link <https…>]… [--link-title t]… [--if-nothing <what happens>]
///                  (no --session: the conversation it is written from, when that is the project's)
///   lampd item probe --identity k --ok|--fail [--confirmed]|--error
///   lampd item answer --item id [--option o] [--text t] [--seq n] --device d
///   lampd item seen|resolve|withdraw --item id [--by who] [--device d]
///   lampd item snooze --item id --until <ISO-8601>|+<n>m
///   lampd item give --item id --to <project/role | project#session>
///   lampd item did|undo|run|split --item id [--device d]
///   lampd item close --item id --reason r [--by who]
///   lampd item message --session id    a write: a message came into the conversation; it closes
///                                      the net's own questions there, and reads nothing
///   lampd item relink --from id --to id
///   lampd item gone --owner key        a role removed, a project removed, a session ended
///   lampd item note --item id --text t
public enum RegistroCommand {

    public enum Outcome: Equatable {
        case wrote([RegistroEvent], echo: String)
        case failed(String)
    }

    /// Parses `item <verb> …` into the events to append.
    /// - Parameter filer: the conversation an item without `--session` is filed
    ///   from, for a project and a role (`ItemReach.filer`).
    /// - Parameter inSession: written from inside a conversation: an agent's word.
    /// - Parameter hold: the piece of work the run that writes has, proved (`WorkCloser`).
    /// - Parameter byPerson: the person writes, at their own terminal: they settle what they like.
    /// - Parameter origin: the person's word the run that writes works under (`PersonsYes`): written on
    ///   what it makes, from lampd's record of the run and never from its words (J4).
    /// The verbs whose `--by` says who said it: from a run, its role (red 13, E-M3).
    public static let signed: Set<String> = ["say", "resolve", "withdraw", "close"]

    public static func voce(_ args: [String], now: Date, teams: TeamsConfig = .init(), inSession: Bool = false,
                            state: RegistroState = .init(), format: ItemFormat.Mode = .warn, language: String? = nil,
                            hold: WorkCloser.Hold? = nil, byPerson: Bool = false, origin: String? = nil, filer: (String, String?) -> String? = { _, _ in nil }) -> Outcome {
        var list = args
        let verb = list.first.map { $0.hasPrefix("--") ? "new" : $0 } ?? "new"
        if list.first == verb { list.removeFirst() }
        let o = Options(list)
        func need(_ name: String) -> String? { o.value(name) }
        func at(_ text: String?) -> Date? { text.flatMap { parseDate($0, now: now) } }

        switch verb {
        case "new":
            return written(o, now: now, teams: teams, state: state, format: format, language: language, origin: origin, filer: filer)

        case "probe":
            guard let identity = need("identity"), let project = need("project") else {
                return .failed("item probe needs --project and --identity")
            }
            let key = "\(project):\(identity)"
            let ok: Bool? = o.flag("ok") ? true : (o.flag("fail") ? false : nil)
            guard o.flag("ok") || o.flag("fail") || o.flag("error") else { return .failed("item probe needs --ok, --fail or --error") }
            // A check that waited past its own threshold before it said so: broken now, with no grace on top (G5).
            if o.flag("confirmed"), ok != false { return .failed("item probe: --confirmed goes with --fail, a failure its check already held") }
            return .wrote([RegistroEvent(at: now, .probe(identityKey: key, ok: ok, confirmed: o.flag("confirmed") ? true : nil))], echo: key)

        case "answer":
            guard let item = need("item"), let device = need("device") else { return .failed("item answer needs --item and --device") }
            guard need("option") != nil || need("text") != nil else { return .failed("item answer needs --option or --text") }
            return .wrote([RegistroEvent(at: now, .answered(item: item, option: need("option"), text: need("text"),
                                                           seq: need("seq").flatMap(Int.init), device: device,
                                                           version: need("version").flatMap(Int.init)))], echo: item)

        case "seen", "resolve", "withdraw":
            guard let item = need("item") else { return .failed("voce \(verb) needs --item") }
            let change: RegistroEvent.Change
            switch verb {
            case "seen": change = .seen(item: item, device: need("device") ?? "unknown")
            case "resolve":
                let result = need("result")?.trimmed.nilIfEmpty
                if let result, result.count > 500 { return .failed("--result is at most 500 characters") }
                change = .resolved(item: item, by: need("by") ?? "agent", result: result)
            default: change = .withdrawn(item: item, by: need("by") ?? "agent")
            }
            // The limit on an agent's word is here, not in the guard (D198); the run that has a piece of work says it is done.
            let held = hold?.item == item ? hold : nil
            if verb == "resolve", let why = state[item]?.settleRefusal(holder: held != nil, handedOver: held?.handedOver ?? false, person: byPerson) { return .failed("\(item): \(why)") }
            return .wrote([RegistroEvent(at: now, change)], echo: item)

        case "say":
            // An agent's reply: the person's own goes through `ItemDesk`.
            if need("device") != nil { return .failed("a device is the person's: from inside a conversation, item say takes none") }
            guard let item = need("item"), let text = need("text").map(LineBreaks.read)?.trimmed.nilIfEmpty else { return .failed("item say needs --item and --text") }
            guard text.count <= ItemMessage.maxText else { return .failed("--text is at most \(ItemMessage.maxText) characters") }
            return .wrote([RegistroEvent(at: now, .said(item: item, message: spoken(item, text, by: need("by") ?? state[item]?.item.owner.role, now: now),
                                                        back: o.flag("back") ? true : nil))], echo: item)

        case "snooze":
            guard let item = need("item"), let until = at(need("until")) else { return .failed("item snooze needs --item and --until") }
            guard until > now else { return .failed("that day has passed: --until is a moment to come") }
            return .wrote([RegistroEvent(at: now, .snoozed(item: item, until: until))], echo: item)

        case "give":
            guard let item = need("item"), let to = need("to") else { return .failed("item give needs --item and --to") }
            return .wrote([RegistroEvent(at: now, .given(item: item, to: to))], echo: item)

        case "did", "undo", "run", "split", "tick", "wake", "reopen", "change", "settle", "retry", "join", "spoke", "step", "drop", "restore", "keep", "unread", "decide-by", "archive":
            // Carried out by `ItemDesk`: here only the words are checked.
            guard need("item") != nil else { return .failed("item \(verb) needs --item") }
            if verb == "archive" { return .failed("an item is put away by the person, from one of their devices") }
            return .failed("item \(verb) is carried out where the Registro is")

        case "close":
            guard let item = need("item"), let reason = need("reason").flatMap(CloseReason.init(rawValue:)) else {
                return .failed("item close needs --item and --reason")
            }
            // Never «you»: the person closes from their devices.
            // The phone does it with this very command, over its action key.
            let by: String
            if let said = need("by") {
                by = said == NodeAction.device && !inSession ? said : ItemActor.agentPrefix + said
            } else {
                by = inSession ? ItemActor.agentPrefix + "an agent" : "lampd item"
            }
            return .wrote([RegistroEvent(at: now, .closed(item: item, reason: reason, by: by))], echo: item)

        case "message":
            guard let session = need("session") else { return .failed("item message needs --session") }
            return .wrote([RegistroEvent(at: now, .freeMessage(session: session))], echo: session)

        case "relink":
            guard let from = need("from"), let to = need("to") else { return .failed("item relink needs --from and --to") }
            return .wrote([RegistroEvent(at: now, .relinked(from: from, to: to))], echo: to)

        case "gone":
            // The owner of these items is no more (P14): they pass to the
            // director in a team, to the person otherwise — never orphaned.
            guard let owner = need("owner") else { return .failed("item gone needs --owner <project/role | project#session>") }
            let project = String(owner.prefix { $0 != "/" && $0 != "#" })
            let team = teams.projects[project]
            // In an org-chart team, a role's or a conversation's items go to the
            // director — unless it is the director that is gone.
            let directorGone = team?.director.map { owner == "\(project)/\($0)" } == true
                || team?.directorSession.map { owner == "\(project)#\($0)" } == true
            let to = team?.mode == .org && team?.director != nil && !directorGone ? team!.director! : "you"
            return .wrote([RegistroEvent(at: now, .ownerGone(owner: owner, to: to))], echo: "\(owner) → \(to)")

        case "note":
            guard let item = need("item"), let text = need("text") else { return .failed("item note needs --item and --text") }
            return .wrote([RegistroEvent(at: now, .directorNote(item: item, text: text))], echo: item)

        default:
            return .failed("item: unknown verb \(verb)")
        }
    }

    /// An agent's message, as its conversation writes it.
    static func spoken(_ item: String, _ text: String, by name: String?, now: Date) -> ItemMessage {
        ItemMessage(id: "a-" + UUID().uuidString.lowercased(), by: "agent", name: name, text: text, at: now)
    }

    /// `+30m`, `+2h`, or an ISO-8601 date.
    public static func parseDate(_ text: String, now: Date) -> Date? {
        if text.hasPrefix("+"), let unit = text.last, let n = Double(text.dropFirst().dropLast()) {
            switch unit {
            case "m": return now.addingTimeInterval(n * 60)
            case "h": return now.addingTimeInterval(n * 3600)
            case "d": return now.addingTimeInterval(n * 86400)
            default: return nil
            }
        }
        return ISO8601DateFormatter().date(from: text)
    }

    static func makeId(project: String, now: Date) -> String {
        let slug = project.lowercased().filter { $0.isLetter || $0.isNumber || $0 == "-" }.prefix(24)
        return "\(slug)-\(Int(now.timeIntervalSince1970))-\(UInt16.random(in: 0...UInt16.max))"
    }
}
