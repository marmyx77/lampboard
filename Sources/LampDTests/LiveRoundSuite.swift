import Foundation
@testable import LampDKit
import TestKit

/// The Mac round of 5 December 2026 (rows 67, 69, 70): what lampd showed the Mac after an install,
/// and how it named a role's conversation, on the machine as it runs.
enum LiveRoundSuite {

    typealias A = AnswerCourierSuite
    static let t0 = Date(timeIntervalSince1970: 1_796_428_800)

    /// Two builds of lampd and the installed name pointing at the first, as `install-lampd.sh` leaves them.
    static func installs() -> (root: String, old: String, new: String, link: String) {
        let root = NSTemporaryDirectory() + "lampd-install-\(UUID().uuidString.prefix(8))"
        let (old, new, link) = (root + "/lib/0.1.0-12fee421/lampd", root + "/lib/0.1.0-e3ef8147/lampd", root + "/bin/lampd")
        for file in [old, new] {
            try? FileManager.default.createDirectory(atPath: (file as NSString).deletingLastPathComponent, withIntermediateDirectories: true)
            _ = FileManager.default.createFile(atPath: file, contents: Data("#!/bin/sh\n".utf8), attributes: [.posixPermissions: 0o755])
        }
        try? FileManager.default.createDirectory(atPath: root + "/bin", withIntermediateDirectories: true)
        try? FileManager.default.createSymbolicLink(atPath: link, withDestinationPath: old)
        return (root, old, new, link)
    }

    static func relink(_ link: String, to target: String) {
        try? FileManager.default.removeItem(atPath: link)
        try? FileManager.default.createSymbolicLink(atPath: link, withDestinationPath: target)
    }

    static let suite = TestSuite("lampd: the live round of 05/12", [

        TestCase("Row 67: a mac-link opened before an install takes the new lampd up, once, and not before it is there") { t in
            let i = installs()
            defer { try? FileManager.default.removeItem(atPath: i.root) }
            let own = MacLinkClient.resolved(i.old)
            let client = MacLinkClient(paths: A.home().paths, readingsFolder: i.root) { _ in true }
            var taken: [String] = []
            client.binaries = { (own, MacLinkClient.resolved(i.link)) }
            client.replace = { taken.append($0) }
            t.expect(!client.takeUpInstall(at: t0), "the same binary: nothing to take up")
            relink(i.link, to: i.new)
            t.expect(!client.takeUpInstall(at: t0 + 1), "looked a moment ago: not again yet")
            t.expect(client.takeUpInstall(at: t0 + 6), "installed again: taken up")
            t.expectEqual(taken, [MacLinkClient.resolved(i.new) ?? "-"])
            t.expect(!client.takeUpInstall(at: t0 + 12), "the exec came back: not asked again for the same install")
            t.expectEqual(taken.count, 1)
            t.expectNil(MacLinkClient.newer(own: own, installed: nil), "nothing installed")
            t.expectNil(MacLinkClient.newer(own: nil, installed: i.new), "its own not known")
            t.expectNil(MacLinkClient.newer(own: own, installed: i.root + "/lib"), "not a program")
            t.expectEqual(MacLinkClient.resolved("/proc/self/exe").map { FileManager.default.isExecutableFile(atPath: $0) }, true,
                          "the binary running is found through /proc")
        },

        TestCase("Row 67: a role woken for its chat, with no conversation of its own yet, says the folder's question will come") { t in
            let p = ReadyTeamChatSuite.frontDesk()
            defer { F.remove(p) }
            try? FileManager.default.createDirectory(atPath: p.home + "/desk/.git", withIntermediateDirectories: true)
            // Trusted above the repository: Claude Code still asks in it (its trust stops at the repository).
            _ = FileManager.default.createFile(atPath: p.home + "/.claude.json",
                                               contents: Data(#"{"projects":{"\#(p.home)":{"hasTrustDialogAccepted":true}}}"#.utf8))
            t.expectEqual(ReadyTeamChatSuite.chat(p, "desk", ["--welcome"], at: 1).code, 0)
            let state = RegistroStore(paths: p).state()
            guard let entry = state[ChatDesk.item("desk")] else { return t.fail("no chat item") }
            t.expectEqual(ReadyTeamChatSuite.route(p, "desk").map { "\($0.kind) \($0.name)" }, "wake front-desk")
            let said = ItemReach.context(paths: p, state: state, now: ReadyTeamChatSuite.t0 + 2, heartbeat: nil).route(entry)
            t.expectEqual(said?.asksTrust, true, "«Start it now» would sit on the question: the Mac must say so")
        },

        TestCase("Row 70: the welcome tells the role how its greeting reaches the chat, not only that it should") { t in
            let p = ReadyTeamChatSuite.frontDesk()
            defer { F.remove(p) }
            t.expectEqual(ReadyTeamChatSuite.chat(p, "desk", ["--welcome"], at: 1).code, 0)
            let item = ChatDesk.item("desk")
            let why = FirstTaskWakesSuite.wakes(p, item: item).compactMap { wake -> String? in
                guard case .object(let fields)? = wake.payload, case .string(let text)? = fields["why"] else { return nil }
                return text
            }
            t.expectEqual(why.count, 1, "\(why)")
            // Live, front-desk greeted in its terminal: nothing on the chat's item, nothing in the Inbox.
            t.expect(why.first?.contains("lampd item say --item \(item) --text") == true, why.first ?? "no welcome")
        },

        TestCase("Row 69: a role's conversation running under the name its terminal gave it is still said by the role") { t in
            let h = A.home()
            guard let box = A.FakeBox(path: h.socket) else { return t.fail("no fake box") }
            defer { box.stop(); try? FileManager.default.removeItem(atPath: h.root) }
            let pid = getpid()
            let start = SessionBoxes.startTime(pid: Int(pid)) ?? "unknown"
            let file = #"{"pid":\#(pid),"sessionId":"\#(A.session)","cwd":"/work/shop","procStart":"\#(start)","peerProtocol":1,"messagingSocketPath":"\#(h.socket)","status":"idle","name":"shop-dd41c2"}"#
            _ = FileManager.default.createFile(atPath: h.sessions + "/\(pid).json", contents: Data(file.utf8), attributes: [.posixPermissions: 0o644])
            ItemDeskSuite.teams(h)
            guard let id = ItemDeskSuite.new(h, ["--kind", "question", "--project", "shop", "--title", "Which host?"]) else { return t.fail("not written") }
            let state = h.store.state()
            guard let entry = state[id] else { return t.fail("no item") }
            let route = ItemReach(paths: h.paths, state: state).route(entry)
            t.expectEqual(route.kind, .live)
            t.expectEqual(route.name, "director", "«Write to director…», not «Write to shop-dd41c2…»")
        },
    ])
}
