// W1: replace with LampBoardCore (Menus.row): same words and same order as the Mac's row menu
import Foundation

/// One entry of a row's menu.
enum RowMenuItem: Equatable, Sendable {
    case open
    case openWithoutMarkingRead
    /// With the folder's name underneath when the person renamed the row, as on the Mac.
    case rename(folder: String?)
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
        case .rename(let folder): return folder.map { "Rename… (“\($0)” underneath)" } ?? "Rename…"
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
/// here, in the Mac's words and order (`Menus.row`): where it leads, a divider, then
/// Rename and Hide, then Quiet and More. Finder, VS Code, new sessions and project
/// rules stay on the Mac; «Open in the Hub» is «Open», since the app is the Hub.
struct RowMenu: Equatable, Sendable {
    /// Where the row leads; the view draws a divider after these.
    let open: [RowMenuItem]
    let main: [RowMenuItem]
    let quiet: [RowMenuItem]
    let more: [RowMenuItem]

    static func of(_ row: LightRow, muted: Bool, calm: Bool, focused: Bool, canMoveUp: Bool, canMoveDown: Bool) -> RowMenu {
        let main: [RowMenuItem] = [.rename(folder: row.alias == nil ? nil : row.primary.folderName), .hide]

        var quiet: [RowMenuItem] = [.dontAlert(on: muted)]
        // The Mac offers it on amber only; here also while it is on, so it can be turned off.
        if row.status == .awaiting || calm { quiet.append(.dontBlink(on: calm)) }
        quiet.append(.focus(on: focused))

        var more: [RowMenuItem] = [.openWithoutMarkingRead]
        if row.status == .idle { more.append(.markUnread) }
        if canMoveUp { more.append(.moveUp) }
        if canMoveDown { more.append(.moveDown) }
        return RowMenu(open: [.open], main: main, quiet: quiet, more: more)
    }
}
