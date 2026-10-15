// W1: replace with LampBoardCore (Menus.row): same words and same order as the Mac's row menu
import Foundation

/// One entry of a row's menu.
enum RowMenuItem: Equatable, Sendable {
    case open
    case openWithoutMarkingRead
    case rename
    case hide
    case dontAlert(on: Bool)
    case dontBlink(on: Bool)
    case focus(on: Bool)
    case markUnread
    case moveUp
    case moveDown

    var title: String {
        switch self {
        case .open: return "Open"
        case .openWithoutMarkingRead: return "Open without marking as read"
        case .rename: return "Rename…"
        case .hide: return "Hide"
        case .dontAlert: return "Don't alert me"
        case .dontBlink: return "Don't blink"
        case .focus: return "Focus on this session"
        case .markUnread: return "Mark as unread"
        case .moveUp: return "Move up"
        case .moveDown: return "Move down"
        }
    }

    var isChecked: Bool {
        switch self {
        case .dontAlert(let on), .dontBlink(let on), .focus(let on): return on
        default: return false
        }
    }
}

/// The row's menu for the phone's first version: the Mac's entries that make sense
/// here, in the Mac's words and order. Finder, VS Code and new sessions stay on the Mac.
struct RowMenu: Equatable, Sendable {
    let main: [RowMenuItem]
    let quiet: [RowMenuItem]
    let more: [RowMenuItem]

    static func of(_ row: LightRow, muted: Bool, calm: Bool, focused: Bool, canMoveUp: Bool, canMoveDown: Bool) -> RowMenu {
        var main: [RowMenuItem] = [.open]
        if row.status == .ready { main.append(.openWithoutMarkingRead) }
        main += [.rename, .hide]

        var quiet: [RowMenuItem] = [.dontAlert(on: muted)]
        if row.status == .awaiting || calm { quiet.append(.dontBlink(on: calm)) }
        quiet.append(.focus(on: focused))

        var more: [RowMenuItem] = []
        if row.status == .idle && row.count == 1 { more.append(.markUnread) }
        if canMoveUp { more.append(.moveUp) }
        if canMoveDown { more.append(.moveDown) }
        return RowMenu(main: main, quiet: quiet, more: more)
    }
}
