import Foundation

/// The menu bar's Session and Project (D194): the chosen conversation's own menu
/// and the chosen project's, the same entries in the same order, with the ones
/// it cannot do now there too, disabled, saying why.
///
/// One function each, so that the builder of a menu can change without the menu
/// bar knowing.
public enum SelectionMenus {

    /// An entry of a menu and why it cannot be chosen, when it cannot.
    public struct Line: Sendable, Equatable {
        public let entry: MenuEntry
        public let why: String?
        public let inner: [Line]

        public init(_ entry: MenuEntry, why: String? = nil, inner: [Line] = []) {
            self.entry = entry
            self.why = why
            self.inner = inner
        }

        public var command: MenuCommand? { if case .item(let command, _, _, _, _) = entry { return command } else { return nil } }
        public var title: String {
            switch entry {
            case .item(_, let title, _, _, _), .submenu(let title, _), .heading(let title): return title
            case .divider: return ""
            }
        }
    }

    public static let noSession = "No conversation is chosen in the Hub"
    public static let noProject = "No project is chosen in the Hub"

    /// The chosen conversation's menu: `Menus.conversation`, whole.
    public static func session(_ state: RowMenuState?, isDirector: Bool = false) -> [Line] {
        guard let state else { return [Line(.heading(noSession))] }
        return offered(Menus.conversation(state, isDirector: isDirector), among: Menus.conversation(everything(state)),
                       why: { reason($0, state, isDirector: isDirector) })
    }

    /// The chosen project's menu: `Menus.project`, as its row in the column has it.
    /// What cannot be chosen says so in its own words; a place at an end says which.
    public static func project(_ state: ProjectMenuState?) -> [Line] {
        guard let state else { return [Line(.heading(noProject))] }
        let entries = Menus.project(state)
        return offered(entries, among: entries, why: place)
    }

    // MARK: - A menu with what it cannot do

    /// The same conversation, if it could do everything: what the menu bar lists.
    static func everything(_ s: RowMenuState) -> RowMenuState {
        RowMenuState(isRemote: s.isRemote, compact: s.compact, alias: s.alias, folder: s.folder, status: s.status,
                     isHidden: s.isHidden, isCalm: s.isCalm, isMuted: s.isMuted, isFocused: s.isFocused, notificationsEnabled: true,
                     hostsNewConversation: true, repository: s.repository, pinned: s.pinned, attachCommand: s.attachCommand,
                     modelOffer: s.modelOffer, canMoveHere: true, elsewhere: s.elsewhere, canEnd: true, canFork: true,
                     accounts: s.accounts, startsIn: s.startsIn)
    }

    /// Why a place cannot be left upwards or downwards.
    private static func place(_ command: MenuCommand) -> String? {
        switch command {
        case .moveUp: return "It is the first"
        case .moveDown: return "It is the last"
        default: return nil
        }
    }

    private static func reason(_ command: MenuCommand, _ state: RowMenuState, isDirector: Bool) -> String? {
        switch command {
        case .moveUp, .moveDown: return isDirector ? "A team's manager stays first" : place(command)
        case .moveHere: return state.elsewhere == nil ? "It runs in LampBoard already" : "Only a conversation in VS Code, between two turns, can move"
        case .endSession: return "LampBoard cannot end a session there"
        case .newConversation: return "Its folder is not open in VS Code"
        case .start: return "Only a conversation of Claude Code can be forked"
        default: return nil
        }
    }

    /// `full`, with what `now` does not offer disabled.
    static func offered(_ now: [MenuEntry], among full: [MenuEntry], why: (MenuCommand) -> String?) -> [Line] {
        full.map { entry in
            switch entry {
            case .item(let command, let title, let checked, let enabled, let shortcut):
                if let found = now.first(where: { if case .item(command, _, _, _, _) = $0 { return true } else { return false } }) {
                    if case .item(_, _, _, false, _) = found { return Line(found, why: why(command)) }
                    return Line(found)
                }
                return Line(.item(command, title, checked: checked, enabled: false, shortcut: shortcut), why: enabled ? why(command) : nil)
            case .submenu(let title, let inner):
                var mine: [MenuEntry] = []
                for case .submenu(let named, let entries) in now where named == title { mine = entries }
                return Line(entry, inner: offered(mine, among: inner, why: why))
            case .divider, .heading:
                return Line(entry)
            }
        }
    }
}
