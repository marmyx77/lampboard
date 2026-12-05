import Foundation
@testable import LampBoardCore
import TestKit

/// The projects as headings (§22, D195): what speaks under one, what folds, what a
/// heading says, which are in «No session», and where one dragged among them lands.
enum ProjectColumnSuite {

    private static let t0 = Date(timeIntervalSince1970: 1_760_000_000)

    private static func session(_ id: String, _ status: SessionStatus, path: String, host: String? = nil, since: TimeInterval = 0) -> SessionState {
        SessionState(id: id, status: status, workspace: Workspace(path: path, host: host),
                     updatedAt: t0.addingTimeInterval(since), statusSince: t0.addingTimeInterval(since))
    }

    private static func state(_ sessions: [SessionState]) -> TrafficLightState {
        TrafficLightState(sessions: Dictionary(uniqueKeysWithValues: sessions.map { ($0.id, $0) }))
    }

    private static func row(_ sessions: [SessionState], order: [String] = []) -> ColumnRow {
        ColumnRow(id: sessions[0].workspace.key, workspace: sessions[0].workspace, sessions: sessions, order: order)
    }

    private static func entry(_ path: String, host: String? = nil, sessions: [String] = []) -> ProjectList.Entry {
        ProjectList.entries(attached: [AttachedProject(path: path, host: host, addedAt: t0)],
                            sessions: sessions.map { .init(id: $0, path: path, host: host, updatedAt: t0) })[0]
    }

