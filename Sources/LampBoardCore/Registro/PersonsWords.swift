import Foundation

/// What a card says of an item `lampd` makes on the person's behalf (J4): their own words, or a
/// plain line, never the brief its agent is given with it. The brief stays the item's detail,
/// where its agent reads it (`lampd item show`, the wake's words); a card does not show it.
public enum PersonsWords {

    /// `lampd interview start`: its detail is the first-task brief; its source, what the person
    /// typed, or the plain line of the way they chose («Ask me a few questions»).
    public static let firstTask = "lampd interview start"
    /// `lampd team chat`: the chat's own item carries the prompt its chief is given.
    public static let chat = "lampd team chat"
    /// The chat's own item, by its id: a suggestion made a task is not it.
    public static let chatItem = "chat-"

    /// The card's words for an item: nil when its title says it all.
    public static func body(_ item: RegistroItem) -> String? {
        guard item.author == "you" else { return item.detail }
        switch item.source.via {
        case firstTask: return item.source.text.trimmed.nilIfEmpty
        case chat where item.id.hasPrefix(chatItem): return nil
        default: return item.detail
        }
    }
}
