import LampBoardCore
import Foundation
import TestKit

/// One name per action (D193): the table, word for word, and every menu built in
/// Core read against it. The phone's menus are read against the same table in
/// `Apps/iOS/Tests/ActionNamesTests.swift`.
enum ActionNamesSuite {

    /// What each command is called, wherever a menu offers it.
    private static func name(of command: MenuCommand) -> ActionName? {
        switch command {
        case .openConversations: return .openHub
        case .newSession: return .newSession
        case .newProject: return .newProject
        case .attachProject: return .attachProject
        case .history: return .history
        case .legend: return .legend
        case .capabilities: return .capabilities
        case .onlyWaiting: return .onlyWaiting
        case .muteForAnHour: return .muteForAnHour
        case .away: return .away
        case .settings: return .settings
        case .quit: return .quit
        case .sessionView: return .openInHub
        case .newConversation: return .newInVSCode
        case .rename: return .rename
        case .hide: return .hide
        case .dontAlert: return .dontAlert
        case .dontBlink: return .dontBlink
        case .focus: return .focus
        case .peek: return .peek
        case .markUnread: return .markUnread
        case .moveUp: return .moveUp
        case .moveDown: return .moveDown
        case .revealInFinder: return .revealInFinder
        case .moveHere: return .moveHere
        case .endSession: return .endSession
        case .newSessionHere: return .newSessionHere
        case .talkToLampMaster: return .talkToLampMaster
        case .newWithLampMaster: return .newWithLampMaster
        case .resumePast: return .resumePast
        case .projectPage: return .projectPage
        case .team: return .team
        case .addTeam: return .addTeam
        case .changeTeam: return .changeTeam
        case .howTeamWorks: return .howTeamWorks
        case .stopTeam: return .stopTeam
        case .resumeTeam: return .resumeTeam
        case .removeFromProjects: return .removeFromProjects
        case .keepInProjects: return .keepInProjects
        case .removeRow: return .removeRow
        case .start(let plan): return plan.kind == .fork ? .fork : plan.keepsRunning ? .keepsRunning : .endsWhenClosed
        // Named after what they hold: a conversation, a rule, a command, a time, a place.
        case .openConversation, .resumeAlerts, .showHidden, .pinDecision, .unpinDecision, .copyAttach, .toggleModel, .open,
             .openPanel, .toggleHome: return nil
        }
    }

    private static func items(_ entries: [MenuEntry]) -> [(MenuCommand, String)] {
        entries.flatMap { entry -> [(MenuCommand, String)] in
            switch entry {
            case .item(let command, let title, _, _, _): return [(command, title)]
            case .submenu(_, let inner): return items(inner)
            case .divider, .heading: return []
            }
        }
    }

