import LampBoardCore
import Foundation
import TestKit

/// Three short menus (U3, D165): the panel's ⋯, a row's with the Hub first and
/// two submenus, the lamp's with the ways of keeping quiet. Everything else
/// lives in Settings, under the same name.
enum MenusSuite {

    private static let t0 = Date(timeIntervalSince1970: 1_800_000_000)

    private static func titles(_ entries: [MenuEntry]) -> [String] {
        entries.compactMap { entry in
            switch entry {
            case .item(_, let title, _, _, _): return title
            case .submenu(let title, _): return title + " ▸"
            case .heading(let title): return title
            case .divider: return nil
            }
        }
    }

    private static func submenu(_ title: String, in entries: [MenuEntry]) -> [MenuEntry] {
        for entry in entries { if case .submenu(title, let inner) = entry { return inner } }
        return []
    }

    /// The titles with the dividers between them.
    private static func drawn(_ entries: [MenuEntry]) -> [String] {
        entries.flatMap { $0 == .divider ? ["─"] : titles([$0]) }
    }

    /// Every title at any depth, the submenus' names without their mark.
    private static func everything(_ entries: [MenuEntry]) -> [String] {
        entries.flatMap { entry -> [String] in
            if case .submenu(let title, let inner) = entry { return [title] + everything(inner) }
            return titles([entry])
        }
    }

    private static func disabled(_ entries: [MenuEntry]) -> [String] {
        entries.flatMap { entry -> [String] in
            switch entry {
            case .submenu(_, let inner): return disabled(inner)
            case .item(_, let title, _, false, _): return [title]
            default: return []
            }
        }
    }

    private static func project(team: ProjectMenuState.Team = .none, host: String? = nil, attached: Bool = true,
                                conversations: [ProjectMenuState.Conversation] = []) -> ProjectMenuState {
        ProjectMenuState(host: host, conversations: conversations, team: team, isAttached: attached, folder: "shop", blinks: true,
                         canMoveUp: true, canMoveDown: false, repository: host == nil ? "shop" : nil, pinned: ["UTC everywhere"],
                         hostsNewConversation: host == nil)
    }

    private static let quiet = PanelMenuState(onlyWaiting: false, mutedUntil: nil, isAway: false, hiddenCount: 0)

    private static func row(remote: Bool = false, status: SessionStatus = .ready, repository: String? = "web",
                            pinned: [String] = [], attach: String? = nil, offer: String? = nil,
                            newConversation: Bool = true, move: Bool = false, elsewhere: String? = nil,
                            canEnd: Bool = false, canFork: Bool = false, calm: Bool = false, conversation: String? = nil) -> RowMenuState {
        RowMenuState(isRemote: remote, compact: false, alias: nil, folder: "web", status: status,
                     isHidden: false, isCalm: calm, isMuted: false, isFocused: false, notificationsEnabled: true,
                     hostsNewConversation: newConversation, repository: repository, pinned: pinned,
                     attachCommand: attach, modelOffer: offer, canMoveHere: move, elsewhere: elsewhere, canEnd: canEnd,
                     canFork: canFork, conversation: conversation)
    }

