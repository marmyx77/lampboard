import Foundation

/// What a project's menu needs to know (P1): the same for a project with
/// conversations and for one without.
public struct ProjectMenuState: Equatable, Sendable {

    /// One live conversation of the project, as its line calls it.
    public struct Conversation: Equatable, Sendable {
        public let id: String
        public let name: String
        public let isDirector: Bool

        public init(id: String, name: String, isDirector: Bool = false) {
            self.id = id
            self.name = name
            self.isDirector = isDirector
        }
    }

    public enum Team: Equatable, Sendable {
        case none
        case running(DisabledReason.TeamReach)
        case stopped(DisabledReason.TeamReach)
    }

    /// The machine it is on, nil for this Mac.
    public var host: String?
    public var accounts: [NewSession.Account]
    /// The mode Settings start a session in (D169, D202).
    public var startsIn = NewSession.Permissions.auto
    public var conversations: [Conversation]
    public var team: Team
    /// Kept in Projects: otherwise it is there because a session runs in it.
    public var isAttached: Bool
    /// The name the person gave it, and the folder's own.
    public var alias: String?
    public var folder: String
    public var isHidden: Bool
    public var isMuted: Bool
    public var isCalm: Bool
    /// Something in it blinks now.
    public var blinks: Bool
    public var notificationsEnabled: Bool
    public var canMoveUp: Bool
    public var canMoveDown: Bool
    public var repository: String?
    public var pinned: [String]
    /// Closed with one conversation, its window in VS Code takes another (P1).
    public var hostsNewConversation: Bool

    public init(host: String? = nil, accounts: [NewSession.Account] = [], conversations: [Conversation] = [], team: Team = .none,
                isAttached: Bool, alias: String? = nil, folder: String, isHidden: Bool = false, isMuted: Bool = false,
                isCalm: Bool = false, blinks: Bool = false, notificationsEnabled: Bool = true, canMoveUp: Bool = false,
                canMoveDown: Bool = false, repository: String? = nil, pinned: [String] = [], hostsNewConversation: Bool = false) {
        self.host = host
        self.accounts = accounts
        self.conversations = conversations
        self.team = team
        self.isAttached = isAttached
        self.alias = alias
        self.folder = folder
        self.isHidden = isHidden
        self.isMuted = isMuted
        self.isCalm = isCalm
        self.blinks = blinks
        self.notificationsEnabled = notificationsEnabled
        self.canMoveUp = canMoveUp
        self.canMoveDown = canMoveDown
        self.repository = repository
        self.pinned = pinned
        self.hostsNewConversation = hostsNewConversation
    }
}

extension Menus {

    /// A project's menu in the Hub (the mock's `projMenu`), on the right click and
    /// on its «…», with or without conversations: what starts in it, what runs in
    /// it, its page and its team, its name and its quiet, and Projects last. What
    /// is done to one conversation is in that conversation's own menu.
    public static func project(_ state: ProjectMenuState) -> [MenuEntry] {
        var entries = starts([.keepsRunning, .endsWhenClosed], accounts: state.accounts, on: state.host, startsIn: state.startsIn)
        for one in state.conversations.filter(\.isDirector) + state.conversations.filter({ !$0.isDirector }) {
            entries.append(.item(.openConversation(one.id), ActionName.open(one.name)))
        }
        entries += [.item(.resumePast, ActionName.resumePast.label), .divider,
                    .item(.projectPage, ActionName.projectPage.label), .item(.team, ActionName.team.label)]
        entries += team(state.team)
        entries.append(.item(.rename, renaming(alias: state.alias, folder: state.folder)))
        // Hidden, it is in the zone «Hidden» until the person brings it back: the same switch, said as what it does.
        entries.append(.item(.hide, state.isHidden ? ActionName.show.label : ActionName.hide.label))
        var quiet: [MenuEntry] = []
        if state.notificationsEnabled { quiet.append(.item(.dontAlert, ActionName.dontAlert.label, checked: state.isMuted)) }
        if state.blinks || state.isCalm { quiet.append(.item(.dontBlink, ActionName.dontBlink.label, checked: state.isCalm)) }
        if !quiet.isEmpty { entries.append(.submenu(ActionName.quiet.label, quiet)) }
        var more: [MenuEntry] = [.item(.moveUp, ActionName.moveUp.label, enabled: state.canMoveUp),
                                 .item(.moveDown, ActionName.moveDown.label, enabled: state.canMoveDown)]
        if state.hostsNewConversation { more.append(.item(.newConversation, ActionName.newInVSCode.label)) }
        if state.host == nil { more.append(.item(.revealInFinder, ActionName.revealInFinder.label)) }
        if state.host == nil { more += rules(repository: state.repository, pinned: state.pinned) }
        entries += [.submenu(ActionName.more.label, more), .divider]
        entries.append(state.isAttached ? .item(.removeFromProjects, ActionName.removeFromProjects.label)
                                        : .item(.keepInProjects, ActionName.keepInProjects.label))
        return entries
    }

