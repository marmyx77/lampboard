import Foundation
import LampBoardCore
import TestKit

/// The menu bar as data (D194): its menus, what each entry says now, the chosen
/// conversation's and project's, and every key in one place by one thing.
enum AppMenusSuite {

    private static func row(status: SessionStatus = .ready, elsewhere: String? = nil, move: Bool = false, end: Bool = true, fork: Bool = true,
                            newConversation: Bool = false, attach: String? = nil) -> RowMenuState {
        RowMenuState(isRemote: false, compact: false, alias: nil, folder: "shop", status: status, isHidden: false, isCalm: false, isMuted: false,
                     isFocused: false, notificationsEnabled: true, hostsNewConversation: newConversation, repository: "shop", pinned: [],
                     attachCommand: attach, modelOffer: nil, canMoveHere: move, elsewhere: elsewhere, canEnd: end, canFork: fork)
    }

    private static func project(team: Bool = false, stopped: Bool = false, teamHost: String? = nil, connected: Bool = false,
                                attached: Bool = false, conversations: [(id: String, name: String)] = []) -> ProjectMenuState {
        let reach = DisabledReason.TeamReach.of(host: teamHost, connected: connected)
        return ProjectMenuState(conversations: conversations.map { .init(id: $0.id, name: $0.name) },
                                team: !team ? .none : stopped ? .stopped(reach) : .running(reach), isAttached: attached, folder: "shop",
                                canMoveDown: true)
    }

    private static func enabled(_ line: SelectionMenus.Line) -> Bool {
        if case .item(_, _, _, let enabled, _) = line.entry { return enabled } else { return true }
    }

