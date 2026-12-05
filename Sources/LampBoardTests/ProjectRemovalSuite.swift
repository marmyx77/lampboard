import Foundation
@testable import LampBoardCore
import TestKit

/// Rows 74–75 of the Mac round of 5 December 2026, as the person decided them: Remove on a project
/// means LampBoard forgets it. Its sessions stop, and it is in no section of the column afterwards,
/// «No sessions» included. The folder stays. With an agent at work the question names it, and the
/// button says «Stop and remove».
enum ProjectRemovalSuite {

    private static let t0 = Date(timeIntervalSince1970: 1_765_000_000)

    private static func session(_ id: String, _ status: SessionStatus, path: String, host: String? = nil, title: String? = nil) -> SessionState {
        SessionState(id: id, status: status, workspace: Workspace(path: path, host: host), updatedAt: t0, statusSince: t0, title: title)
    }

    private static func state(_ sessions: [SessionState]) -> TrafficLightState {
        TrafficLightState(sessions: Dictionary(uniqueKeysWithValues: sessions.map { ($0.id, $0) }))
    }

    /// Every path the column draws, section by section.
    private static func everywhere(_ list: ProjectColumn.List) -> [String] {
        list.groups.map(\.row.workspace.path) + list.unchecked.map(\.path) + list.standing.map(\.path) + list.noSession.map(\.path)
            + list.hiddenRows.map(\.workspace.path) + list.hiddenEmpty.map(\.path)
    }

