import Foundation
@testable import LampBoardCore
import TestKit

/// Hide (the person's decision, 5 December 2026): a hidden project goes down to a zone «Hidden» at
/// the foot of the column, below «No session», closed by default. It stays there while its agents
/// work or something waits for the person; the closed header says only a count; «Show» brings it back.
/// Nothing stops: its sessions keep running.
enum HiddenZoneSuite {

    private static let t0 = Date(timeIntervalSince1970: 1_760_000_000)

    private static func session(_ id: String, _ status: SessionStatus, path: String) -> SessionState {
        SessionState(id: id, status: status, workspace: Workspace(path: path), updatedAt: t0, statusSince: t0)
    }

    private static func state(_ sessions: [SessionState]) -> TrafficLightState {
        TrafficLightState(sessions: Dictionary(uniqueKeysWithValues: sessions.map { ($0.id, $0) }))
    }

    private static func entry(_ path: String, sessions: [String] = []) -> ProjectList.Entry {
        ProjectList.entries(attached: [AttachedProject(path: path, host: nil, addedAt: t0)],
                            sessions: sessions.map { .init(id: $0, path: path, host: nil, updatedAt: t0) })[0]
    }

    private static func list(_ sessions: [SessionState], hidden: Set<String>, entries: [ProjectList.Entry] = []) -> ProjectColumn.List {
        ProjectColumn.list(state(sessions), options: ColumnOptions(order: ["/p/a", "/p/h", "/p/k"], hidden: hidden), entries: entries, expanded: [])
    }

    static let suite = TestSuite("Hidden zone", [

        TestCase("A hidden project stays in Hidden while its agents work or it waits for you; it never comes back by itself") { t in
            for status in [SessionStatus.working, .awaiting, .ready, .failed, .idle] {
                let shown = list([session("a", .working, path: "/p/a"), session("h", status, path: "/p/h")], hidden: ["/p/h"])
                t.expectEqual(shown.groups.map(\.row.workspace.path), ["/p/a"], "\(status): not in the main part")
                t.expectEqual(shown.hiddenRows.map(\.workspace.path), ["/p/h"], "\(status): in Hidden")
                t.expectEqual(shown.hiddenRows.first?.sessions.map(\.id), ["h"], "\(status): its session still runs, nothing stops")
                t.expectEqual(shown.hiddenGroups.map(\.id), shown.hiddenRows.map(\.id), "\(status): drawn as a project once the zone opens")
            }
        },

        TestCase("The closed header says only a count: «Hidden · 1 waiting», or «Hidden · 3» when nothing waits") { t in
            let quiet = list([session("h", .working, path: "/p/h"), session("k", .idle, path: "/p/k")], hidden: ["/p/h", "/p/k", "/p/e"],
                             entries: [entry("/p/h", sessions: ["h"]), entry("/p/k", sessions: ["k"]), entry("/p/e")])
            t.expectEqual(quiet.hiddenZone().count, 3, "with a session and without")
            t.expectEqual(quiet.hiddenZone().waiting, 0)
            t.expectEqual(quiet.hiddenZone().header, "Hidden · 3")
            let asks = list([session("h", .awaiting, path: "/p/h"), session("h2", .ready, path: "/p/h"), session("k", .working, path: "/p/k")],
                            hidden: ["/p/h", "/p/k"])
            t.expectEqual(asks.hiddenZone().waiting, 1, "a project, not its conversations; a working one is not waiting")
            t.expectEqual(asks.hiddenZone().header, "Hidden · 1 waiting")
            t.expectEqual(asks.hiddenZone(waiting: ["/p/k"]).header, "Hidden · 2 waiting", "an Inbox item that needs you counts too")
            t.expectEqual(asks.hiddenZone(waiting: ["/p/a"]).waiting, 1, "but only for a hidden project")
            t.expect(list([session("a", .working, path: "/p/a")], hidden: []).hiddenZone().isEmpty, "nothing hidden: no zone")
        },

        TestCase("Item 107: the closed header has a lamp whenever it says something waits, an Inbox item's included") { t in
            let quiet = list([session("h", .working, path: "/p/h")], hidden: ["/p/h"], entries: [entry("/p/h", sessions: ["h"])])
            t.expectEqual(quiet.hiddenZone().lamp, nil, "nothing waits: no lamp")
            let asks = list([session("h", .ready, path: "/p/h"), session("h2", .awaiting, path: "/p/h")], hidden: ["/p/h"])
            t.expectEqual(asks.hiddenZone().lamp, .awaiting, "the most urgent of what waits")
            let item = list([session("h", .working, path: "/p/h")], hidden: ["/p/h", "/p/e"], entries: [entry("/p/h", sessions: ["h"]), entry("/p/e")])
            t.expectEqual(item.hiddenZone(waiting: ["/p/e"]).header, "Hidden · 1 waiting")
            t.expectEqual(item.hiddenZone(waiting: ["/p/e"]).lamp, .awaiting, "an Inbox item that needs you lights it too (3.0.101: «1 waiting», no lamp)")
        },

        TestCase("Show brings it back into the main part, in the person's order") { t in
            let sessions = [session("a", .working, path: "/p/a"), session("h", .awaiting, path: "/p/h")]
            t.expectEqual(list(sessions, hidden: ["/p/h"]).groups.map(\.row.workspace.path), ["/p/a"])
            let back = list(sessions, hidden: [])
            t.expectEqual(back.groups.map(\.row.workspace.path), ["/p/a", "/p/h"])
            t.expect(back.hiddenZone().isEmpty)
        },

        TestCase("On a hidden project the menu offers «Show», on any other «Hide»: the same command") { t in
            func titles(_ hidden: Bool) -> [String] {
                Menus.project(ProjectMenuState(isAttached: true, folder: "shop", isHidden: hidden)).compactMap {
                    if case .item(.hide, let title, let checked, _, _) = $0 { return title + (checked ? " ✓" : "") }
                    return nil
                }
            }
            t.expectEqual(titles(false), ["Hide"])
            t.expectEqual(titles(true), ["Show"])
        },

        TestCase("Remove is still offered beside Hide on a kept project") { t in
            let entries = Menus.project(ProjectMenuState(isAttached: true, folder: "shop", isHidden: true))
            t.expect(entries.contains { if case .item(.removeFromProjects, _, _, _, _) = $0 { return true }; return false })
        },
    ])
}