    static let suite = TestSuite("The menu bar", [

        TestCase("Eight menus, in a Mac's order, and no name twice") { t in
            let bar = AppMenus.bar(presence: .regular)
            t.expectEqual(bar.map(\.title), ["LampBoard", "File", "Edit", "View", "Session", "Project", "Window", "Help"])
            let items = AppMenus.items(presence: .regular)
            t.expectEqual(Set(items.map(\.title)).count, items.count, "titles")
            t.expectEqual(Set(items.map(\.command)).count, items.count, "commands")
            t.expectEqual(Set(items.map(\.command)), Set(AppCommand.allCases), "every command has its entry, and no entry lacks one")
            t.expectEqual(items.filter { $0.menu == "File" }.map(\.title),
                          ["New session…", "New project…", "Attach a project…", "Resume a past conversation…", "Close"])
            t.expect(items.first { $0.command == .onlyWaiting }?.title == SettingsCatalog.item(.onlyWaiting).label, "a switch's one name")
        },

        TestCase("⌘Q is a regular app's; out of the Dock the menu has none (D138), and never while the panel only holds the keys") { t in
            t.expectEqual(AppMenus.items(presence: .regular).first { $0.command == .quit }?.key, AppKey("q"))
            t.expect(AppMenus.items(presence: .accessory).first { $0.command == .quit }?.key == nil, "accessory")
            var state = AppMenus.State()
            t.expect(AppMenus.say(.quit, state).enabled && AppMenus.say(.quit, state).keyActs, "in front: it quits")
            state.appIsActive = false
            t.expect(!AppMenus.say(.quit, state).keyActs, "a ⌘Q meant for the application under the panel")
            t.expect(AppMenus.say(.quit, state).enabled, "the entry, clicked, still quits")
        },

        TestCase("No key is two things where both are heard, in any form of the app") { t in
            for presence in AppPresence.allCases {
                let found = AppShortcuts.collisions(presence: presence)
                t.expect(found.isEmpty, "\(presence): \(found)")
            }
            // And the instrument sees one when there is one.
            var uses = AppShortcuts.all(presence: .regular)
            uses.append(AppShortcuts.Use(.terminal, AppKey("k"), "Clear the screen"))
            t.expect(!AppShortcuts.collisions(presence: .regular, uses: uses).isEmpty, "⌘K in a terminal beside Search or ask…")
        },

        TestCase("The menu bar takes no key without ⌘: what is typed reaches the terminal, Claude Code and the panel") { t in
            for item in AppMenus.items(presence: .regular) {
                if let key = item.key { t.expect(key.modifiers.contains(.command), "\(item.title): \(key.label)") }
            }
            t.expect(AppShortcuts.others.filter { $0.place == .terminal && !$0.key.modifiers.contains(.command) }.count >= 5, "the terminal's own are listed")
            let queue = AppShortcuts.others.filter { $0.place == .panel && $0.key.modifiers.isEmpty }.map(\.key.key)
            for key in ["j", "k", "o", "e", "a", "s", "d", "r", "1", "9"] { t.expect(queue.contains(key), "the panel's \(key)") }
        },

        TestCase("Keys as a menu writes them") { t in
            t.expectEqual(AppKey("n", [.shift, .command]).label, "⇧⌘N")
            t.expectEqual(AppKey("l", [.control, .command]).label, "⌃⌘L")
            t.expectEqual(AppKey("\r").label, "⌘↩")
        },

        TestCase("An entry says what it would do now, and why it cannot") { t in
            var state = AppMenus.State()
            t.expectEqual(AppMenus.say(.lightsOnly, state).enabled, false, "no Hub to put away")
            t.expectEqual(AppMenus.say(.files, state).why, AppMenus.hubFirst)
            t.expectEqual(AppMenus.say(.resumePast, state).why, AppMenus.projectFirst)
            for command in [AppCommand.newSession, .newProject, .attachProject, .inbox, .today, .hub, .settings, .searchOrAsk] {
                t.expect(AppMenus.say(command, state).enabled, "\(command) opens what it needs")
            }
            state.hubIsOpen = true
            state.files = true
            state.hasProject = true
            t.expectEqual(AppMenus.say(.files, state).title, "Hide the files")
            t.expectEqual(AppMenus.say(.team, state).title, "Show the team")
            t.expect(AppMenus.say(.lightsOnly, state).enabled && AppMenus.say(.resumePast, state).enabled, "now they can")
            state.home = .menuBar
            t.expect(!AppMenus.say(.floatingLights, state).checked, "the lights are in the menu bar")
            state.home = .floating
            t.expect(AppMenus.say(.floatingLights, state).checked, "they float")
        },

        TestCase("Session is the conversation's own menu, whole: what it cannot do is there, disabled, saying why") { t in
            t.expectEqual(SelectionMenus.session(nil).map(\.title), [SelectionMenus.noSession])
            let lines = SelectionMenus.session(row(fork: false))
            t.expectEqual(lines.map(\.title), ["Open in the Hub", "Move to LampBoard…", "Fork this conversation", "Skipping permissions",
                                               "New conversation in VS Code", "End session…", "", "Rename…", "Quiet", "More", "", "Remove this row"])
            let move = lines[1], fork = lines[2], end = lines[5]
            t.expect(!enabled(move) && move.why == "It runs in LampBoard already", "\(move)")
            t.expect(!enabled(fork) && fork.why?.contains("Claude Code") == true, "\(fork)")
            t.expect(enabled(end) && end.why == nil, "\(end)")
            let vscode = SelectionMenus.session(row(elsewhere: "VS Code", move: true, end: false))
            t.expectEqual(vscode.map(\.title).prefix(3), ["Open in the Hub", "Show in VS Code", "Move to LampBoard…"])
            t.expect(enabled(vscode[2]) && vscode.first { $0.title == "End session…" }.map(enabled) == false, "each by what it can")
            t.expect(vscode.first { $0.title == "Skipping permissions" }?.inner.first.map(enabled) == true, "a fork inside, offered as outside")
        },

        TestCase("The first and the last of their project cannot go further, and a manager stays first (P2)") { t in
            var state = row()
            state.canMoveUp = false
            func more(_ lines: [SelectionMenus.Line], _ title: String) -> SelectionMenus.Line? {
                lines.first { $0.title == "More" }?.inner.first { $0.title == title }
            }
            t.expectEqual(more(SelectionMenus.session(state), "Move up")?.why, "It is the first")
            t.expectEqual(more(SelectionMenus.session(state), "Move down").map(enabled), true)
            let manager = more(SelectionMenus.session(state, isDirector: true), "Move down")
            t.expectEqual(manager?.why, "A team's manager stays first")
            t.expectEqual(manager.map(enabled), false)
        },

        TestCase("Project is the project's own menu: what starts there, its conversations, its page and team, in order") { t in
            t.expectEqual(SelectionMenus.project(nil).map(\.title), [SelectionMenus.noProject])
            let plain = SelectionMenus.project(project(conversations: [("a", "Fix the till"), ("b", "Prices")]))
            t.expectEqual(plain.map(\.title), ["Start a session that keeps running", "Start a session that ends when closed", "Skipping permissions",
                                               "New session here…", "Open “Fix the till”", "Open “Prices”", "Resume a past conversation…", "",
                                               "Project page", "Team", "Add a team…", "Rename…", "Hide", "Quiet", "More", "", "Keep in Projects"])
            t.expectEqual(plain.map(\.entry), Menus.project(project(conversations: [("a", "Fix the till"), ("b", "Prices")])), "the column's own")
            let more = plain.first { $0.title == "More" }?.inner ?? []
            t.expectEqual(more.first { $0.title == "Move up" }?.why, "It is the first")
            let team = SelectionMenus.project(project(team: true, teamHost: "node", connected: true, attached: true))
            t.expectEqual(team.map(\.title).suffix(10), ["Team", "Change team…", "How the team works", "Stop this team…", "Rename…", "Hide", "Quiet", "More",
                                                         "", "Remove from Projects…"])
            t.expect(team.allSatisfy { $0.why == nil }, "it can stop")
            let away = SelectionMenus.project(project(team: true, teamHost: "node")).first { $0.title == "Stop this team… (node is not connected)" }
            t.expectEqual(away.map(enabled), false, "said in its own words, here as in the column")
            t.expectEqual(SelectionMenus.project(project(team: true)).first { $0.title.contains("no lampd runs this team") }.map(enabled), false,
                          "a team of this Mac has nobody to send a stop to")
            t.expectEqual(SelectionMenus.project(project(team: true, stopped: true, teamHost: "node", connected: true)).map(\.title)
                .contains("Resume this team"), true)
        },
    ])
}