    static let suite = TestSuite("Project removal: LampBoard forgets the project (rows 74–75)", [

        TestCase("After Remove the project is in no section of the column, «No sessions» included; another stays") { t in
            let notte = Workspace(path: "/srv/prova-notte", host: "node")
            let lights = state([session("live", .working, path: notte.path, host: "node"),
                                session("rest", .idle, path: notte.path, host: "node"),
                                session("other", .idle, path: "/srv/cafe", host: "node")])
            let attached = [AttachedProject(path: notte.path, host: "node", addedAt: t0, made: true),
                            AttachedProject(path: "/srv/cafe", host: "node", addedAt: t0),
                            AttachedProject(path: "/srv/empty", host: "node", addedAt: t0)]
            let after = ProjectRemoval.forgetting(notte, in: lights, at: t0 + 1)
            let kept = ProjectList.removing(ProjectList.key(path: notte.path, host: notte.host), from: attached)
            let entries = ProjectList.entries(attached: kept, state: after)
            for options in [ColumnOptions(), ColumnOptions(hidden: [notte.key])] {
                let list = ProjectColumn.list(after, options: options, entries: entries, expanded: [], stands: { $0.made })
                t.expect(!everywhere(list).contains(notte.path), "prova-notte is still drawn: \(everywhere(list))")
                t.expect(everywhere(list).contains("/srv/cafe"), "another project stays: \(everywhere(list))")
                t.expect(list.hidden?.workspaceNames.contains("prova-notte") != true, "nor counted among the hidden ones")
            }
            t.expectEqual(ProjectRemoval.sessions(of: notte, in: after).count, 0, "none of its sessions is left")
            t.expect(!after.admits(sessionId: "live", evidenceAt: t0), "what was known before Remove does not bring it back")
            t.expect(after.admits(sessionId: "live", evidenceAt: t0 + 2), "a session that speaks after it does")
            t.expectEqual(after.sessions["other"]?.id, "other", "another project's session stays")
        },

        TestCase("Remove ends every session of the project, and only of the project") { t in
            let notte = Workspace(path: "/srv/prova-notte", host: "node")
            let lights = state([session("live", .working, path: notte.path, host: "node"),
                                session("held", .idle, path: notte.path, host: "node"),
                                session("mac", .working, path: notte.path),
                                session("other", .working, path: "/srv/cafe", host: "node")])
            t.expectEqual(Set(ProjectRemoval.sessions(of: notte, in: lights).map(\.id)), ["live", "held"],
                          "the machine's own: a folder of the same path on this Mac is another project")
        },

        TestCase("With an agent at work the question names it and the button says «Stop and remove»") { t in
            let notte = Workspace(path: "/srv/prova-notte", host: "node")
            let lights = state([session("a", .working, path: notte.path, host: "node", title: "front-desk"),
                                session("b", .idle, path: notte.path, host: "node", title: "content-lead"),
                                session("c", .working, path: "/srv/cafe", host: "node", title: "barista")])
            let working = ProjectRemoval.working(of: notte, in: lights) { $0.title ?? $0.workspace.name }
            t.expectEqual(working, ["front-desk"], "only who works now, only in this project")
            let message = RemoveProjectQuestion.message(host: "node", working: working)
            t.expect(message.hasPrefix("front-desk is working now: it stops."), message)
            t.expect(message.contains("Its folder stays on node: nothing in it is deleted."), message)
            t.expect(!message.contains("Its conversations go on"), "they do not: \(message)")
            t.expectEqual(RemoveProjectQuestion.confirm(working: working), "Stop and remove")
            let two = RemoveProjectQuestion.message(host: "node", working: ["front-desk", "content-lead"])
            t.expect(two.hasPrefix("front-desk and content-lead are working now: they stop."), two)
            let three = RemoveProjectQuestion.message(host: nil, working: ["a", "b", "c"])
            t.expect(three.hasPrefix("a, b and c are working now: they stop."), three)
        },

        TestCase("With nobody at work the one-gesture question stays as it was: «Remove»") { t in
            let quiet = state([session("a", .idle, path: "/srv/prova-notte", host: "node", title: "front-desk")])
            let working = ProjectRemoval.working(of: Workspace(path: "/srv/prova-notte", host: "node"), in: quiet) { $0.displayName }
            t.expectEqual(working, [])
            t.expectEqual(RemoveProjectQuestion.confirm(working: working), "Remove")
            let message = RemoveProjectQuestion.message(host: "node", working: working)
            t.expect(!message.contains("working now"), message)
            t.expect(message.contains("its conversations on node stop"), message)
            t.expect(message.contains("Its folder stays on node: nothing in it is deleted."), message)
            let here = RemoveProjectQuestion.message(host: nil, working: [])
            t.expect(here.contains("its conversations stop") && here.contains("Its folder stays: nothing in it is deleted."), here)
        },

        // Entry 102 (3.0.100): prova100/gone thrown in the Trash while a session ran in it became Trash/files/gone.2, its
        // .trashinfo pointing below the project. Its copy is the project's, whatever its name.
        TestCase("A subfolder of the project thrown in the Trash is the project's copy, whatever the copy is called") { t in
            let base = NSTemporaryDirectory() + "trash-\(UUID().uuidString.prefix(8))"
            defer { try? FileManager.default.removeItem(atPath: base) }
            let trash = base + "/Trash"
            try? FileManager.default.createDirectory(atPath: trash + "/info", withIntermediateDirectories: true)
            func thrown(_ name: String, from origin: String) {
                _ = FileManager.default.createFile(atPath: trash + "/info/\(name).trashinfo", contents: Data("[Trash Info]\nPath=\(origin)\n".utf8))
            }
            thrown("gone.2", from: "/home/dev/prova100/gone")
            thrown("prova100", from: "/home/dev/prova100")
            thrown("near", from: "/home/dev/prova100-old")
            thrown("deep", from: "/home/dev/prova100/a/b%20c")
            t.expectEqual(ProjectSessions.trashedCopies(of: "/home/dev/prova100", trashes: [trash]),
                          [trash + "/files/deep", trash + "/files/gone.2", trash + "/files/prova100"],
                          "itself and what was below it; never a folder whose name only begins the same")
        },

        TestCase("A session run from a subfolder thrown in the Trash is filed under the project, not under the copy's name") { t in
            let trashedAt = "/home/dev/.local/share/Trash/files/gone.2"
            let record: [String: Any] = ["pid": 11, "sessionId": "s1", "cwd": trashedAt, "trashedFrom": "/home/dev/prova100/gone",
                                         "activityEpoch": 1_760_000_000, "status": "busy", "kind": "interactive", "entrypoint": "cli"]
            let data = (try? JSONSerialization.data(withJSONObject: ["sessions": [record]])) ?? Data()
            guard let sessions = (try? RemoteSessionsDecoder.report(from: data, host: "node", at: t0))?.sessions else { return t.fail("not decoded") }
            let projects = ["/home/dev/prova100", "/home/dev/other"]
            func resolve(_ projects: [String]) -> String {
                RemoteWorkspaceResolver.resolve(cwd: trashedAt, sessionId: "s1", host: "node", windows: [], sessions: sessions, at: t0, projects: projects).path
            }
            t.expectEqual(resolve(projects), "/home/dev/prova100", "the project it was thrown from")
            t.expectEqual(resolve([]), "/home/dev/prova100/gone", "with no project known there, the folder it was thrown from")
            let moved: [String: Any] = record.merging(["movedTo": "/home/dev/other"]) { $1 }
            let movedData = (try? JSONSerialization.data(withJSONObject: ["sessions": [moved]])) ?? Data()
            let movedSessions = (try? RemoteSessionsDecoder.report(from: movedData, host: "node", at: t0))?.sessions ?? []
            t.expectEqual(RemoteWorkspaceResolver.resolve(cwd: trashedAt, sessionId: "s1", host: "node", windows: [], sessions: movedSessions,
                                                          at: t0, projects: projects).path, "/home/dev/other", "a move the person made wins")
        },

        // Entry 112 (3.0.102): prova102/gone thrown in the Trash while its session ran stayed a project «gone» in the
        // column; prova102 was a project there only because a session of its own ran in it, and nobody kept it.
        TestCase("A subfolder thrown away while its session ran goes under the folder above it that the column shows") { t in
            let record: [String: Any] = ["pid": 11, "sessionId": "s1", "cwd": "/home/dev/prova102/gone", "trashedFrom": "/home/dev/prova102/gone",
                                         "activityEpoch": 1_760_000_000, "status": "busy", "kind": "interactive", "entrypoint": "cli"]
            let data = (try? JSONSerialization.data(withJSONObject: ["sessions": [record]])) ?? Data()
            guard let sessions = (try? RemoteSessionsDecoder.report(from: data, host: "node", at: t0))?.sessions else { return t.fail("not decoded") }
            func resolve(projects: [String] = [], homes: [String]) -> String {
                RemoteWorkspaceResolver.resolve(cwd: "/home/dev/prova102/gone", sessionId: "s1", host: "node", windows: [], sessions: sessions,
                                                at: t0, projects: projects, homes: homes).path
            }
            t.expectEqual(resolve(projects: ["/home/dev"], homes: ["/home/dev/prova102", "/home/dev/prova102/gone", "/home/dev/other"]),
                          "/home/dev/prova102", "the deepest folder above it, kept or only shown")
            t.expectEqual(resolve(homes: ["/home/dev/prova102/gone"]), "/home/dev/prova102/gone", "its own folder is no home for it")
            t.expectEqual(resolve(homes: ["/home/dev/prova1"]), "/home/dev/prova102/gone", "a folder whose name only begins the same is not above it")
        },

        TestCase("The tmux panes a removed project leaves: Claude Code in its folder, below it, or in its copy in the Trash") { t in
            let listing = [
                "notte\t%1\t/srv/prova-notte\tclaude",
                "notte-2\t%2\t/srv/prova-notte/sub\tclaude",
                "shell\t%3\t/srv/prova-notte\tbash",
                "cafe\t%4\t/srv/cafe\tclaude",
                "near\t%5\t/srv/prova-notte-old\tclaude",
                "squad\t%6\t/home/dev/.local/share/Trash/files/prova-notte\tclaude",
                "garbage",
            ].joined(separator: "\n")
            let panes = ProjectSessions.panes(listing)
            t.expectEqual(panes.count, 6, "the line that is not one is left out")
            let mine = panes.filter { ProjectSessions.isWithin($0.path, ["/srv/prova-notte", "/home/dev/.local/share/Trash/files/prova-notte"]) }
            t.expectEqual(mine.map(\.session), ["notte", "notte-2", "shell", "squad"], "a folder whose name only begins the same is another")
            t.expectEqual(mine.filter(\.isClaude).map(\.session), ["notte", "notte-2", "squad"], "a shell is the person's, not an agent")
        },

        TestCase("Item 104: after Remove nothing of the project stays open, the column on the right included") { t in
            let gone = Workspace(path: "/srv/prova100b", host: "node"), other = Workspace(path: "/srv/cafe", host: "node")
            // 3.0.100: the centre was on «Choose a project…», the column on the right still on prova100b's team.
            let side = ProjectRemoval.leaving(gone, page: nil, selected: nil, side: gone)
            t.expect(side.clearSide, "the column on the right lets the removed project go")
            t.expect(!side.toInbox, "nothing of it at the centre: the centre stays")
            let session = ProjectRemoval.leaving(gone, page: nil, selected: gone, side: gone)
            t.expect(session.toInbox && session.clearSide, "one of its sessions at the centre: the Inbox, and the column clears")
            let page = ProjectRemoval.leaving(gone, page: gone, selected: nil, side: gone)
            t.expect(page.toInbox && page.clearSide, "its page at the centre: the Inbox (item 88)")
            let elsewhere = ProjectRemoval.leaving(gone, page: nil, selected: other, side: other)
            t.expectEqual(elsewhere, ProjectRemoval.Leave(toInbox: false, clearSide: false), "another project open stays open")
            let sameFolderOtherMachine = ProjectRemoval.leaving(gone, page: nil, selected: nil, side: Workspace(path: gone.path, host: nil))
            t.expect(!sameFolderOtherMachine.clearSide, "the same folder on this Mac is another project")
        },

        TestCase("Item 113: a project below the removed one goes with it: its page leaves for the Inbox and the column clears") { t in
            let removed = Workspace(path: "/srv/prova102", host: "node"), below = Workspace(path: "/srv/prova102/gone", host: "node")
            // 3.0.102: the centre stayed on «gone» with 0 conversations, the column on «gone · <machine>».
            let left = ProjectRemoval.leaving(removed, page: below, selected: nil, side: below)
            t.expectEqual(left, ProjectRemoval.Leave(toInbox: true, clearSide: true))
            let sibling = ProjectRemoval.leaving(removed, page: Workspace(path: "/srv/prova1020", host: "node"), selected: nil, side: nil)
            t.expectEqual(sibling, ProjectRemoval.Leave(toInbox: false, clearSide: false), "a name that only starts the same is another project")
            let elsewhere = ProjectRemoval.leaving(removed, page: Workspace(path: below.path, host: nil), selected: nil, side: nil)
            t.expect(!elsewhere.toInbox, "the same folder on another machine stays")
        },
    ])
}
