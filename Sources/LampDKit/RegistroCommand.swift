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
///                  [--link <https…>] [--link-title t] [--if-nothing <what happens>]
///                  (no --session: the conversation it is written from, when that is the project's)
///   lampd item probe --identity k --ok|--fail|--error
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
    public static func voce(_ args: [String], now: Date, teams: TeamsConfig = .init(), inSession: Bool = false,
                            filer: (String, String?) -> String? = { _, _ in nil }) -> Outcome {
        var list = args
        let verb = list.first.map { $0.hasPrefix("--") ? "new" : $0 } ?? "new"
        if list.first == verb { list.removeFirst() }
        let o = Options(list)
        func need(_ name: String) -> String? { o.value(name) }
        func at(_ text: String?) -> Date? { text.flatMap { parseDate($0, now: now) } }

        switch verb {
        case "new":
            guard let kindName = need("kind"), let kind = ItemKind(rawValue: kindName) else {
                return .failed("item new needs --kind (\(ItemKind.allCases.map(\.rawValue).joined(separator: ", ")))")
            }
            guard let project = need("project"), let title = need("title"), !title.isEmpty else {
                return .failed("item new needs --project and --title")
            }
            // An option written wrong is refused, never dropped: a question that
            // lost its options in silence reached the phone with nothing to tap
            // (28/11/2026, `yes:Yes` for `yes=Yes`).
            if let bad = o.values("option").first(where: { $0.split(separator: "=", maxSplits: 1).count != 2 }) {
                return .failed("--option \"\(bad)\" is not id=label")
            }
            var options = o.values("option").compactMap { pair -> ItemOption? in
                let parts = pair.split(separator: "=", maxSplits: 1).map(String.init)
                return parts.count == 2 ? ItemOption(id: parts[0], label: parts[1]) : nil
            }
            if let rec = need("recommended") {
                guard let i = options.firstIndex(where: { $0.id == rec }) else { return .failed("--recommended \(rec) is not an --option") }
                options[i].recommended = true
            }
            for id in o.values("only-you-option") {
                guard let i = options.firstIndex(where: { $0.id == id }) else { return .failed("--only-you-option \(id) is not an --option") }
                options[i].onlyYou = true
                if options[i].recommended { return .failed("an option only the person can take is never the default") }
            }
            var act: FrozenAct?
            if let json = need("act") {
                guard let decoded = try? JSONDecoder().decode(FrozenAct.self, from: Data(json.utf8)) else {
                    return .failed("--act is not a frozen act: {\"parts\":[{\"type\":…,\"summary\":…,\"command\":…}],\"preconditions\":[…]}")
                }
                act = decoded
            }
            if need("deadline") != nil, at(need("deadline")) == nil { return .failed("--deadline: an ISO-8601 date or +<minutes>m") }
            for (name, limit) in [("why", 500), ("step", 2000), ("if-nothing", 500), ("link-title", 80)] {
                if let text = need(name), text.count > limit { return .failed("--\(name) is at most \(limit) characters") }
            }
            if let check = need("check"), let why = ItemCheck.refusal(check) { return .failed("--check: \(why)") }
            var link: ItemLink?
            if let url = need("link") {
                guard let read = ItemLink(url, title: need("link-title")) else { return .failed("--link is an https or http address") }
                link = read
            }
            let role = need("role")
            let session = need("session") ?? filer(project, role)
            let id = need("id") ?? makeId(project: project, now: now)
            var item = RegistroItem(
                id: id, kind: kind, title: title, detail: need("detail"),
                owner: ItemOwner(project: project, role: role, chain: session.map { [$0] } ?? []),
                account: need("account") ?? "default", author: need("author") ?? role ?? "agent",
                source: ItemSource(session: session, text: need("text") ?? title, via: need("via") ?? "lampd item"),
                // A project's keys are its own: «live-feed» in two projects is two
                // problems (review, finding 7).
                createdAt: now, identityKey: need("identity").map { "\(project):\($0)" },
                idempotencyKey: need("idempotency").map { "\(project):\($0)" },
                options: options, deadline: at(need("deadline")), act: act, seq: need("seq").flatMap(Int.init),
                waiting: need("waiting").flatMap(WaitingReason.init(rawValue:)),
                probeEvery: need("every").flatMap(TimeInterval.init), gesture: o.flag("gesture"), verified: o.flag("verified"),
                why: need("why"), step: need("step")?.trimmed.nilIfEmpty, check: need("check"), link: link, ifNothing: need("if-nothing"))
            if kind == .question, item.recommended != nil, item.deadline == nil {
                return .failed("a question with a proposal carries its deadline (--deadline)")
            }
            // An exhausted account says when it comes back, read from the
            // provider's own words (Paperclip's reset reader, ported).
            if kind == .quotaExhausted, let message = need("provider-message") {
                if let back = QuotaReset.parse(message, now: now), back <= now {
                    // A date already gone by: an old message, or an account the reset did not bring back.
                    item.detail = "The reset the provider named has passed: the account needs looking at."
                } else if let back = QuotaReset.parse(message, now: now) {
                    item.detail = "Resumes at \(ISO8601DateFormatter().string(from: back))"
                } else {
                    item.detail = "No reset in the provider's words: the account needs looking at."
                }
            }
            // A role proposal carries the role it proposes, and never a default (P13).
            if kind == .roleProposal {
                if let json = need("proposal") {
                    guard let proposal = try? JSONDecoder().decode(RoleProposal.self, from: Data(json.utf8)) else {
                        return .failed(#"--proposal is not a role proposal: {"role":…,"name":…,"why":…,"instructions":…,"tokens":…}"#)
                    }
                    let problems = proposal.problems()
                    guard problems.isEmpty else { return .failed("--proposal: " + problems.joined(separator: "; ")) }
                    item.proposal = proposal
                    if item.options.isEmpty { item.options = proposal.options }
                }
                if let why = RoleProposal.refusal(item) { return .failed(why) }
            }
            let team = teams.projects[project]
            switch RegistroRouting.admit(item, mode: team?.mode ?? .flat, director: team?.director) {
            case .accepted(let accepted): item = accepted
            case .toDirector(let blocked): item = blocked
            }
            let echo = item.kind == .blocked && kind != .blocked ? "\(item.id) (to the director)" : item.id
            return .wrote([RegistroEvent(at: now, .created(item))], echo: echo)

        case "probe":
            guard let identity = need("identity"), let project = need("project") else {
                return .failed("item probe needs --project and --identity")
            }
            let key = "\(project):\(identity)"
            let ok: Bool? = o.flag("ok") ? true : (o.flag("fail") ? false : nil)
            guard o.flag("ok") || o.flag("fail") || o.flag("error") else { return .failed("item probe needs --ok, --fail or --error") }
            return .wrote([RegistroEvent(at: now, .probe(identityKey: key, ok: ok))], echo: key)

        case "answer":
            guard let item = need("item"), let device = need("device") else { return .failed("item answer needs --item and --device") }
            guard need("option") != nil || need("text") != nil else { return .failed("item answer needs --option or --text") }
            return .wrote([RegistroEvent(at: now, .answered(item: item, option: need("option"), text: need("text"),
                                                           seq: need("seq").flatMap(Int.init), device: device))], echo: item)

        case "seen", "resolve", "withdraw":
            guard let item = need("item") else { return .failed("voce \(verb) needs --item") }
            let change: RegistroEvent.Change
            switch verb {
            case "seen": change = .seen(item: item, device: need("device") ?? "unknown")
            case "resolve": change = .resolved(item: item, by: need("by") ?? "agent")
            default: change = .withdrawn(item: item, by: need("by") ?? "agent")
            }
            return .wrote([RegistroEvent(at: now, change)], echo: item)

        case "snooze":
            guard let item = need("item"), let until = at(need("until")) else { return .failed("item snooze needs --item and --until") }
            return .wrote([RegistroEvent(at: now, .snoozed(item: item, until: until))], echo: item)

        case "give":
            guard let item = need("item"), let to = need("to") else { return .failed("item give needs --item and --to") }
            return .wrote([RegistroEvent(at: now, .given(item: item, to: to))], echo: item)

        case "did", "undo", "run", "split":
            // Carried out by `ItemDesk`: here only the words are checked.
            guard need("item") != nil else { return .failed("item \(verb) needs --item") }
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

    /// The person's action on an item in the command's words (`answer`, `give`,
    /// `did`, `undo`, `run`, `split`), or nil when the verb is another kind.
    public static func action(_ args: [String]) -> (action: RegistroAction, device: String)? {
        guard let verb = args.first.flatMap(RegistroAction.Verb.init(rawValue:)),
              [.answer, .give, .did, .undo, .run, .split].contains(verb) else { return nil }
        let o = Options(Array(args.dropFirst()))
        guard let item = o.value("item") else { return nil }
        // An answer says from where; one without its words is refused below, as it was.
        let option = o.value("option"), text = o.value("text")
        if verb == .answer, o.value("device") == nil || (option == nil && text == nil) { return nil }
        return (RegistroAction(item: item, verb: verb, option: option, text: text, to: o.value("to"), seq: o.value("seq").flatMap(Int.init)),
                o.value("device") ?? "lampd item")
    }

    /// What `lampd item did` says it came to, from the item as it stands.
    public static func said(_ verb: RegistroAction.Verb, _ entry: RegistroState.Entry) -> String {
        switch verb {
        case .did:
            if entry.closed?.reason == .verified || entry.closed?.reason == .recovered { return "\(entry.item.id): done, its check says so" }
            if !entry.isOpen { return "\(entry.item.id): done, on your word" }
            if entry.notYet { return "\(entry.item.id): not yet, says its check" }
            if let note = entry.checkNote { return "\(entry.item.id): \(note)" }
            return entry.probe.downSince == nil ? "\(entry.item.id): the check passes, watching" : "\(entry.item.id): waiting for its check"
        case .give:
            return entry.gift.delivered ? "\(entry.item.id): given, its conversation has it"
                : "\(entry.item.id): given, \(entry.gift.note ?? "waiting for its session to run")"
        case .run:
            return entry.isOpen ? "\(entry.item.id): \(entry.checkNote ?? "nothing ran")" : "\(entry.item.id): ran"
        default:
            return entry.item.id
        }
    }

    /// `lampd item show`: what the agent that asked needs — open or closed, why,
    /// the answer and how far it got, the deadline's outcome.
    public static func showJSON(_ entry: RegistroState.Entry, route: ItemRoute? = nil, now: Date = Date()) -> String {
        // «maybeAnswered» stays for who reads it: a message in the conversation answers nothing.
        var object: [String: Any] = ["id": entry.item.id, "kind": entry.item.kind.rawValue, "title": entry.item.title,
                                     "open": entry.isOpen, "count": entry.count, "maybeAnswered": false]
        if let at = entry.messageAt { object["messageInConversation"] = ISO8601DateFormatter().string(from: at) }
        if let closed = entry.closed { object["closed"] = closed.reason.rawValue }
        if let answer = entry.agentAnswer { object["answer"] = answer }
        if let outcome = entry.deadlineOutcome { object["deadline"] = outcome.rawValue }
        if let until = entry.snoozedUntil { object["snoozedUntil"] = ISO8601DateFormatter().string(from: until) }
        if let given = entry.givenTo {
            object["givenTo"] = given
            object["given"] = entry.gift.delivered ? "delivered to the conversation" : entry.gift.note ?? "waiting for the session to run"
        }
        if let delivery = ItemDelivery.of(entry, route: route, now: now) { object["delivery"] = deliveryText(delivery) }
        guard let data = try? JSONSerialization.data(withJSONObject: object, options: [.sortedKeys]) else { return "{}" }
        return String(decoding: data, as: UTF8.self)
    }

    /// Where the answer's trip to the agent stands, in one line.
    static func deliveryText(_ delivery: ItemDelivery) -> String {
        if delivery.kind == .delivered { return "delivered to the conversation" }
        return "not delivered: " + (delivery.why ?? "where it goes is not known here")
    }

    /// The answer an agent has just read from the command line, written as
    /// delivered: it asked from the conversation the answer goes to.
    public static func read(_ entry: RegistroState.Entry?, by session: String?, route: ItemRoute?, now: Date) -> RegistroEvent? {
        guard let entry, let session, !entry.delivery.delivered, entry.closed?.reason == .answered || entry.closed?.reason == .undone,
              route?.session == session || entry.item.owner.chain.contains(session) else { return nil }
        return RegistroEvent(at: now, .delivery(item: entry.item.id, session: session, outcome: .delivered, detail: "read with lampd item"))
    }

    /// `lampd item list`: the director reads the `blocked` items its roles
    /// wrote (Q8), an agent its own questions; one JSON array, oldest first.
    public static func listJSON(_ state: RegistroState, project: String?, kind: ItemKind?, openOnly: Bool) -> String {
        let iso = ISO8601DateFormatter()
        let rows: [[String: Any]] = state.all.filter { entry in
            (project == nil || entry.item.owner.project == project) && (kind == nil || entry.item.kind == kind)
                && (!openOnly || entry.isOpen)
        }.map { entry in
            var row: [String: Any] = ["id": entry.item.id, "kind": entry.item.kind.rawValue, "title": entry.item.title,
                                      "project": entry.item.owner.project, "open": entry.isOpen, "count": entry.count,
                                      "openedAt": iso.string(from: entry.openedAt), "gesture": entry.item.gesture]
            if let role = entry.item.owner.role { row["role"] = role }
            if let detail = entry.item.detail { row["detail"] = detail }
            if let waiting = entry.item.waiting { row["waiting"] = waiting.rawValue }
            if let deadline = entry.item.deadline { row["deadline"] = iso.string(from: deadline) }
            if let note = entry.directorNote { row["directorNote"] = note }
            if let closed = entry.closed { row["closed"] = closed.reason.rawValue }
            return row
        }
        guard let data = try? JSONSerialization.data(withJSONObject: rows, options: [.sortedKeys]) else { return "[]" }
        return String(decoding: data, as: UTF8.self)
    }

    /// The id an action names when no item has it.
    public static func missingItem(_ events: [RegistroEvent], in state: RegistroState) -> String? {
        for event in events {
            let id: String?
            switch event.change {
            case .answered(let item, _, _, _, _), .resolved(let item, _), .withdrawn(let item, _), .snoozed(let item, _),
                 .given(let item, _), .seen(let item, _), .closed(let item, _, _), .directorNote(let item, _),
                 .deadline(let item, _), .rescheduled(let item, _), .delivery(let item, _, _, _), .handed(let item, _, _, _),
                 .did(let item, _), .checked(let item, _), .ran(let item, _, _, _), .split(let item, _), .reopened(let item, _):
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

    /// What `item new` writes over what is there: the same question asked with
    /// other options while the person has it, or put it off, comes back as the new
    /// one (D206): the old is withdrawn, and the same item opens again.
    public static func over(_ events: [RegistroEvent], in state: RegistroState) -> [RegistroEvent] {
        guard events.count == 1, case .created(let item)? = events.first?.change, let at = events.first?.at,
              let entry = item.identityKey.flatMap({ state.current(identity: $0) }), let anew = item.askedAnew(over: entry),
              item.idempotencyKey.flatMap({ state.written(under: $0) }) == nil else { return events }
        return [RegistroEvent(at: at, .withdrawn(item: entry.item.id, by: "\(item.author), asked again with other options")),
                RegistroEvent(at: at, .created(anew))]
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
            return "\(id) already answered: \(answer)"
        }
        return echo.hasSuffix("(to the director)") ? "\(id) (to the director)" : id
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

    /// The Inbox as lines: the headline, the beat, then each section.
    public static func inboxText(_ inbox: RegistroInbox) -> String {
        var lines = [inbox.headline + (inbox.cantCheck ? " · can't check" : "")]
        for section in RegistroInbox.Section.allCases where section != .history {
            let rows = inbox.section(section)
            guard !rows.isEmpty else { continue }
            lines.append("")
            lines.append(section == .needsYou ? "NEEDS YOU" : section.rawValue.uppercased())
            for row in rows {
                var line = "  \(row.id)  \(row.title)  [\(row.project)]"
                if let phase = row.phase { line += "  \(phase.rawValue)" }
                if row.count > 1 { line += "  ×\(row.count)" }
                if row.delivery?.kind == .stuck { line += "  your answer did not arrive" }
                if row.directorUnseen { line += "  the director has not seen this" }
                lines.append(line)
            }
        }
        return lines.joined(separator: "\n")
    }
}

/// `--name value` pairs, repeated names kept in order, and bare flags.
struct Options {
    private var pairs: [(String, String)] = []
    private var flags: Set<String> = []

    init(_ args: [String]) {
        var i = 0
        while i < args.count {
            let arg = args[i]
            guard arg.hasPrefix("--") else { i += 1; continue }
            let name = String(arg.dropFirst(2))
            if i + 1 < args.count, !args[i + 1].hasPrefix("--") {
                pairs.append((name, args[i + 1]))
                i += 2
            } else {
                flags.insert(name)
                i += 1
            }
        }
    }

    func value(_ name: String) -> String? { pairs.last { $0.0 == name }?.1 }
    func values(_ name: String) -> [String] { pairs.filter { $0.0 == name }.map(\.1) }
    func flag(_ name: String) -> Bool { flags.contains(name) }
}

