import Foundation
import LampBoardCore
import TestKit

/// LampBoard as a regular app (D193): what it is, what opens on which launch,
/// when the floating lights step aside, what a quit asks, what the Dock says.
enum AppLaunchSuite {

    private static let t0 = Date(timeIntervalSince1970: 1_800_000_000)

    private static func presence(asked: String? = nil, home: Bool = false, port: UInt16 = 9877, headless: Bool = false, dock: Bool = true) -> AppPresence {
        AppPresence.settle(asked: asked, isFakeHome: home, port: port, defaultPort: 9877, headless: headless, showsInDock: dock)
    }

    private static func kind(login: Bool = false, update: Date? = nil, services: Bool = true, active: Bool) -> LaunchKind {
        LaunchKind.of(isLoginItem: login, updateAt: update, now: t0, startedByLaunchServices: services, isActive: active)
    }

    private static func hub(visible: Bool = true, mini: Bool = false, hidden: Bool = false, here: Bool = true) -> LightsRule.Hub {
        LightsRule.Hub(isVisible: visible, isMinimized: mini, appIsHidden: hidden, isOnThisSpace: here)
    }

    private static func floats(_ hub: LightsRule.Hub, home: PanelHome = .floating, keeps: Bool = false, fetched: Bool = false) -> Bool {
        LightsRule.floats(home: home, keepsBesideHub: keeps, hub: hub, fetched: fetched)
    }

    private static func session(_ id: String, _ status: SessionStatus, _ folder: String) -> SessionState {
        SessionState(id: id, status: status, workspace: Workspace(path: "/home/dev/\(folder)"), updatedAt: t0, statusSince: t0)
    }

