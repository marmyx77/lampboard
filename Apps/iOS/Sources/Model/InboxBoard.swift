import Foundation
import LampBoardCore

/// One button under an Inbox row: an option of the item, or what the phone
/// itself offers (tomorrow, done, clear). Worked out without SwiftUI.
struct InboxButton: Equatable, Identifiable {
    enum Kind: Equatable {
        case option(String)
        case snooze
        case done
        case clear
        case acceptUnverified
        /// «I did it», the item's own check asked now.
        case did
        case undo
        /// Nothing is sent: a page in the browser, the owner's conversation.
        case link(URL)
        case open(String)
    }

    let kind: Kind
    let label: String
    /// The true default: drawn as the one to press (amber), never an only-you option.
    let prominent: Bool
    /// A step only the person can take (I1): never first, and said.
    let onlyYou: Bool

    var id: String {
        switch kind {
        case .option(let id): return "option.\(id)"
        case .snooze: return "snooze"
        case .done: return "done"
        case .clear: return "clear"
        case .acceptUnverified: return "acceptUnverified"
        case .did: return "did"
        case .undo: return "undo"
        case .link: return "link"
        case .open: return "open"
        }
    }

    /// What the button says: an only-you option marked, and the default in
    /// words, never by colour alone (P3).
    var title: String { onlyYou ? "\(label) · only you" : prominent ? "\(label) (default)" : label }

    /// The verb sent to the machine; nil for what only opens something.
    var verb: RegistroAction.Verb? {
        switch kind {
        case .option: return .answer
        case .snooze: return .snooze
        case .done: return .done
        case .clear: return .clear
        case .acceptUnverified: return .acceptUnverified
        case .did: return .did
        case .undo: return .undo
        case .link, .open: return nil
        }
    }

    var option: String? {
        if case .option(let id) = kind { return id }
        return nil
    }

    /// What the row says once the machine took it, before it leaves.
    var doneText: String {
        switch kind {
        case .option: return "Answered: \(label)"
        case .snooze: return "Until tomorrow 9:00"
        case .done: return "Done"
        case .clear: return "Cleared"
        case .acceptUnverified: return "Accepted unverified"
        case .did: return "Checking…"
        case .undo: return "Undone"
        case .link, .open: return ""
        }
    }

    /// A snoozed row is hidden until then; every other gesture closes it, into History.
    var leavesForHistory: Bool { kind != .snooze }

    /// Asked of a check: the row stays until the machine says what it said.
    var stays: Bool { kind == .did }

    /// The buttons of a row, in order (I1): the true default first, then the
    /// other options, an only-you option never first; what moves a row with no
    /// options forward; then tomorrow, then Done for a question with no options;
    /// Clear, Undo or Accept unverified in FYI. Tomorrow is never the only one
    /// of a broken row: with nothing to do, it has none (a swipe still puts it off).
    static func buttons(for row: RegistroInboxJSON.RowPayload) -> [InboxButton] {
        var out: [InboxButton] = []
        let snooze = InboxButton(kind: .snooze, label: "Tomorrow 9:00", prominent: false, onlyYou: false)
        switch row.section {
        case "needsYou", "broken":
            let options = row.options ?? []
            let safe = options.filter { !$0.onlyYou }
            let ordered = safe.filter(\.recommended) + safe.filter { !$0.recommended }
            out += ordered.map { InboxButton(kind: .option($0.id), label: $0.label, prominent: $0.recommended, onlyYou: false) }
            let onlyYou = options.filter(\.onlyYou).map {
                InboxButton(kind: .option($0.id), label: $0.label, prominent: false, onlyYou: true)
            }
            // Only-you options alone: tomorrow goes first, so none of them is.
            if out.isEmpty && !onlyYou.isEmpty {
                out.append(snooze)
                out += onlyYou
            } else {
                out += onlyYou
                out.append(snooze)
            }
            let did = row.facts?.verbs.contains(RegistroAction.Verb.did.rawValue) == true && row.kind != ItemKind.question.rawValue
            if row.section == "needsYou", options.isEmpty, !did {
                out.append(InboxButton(kind: .done, label: "Done", prominent: false, onlyYou: false))
            }
            var forward: [InboxButton] = []
            if options.isEmpty, did {
                let asked = row.facts?.check?.asked != nil
                forward.append(InboxButton(kind: .did, label: asked ? "Checking…" : "I did it", prominent: false, onlyYou: false))
            }
            if let link = row.facts?.link, let address = link.address {
                forward.append(InboxButton(kind: .link(address), label: link.label, prominent: false, onlyYou: false))
            }
            if row.section == "broken", let session = row.facts?.session, session.live {
                forward.append(InboxButton(kind: .open(session.id), label: "Open session", prominent: false, onlyYou: false))
            }
            if row.section == "broken" { out = forward.isEmpty ? out.filter { $0.kind != .snooze } : forward + out }
            else { out = forward.filter { $0.kind == .did } + out + forward.filter { $0.kind != .did } }
        case "fyi":
            let unverified = row.kind == "delivered" && row.verified != true
            if row.facts?.verbs.contains(RegistroAction.Verb.undo.rawValue) == true {
                out.append(InboxButton(kind: .undo, label: "Undo", prominent: false, onlyYou: false))
            }
            out.append(InboxButton(kind: unverified ? .acceptUnverified : .clear,
                                   label: unverified ? "Accept unverified" : "Clear", prominent: false, onlyYou: false))
        default:
            break
        }
        return out
    }
}

