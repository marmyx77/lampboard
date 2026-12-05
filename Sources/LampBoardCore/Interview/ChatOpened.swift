import Foundation

/// What `lampd team chat --json` answers (J2): where talking to a project's chief goes. While the
/// project's first conversation is open, that conversation, by its task: the Mac opens its page
/// rather than reading a line of text.
public struct ChatOpened: Codable, Sendable, Equatable {
    /// The standing chat's id, or the first conversation's task when talking goes there.
    public var chat: String
    /// Whom the person talks to.
    public var role: String
    /// The Registro item that holds it.
    public var item: String
    /// The open first conversation's task, when that is where talking goes; nil for the standing chat.
    public var interview: String?
    /// What lampd says of it, in words.
    public var text: String

    public init(chat: String, role: String, item: String, interview: String?, text: String) {
        (self.chat, self.role, self.item, self.interview, self.text) = (chat, role, item, interview, text)
    }

    /// The answer read from what lampd printed: one JSON object, else nil (an older lampd, or a refusal).
    public static func read(_ output: String) -> ChatOpened? {
        let trimmed = output.trimmingCharacters(in: .whitespacesAndNewlines)
        guard trimmed.hasPrefix("{") else { return nil }
        return try? JSONDecoder().decode(ChatOpened.self, from: Data(trimmed.utf8))
    }

    /// The project page's button to the chat (J4): it names whom the chat is with, the team's top
    /// role as its machine says it, «the chief» when that is its name. With no machine's word, a
    /// director, or a team of one role, is that one; else «the chief», as before.
    public static func talkLabel(_ team: TeamLive?) -> String {
        guard let role = primaryRole(team), role != "chief" else { return "Talk to the chief" }
        return "Talk to \(role)"
    }

    /// Whom the chat is with, as the machine sent it: its primary, a director, or a team's one role.
    static func primaryRole(_ team: TeamLive?) -> String? {
        team?.primary ?? team?.director ?? (team?.roles.count == 1 ? team?.roles.first?.slug : nil)
    }

    /// The top role when its machine says it is paused, or pausing: nothing runs it, so a welcome
    /// asked of it is let go and the chat stays unread (a team added paused). Nil when it may run,
    /// or when the machine does not say.
    public static func pausedPrimary(_ team: TeamLive?) -> String? {
        guard let role = primaryRole(team), let life = team?.roles.first(where: { $0.slug == role })?.life else { return nil }
        return [RoleState.paused.rawValue, RoleState.pausing.rawValue].contains(life) ? role : nil
    }

    /// Whether «The new roles are paused» still says something true of `team`: one of its roles is
    /// paused, or pausing. A team not heard of yet keeps the note; one whose roles were all resumed,
    /// one by one or at once, drops it (05/12, item 81: it stayed after «Resume front-desk»).
    public static func anyPaused(_ team: TeamLive?) -> Bool {
        guard let team else { return true }
        return team.roles.contains { [RoleState.paused.rawValue, RoleState.pausing.rawValue].contains($0.life) }
    }

    /// What «Talk» says in place of opening a chat nobody would read, with Resume beside it.
    public static func pausedWords(_ role: String) -> String {
        "\(role) is paused: nothing runs it, so it would not read the chat. Resume it, and it greets you there."
    }

    /// The JSON line lampd prints.
    public var json: String {
        let encoder = JSONEncoder()
        encoder.outputFormatting = [.sortedKeys, .withoutEscapingSlashes]
        return (try? encoder.encode(self)).map { String(decoding: $0, as: UTF8.self) } ?? "{}"
    }
}

extension RegistroInboxJSON.RowPayload {
    /// The first conversation a row opens, by its task, when it is one waiting on the person (J2).
    public var opensInterview: String? { facts?.interview }
}

extension RegistroInbox {
    /// A first conversation's own item, written by `lampd interview start`, waiting on the person.
    static func item(_ entry: RegistroState.Entry, isFirstConversationOf context: Context) -> Bool {
        entry.item.source.via == PersonsWords.firstTask && context.interview(entry) != nil
    }

    /// A first conversation that waits on the person, questions or a proposal (J2): To do, and its
    /// row opens the conversation, where they answer, never the item's page.
    static func firstConversation(_ row: inout Row, _ entry: RegistroState.Entry, _ context: Context) {
        guard entry.isOpen, entry.archive == nil, item(entry, isFirstConversationOf: context) else { return }
        row.facts?.interview = context.interview(entry)
        row.place = ItemPlace(ItemAsk.of(entry.item), .todo, .decide)
        if row.section != .needsYou { row.section = .needsYou; row.mark = .amber }
    }
}