    static let suite = TestSuite("Action names", [

        TestCase("Every action has one name, in these words") { t in
            let table: [ActionName: String] = [
                .openHub: "Open the Hub", .newSession: "New session…", .newProject: "New project…", .attachProject: "Attach a project…",
                .history: "History", .legend: "What the lights mean…", .capabilities: "What LampBoard can do…",
                .onlyWaiting: "Show only what's waiting", .muteForAnHour: "Mute alerts for an hour", .away: "I'm away",
                .settings: "Settings…", .quit: "Quit LampBoard", .openAtLogin: "Open at login", .removeSamples: "Remove the samples",
                .keepsRunning: "Start a session that keeps running", .endsWhenClosed: "Start a session that ends when closed",
                .fork: "Fork this conversation", .inAuto: "In Auto", .skippingPermissions: "Skipping permissions", .newSessionHere: "New session here…",
                .newInVSCode: "New conversation in VS Code", .talkToLampMaster: "Talk to LampMaster",
                .newWithLampMaster: "New conversation with LampMaster…", .askLampMasterNow: "Ask LampMaster now",
                .openInHub: "Open in the Hub", .moveHere: "Move to LampBoard…", .endSession: "End session…", .rename: "Rename…",
                .peek: "Open without marking as read", .markUnread: "Mark as unread", .moveUp: "Move up", .moveDown: "Move down",
                .removeRow: "Remove this row", .readLastAnswer: "Read the last answer", .sendMessage: "Send a message…",
                .mention: "Mention in…", .files: "Files", .focus: "Focus on this session", .resumePast: "Resume a past conversation…",
                .projectPage: "Project page", .team: "Team", .addTeam: "Add a team…", .changeTeam: "Change team…",
                .howTeamWorks: "How the team works", .stopTeam: "Stop this team…", .resumeTeam: "Resume this team", .hide: "Hide", .show: "Show",
                .dontAlert: "Don't alert me", .dontBlink: "Don't blink", .revealInFinder: "Show in Finder",
                .removeFromProjects: "Remove from Projects…", .keepInProjects: "Keep in Projects", .quiet: "Quiet", .more: "More",
            ]
            for action in ActionName.allCases { t.expectEqual(action.label, table[action], "the name of \(action)") }
        },

        TestCase("Every menu calls an action by its name") { t in
            let state = RowMenuState(isRemote: false, compact: false, alias: nil, folder: "shop", status: .idle, isHidden: false, isCalm: true,
                                     isMuted: false, isFocused: false, notificationsEnabled: true, hostsNewConversation: true,
                                     repository: "shop", pinned: ["UTC everywhere"], attachCommand: "claude attach 4b1",
                                     modelOffer: "Use Sonnet until the window resets", canMoveHere: true, elsewhere: "VS Code",
                                     canEnd: true, canFork: true, accounts: [NewSession.Account(folder: ".claude-work")].compactMap { $0 }).lowered(true)
            var panel = PanelMenuState(onlyWaiting: false, mutedUntil: nil, isAway: false, hiddenCount: 2)
            panel.reachesProjects = true
            func project(_ team: ProjectMenuState.Team, attached: Bool) -> [MenuEntry] {
                Menus.project(ProjectMenuState(accounts: [NewSession.Account(folder: ".claude-work")].compactMap { $0 }, team: team, isAttached: attached,
                                               folder: "shop", blinks: true, repository: "shop", pinned: ["UTC everywhere"], hostsNewConversation: true))
            }
            let menus: [(String, [MenuEntry])] = [
                ("the row's", Menus.row(state)), ("a conversation's", Menus.conversation(state)), ("the panel's", Menus.panel(panel, time: { _ in "" })),
                ("the lamp's", Menus.lamp(LampMenuState(wanting: 0, working: 0, home: .floating, mutedUntil: nil, isAway: false))),
                ("a project's", project(.running(.reached), attached: true)), ("a stopped project's", project(.stopped(.reached), attached: false)),
                ("a project's without a team", project(.none, attached: true)), ("«+»", Menus.plus(lampMaster: true)),
            ]
            var seen = Set<ActionName>()
            for (menu, entries) in menus {
                for (command, title) in items(entries) {
                    guard let name = name(of: command) else { continue }
                    seen.insert(name)
                    t.expectEqual(title, name.label, "\(menu) menu calls \(name) something else")
                }
            }
            let elsewhere: Set<ActionName> = [.openAtLogin, .removeSamples, .inAuto, .skippingPermissions, .askLampMasterNow, .readLastAnswer,
                                              .sendMessage, .mention, .files, .quiet, .more, .show]
            t.expectEqual(Set(ActionName.allCases).subtracting(seen).subtracting(elsewhere).map(\.label), [], "named and in no menu")
        },

        TestCase("Settings and the guides call an action by its name") { t in
            t.expectEqual(SettingsCatalog.item(.away).label, ActionName.away.label)
            t.expectEqual(SettingsCatalog.item(.onlyWaiting).label, ActionName.onlyWaiting.label)
            t.expectEqual(SettingsCatalog.item(.launchAtLogin).label, ActionName.openAtLogin.label)
            t.expectEqual(SettingsCatalog.item(.legend).label, ActionName.legend.title)
            t.expectEqual(SettingsCatalog.item(.capabilities).label, ActionName.capabilities.title)
        },

        TestCase("The menu bar calls an action by its name") { t in
            let names: [AppCommand: ActionName] = [
                .newSession: .newSession, .newProject: .newProject, .attachProject: .attachProject, .resumePast: .resumePast, .settings: .settings,
                .quit: .quit, .hub: .openHub, .capabilities: .capabilities, .legend: .legend, .onlyWaiting: .onlyWaiting,
            ]
            for item in AppMenus.items(presence: .regular) {
                if let name = names[item.command] { t.expectEqual(item.title, name.label, "\(item.menu)") }
            }
        },

        TestCase("«…» is dropped where nothing more is asked any longer") { t in
            t.expectEqual(ActionName.endSession.title, "End session")
            t.expectEqual(ActionName.rename.title, "Rename")
            t.expectEqual(ActionName.hide.title, "Hide")
        },
    ])
}