/// The number on the Inbox tab: what needs the person and what is broken, red
/// when anything is broken.
struct InboxBadge: Equatable {
    let count: Int
    let red: Bool

    /// Counted from the rows, so an answer just given lowers it at once. A
    /// Broken row that is back (watching) is not broken any more (as the Core counts).
    static func of(_ payload: RegistroInboxJSON.Payload?) -> InboxBadge? {
        guard let rows = payload?.rows else { return nil }
        let needs = rows.filter { $0.section == "needsYou" }.count
        let broken = rows.filter { $0.section == "broken" && $0.phase != "back" }.count
        guard needs + broken > 0 else { return nil }
        return InboxBadge(count: needs + broken, red: broken > 0)
    }
}

/// The Inbox as the phone holds it between two reads of the machines: the page
/// they sent, and what the person just did to a row (sending, taken, refused).
/// An answer the machine took shows at once and leaves for History without
/// waiting for the next read, which then confirms it (28/11: an answer reached
/// the node in seconds and the phone said nothing until much later).
struct InboxBoard: Equatable {
    enum RowState: Equatable {
        case sending
        case taken(String)
        case failed(String)
    }

    /// A row that left on the phone, before any read could say so.
    struct Left: Equatable {
        /// Counted in moves, not time: the demo's clock can stand still.
        let move: Int
        let toHistory: Bool
        let at: Date
    }

    private(set) var payload: RegistroInboxJSON.Payload?
    /// Whether the machines have been asked at least once.
    private(set) var loadedOnce = false
    private(set) var states: [String: RowState] = [:]
    /// The rows that left here, and the count of moves so far: a read asked
    /// before a row left does not bring it back.
    private(set) var left: [String: Left] = [:]
    private(set) var moves = 0

    var badge: InboxBadge? { InboxBadge.of(payload) }

    func state(_ id: String) -> RowState? { states[id] }

    /// A fresh read, asked when `moves` was `askedAt`. A row that left here
    /// after that stays gone; one that left before is the machine's to show. A
    /// row still on its way keeps saying so; a refusal or an answer just taken
    /// stay with their row while the machine still shows it open.
    mutating func loaded(_ payload: RegistroInboxJSON.Payload?, askedAt: Int) {
        left = left.filter { $0.value.move > askedAt }
        var payload = payload
        for (id, gone) in left { payload = Self.without(id, toHistory: gone.toHistory, now: gone.at, in: payload) }
        self.payload = payload
        loadedOnce = true
        let open = Set((payload?.rows ?? []).filter { $0.section != "history" }.map(\.id))
        states = states.filter { id, state in state == .sending || open.contains(id) }
    }

    mutating func sending(_ id: String) { states[id] = .sending }

    /// Taken, and the row stays: what came of it is the machine's to say.
    mutating func settled(_ id: String) { states[id] = nil }

    mutating func taken(_ id: String, _ text: String) { states[id] = .taken(text) }

    mutating func failed(_ id: String, _ why: String) { states[id] = .failed(why) }

    /// The row leaves: into History (answered, done, cleared), or out of sight
    /// until tomorrow (snoozed). The counts and the headline go with it.
    mutating func leave(_ id: String, toHistory: Bool, now: Date) {
        states[id] = nil
        moves += 1
        left[id] = Left(move: moves, toHistory: toHistory, at: now)
        payload = Self.without(id, toHistory: toHistory, now: now, in: payload)
    }

    private static func without(_ id: String, toHistory: Bool, now: Date,
                                in payload: RegistroInboxJSON.Payload?) -> RegistroInboxJSON.Payload? {
        guard var payload, let index = payload.rows.firstIndex(where: { $0.id == id }),
              payload.rows[index].section != "history" else { return payload }
        var row = payload.rows.remove(at: index)
        if row.section == "needsYou" || (row.section == "broken" && row.deadline != nil) {
            payload.needsYou = max(0, payload.needsYou - 1)
        }
        if row.section == "broken", row.phase != "back" { payload.broken = max(0, payload.broken - 1) }
        if toHistory {
            row.section = "history"
            row.mark = "grey"
            row.time = now
            row.deadline = nil
            let at = payload.rows.firstIndex { $0.section == "history" } ?? payload.rows.endIndex
            payload.rows.insert(row, at: at)
        }
        payload.headline = headline(needsYou: payload.needsYou, broken: payload.broken)
        return payload
    }

    /// As the machines write it (`RegistroInboxJSON.merge`).
    static func headline(needsYou: Int, broken: Int) -> String {
        var parts: [String] = []
        if needsYou > 0 { parts.append("\(needsYou) need\(needsYou == 1 ? "s" : "") you") }
        if broken > 0 { parts.append("\(broken) broken") }
        return parts.isEmpty ? "Nothing waits for you" : parts.joined(separator: " · ")
    }
}