    /// One conversation's menu (the mock's `rowMenu`): the panel's line, the Hub's
    /// child and header, and the project page's nodes. What is stored by folder
    /// (Hide, Don't alert me) and what starts in it are the project's.
    public static func conversation(_ state: RowMenuState, isDirector: Bool = false) -> [MenuEntry] {
        var entries: [MenuEntry] = [.item(.sessionView, ActionName.openInHub.label)]
        if let elsewhere = state.elsewhere { entries.append(.item(.open, ActionName.showIn(elsewhere))) }
        if state.canMoveHere { entries.append(.item(.moveHere, ActionName.moveHere.label)) }
        if state.canFork { entries += starts([.fork], accounts: state.accounts, form: false, startsIn: state.startsIn) }
        if state.hostsNewConversation { entries.append(.item(.newConversation, ActionName.newInVSCode.label)) }
        if state.canEnd { entries.append(.item(.endSession, ActionName.endSession.label)) }
        entries += [.divider, .item(.rename, ActionName.rename.label),
                    .submenu(ActionName.quiet.label, [.item(.focus, ActionName.focus.label, checked: state.isFocused)])]
        var more: [MenuEntry] = [.item(.peek, ActionName.peek.label)]
        if state.status == .idle { more.append(.item(.markUnread, ActionName.markUnread.label)) }
        // A director's line is first and stays there.
        if !isDirector {
            more += [.item(.moveUp, ActionName.moveUp.label, enabled: state.canMoveUp),
                     .item(.moveDown, ActionName.moveDown.label, enabled: state.canMoveDown)]
        }
        if let attach = state.attachCommand { more.append(.item(.copyAttach, ActionName.copy(attach))) }
        if let offer = state.modelOffer { more.append(.item(.toggleModel, offer, checked: state.modelLowered)) }
        entries += [.submenu(ActionName.more.label, more), .divider, .item(.removeRow, ActionName.removeRow.label)]
        return entries
    }

    /// The Hub's «+» and «+ Add» (the mock's `plusmenu`), LampMaster under the
    /// divider where it can be talked to.
    public static func plus(lampMaster: Bool) -> [MenuEntry] {
        let first: [MenuEntry] = [
            .item(.newSession, ActionName.newSession.label, shortcut: "n"),
            .item(.newProject, ActionName.newProject.label, shortcut: "N"),
            .item(.attachProject, ActionName.attachProject.label),
        ]
        guard lampMaster else { return first }
        return first + [.divider, .item(.talkToLampMaster, ActionName.talkToLampMaster.label),
                        .item(.newWithLampMaster, ActionName.newWithLampMaster.label)]
    }

    /// The tooltip of both.
    public static let plusTooltip = "New session, new project or attach a project"

    // MARK: - Pieces

    private static func team(_ team: ProjectMenuState.Team) -> [MenuEntry] {
        func entry(_ command: MenuCommand, _ name: ActionName, _ reach: DisabledReason.TeamReach) -> MenuEntry {
            guard let why = reach.why else { return .item(command, name.label) }
            return .item(command, "\(name.label) (\(why))", enabled: false)
        }
        let its: [MenuEntry] = [.item(.changeTeam, ActionName.changeTeam.label), .item(.howTeamWorks, ActionName.howTeamWorks.label)]
        switch team {
        case .none: return [.item(.addTeam, ActionName.addTeam.label)]
        case .running(let reach): return its + [entry(.stopTeam, .stopTeam, reach)]
        case .stopped(let reach): return its + [entry(.resumeTeam, .resumeTeam, reach)]
        }
    }

    static func renaming(alias: String?, folder: String) -> String {
        alias == nil ? ActionName.rename.label : "\(ActionName.rename.label) (“\(folder)” underneath)"
    }

    private static func rules(repository: String?, pinned: [String]) -> [MenuEntry] {
        guard let repository else { return [] }
        let add = MenuEntry.item(.pinDecision, ActionName.addRule(repository))
        guard !pinned.isEmpty else { return [add] }
        return [add, .submenu(ActionName.rules(pinned.count), pinned.enumerated().map { index, text in
            .item(.unpinDecision(index + 1), ActionName.removeRule(text))
        })]
    }
}
