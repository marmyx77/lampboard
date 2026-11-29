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

    /// The chosen conversation's menu.
    public static func session(_ state: RowMenuState?) -> [Line] {
        guard let state else { return [Line(.heading(noSession))] }
        return offered(conversation(state), among: conversation(everything(state)), why: { reason($0, state) })
    }

    /// One conversation's own menu: what its row's holds that is the
    /// conversation's and not its project's.
    static func conversation(_ state: RowMenuState) -> [MenuEntry] {
        var entries: [MenuEntry] = [.item(.sessionView, "Open in the Hub")]
        if let elsewhere = state.elsewhere { entries.append(.item(.open, "Show in \(elsewhere)")) }
        if state.canMoveHere { entries.append(.item(.moveHere, "Move to LampBoard…")) }
        if state.canFork { entries += Menus.starts([.fork], accounts: state.accounts, form: false) }
        if state.hostsNewConversation { entries.append(.item(.newConversation, "New conversation in VS Code")) }
        if state.canEnd { entries.append(.item(.endSession, "End session…")) }
        entries += [.divider, .item(.rename, "Rename…"),
                    .submenu("Quiet", [.item(.focus, "Focus on this session", checked: state.isFocused)])]
        var more: [MenuEntry] = [.item(.peek, "Open without marking as read")]
        if state.status == .idle { more.append(.item(.markUnread, "Mark as unread")) }
        more += [.item(.moveUp, "Move up"), .item(.moveDown, "Move down")]
        if let attach = state.attachCommand { more.append(.item(.copyAttach, "Copy “\(attach)”")) }
        if let offer = state.modelOffer { more.append(.item(.toggleModel, offer)) }
        entries += [.submenu("More", more), .divider, .item(.removeRow, "Remove this row")]
        return entries
    }

    /// What the menu bar knows of a project.
    public struct Project: Sendable, Equatable {
        public let host: String?
        public let accounts: [NewSession.Account]
        public let conversations: [(id: String, name: String)]
        public let hasTeam: Bool
        public let teamIsStopped: Bool
        /// The machine a stop is sent to: none for a team of this Mac, whose
        /// sessions are the person's to end.
        public let teamHost: String?
        public let teamHostIsConnected: Bool
        public let isAttached: Bool

        public init(host: String?, accounts: [NewSession.Account], conversations: [(id: String, name: String)], hasTeam: Bool,
                    teamIsStopped: Bool, teamHost: String?, teamHostIsConnected: Bool, isAttached: Bool) {
            self.host = host
            self.accounts = accounts
            self.conversations = conversations
            self.hasTeam = hasTeam
            self.teamIsStopped = teamIsStopped
            self.teamHost = teamHost
            self.teamHostIsConnected = teamHostIsConnected
            self.isAttached = isAttached
        }

        public static func == (a: Project, b: Project) -> Bool {
            a.host == b.host && a.accounts == b.accounts && a.conversations.map(\.id) == b.conversations.map(\.id)
                && a.conversations.map(\.name) == b.conversations.map(\.name) && a.hasTeam == b.hasTeam
                && a.teamIsStopped == b.teamIsStopped && a.teamHost == b.teamHost
                && a.teamHostIsConnected == b.teamHostIsConnected && a.isAttached == b.isAttached
        }
    }

    /// What a project's entry does, beside the starts.
    public enum ProjectAct: Equatable, Sendable {
        case start(StartPlan), newSessionHere
        case open(String)
        case resumePast, page, team, addTeam, changeTeam, howTeamWorks, stopTeam, resumeTeam, remove, keep
    }

    public struct ProjectLine: Sendable, Equatable {
        public enum Shape: Sendable, Equatable { case item(ProjectAct, String), divider, submenu(String, [ProjectLine]), heading(String) }
        public let shape: Shape
        public let why: String?
        public init(_ shape: Shape, why: String? = nil) {
            self.shape = shape
            self.why = why
        }
        public var title: String {
            switch shape {
            case .item(_, let title), .submenu(let title, _), .heading(let title): return title
            case .divider: return ""
            }
        }
    }

    /// The chosen project's menu, in the order of its own.
    public static func project(_ project: Project?) -> [ProjectLine] {
        guard let project else { return [ProjectLine(.heading(noProject))] }
        var lines = starts(Menus.starts([.keepsRunning, .endsWhenClosed], accounts: project.accounts, on: project.host))
        lines += project.conversations.map { ProjectLine(.item(.open($0.id), "Open “\($0.name)”")) }
        lines.append(ProjectLine(.item(.resumePast, "Resume a past conversation…")))
        lines.append(ProjectLine(.divider))
        lines.append(ProjectLine(.item(.page, "Project page")))
        lines.append(ProjectLine(.item(.team, "Team")))
        if project.hasTeam {
            lines.append(ProjectLine(.item(.changeTeam, "Change team…")))
            lines.append(ProjectLine(.item(.howTeamWorks, "How the team works")))
            let why = stopRefusal(project)
            lines.append(project.teamIsStopped ? ProjectLine(.item(.resumeTeam, "Resume this team"), why: why)
                                               : ProjectLine(.item(.stopTeam, "Stop this team…"), why: why))
        } else {
            lines.append(ProjectLine(.item(.addTeam, "Add a team…")))
        }
        lines.append(ProjectLine(.divider))
        lines.append(project.isAttached ? ProjectLine(.item(.remove, "Remove from Projects…")) : ProjectLine(.item(.keep, "Keep in Projects")))
        return lines
    }

    private static func stopRefusal(_ project: Project) -> String? {
        guard let host = project.teamHost else { return "Its team runs on this Mac: end its sessions" }
        return project.teamHostIsConnected ? nil : "\(host) is not connected"
    }

    private static func starts(_ entries: [MenuEntry]) -> [ProjectLine] {
        entries.map { entry in
            switch entry {
            case .item(.start(let plan), let title, _, _, _): return ProjectLine(.item(.start(plan), title))
            case .item(_, let title, _, _, _): return ProjectLine(.item(.newSessionHere, title))
            case .submenu(let title, let inner): return ProjectLine(.submenu(title, starts(inner)))
            case .heading(let title): return ProjectLine(.heading(title))
            case .divider: return ProjectLine(.divider)
            }
        }
    }

    // MARK: - A menu with what it cannot do

    /// The same conversation, if it could do everything: what the menu bar lists.
    static func everything(_ s: RowMenuState) -> RowMenuState {
        RowMenuState(isRemote: s.isRemote, compact: s.compact, alias: s.alias, folder: s.folder, status: s.status,
                     isHidden: s.isHidden, isCalm: s.isCalm, isMuted: s.isMuted, isFocused: s.isFocused, notificationsEnabled: true,
                     hostsNewConversation: true, repository: s.repository, pinned: s.pinned, attachCommand: s.attachCommand,
                     modelOffer: s.modelOffer, canMoveHere: true, elsewhere: s.elsewhere, canEnd: true, canFork: true,
                     accounts: s.accounts)
    }

    private static func reason(_ command: MenuCommand, _ state: RowMenuState) -> String? {
        switch command {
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