    static let suite = TestSuite("Menus", [

        TestCase("The panel's ⋯: what starts, where to look, the quiet, Settings before the way out, as the mock orders it") { t in
            let entries = Menus.panel(quiet, time: { _ in "14:30" })
            t.expect(entries.contains { if case .item(.newSession, _, _, _, "n") = $0 { return true }; return false }, "⌘N")
            t.expectEqual(titles(entries), [
                "New session…", "Open the Hub", "What the lights mean…", "What LampBoard can do…", "Show only what's waiting",
                "Mute alerts for an hour", "I'm away", "Settings…", "Quit LampBoard",
            ])
            var reaching = quiet
            reaching.reachesProjects = true
            t.expectEqual(drawn(Menus.panel(reaching, time: { _ in "14:30" })), [
                "New session…", "New project…", "Attach a project…", "─", "Open the Hub", "History", "What the lights mean…",
                "What LampBoard can do…", "─", "Show only what's waiting", "Mute alerts for an hour", "I'm away", "─",
                "Settings…", "Quit LampBoard",
            ])
            t.expect(Menus.panel(reaching, time: { _ in "" }).contains { if case .item(.newProject, _, _, _, "N") = $0 { return true }; return false }, "⇧⌘N")
            reaching.inHub = true
            t.expect(!titles(Menus.panel(reaching, time: { _ in "" })).contains("Open the Hub"), "in the Hub it has nothing to open")
            t.expect(entries.contains { if case .item(.settings, _, _, _, ",") = $0 { return true }; return false },
                     "Settings carries ⌘,")
        },

        TestCase("The ⋯ says what is on, and offers the hidden projects only when there are some") { t in
            let state = PanelMenuState(onlyWaiting: true, mutedUntil: t0, isAway: true, hiddenCount: 3)
            let entries = Menus.panel(state, time: { _ in "14:30" })
            t.expect(titles(entries).contains("Resume alerts (muted until 14:30)"), "muted: the way back, with the time")
            t.expect(titles(entries).contains("Show 3 hidden projects"), "hidden: how many")
            t.expect(entries.contains { if case .item(.onlyWaiting, _, true, _, _) = $0 { return true }; return false },
                     "a switch on is checked")
            t.expect(entries.contains { if case .item(.away, _, true, _, _) = $0 { return true }; return false },
                     "away is checked")
        },

        TestCase("A row's menu: the Hub first, where else it lives, what starts in its folder; Quiet and More hold the rest") { t in
            let entries = Menus.row(row(status: .awaiting, pinned: ["UTC everywhere"],
                                        offer: "Use Sonnet until the window resets", elsewhere: "VS Code"))
            t.expectEqual(titles(entries), [
                "Open in the Hub", "Show in VS Code", "Start a session that keeps running", "Start a session that ends when closed",
                "Skipping permissions ▸", "New session here…", "New conversation in VS Code", "Rename…", "Hide", "Quiet ▸", "More ▸",
            ])
            t.expect(entries.first.map { if case .item(.sessionView, _, _, _, _) = $0 { return true }; return false } == true,
                     "Open in the Hub is the Hub's command")
            t.expectEqual(titles(submenu("Quiet", in: entries)), ["Don't alert me", "Don't blink", "Focus on this session"])
            let more = titles(submenu("More", in: entries))
            t.expectEqual(more, [
                "Open without marking as read", "Move up", "Move down", "Show in Finder",
                "Add a project rule for “web”…", "Project rules (1) ▸", "Use Sonnet until the window resets",
            ])
        },

        TestCase("No entry leads to a window 2.1 no longer has, and none says the Hub in another name (D165)") { t in
            for state in [row(), row(remote: true), row(attach: "claude attach 4b1"), row(move: true, elsewhere: "VS Code")] {
                let all = titles(Menus.row(state)) + titles(submenu("More", in: Menus.row(state)))
                for gone in ["Open here", "Read the conversation", "Open in Session view", "New conversation in LampBoard",
                             "New conversation here", "Open"] {
                    t.expect(!all.contains(gone), "«\(gone)» is gone: \(all)")
                }
            }
            t.expect(titles(submenu("More", in: Menus.row(row(attach: "claude attach 4b1")))).contains("Copy “claude attach 4b1”"),
                     "the command is still copied")
            t.expect(!titles(Menus.row(row())).contains { $0.hasPrefix("Show in") }, "a session in LampBoard's terminal shows nowhere else")
        },

        TestCase("A session that can be ended says so, after what starts in its folder and before Rename (D168)") { t in
            let titles = titles(Menus.row(row(canEnd: true)))
            t.expectEqual(titles.firstIndex(of: "End session…").map { $0 + 1 }, titles.firstIndex(of: "Rename…"),
                          "the last of the session's own entries: \(titles)")
            t.expect(!Self.titles(Menus.row(row())).contains("End session…"), "only where it can be ended")
        },

        TestCase("On a project of several, every entry that acts on one conversation says which; nothing else does") { t in
            let several = Menus.row(row(move: true, elsewhere: "VS Code", canEnd: true, conversation: "Checkout"))
            t.expectEqual(titles(several).filter { $0.contains("Checkout") },
                          ["Open “Checkout” in the Hub", "Show “Checkout” in VS Code", "Move “Checkout” to LampBoard…", "End “Checkout”…"])
            t.expect(titles(submenu("Quiet", in: several)).contains("Focus on “Checkout”"), "the focus is one conversation's")
            t.expect(titles(submenu("More", in: several)).contains("Open “Checkout” without marking as read"), "and the peek")
            for unsaid in ["Open in the Hub", "Show in VS Code", "Move to LampBoard…", "End session…", "Fork this conversation"] {
                t.expect(!titles(several).contains(unsaid), "«\(unsaid)» would act on one of several, unsaid")
            }
            t.expect(titles(Menus.row(row(canEnd: true))).contains("End session…"), "alone, as it was")
        },

        TestCase("A row's one conversation forks, and every start can skip permissions, chosen there (D185, D186)") { t in
            let entries = Menus.row(row(canFork: true))
            let all = titles(entries)
            t.expectEqual(all.firstIndex(of: "Fork this conversation"),
                          all.firstIndex(of: "Start a session that ends when closed").map { $0 + 1 }, "beside the other starts: \(all)")
            let skipping = submenu("Skipping permissions", in: entries)
            t.expectEqual(titles(skipping), ["Start a session that keeps running", "Start a session that ends when closed",
                                             "Fork this conversation"])
            t.expect(skipping.contains { if case .item(.start(StartPlan(kind: .fork, skipping: true)), _, _, _, _) = $0 { return true }; return false },
                     "the fork's own plan, skipping")
            t.expect(!titles(Menus.row(row())).contains("Fork this conversation"), "only where there is one to fork")
            t.expectEqual(titles(submenu("Skipping permissions", in: Menus.row(row()))),
                          ["Start a session that keeps running", "Start a session that ends when closed"], "a start is always there to choose")
        },

        TestCase("A conversation in VS Code offers to move to LampBoard, right under its place (D135)") { t in
            let entries = Menus.row(row(move: true, elsewhere: "VS Code"))
            t.expectEqual(Array(titles(entries).prefix(3)), ["Open in the Hub", "Show in VS Code", "Move to LampBoard…"])
            t.expect(!Menus.row(row()).contains { if case .item(.moveHere, _, _, _, _) = $0 { return true }; return false },
                     "and only then")
        },

        TestCase("A row on another machine opens in the Hub too, and offers nothing that needs this Mac's files or editor") { t in
            let entries = Menus.row(row(remote: true, repository: nil, newConversation: false))
            t.expectEqual(titles(entries).first, "Open in the Hub")
            t.expect(!titles(entries).contains("New conversation in VS Code"), "no local editor for it")
            t.expect(titles(entries).contains("Start a session that keeps running"), "it starts inside tmux there (D133)")
            t.expect(!titles(submenu("More", in: entries)).contains("Show in Finder"), "the folder is on that machine")
        },

        TestCase("Don't blink only where something blinks; Mark as unread only on a row at rest") { t in
            t.expect(!titles(submenu("Quiet", in: Menus.row(row(status: .ready)))).contains("Don't blink"), "nothing blinks")
            t.expect(submenu("Quiet", in: Menus.row(row(status: .ready, calm: true))).contains(.item(.dontBlink, "Don't blink", checked: true)),
                     "while it is on it can be turned off")
            t.expect(titles(submenu("More", in: Menus.row(row(status: .idle)))).contains("Mark as unread"), "at rest")
        },

        TestCase("Move up and Move down keep their place and cannot be chosen at an end (P14)") { t in
            var top = row()
            top.canMoveUp = false
            t.expectEqual(disabled(Menus.row(top)), ["Move up"])
            t.expectEqual(disabled(Menus.row(row())), [], "in the middle both can")
        },

        TestCase("The lighter model is one switch: the same words, checked while it is on (P16)") { t in
            var lowered = row(offer: ActionName.useModel("Sonnet", until: "13:10"))
            t.expect(submenu("More", in: Menus.row(lowered)).contains(.item(.toggleModel, "Use Sonnet until the window resets (13:10)")), "offered")
            lowered.modelLowered = true
            t.expect(submenu("More", in: Menus.row(lowered)).contains(.item(.toggleModel, "Use Sonnet until the window resets (13:10)", checked: true)),
                     "on")
            t.expectEqual(ActionName.useModel("Sonnet", until: nil), "Use Sonnet until the window resets")
        },

        TestCase("A project has one menu, in the mock's order, with or without conversations (P1)") { t in
            let state = project(team: .running(.reached), conversations: [.init(id: "a", name: "Checkout"), .init(id: "d", name: "director", isDirector: true)])
            let entries = Menus.project(state)
            t.expectEqual(drawn(entries), [
                "Start a session that keeps running", "Start a session that ends when closed", "Skipping permissions ▸", "New session here…",
                "Open “director”", "Open “Checkout”", "Resume a past conversation…", "─",
                "Project page", "Team", "Change team…", "How the team works", "Stop this team…", "Rename…", "Hide", "Quiet ▸", "More ▸", "─",
                "Remove from Projects…",
            ])
            t.expectEqual(titles(submenu("Quiet", in: entries)), ["Don't alert me", "Don't blink"])
            t.expectEqual(titles(submenu("More", in: entries)), ["Move up", "Move down", "New conversation in VS Code", "Show in Finder",
                                                                 "Add a project rule for “shop”…", "Project rules (1) ▸"])
            t.expectEqual(disabled(entries), ["Move down"], "at the end, there and not to be chosen")
            t.expect(entries.contains(.item(.openConversation("d"), "Open “director”")), "its own conversation")
            let empty = titles(Menus.project(project(attached: false)))
            for kept in ["Rename…", "Hide", "Quiet ▸", "More ▸", "Resume a past conversation…", "Project page"] {
                t.expect(empty.contains(kept), "«\(kept)» without a conversation too: \(empty)")
            }
            t.expect(empty.contains("Add a team…") && !empty.contains("Change team…") && !empty.contains("How the team works"), "no team yet")
            t.expectEqual(empty.last, "Keep in Projects", "there because a session runs in it")
            let there = Menus.project(project(host: "devmachine"))
            t.expectEqual(titles(there).first, "Start a session that keeps running on devmachine")
            t.expect(!everything(there).contains("Show in Finder") && !everything(there).contains { $0.hasPrefix("Add a project rule") },
                     "its folder and its rules are on that machine")
        },

        TestCase("A team that cannot be stopped from here says why, in the entry (P10)") { t in
            t.expect(Menus.project(project(team: .running(.thisMac))).contains(
                .item(.stopTeam, "Stop this team… (no lampd runs this team)", enabled: false)), "no lampd holds it")
            t.expect(Menus.project(project(team: .stopped(.notConnected("devmachine")))).contains(
                .item(.resumeTeam, "Resume this team (devmachine is not connected)", enabled: false)), "its machine is away")
            t.expect(Menus.project(project(team: .stopped(.reached))).contains(.item(.resumeTeam, "Resume this team")), "and back")
            t.expectEqual(DisabledReason.TeamReach.of(host: nil, connected: true), .thisMac)
            t.expectEqual(DisabledReason.TeamReach.of(host: "devmachine", connected: false), .notConnected("devmachine"))
            t.expectEqual(DisabledReason.TeamReach.of(host: "devmachine", connected: true), .reached)
        },

        TestCase("Run now says why it cannot, the team's stop first (P10)") { t in
            func words(stopped: Bool = false, reach: DisabledReason.TeamReach = .reached, running: Bool = false, manager: Bool = true) -> String {
                DisabledReason.runNow(stopped: stopped, reach: reach, running: running, isManager: manager).words
            }
            t.expectEqual(words(stopped: true, reach: .notConnected("devmachine"), running: true), "This team is stopped: resume it first")
            t.expectEqual(words(reach: .notConnected("devmachine")), "devmachine is not connected")
            t.expectEqual(words(running: true), "Running now")
            t.expectEqual(words(manager: false), "Nothing starts this role yet: lampd wakes the manager only")
            t.expectEqual(words(reach: .thisMac), "No lampd runs this team: nothing can wake it from here")
            t.expectEqual(words(), "Leaves a wake for the manager at lampd's next round, where lampd's config.json has `executor` on and names this project in `teams`")
            t.expect(DisabledReason.runNow(stopped: false, reach: .reached, running: false, isManager: true).enabled, "only then")
            t.expect(!DisabledReason.runNow(stopped: false, reach: .reached, running: false, isManager: false).enabled, "not a role's")
        },

        TestCase("A conversation has one menu, and the project's and its own lose nothing of a row's (P2)") { t in
            var state = row(status: .idle, pinned: ["UTC everywhere"], attach: "claude attach 4b1", offer: "Use Sonnet until the window resets",
                            move: true, elsewhere: "VS Code", canEnd: true, canFork: true, calm: true)
            let entries = Menus.conversation(state)
            t.expectEqual(drawn(entries), [
                "Open in the Hub", "Show in VS Code", "Move to LampBoard…", "Fork this conversation", "Skipping permissions ▸",
                "New conversation in VS Code", "End session…", "─", "Rename…", "Quiet ▸", "More ▸", "─", "Remove this row",
            ])
            t.expectEqual(titles(submenu("Quiet", in: entries)), ["Focus on this session"])
            t.expectEqual(titles(submenu("More", in: entries)), ["Open without marking as read", "Mark as unread", "Move up", "Move down",
                                                                 "Copy “claude attach 4b1”", "Use Sonnet until the window resets"])
            let lost = Set(everything(Menus.row(state))).subtracting(everything(entries))
                .subtracting(everything(Menus.project(project(conversations: [.init(id: "a", name: "Checkout")]))))
            t.expectEqual(lost.sorted(), ["Add a project rule for “web”…"], "the rule's own repository, and nothing else")
            state.canMoveDown = false
            t.expectEqual(disabled(Menus.conversation(state)), ["Move down"], "at its end")
            let director = everything(Menus.conversation(row(), isDirector: true))
            t.expect(!director.contains("Move up") && !director.contains("Move down"), "the director is first and stays there")
            for gone in ["Open this conversation", "Rename this conversation…", "End this session…"] {
                t.expect(!everything(entries).contains(gone), "«\(gone)» is one action's second name")
            }
        },

        TestCase("No menu says the same thing twice (P1, P2)") { t in
            let all: [[MenuEntry]] = [
                Menus.row(row(attach: "claude attach 4b1", move: true, elsewhere: "VS Code", canEnd: true, canFork: true)),
                Menus.project(project(team: .running(.reached), conversations: [.init(id: "a", name: "Checkout")])),
                Menus.conversation(row(attach: "claude attach 4b1", move: true, elsewhere: "VS Code", canEnd: true, canFork: true)),
                Menus.panel(quiet, time: { _ in "" }), Menus.plus(lampMaster: true),
            ]
            for entries in all {
                let level = titles(entries)
                t.expectEqual(Set(level).count, level.count, "twice in one menu: \(level)")
            }
        },

        TestCase("«+» and «+ Add» are one menu, LampMaster under the divider (P11)") { t in
            t.expectEqual(drawn(Menus.plus(lampMaster: true)), ["New session…", "New project…", "Attach a project…", "─",
                                                                "Talk to LampMaster", "New conversation with LampMaster…"])
            t.expectEqual(drawn(Menus.plus(lampMaster: false)), ["New session…", "New project…", "Attach a project…"])
            t.expectEqual(Menus.plusTooltip, "New session, new project or attach a project")
        },

        TestCase("Remove from Projects and Forget say what stays (P9, P20, P21)") { t in
            t.expectEqual(RemoveProjectQuestion.title("shop"), "Remove “shop” from Projects?")
            t.expectEqual(RemoveProjectQuestion.message(hasTeam: false),
                          "Its conversations go on and its folder stays. Its items stay in the Inbox.")
            // Removing a project of a machine is one gesture (real use, 4 December 2026): what goes and what stays, said once,
            // and never «Stop this team first».
            let forgets = RemoveProjectQuestion.message(host: "node")
            t.expect(forgets.contains("Its team on node stops and is forgotten") && forgets.contains("its open items leave the Inbox"), forgets)
            t.expect(forgets.contains("Its folder stays on node: nothing in it is deleted."), forgets)
            t.expect(!forgets.contains("Stop this team"), forgets)
            t.expectEqual(ForgetQuestion.disconnect("devmachine").title, "Disconnect devmachine?")
            t.expectEqual(ForgetQuestion.forget(machine: "devmachine").title, "Forget devmachine?")
            t.expectEqual(ForgetQuestion.forget(device: "Phone").title, "Forget “Phone”?")
        },

        TestCase("The lamp: what waits, the panel, the two ways of being quiet, Settings, the way out") { t in
            let entries = Menus.lamp(LampMenuState(wanting: 2, working: 3, home: .menuBar, mutedUntil: nil, isAway: false))
            t.expectEqual(titles(entries), [
                "2 waiting · 3 working", "Open the panel", "Open the Hub", "Mute alerts for an hour",
                "I'm away", "Put the panel in its own window", "Settings…", "Quit LampBoard",
            ])
            let floating = Menus.lamp(LampMenuState(wanting: 0, working: 0, home: .floating, mutedUntil: nil, isAway: false))
            t.expect(titles(floating).contains("Put the panel in the menu bar"), "the other home")
            t.expect(titles(floating).contains("Nothing waiting · nothing at work"), "zeros said in words")
        },
    ])
}
