import Foundation
import LampBoardCore
import TestKit

/// The Hub's projects (hub-terminale R3): attached ones kept in their order,
/// then the folders the sessions are in; only a folder that can be reached.
enum ProjectListSuite {

    static let t0 = Date(timeIntervalSince1970: 1_800_000_000)

    static func session(_ id: String, _ path: String, host: String? = nil, at minutes: Double) -> SessionState {
        SessionState(id: id, status: .ready, workspace: Workspace(path: path, host: host),
                     updatedAt: t0.addingTimeInterval(minutes * 60), statusSince: t0)
    }

    static let suite = TestSuite("Projects attached to the Hub", [

        TestCase("A project is attached once, at the end, and only when it can be reached") { t in
            let web = AttachedProject(path: "/Users/dev/web", host: nil, addedAt: t0)
            let api = AttachedProject(path: "/home/dev/api", host: "box", addedAt: t0)
            let list = ProjectList.adding(api, to: ProjectList.adding(web, to: [])!)!
            t.expectEqual(list.map(\.name), ["web", "api"])
            t.expectEqual(ProjectList.adding(web, to: list), list, "the same folder twice is one project")
            let elsewhere = AttachedProject(path: "/Users/dev/web", host: "box", addedAt: t0)
            t.expectEqual(ProjectList.adding(elsewhere, to: list)?.count, 3, "the same path on another machine is another project")
            t.expectNil(ProjectList.adding(AttachedProject(path: "relative", host: nil, addedAt: t0), to: list))
            t.expectNil(ProjectList.adding(AttachedProject(path: "/x", host: "-oProxyCommand=x", addedAt: t0), to: list))
            t.expectNil(ProjectList.adding(AttachedProject(path: "/x\ny", host: nil, addedAt: t0), to: list))
            t.expectEqual(ProjectList.removing(web.id, from: list).map(\.name), ["api"])
        },

        TestCase("The list: attached projects first, in their order, then the folders sessions are in, the latest first") { t in
            let attached = [AttachedProject(path: "/Users/dev/zeta", host: nil, addedAt: t0),
                            AttachedProject(path: "/Users/dev/web", host: nil, addedAt: t0)]
            let all = [session("a", "/Users/dev/web", at: 1), session("b", "/Users/dev/old", at: 2),
                       session("c", "/Users/dev/new", at: 9), session("d", "/Users/dev/web", at: 5),
                       session("e", "/Users/dev/web", host: "box", at: 7)]
            let state = TrafficLightState(sessions: Dictionary(uniqueKeysWithValues: all.map { ($0.id, $0) }))
            let entries = ProjectList.entries(attached: attached, state: state)
            t.expectEqual(entries.map(\.name), ["zeta", "web", "new", "web", "old"])
            t.expectEqual(entries.map(\.attached), [true, true, false, false, false])
            t.expectEqual(entries[1].sessionIds, ["d", "a"], "its sessions, the latest first")
            t.expectEqual(entries[0].sessionIds, [], "an attached project with no session stays")
            t.expectEqual(entries[3].host, "box", "the same folder on another machine is its own")
        },

        TestCase("A project made in the Hub says so, through the file and a second attach, and an old file reads as not made") { t in
            let made = AttachedProject(path: "/home/dev/libri", host: "box", addedAt: t0, made: true)
            t.expect(made.made)
            t.expectEqual(ProjectList.decode(ProjectList.encode([made])).first?.made, true)
            let old = #"[{"path":"/ok","host":"box","addedAt":"2026-10-11T10:00:00Z"}]"#
            t.expectEqual(ProjectList.decode(Data(old.utf8)).first?.made, false)
            t.expect(!String(decoding: ProjectList.encode([AttachedProject(path: "/ok", host: nil, addedAt: t0)]), as: UTF8.self).contains("made"),
                     "a project attached by hand writes the file as before")
            let attachedFirst = [AttachedProject(path: "/home/dev/libri", host: "box", addedAt: t0)]
            let again = ProjectList.adding(made, to: attachedFirst)
            t.expectEqual(again?.count, 1, "the same folder is still one project")
            t.expectEqual(again?.first?.made, true, "made in the Hub after it was attached: it says so now")
            t.expectEqual(ProjectList.adding(AttachedProject(path: "/home/dev/libri", host: "box", addedAt: t0), to: [made])?.first?.made, true,
                          "attached again by hand, it stays made")
            t.expectEqual(ProjectList.entries(attached: [made], sessions: []).first?.made, true, "the list's entry carries it")
        },

        TestCase("The file survives a round trip, and keeps only what can be reached") { t in
            let list = [AttachedProject(path: "/Users/dev/web", host: nil, addedAt: t0),
                        AttachedProject(path: "/home/dev/api", host: "box", addedAt: t0)]
            t.expectEqual(ProjectList.decode(ProjectList.encode(list)), list)
            let edited = #"[{"path":"relative","addedAt":"2026-10-11T10:00:00Z"},{"path":"/ok","addedAt":"2026-10-11T10:00:00Z"}]"#
            t.expectEqual(ProjectList.decode(Data(edited.utf8)).map(\.path), ["/ok"])
            t.expectEqual(ProjectList.decode(Data("garbage".utf8)), [])
        },

        // Real use, 5 December 2026 (3.0.97), item 90: ⌘N on prova97's first conversation opened This Mac and its home.
        TestCase("Item 90: ⌘N in the Hub starts on the project the centre is about: its page, its first conversation, else the session's") { t in
            let attached = [AttachedProject(path: "/home/dev/prova97", host: "box", addedAt: t0),
                            AttachedProject(path: "/Users/dev/prova97", host: nil, addedAt: t0)]
            let session = (host: String?.none, folder: "/Users/dev/web")
            let page = NewSession.place(project: (host: "box", folder: "/home/dev/site"), interview: nil, attached: attached, session: session)
            t.expectEqual(page.host, "box")
            t.expectEqual(page.folder, "/home/dev/site", "a project's page: that project")
            let first = NewSession.place(project: nil, interview: (host: "box", project: "prova97"), attached: attached, session: nil)
            t.expectEqual(first.host, "box")
            t.expectEqual(first.folder, "/home/dev/prova97", "a project's first conversation: that project, on its machine")
            let unknown = NewSession.place(project: nil, interview: (host: "box", project: "gone"), attached: attached, session: session)
            t.expectNil(unknown.host)
            t.expectEqual(unknown.folder, "/Users/dev/web", "a first conversation of a project not listed: the open session's place")
            let none = NewSession.place(project: nil, interview: nil, attached: attached, session: nil)
            t.expectNil(none.host)
            t.expectNil(none.folder, "nothing open: the form's own choice")
        },
    ])
}