    static let suite = TestSuite("Project column", [

        TestCase("Folding folds only the silent ones; whoever works, waits or answered keeps its line") { t in
            let all: [SessionState] = [session("idle", .idle, path: "/p/shop"), session("work", .working, path: "/p/shop"),
                                       session("ask", .awaiting, path: "/p/shop"), session("done", .ready, path: "/p/shop"),
                                       session("fail", .failed, path: "/p/shop"), session("wait", .waiting, path: "/p/shop"),
                                       session("rest", .idle, path: "/p/shop")]
            let order = all.map(\.id)
            let folded = ProjectColumn.group(row(all, order: order), isOpen: false)
            t.expectEqual(folded.lines.map(\.id), ["work", "ask", "done", "fail", "wait"])
            t.expectEqual(folded.folded.map(\.id), ["idle", "rest"])
            t.expectEqual(folded.silent, 2)
            t.expect(folded.canFold, "two to show: a chevron")
            let open = ProjectColumn.group(row(all, order: order), isOpen: true)
            t.expectEqual(open.lines.map(\.id), order, "open, all of them, in the person's order")
            t.expectEqual(open.silent, 0, "nothing out of sight: no ring")
            t.expect(open.canFold, "and a chevron to fold them again")
            let loud = ProjectColumn.group(row([all[1]]), isOpen: false)
            t.expect(!loud.canFold, "nothing to fold: no chevron")
        },

        TestCase("Seven conversations at rest are all there once opened: no line is behind a cap") { t in
            let seven = (1...7).map { session("s\($0)", .idle, path: "/p/shop") }
            t.expectEqual(ProjectColumn.group(row(seven), isOpen: true).lines.count, 7)
            t.expectEqual(ProjectColumn.group(row(seven), isOpen: false).silent, 7)
        },

        TestCase("The director's line first, wherever it is stored and whatever its state") { t in
            let all = [session("a", .working, path: "/p/shop"), session("boss", .idle, path: "/p/shop"), session("b", .working, path: "/p/shop")]
            let open = ProjectColumn.group(row(all, order: ["a", "boss", "b"]), isOpen: true, directors: ["boss"])
            t.expectEqual(open.lines.map(\.id), ["boss", "a", "b"])
            t.expectEqual(ProjectColumn.group(row(all, order: ["a", "boss", "b"]), isOpen: false, directors: ["boss"]).lines.map(\.id), ["a", "b"],
                          "silent and folded, it is not drawn")
        },

        TestCase("With «Only what's waiting», what does not wait folds too, and no project leaves the list") { t in
            let lights = state([session("w", .awaiting, path: "/p/waits"), session("k", .working, path: "/p/works"),
                                session("r", .idle, path: "/p/rests", since: -13 * 3_600), session("h", .ready, path: "/p/hides")])
            let options = ColumnOptions(onlyWaiting: true, order: ["/p/rests", "/p/works", "/p/waits"], hidden: ["/p/hides"])
            let list = ProjectColumn.list(lights, options: options, entries: [], expanded: [])
            t.expectEqual(list.groups.map(\.row.workspace.path), ["/p/rests", "/p/works", "/p/waits"], "every project, at rest for half a day too, in its place")
            t.expectEqual(list.groups.map { $0.lines.map(\.id) }, [[], [], ["w"]])
            t.expectEqual(list.groups.map(\.silent), [1, 0, 0], "the ring counts the silent ones, not the filtered")
            t.expectEqual(list.filteredOut, 1)
            t.expectEqual(list.hiddenRows.map(\.workspace.path), ["/p/hides"])
            t.expectEqual(list.hidden?.needsAttention, true, "hidden, it lights its line up")
        },

        TestCase("«No session»: a project with none, here or where the machine answers; cannot check is not none") { t in
            let entries = [entry("/p/live", sessions: ["l"]), entry("/p/none"), entry("/srv/far", host: "node"), entry("/srv/dark", host: "mac2"),
                           entry("/srv/new", host: "mac3"), entry("/p/away")]
            let sight: (String) -> ProjectColumn.Sight = { ["node": .answers, "mac2": .silent][$0] ?? .unknown }
            let options = ColumnOptions(hidden: ["/p/away"])
            let none = ProjectColumn.list(state([session("l", .idle, path: "/p/live")]), options: options, entries: entries, expanded: [], sight: sight)
            t.expectEqual(none.groups.map(\.row.workspace.path), ["/p/live"], "silent is alive: not under «No session»")
            t.expectEqual(none.noSession.map(\.path), ["/p/none", "/srv/far"])
            t.expectEqual(none.unchecked.map(\.path), ["/srv/dark"], "silent: kept in the list")
            t.expectEqual(none.checking.map(\.path), ["/srv/new"], "never asked: being checked")
            t.expectEqual(none.hiddenEmpty.map(\.path), ["/p/away"])
            t.expectEqual(none.hiddenCount, 1)
            // A project gains a session and moves up; its last one ends and it goes back.
            let gained = ProjectColumn.list(state([session("n", .working, path: "/p/none")]), options: options,
                                            entries: [entry("/p/none", sessions: ["n"])], expanded: [])
            t.expectEqual(gained.groups.map(\.row.workspace.path), ["/p/none"])
            t.expect(gained.noSession.isEmpty, "no longer at the foot")
        },

        TestCase("Item 57: a team a machine keeps for a project in no line of the column is loose, to be forgotten; one with a line is not") { t in
            func team(_ name: String, _ folder: String) -> TeamLive {
                TeamLive(project: name, folder: folder, name: name, mode: .org, director: "chief", account: "default", roles: [], at: Date(timeIntervalSince1970: 0))
            }
            let nodes = ["box": TeamsWire([team("shop", "/srv/shop"), team("prova-squadra", "/srv/prova-squadra")]),
                         "far": TeamsWire([team("shop", "/srv/shop")])]
            let entries = [entry("/srv/shop", host: "box"), entry("/srv/prova-squadra"), entry("/srv/other", host: "box", sessions: ["s1"])]
            t.expectEqual(ProjectColumn.loose(nodes, entries: entries).map { "\($0.host) \($0.project)" }, ["box prova-squadra", "far shop"],
                          "the same folder on this Mac, or on another machine, is not that machine's project")
            t.expectEqual(ProjectColumn.loose(["test": TeamsWire([team("shop", "/srv/shop")])], entries: [entry("/srv/shop")], anyHost: ["test"]), [],
                          "the tests' machine stands for any")
            t.expectEqual(ProjectColumn.loose([:], entries: entries), [])
        },

        TestCase("Right after launch, a machine not asked yet draws no heading of its folders: they are being checked, then settle") { t in
            // Mac round, 04/12 (item 45): every folder of the node was a heading for under a minute.
            let entries = [entry("/p/here"), entry("/srv/a", host: "node"), entry("/srv/b", host: "node"), entry("/srv/c", host: "mac2")]
            let launch = ProjectColumn.list(state([]), options: ColumnOptions(), entries: entries, expanded: [], sight: { _ in .unknown })
            t.expectEqual(launch.unchecked.map(\.path), [], "no heading for what nobody has looked at yet")
            t.expectEqual(launch.standing.map(\.path), [])
            t.expectEqual(launch.noSession.map(\.path), ["/p/here"], "this Mac's own are known at once")
            t.expectEqual(launch.checking.map(\.path), ["/srv/a", "/srv/b", "/srv/c"], "one line says they are being checked")
            let settled = ProjectColumn.list(state([]), options: ColumnOptions(), entries: entries, expanded: [],
                                             sight: { ["node": .answers, "mac2": .silent][$0] ?? .unknown })
            t.expectEqual(settled.noSession.map(\.path), ["/p/here", "/srv/a", "/srv/b"], "answered: under «No session», as before")
            t.expectEqual(settled.unchecked.map(\.path), ["/srv/c"], "silent: still «cannot check»")
            t.expectEqual(settled.checking.map(\.path), [])
        },

        TestCase("A project made in the Hub, or with a team, is a heading with no session; the rest wait under «No session»") { t in
            let made = ProjectList.entries(attached: [AttachedProject(path: "/srv/libri", host: "node", addedAt: t0, made: true)], sessions: [])[0]
            let entries = [entry("/p/old"), made, entry("/srv/crew", host: "node"), entry("/srv/far", host: "mac2"), entry("/p/away")]
            let sight: (String) -> ProjectColumn.Sight = { ["node": .answers, "mac2": .silent][$0] ?? .unknown }
            let teams: Set<String> = ["/srv/crew", "/srv/far", "/p/away"]
            let list = ProjectColumn.list(state([]), options: ColumnOptions(hidden: ["/p/away"]), entries: entries, expanded: [], sight: sight,
                                          stands: { $0.made || teams.contains($0.path) })
            t.expectEqual(list.standing.map(\.path), ["/srv/libri", "/srv/crew"], "made here, or a team's: listed at once, in their order")
            t.expectEqual(list.noSession.map(\.path), ["/p/old"], "only the others fold under «No session»")
            t.expectEqual(list.unchecked.map(\.path), ["/srv/far"], "a machine that does not answer is still «cannot check»")
            t.expectEqual(list.hiddenEmpty.map(\.path), ["/p/away"], "hidden by the person stays hidden")
            // It gains a conversation: a group like any other, and no longer standing alone.
            let gained = ProjectColumn.list(state([session("c", .working, path: "/srv/libri", host: "node")]), options: ColumnOptions(),
                                            entries: [ProjectList.entries(attached: [AttachedProject(path: "/srv/libri", host: "node", addedAt: t0, made: true)],
                                                                          sessions: [.init(id: "c", path: "/srv/libri", host: "node", updatedAt: t0)])[0]],
                                            expanded: [], stands: { $0.made })
            t.expectEqual(gained.groups.map(\.row.workspace.path), ["/srv/libri"])
            t.expect(gained.standing.isEmpty, "with a session it is a group, drawn once")
        },

        TestCase("A project taken from its machine is no heading: its team there has no role, only the problem of a folder that is gone") { t in
            func team(roles: [String], problems: [String] = []) -> TeamLive {
                TeamLive(project: "p", folder: "/srv/p", name: "p", mode: .flat, account: "default",
                         roles: roles.map { TeamLive.Role(slug: $0, name: $0, agent: "claude", how: "") }, problems: problems, at: t0)
            }
            let gone = team(roles: [], problems: ["TEAM.md is missing"])
            t.expect(ProjectColumn.stands(made: false, team: team(roles: ["chief"])), "a team that runs")
            t.expect(ProjectColumn.stands(made: true, team: nil), "made here, no team yet")
            t.expect(!ProjectColumn.stands(made: false, team: nil), "only attached: under «No session»")
            t.expect(!ProjectColumn.stands(made: false, team: gone), "teams.json still names it, its folder is gone (projects detach)")
            t.expect(!ProjectColumn.stands(made: true, team: gone), "made here, then taken away")
            t.expect(ProjectColumn.stands(made: false, team: team(roles: ["chief"], problems: ["a skill is missing"])), "a team with a problem still runs")
        },

        TestCase("Row 44: a kept project whose folder its machine says is gone is drawn nowhere; the one of the same name that is there stays") { t in
            // Real use, 4 December 2026: «invoices» twice under «No session», both on box: /home/dev/invoices,
            // and /home/dev/Contents/work/invoices/invoices, kept in the list and no longer on the machine.
            let there = entry("/home/dev/invoices", host: "box")
            let taken = entry("/home/dev/Contents/work/invoices/invoices", host: "box")
            let list = ProjectColumn.list(state([]), options: ColumnOptions(), entries: [there, taken], expanded: [],
                                          gone: { $0.workspaceKey == taken.workspaceKey })
            t.expectEqual(list.noSession.map(\.path), ["/home/dev/invoices"])
            let silent = ProjectColumn.list(state([]), options: ColumnOptions(), entries: [there, taken], expanded: [], sight: { _ in .silent },
                                            gone: { $0.workspaceKey == taken.workspaceKey })
            t.expectEqual(silent.unchecked.map(\.path), ["/home/dev/invoices"], "nor under a machine that does not answer")
            let made = ProjectColumn.list(state([]), options: ColumnOptions(), entries: [there, taken], expanded: [], stands: { _ in true },
                                          gone: { $0.workspaceKey == taken.workspaceKey })
            t.expectEqual(made.standing.map(\.path), ["/home/dev/invoices"], "nor as a heading")
            t.expectEqual(ProjectColumn.list(state([]), options: ColumnOptions(), entries: [there, taken], expanded: []).noSession.count, 2,
                          "not known gone: both, as before")
        },

        TestCase("Row 44: which kept folders are gone, asked of the machine in one shell") { t in
            let root = NSTemporaryDirectory() + "gone-\(UUID().uuidString)"
            try? FileManager.default.createDirectory(atPath: root + "/invoices", withIntermediateDirectories: true)
            _ = FileManager.default.createFile(atPath: root + "/file", contents: Data())
            defer { try? FileManager.default.removeItem(atPath: root) }
            let asked = [root + "/invoices", root + "/work/invoices/invoices", root + "/file", root + "/it's here?"]
            guard let script = FolderCheck.script(asked) else { return t.fail("no script") }
            let out = (try? Command.run("/bin/sh", ["-c", script], deadline: 10))?.output ?? ""
            t.expectEqual(FolderCheck.missing(out, asked: asked), [root + "/work/invoices/invoices", root + "/file", root + "/it's here?"])
            t.expect(FolderCheck.answered(out), "a whole answer: \(out)")
            t.expect(!FolderCheck.answered(""), "a machine that said nothing was not asked")
            t.expect(!FolderCheck.answered(nil))
            t.expectNil(FolderCheck.script(["relative"]), "a path that is not whole")
            t.expectNil(FolderCheck.script(["/a\nb"]), "a line break")
            t.expectEqual(FolderCheck.missing("/elsewhere\n", asked: [root]), [], "only what was asked")
        },

        TestCase("Item 108: a found conversation's folder is asked again each time the search opens, not only every five minutes") { t in
            let now = Date(), opened = now.addingTimeInterval(-20)
            t.expect(FolderCheck.due(asked: nil, opened: opened, now: now, every: 300), "never asked")
            t.expect(FolderCheck.due(asked: now.addingTimeInterval(-60), opened: opened, now: now, every: 300),
                     "asked before this search opened: its project may have gone to the Trash since")
            t.expect(!FolderCheck.due(asked: now.addingTimeInterval(-5), opened: opened, now: now, every: 300), "asked in this search: once is enough")
            t.expect(FolderCheck.due(asked: now.addingTimeInterval(-301), opened: nil, now: now, every: 300), "older than the spacing")
            t.expect(!FolderCheck.due(asked: now.addingTimeInterval(-60), opened: nil, now: now, every: 300), "not opened: the spacing alone")
        },

        TestCase("A folder kept apart (LampMaster's) is no hidden project: nothing says «1 hidden project» for it") { t in
            let lights = state([session("lm", .idle, path: "/lm"), session("a", .working, path: "/p/a")])
            let options = ColumnOptions(hidden: ["/lm"])
            let before = ProjectColumn.list(lights, options: options, entries: [], expanded: [])
            t.expectEqual(before.hiddenCount, 1, "without the folder named apart, it counts as hidden")
            let list = ProjectColumn.list(lights, options: options, entries: [], expanded: [], apart: ["/lm"])
            t.expectEqual(list.hiddenCount, 0)
            t.expectNil(list.hidden, "no hidden line at all")
            t.expectEqual(list.groups.map(\.row.workspace.path), ["/p/a"])
            let both = ProjectColumn.list(state([session("lm", .awaiting, path: "/lm"), session("h", .idle, path: "/p/h")]),
                                          options: ColumnOptions(hidden: ["/lm", "/p/h"]), entries: [], expanded: [], apart: ["/lm"])
            t.expectEqual(both.hiddenRows.map(\.workspace.path), ["/p/h"], "a project the person hid is still counted")
            t.expectEqual(both.hidden?.needsAttention, false, "and LampMaster asking does not light the hidden line")
        },

        TestCase("A heading says the project's facts, in their order, and nothing of one conversation") { t in
            let all = [session("a", .working, path: "/srv/shop", host: "node"), session("b", .idle, path: "/srv/shop", host: "node")]
            var project = ProjectColumn.Project()
            project.stopped = true
            project.leader = "Ada"
            project.muted = true
            project.host = "node"
            project.cannotCheck = true
            let folded = ProjectColumn.group(row(all), isOpen: false)
            t.expectEqual(ProjectColumn.facts(project, group: folded),
                          [.stopped, .mark(.init(status: .working, count: 1)), .silent(1), .muted, .cannotCheck(host: "node", since: nil), .team(leader: "Ada"), .machine("node")])
            t.expectEqual(ProjectColumn.facts(ProjectColumn.Project(), group: ProjectColumn.group(row([all[1]]), isOpen: true)), [.machine(nil)],
                          "open, with no condition that holds: where it lives")
            t.expectEqual(ProjectColumn.facts(ProjectColumn.Project(), group: nil), [.machine(nil)], "with no session, no ring")
        },

        TestCase("A heading's mark: red and orange over everything, both when both; else the most urgent alone, with its count") { t in
            func marks(_ statuses: [SessionStatus]) -> [ProjectColumn.Mark] {
                ProjectColumn.marks(of: statuses.enumerated().map { session("s\($0.offset)", $0.element, path: "/p/shop") })
            }
            t.expectEqual(marks([.working, .awaiting, .ready, .failed, .awaiting]), [.init(status: .failed, count: 1), .init(status: .awaiting, count: 2)])
            t.expectEqual(marks([.working, .working, .awaiting]), [.init(status: .awaiting, count: 1)], "orange always wins over yellow")
            t.expectEqual(marks([.working, .failed, .ready]), [.init(status: .failed, count: 1)], "red hides green too")
            t.expectEqual(marks([.working, .ready, .waiting, .ready]), [.init(status: .ready, count: 2)], "green before yellow, as everywhere in the app")
            t.expectEqual(marks([.waiting, .working]), [.init(status: .working, count: 1)])
            t.expectEqual(marks([.waiting, .idle]), [.init(status: .waiting, count: 1)])
            t.expectEqual(marks([.idle, .idle]), [], "silent: the ring says it")
        },

        TestCase("Its card is the project's: where it is, its team, the living by state, the Inbox, the last word") { t in
            var project = ProjectColumn.Project()
            project.path = "~/Development/shop"
            project.account = "studio"
            project.leader = "director"
            project.needsYou = 2
            project.broken = 1
            let all = [session("a", .working, path: "/p/shop"), session("b", .idle, path: "/p/shop"), session("c", .idle, path: "/p/shop"),
                       session("d", .awaiting, path: "/p/shop")]
            let card = ProjectColumn.card(name: "shop", project, group: ProjectColumn.group(row(all), isOpen: false), now: t0)
            t.expectEqual(Array(card.components(separatedBy: "\n").prefix(5)),
                          ["shop", "~/Development/shop · This Mac", "Account studio · org chart, director director",
                           "4 live: 1 needs you, 1 working, 2 silent", "Inbox: 1 broken, 2 need you"])
            t.expect(card.contains("Last activity "), card)
            let none = ProjectColumn.card(name: "shop", project, group: nil, now: t0)
            t.expect(none.contains("No session running"), none)
            project.host = "node"
            project.cannotCheck = true
            t.expect(ProjectColumn.card(name: "shop", project, group: nil, now: t0).contains("cannot be checked"), "never «no session» of a machine that does not answer")
        },

        TestCase("A project dragged among others lands by its neighbour, whatever else the order holds") { t in
            // Rows at rest were in one count and not in the other: by index it landed elsewhere.
            let order = ["rested", "echo", "gone", "delta", "alpha", "bravo"]
            t.expectEqual(RowOrder.placing("echo", before: "bravo", after: "bravo", in: order), ["rested", "gone", "delta", "alpha", "echo", "bravo"])
            t.expectEqual(RowOrder.placing("bravo", before: "rested", after: "bravo", in: order), ["bravo", "rested", "echo", "gone", "delta", "alpha"])
            t.expectEqual(RowOrder.placing("rested", before: nil, after: "bravo", in: order), ["echo", "gone", "delta", "alpha", "bravo", "rested"])
            t.expectEqual(RowOrder.placing("echo", before: "echo", after: "bravo", in: order), order)
            t.expectEqual(RowOrder.placing("new", before: "alpha", after: "bravo", in: order), ["rested", "echo", "gone", "delta", "new", "alpha", "bravo"])
            t.expectEqual(RowOrder.placing("echo", before: "unknown", after: "bravo", in: order), order, "an anchor nobody knows changes nothing")
        },

        TestCase("The panel is as tall as what it draws: headings, two-line rows, slim ones, the asks they hold") { t in
            let sizes = PanelMetrics.Sizes(row: 24, subRow: 22, spacing: 2, blockInset: 3, tail: 16, padding: 8, footer: 24, issueStrip: 22, inlineAsk: 40)
            let all = [session("a", .working, path: "/p/shop"), session("b", .idle, path: "/p/shop"), session("c", .awaiting, path: "/p/shop")]
            let folded = ProjectColumn.group(row(all), isOpen: false), open = ProjectColumn.group(row(all), isOpen: true)
            t.expectEqual(Double(PanelMetrics.groupHeight(folded, sizes: sizes)), 88.0, "22 and two of 33")
            t.expectEqual(Double(PanelMetrics.groupHeight(open, sizes: sizes)), 108.0, "and one of 20")
            t.expectEqual(Double(PanelMetrics.groupHeight(folded, asking: ["c"], sizes: sizes)), 128.0, "and its ask")
            let whole = PanelMetrics.wideHeight(groups: [88, 22], extras: 1, resting: true, showsIssue: false, sizes: sizes)
            t.expectEqual(Double(whole), 208.0, "a gap between each, the padding, the foot")
        },

        TestCase("What is dragged takes the place of what is under the pointer; over itself, nowhere") { t in
            let boxes: [(top: Double, bottom: Double)] = [(0, 30), (33, 180), (183, 211)]
            t.expectEqual(HubRows.gap(at: -5, among: boxes, from: 2), 0)
            t.expectEqual(HubRows.gap(at: 40, among: boxes, from: 2), 1, "from below: before it")
            t.expectEqual(HubRows.gap(at: 40, among: boxes, from: 0), 2, "from above, on its heading: after the whole of it")
            t.expectEqual(HubRows.gap(at: 31, among: boxes, from: 2), 0, "between two: the nearer")
            t.expectEqual(HubRows.gap(at: 900, among: boxes, from: 0), 3, "under the last: at the end")
            t.expectEqual(HubRows.gap(at: 20, among: boxes, from: 0), nil)
        },
    ])
}
