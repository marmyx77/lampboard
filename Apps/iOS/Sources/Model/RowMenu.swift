import Foundation
import LampBoardCore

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
    // The actions on the row's machine (W3, D179), with the action key.
    case moveHere
    case startHere
    case endSession
    case dismiss
    case message
    case mention
    case files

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
        case .moveHere: return "Move to LampBoard…"
        case .startHere: return "Start a new session in this folder"
        case .endSession: return "End session…"
        case .dismiss: return "Remove from the list"
        case .message: return "Send a message…"
        case .mention: return "Mention in…"
        case .files: return "Files"
        }
    }

    var isChecked: Bool {
        switch self {
        case .dontAlert(let on), .dontBlink(let on), .focus(let on): return on
        default: return false
        }
    }
}

/// The row's menu: the Mac's own (`Menus.row` of the Core), in its words and
/// order — where it leads, a divider, Rename and Hide, then Quiet and More — kept
/// to the entries a phone can do. Finder, VS Code, new sessions and project rules
/// stay on the Mac; «Open in the Hub» is «Open», since the app is the Hub.
struct RowMenu: Equatable, Sendable {
    /// Where the row leads; the view draws a divider after these.
    let open: [RowMenuItem]
    let main: [RowMenuItem]
    let quiet: [RowMenuItem]
    let more: [RowMenuItem]

    /// What the row's machine lets the phone do there (W3): `nil` for a source that
    /// takes no actions (the demo), as before.
    struct Acting: Equatable, Sendable {
        /// The machine keeps the person's choices (`lampd`): a row can be taken off.
        var canDismiss: Bool
        /// *Send messages* is on where the Mac keeps it (W5; on where nothing says).
        var sendsMessages = true
    }

    static func of(_ row: LightRow, muted: Bool, calm: Bool, focused: Bool, canMoveUp: Bool, canMoveDown: Bool,
                   acting: Acting? = nil) -> RowMenu {
        let primary = row.primary
        // The Mac's own conditions (D135, D168): a conversation in VS Code can move;
        // a session with a process can end.
        let movable = acting != nil && row.count == 1 && primary.entrypoint == MoveHere.editorEntrypoint
            && primary.surface != "background"
        let state = RowMenuState(
            isRemote: true, compact: false, alias: row.alias, folder: row.primary.folderName, status: row.status,
            isHidden: false, isCalm: calm, isMuted: muted, isFocused: focused, notificationsEnabled: true,
            hostsNewConversation: false, repository: nil, pinned: [], attachCommand: nil, modelOffer: nil,
            canMoveHere: movable, canEnd: acting != nil && row.count == 1
        )
        var open: [RowMenuItem] = [], main: [RowMenuItem] = [], quiet: [RowMenuItem] = [], more: [RowMenuItem] = []
        for entry in Menus.row(state) {
            switch entry {
            case .item(.sessionView, _, _, _, _):
                open.append(.open)
            case .item(.moveHere, _, _, _, _):
                open.append(.moveHere)
            case .item(.newSessionHere, _, _, _, _) where acting != nil:
                open.append(.startHere)
            case .item(.endSession, _, _, _, _):
                open.append(.endSession)
            case .item(.rename, _, _, _, _):
                main.append(.rename(folder: row.alias == nil ? nil : row.primary.folderName))
            case .item(.hide, _, _, _, _):
                main.append(.hide)
            case .submenu("Quiet", let entries):
                for inner in entries {
                    switch inner {
                    case .item(.dontAlert, _, let checked, _, _): quiet.append(.dontAlert(on: checked))
                    case .item(.dontBlink, _, let checked, _, _): quiet.append(.dontBlink(on: checked))
                    case .item(.focus, _, let checked, _, _): quiet.append(.focus(on: checked))
                    default: break
                    }
                }
                // The Mac offers it on amber only; here also while it is on, so it can be turned off.
                if calm, !quiet.contains(.dontBlink(on: true)) {
                    quiet.insert(.dontBlink(on: true), at: min(1, quiet.count))
                }
            case .submenu("More", let entries):
                for inner in entries {
                    switch inner {
                    case .item(.peek, _, _, _, _): more.append(.openWithoutMarkingRead)
                    case .item(.markUnread, _, _, _, _): more.append(.markUnread)
                    case .item(.moveUp, _, _, _, _) where canMoveUp: more.append(.moveUp)
                    case .item(.moveDown, _, _, _, _) where canMoveDown: more.append(.moveDown)
                    default: break
                    }
                }
                // What the phone adds, on a machine that acts: the files beside the
                // session, a message into its box, its name into another's terminal,
                // and the row taken off where the machine keeps it (L.B13, H1.6-4, H1.6-7, H1.7-1).
                if acting != nil {
                    more.append(.files)
                    if row.count == 1, acting?.sendsMessages != false { more += [.message, .mention] }
                }
                if acting?.canDismiss == true { more.append(.dismiss) }
            default:
                break
            }
        }
        return RowMenu(open: open, main: main, quiet: quiet, more: more)
    }
}
