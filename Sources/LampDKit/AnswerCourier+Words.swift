import Foundation
import LampBoardCore

/// What the agent reads.
extension AnswerCourier {

    /// What the agent reads: the item, the answer, and what to do with it.
    /// One that comes late says when it was given: the world may have moved since.
    public static func message(_ entry: RegistroState.Entry, now: Date? = nil, pictures: [String] = []) -> String? {
        let late = entry.closed.flatMap { closed -> String? in
            guard let now, now.timeIntervalSince(closed.at) > lateAfter else { return nil }
            return " It was given at \(ISO8601DateFormatter().string(from: closed.at)) and could not reach you before."
        } ?? ""
        if entry.closed?.reason == .undone {
            return "Undo from the person on \(entry.item.id) «\(Self.title(entry))». Put it back as it was; "
                + "if it cannot be put back, say why with lampd item note." + late + closing(entry.item.id)
        }
        guard entry.closed?.reason == .answered, let answer = entry.answer?.trimmed, !answer.isEmpty else { return nil }
        let said = entry.item.options.first { $0.id == answer }.map { "\($0.label) (option \($0.agentId))" } ?? answer
        let title = Self.title(entry)
        let with = pictures.isEmpty ? "" : "\nPictures: " + pictures.joined(separator: ", ")
        let stop = said.last.map { ".!?".contains($0) } == true ? "" : "."
        return "Answer from the person on \(entry.item.id) «\(title)»: \(said)\(stop) "
            + "Act on it; if it no longer applies, say so with lampd item note." + late + with
            + (entry.answeredTo(now ?? Date()).map { "\n" + $0 } ?? "") + closing(entry.item.id)
    }

    /// What every message of the person's ends with: how to answer it, how to say
    /// it is settled, and in which language.
    static func closing(_ id: String) -> String {
        "\nTo reply: lampd item say --item \(id) --text \"…\" (add --back if it is the person's turn again). "
            + "When it is settled: lampd item resolve --item \(id) --result \"what came of it\".\n"
            + "Reply in the language of their message."
    }

    /// A message of the person's in an item's conversation, or an answer taken back.
    static func note(_ message: ItemMessage, in entry: RegistroState.Entry, paths: LampDPaths) -> String {
        let id = entry.item.id
        if message.what == RequestDesk.outcomeWord { return "On \(id) «\(title(entry))»: \(message.text)\nThe whole is in lampd item show --item \(id)." }
        if message.what == RequestDesk.changedWord {
            return "The person answered \(id) «\(title(entry))» and it was not taken: \(message.text). "
                + "If the answer still matters, read that thing again and ask anew; what was judged before is in lampd item show --item \(id)."
        }
        if message.what == "takeback" {
            return "The person took their answer back on \(id) «\(title(entry))». Stop what it started and wait for the next one; "
                + "if something cannot be put back, say so." + closing(id)
        }
        if message.what == ItemMessage.withdrawn {
            return "The person withdrew \(id) «\(title(entry))»: it is closed for everyone, and is no yes and no no"
                + (message.text.isEmpty ? "." : ". They say: \(message.text)") + " Stop asking it. If it has to be decided, ask anew and say why."
        }
        if message.what == ItemMessage.askedBack {
            return "The person opened \(id) «\(title(entry))» again after withdrawing it: it is asked as it was. Wait for their answer." + closing(id)
        }
        let files = ItemFiles(paths: paths)
        let pictures = (message.files ?? []).compactMap { files.path(item: id, file: $0.id) }
        return "Message from the person on \(id) «\(title(entry))»: \(message.text)"
            + (pictures.isEmpty ? "" : "\nPictures: " + pictures.joined(separator: ", ")) + closing(id)
    }

    /// A delivery later than this says so to the agent.
    static let lateAfter: TimeInterval = 3600

    static func title(_ entry: RegistroState.Entry) -> String {
        Untrusted.line(entry.item.title)
    }

    /// What the agent an item is given to reads: the item, what it says, and
    /// what to do with it.
    public static func gift(_ entry: RegistroState.Entry) -> String {
        let item = entry.item
        var parts = ["From the person's Inbox, given to you: \(item.id) «\(title(entry))» [\(item.owner.project)]."]
        if let detail = item.detail?.trimmed.nilIfEmpty { parts.append("What it says. " + Untrusted.quoted(String(detail.prefix(2000)))) }
        if let step = item.step { parts.append("The step:\n" + Untrusted.fence(step)) }
        if let link = item.link { parts.append("The link: \(link.url)") }
        if let words = entry.giftWords { parts.append("They say: \(entry.thread[words].message.text)") }
        parts.append(item.kind == .problem
            ? "It leaves the Inbox when its check passes, not on your word."
            : "Decide it under the project's rules and write the decision in the Registro (lampd item new --kind decided); "
                + "if only the person can, ask them with lampd item new.")
        return parts.joined(separator: "\n")
    }
}