    static let suite = TestSuite("The app", [

        TestCase("A person's instance is in the Dock unless told otherwise; a test's never is, unless it asks") { t in
            t.expectEqual(presence(), .regular)
            t.expectEqual(presence(dock: false), .accessory, "«Show LampBoard in the Dock» off")
            t.expectEqual(presence(home: true), .quiet, "a fake home")
            t.expectEqual(presence(port: 9899), .quiet, "another port")
            t.expectEqual(presence(headless: true), .quiet, "no panel")
            t.expectEqual(presence(home: true, dock: false), .quiet, "whatever the setting says")
            t.expectEqual(presence(asked: "regular", home: true, port: 9899), .regular, "a test that asks for one")
            t.expectEqual(presence(asked: "nonsense", home: true), .quiet, "and not by a word that names none")
            t.expect(AppPresence.regular.isInDock(windowOpen: false), "regular: always")
            t.expect(!AppPresence.accessory.isInDock(windowOpen: false) && AppPresence.accessory.isInDock(windowOpen: true),
                     "out of the Dock: only while a window of its own is open (D138)")
            t.expect(!AppPresence.quiet.isInDock(windowOpen: true) && !AppPresence.quiet.activates, "a test: never, and never in front")
            t.expect(AppPresence.accessory.needsLamp && !AppPresence.regular.needsLamp, "without a Dock icon the lamp is the only way in")
        },

        TestCase("Who started it: the login item, the updater, something behind the person's work, or the person") { t in
            t.expectEqual(kind(active: true), .person, "opened: macOS has it in front already (measured, macOS 27)")
            t.expectEqual(kind(active: false), .background, "open -g, or macOS opening again what was open")
            t.expectEqual(kind(services: false, active: false), .person, "typed in a terminal, which is never put in front")
            t.expectEqual(kind(login: true, active: true), .login)
            t.expectEqual(kind(update: t0.addingTimeInterval(-20), active: true), .update)
            t.expectEqual(kind(update: t0.addingTimeInterval(-4000), active: true), .person, "an old mark is nobody's update")
            t.expectEqual(kind(update: t0.addingTimeInterval(60), active: true), .person, "nor one from the future")
        },

        TestCase("The person opening it opens the Hub, wherever it was; everyone else restores what was there") { t in
            for was in [HubPlace.open, .minimized, .closed] {
                let plan = LaunchPlan.of(presence: .regular, kind: .person, was: was, isFirst: false)
                t.expectEqual(plan.hub, .open, "a person, the Hub \(was.rawValue)")
                t.expect(plan.mayFillScreen && plan.mayAsk && !plan.welcome, "in front of them")
            }
            for kind in [LaunchKind.login, .update, .background] {
                t.expectEqual(LaunchPlan.of(presence: .regular, kind: kind, was: .open, isFirst: false).hub, .open, "\(kind)")
                t.expectEqual(LaunchPlan.of(presence: .regular, kind: kind, was: .minimized, isFirst: false).hub, .minimized, "\(kind)")
                let lights = LaunchPlan.of(presence: .regular, kind: kind, was: .closed, isFirst: false)
                t.expectEqual(lights.hub, .no, "\(kind): only the lights, as they were")
                t.expect(!lights.mayFillScreen && !lights.mayAsk, "\(kind): no Space changed, no dialog raised")
            }
        },

        TestCase("The first launch is the welcome, then the Hub; out of the Dock, the welcome alone, as before") { t in
            let first = LaunchPlan.of(presence: .regular, kind: .person, was: .closed, isFirst: true)
            t.expect(first.welcome && first.hubAfterWelcome, "welcome, then the Hub")
            t.expectEqual(first.hub, .no, "not both at once")
            let out = LaunchPlan.of(presence: .accessory, kind: .person, was: .open, isFirst: true)
            t.expect(out.welcome && !out.hubAfterWelcome && out.hub == .no, "as it was before it was an app")
            for kind in [LaunchKind.person, .login, .update, .background] {
                t.expectEqual(LaunchPlan.of(presence: .accessory, kind: kind, was: .open, isFirst: false).hub, .no, "accessory, \(kind)")
                t.expectEqual(LaunchPlan.of(presence: .quiet, kind: kind, was: .open, isFirst: false).hub, .no, "a test restores nothing")
            }
        },

        TestCase("The floating lights step aside for the Hub on screen here, and for nothing else") { t in
            t.expect(!floats(hub()), "on screen, on this Space: aside")
            t.expect(floats(hub(visible: false)), "closed, or minimised into the lights")
            t.expect(floats(hub(mini: true)), "minimised to the Dock")
            t.expect(floats(hub(hidden: true)), "hidden with ⌘H")
            t.expect(floats(hub(here: false)), "on another Space")
            t.expect(floats(hub(), keeps: true), "kept beside it, as Settings says")
            t.expect(floats(hub(), fetched: true), "asked for")
            t.expect(!floats(hub(visible: false), home: .menuBar) && !floats(hub(), home: .menuBar, keeps: true, fetched: true),
                     "in the menu bar they are the lamp's to open, never this rule's")
        },

        TestCase("A quit asks only a person, and only when something ends with it: how many, and which") { t in
            let one = QuitQuestion.Ending(kind: .session, name: "shop")
            let far = QuitQuestion.Ending(kind: .session, name: "blog", host: "node")
            let shell = QuitQuestion.Ending(kind: .shell, name: "shop", host: "node")
            t.expect(QuitQuestion.of([], cause: .person) == nil, "nothing ends: it just quits")
            for cause in [QuitQuestion.Cause.signal, .shutdown, .update] {
                t.expect(QuitQuestion.of([one], cause: cause) == nil, "nobody to ask: \(cause)")
            }
            let asks = QuitQuestion.of([one], cause: .person)
            t.expectEqual(asks?.title, "Quitting ends 1 session.")
            t.expect(asks?.message.contains("• shop\n") == true, "which: \(asks?.message ?? "")")
            let three = QuitQuestion.of([one, far, shell], cause: .person)
            t.expectEqual(three?.title, "Quitting ends 2 sessions and 1 shell.")
            t.expect(three?.message.contains("• blog on node") == true && three?.message.contains("• Shell in shop on node") == true,
                     "where each runs: \(three?.message ?? "")")
            let many = QuitQuestion.of((1...11).map { QuitQuestion.Ending(kind: .session, name: "s\($0)") }, cause: .person)
            t.expect(many?.message.contains("• s8\n• and 3 more") == true, "eight named, the rest counted")
            t.expect(QuitQuestion.update([]) == nil && QuitQuestion.update([one])?.contains("shop") == true, "the updater's question says the same")
        },

        TestCase("The Dock's number is the Inbox's Needs you, and nothing at zero") { t in
            t.expectEqual(DockTile.badge(needsYou: 3), "3")
            t.expect(DockTile.badge(needsYou: 0) == nil && DockTile.badge(needsYou: nil) == nil, "no zero, and nothing where nothing says")
        },

        TestCase("The Dock's menu lists the conversations that wait: needs you, then stopped, then done; named in a project of several") { t in
            let state = TrafficLightState(sessions: Dictionary(uniqueKeysWithValues: [
                session("a", .ready, "shop"), session("b", .working, "blog"), session("c", .awaiting, "docs"),
                session("d", .failed, "site"), session("e", .idle, "site"),
            ].map { ($0.id, $0) }))
            let waiting = DockTile.waiting(ColumnLayout.render(state, options: ColumnOptions()).rows)
            t.expectEqual(waiting.map(\.sessionId), ["c", "d", "a"], "\(waiting)")
            t.expect(waiting[0].title.hasSuffix("· needs you") && waiting[1].title.hasSuffix("· stopped") && waiting[2].title.hasSuffix("· done, to read"),
                     "\(waiting.map(\.title))")
            t.expect(waiting[1].title.hasPrefix("site · "), "one of two in its project says which: \(waiting[1].title)")
        },

        TestCase("What the Hub was on is one line, and a line that is not one is nothing") { t in
            for selection in [HubSelection.row("abc"), .project(root: "/home/dev/a b", host: nil), .project(root: "/srv/x", host: "dev@node")] {
                t.expectEqual(HubSelection(stored: selection.stored), selection)
            }
            for bad in ["", "row", "row\t", "project\t\t", "project\tnode", "other\tx"] {
                t.expect(HubSelection(stored: bad) == nil, "«\(bad)»")
            }
        },

        TestCase("A window says what its closing does: a session that ends when closed goes back to the Hub (D168)") { t in
            let direct = LiveTarget.temporary(host: nil, folder: "/home/dev/shop",
                                              start: .new(sessionId: "0a0a0a0a-1111-4aaa-8bbb-000000000001"))
            t.expect(direct.map { LiveWords.of($0).closing.contains("back in the Hub") } == true, "\(String(describing: direct))")
            t.expect(LiveWords.of(.job("0f0f0f0f")).closing.contains("detaches"), "a background job is left")
        },
    ])
}
