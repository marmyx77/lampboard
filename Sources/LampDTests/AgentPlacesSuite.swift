import Foundation
import LampBoardCore
@testable import LampDKit
import TestKit

/// Where an agent's file may come from besides its project's folder (A-W12, D401): a setting of
/// the person's, on by default with the place the Mac's deliveries go, and a switch. And who
/// changes it, and who may answer a project's requests at the most: the person, by every road.
enum AgentPlacesSuite {

    typealias W = WorkFolderSuite
    typealias T = RequestTargetSuite

    static func deliver(_ lampd: RealLampD, from cwd: String, _ file: String = "r.md") -> RealLampD.Out {
        W.inside(lampd, "item deliver --item d1 --file \(file)", cwd: cwd)
    }

    static func folder(_ path: String, _ text: String = "a report") -> String {
        try? FileManager.default.createDirectory(atPath: path, withIntermediateDirectories: true)
        T.write(text, path + "/r.md")
        return path
    }

    /// The person's verb, by a program of an agent's as the four roads around `Caller` take it.
    static func asAgent(_ lampd: RealLampD, _ words: [String]) -> [(String, Int32, String)] {
        let bin = lampd.home + "/bin"
        try? FileManager.default.createDirectory(atPath: bin, withIntermediateDirectories: true)
        _ = FileManager.default.createFile(atPath: bin + "/claude", contents: Data("#!/bin/sh\n\"$@\"\n".utf8), attributes: [.posixPermissions: 0o755])
        let ways = [["/usr/bin/env", "-u", "CLAUDECODE"], ["/usr/bin/env", "-i", "LAMPBOARD_HOME=\(lampd.home)", "HOME=\(lampd.home)"],
                    ["/usr/bin/setsid", "-w"], ["/usr/bin/unshare", "-U", "-C"]]
        return ways.map { way in
            let process = Process(), out = Pipe()
            process.executableURL = URL(fileURLWithPath: bin + "/claude")
            process.arguments = way + [lampd.binary] + words
            process.environment = ["HOME": lampd.home, ClaudeEngine.machineVariable: "cli", "LAMPBOARD_HOME": lampd.home, "PATH": "/usr/bin:/bin", "CLAUDECODE": "1"]
            (process.standardOutput, process.standardError, process.standardInput) = (out, out, FileHandle.nullDevice)
            guard (try? process.run()) != nil else { return (way.joined(separator: " "), -1, "did not run") }
            let text = String(decoding: out.fileHandleForReading.readDataToEndOfFile(), as: UTF8.self)
            process.waitUntilExit()
            return (way.joined(separator: " "), process.terminationStatus, text)
        }
    }

    static func rules(_ lampd: RealLampD) -> AgentRules { AgentRulesFile(paths: RequestCircuitSuite.desk(lampd).paths).load() }

    static let suite = TestSuite("lampd: the places an agent's files may come from", [

        TestCase("on by default, with the place the Mac's deliveries go: a run delivers from it, and still not from another folder of the home") { t in
            guard let (lampd, _) = W.setUp(t) else { return }
            t.expectEqual(rules(lampd).places, AgentRules.Places(on: true, folders: ["~/_input"]))
            let input = folder(lampd.home + "/_input/2026-11-30-report")
            let other = folder(lampd.home + "/other")
            t.expectEqual(deliver(lampd, from: input).code, 0, deliver(lampd, from: input).err)
            let refused = deliver(lampd, from: other)
            t.expect(refused.code == 1 && refused.err.contains("lampd places list"), refused.err)
            t.expect(lampd.run(["places", "list"]).out.contains("~/_input"))
        },

        TestCase("a place the person adds is one, until they take it away; the home folder, one above it and a hidden one are never places") { t in
            guard let (lampd, _) = W.setUp(t) else { return }
            let other = folder(lampd.home + "/other")
            t.expectEqual(lampd.run(["places", "add", "--", lampd.home + "/other"]).code, 0)
            t.expectEqual(deliver(lampd, from: other).code, 0)
            t.expectEqual(lampd.run(["places", "remove", "--", lampd.home + "/other"]).code, 0)
            t.expectEqual(deliver(lampd, from: other).code, 1)
            for no in ["~", "/", "~/.ssh", (lampd.home as NSString).deletingLastPathComponent, "relative/x"] {
                let out = lampd.run(["places", "add", "--", no])
                t.expect(out.code == 1, "\(no): \(out.out)")
            }
            t.expectEqual(rules(lampd).places.folders, ["~/_input"])
        },

        TestCase("off, a file comes from any folder but the home folder and the hidden ones; on again, the rule is back") { t in
            guard let (lampd, _) = W.setUp(t) else { return }
            let other = folder(lampd.home + "/other")
            t.expectEqual(lampd.run(["places", "off"]).code, 0)
            t.expectEqual(deliver(lampd, from: other).code, 0)
            for (cwd, file) in [(lampd.home, ".ssh/id"), (lampd.home + "/.ssh", "id")] {
                t.expectEqual(deliver(lampd, from: cwd, file).code, 1, cwd)
            }
            t.expectEqual(lampd.run(["places", "on"]).code, 0)
            t.expectEqual(deliver(lampd, from: other).code, 1)
        },

        TestCase("a file of the rules that cannot be read is the strictest rule: no place, and every request the person's") { t in
            guard let (lampd, _) = W.setUp(t) else { return }
            let input = folder(lampd.home + "/_input")
            let file = AgentRulesFile(paths: RequestCircuitSuite.desk(lampd).paths).path
            try? FileManager.default.createDirectory(atPath: (file as NSString).deletingLastPathComponent, withIntermediateDirectories: true)
            _ = FileManager.default.createFile(atPath: file, contents: Data("{".utf8))
            t.expectEqual(deliver(lampd, from: input).code, 1)
            t.expectEqual(rules(lampd).cap(of: "shop"), .humanOnly)
        },

        TestCase("only the person changes them: a run is refused, and so is an agent's program by env -u, env -i, setsid and unshare; looking is anybody's") { t in
            guard let (lampd, folder) = W.setUp(t) else { return }
            for words in [["places", "off"], ["places", "add", "--", lampd.home + "/other"], ["answers", "cap", "--project", "shop", "anyone"]] {
                let run = W.inside(lampd, words.joined(separator: " "), cwd: folder)
                t.expect(run.code == 1, "a run: \(words) \(run.out)")
                for (way, code, text) in asAgent(lampd, words) {
                    t.expect(code != 0 && !text.hasPrefix("off:") && !text.hasPrefix("on:") && !text.contains("at the most"), "\(way) \(words): \(text)")
                }
            }
            t.expectEqual(rules(lampd), .standard, "nothing was written")
            t.expectEqual(W.inside(lampd, "places list", cwd: folder).code, 1, "a run calls only its own verbs")
            t.expect(asAgent(lampd, ["places", "list"]).first?.1 == 0, "an agent's program may look")
        },
    ])
}

/// Verifier four on A-W12 (Q7, r04) and A-D14 (r06, r07): cases that were missing.
enum VerifierFourAnswersSuite {

    typealias W = WorkFolderSuite
    typealias T = RequestTargetSuite
    typealias Q = RequestCircuitSuite

    static func deliver(_ lampd: RealLampD, from cwd: String, _ file: String) -> RealLampD.Out {
        W.inside(lampd, "item deliver --item d1 --file '\(file)'", cwd: cwd)
    }
    static func put(_ text: String, _ path: String) {
        try? FileManager.default.createDirectory(atPath: (path as NSString).deletingLastPathComponent, withIntermediateDirectories: true)
        T.write(text, path)
    }

    static let suite = TestSuite("lampd: verifier four on an agent's files and a version sent again", [

        TestCase("Q7, r04: a folder whose name starts as the project's, a hidden file and a secret's name are not handed over; under a place the person allows, they are") { t in
            guard let (lampd, folder) = W.setUp(t) else { return }
            put("r", lampd.home + "/shop2/r.md")
            let longer = deliver(lampd, from: lampd.home + "/shop2", "r.md")
            t.expect(longer.code == 1, "shop2 is not shop's: \(longer.out)")
            put("a report", folder + "/report.md")
            t.expectEqual(deliver(lampd, from: folder, "report.md").code, 0)
            for (file, text) in [(".env", "TOKEN=x"), (".git/config", "[remote] url=https://x:t@example.com"), ("keys/id_rsa", "k"), ("db-password.txt", "p"), ("tls/server.pem", "k"), ("notes/.hidden/x.md", "x")] {
                put(text, folder + "/" + file)
                let out = deliver(lampd, from: folder, file)
                t.expect(out.code == 1, "\(file): \(out.out)")
            }
            put("TOKEN=x", lampd.home + "/_input/drop/.env")
            t.expectEqual(deliver(lampd, from: lampd.home + "/_input/drop", ".env").code, 0, "a place the person allows")
        },

        TestCase("Q7: two folders attached with one last name are neither one's; the team's folder is the project's by its key") { t in
            guard let (lampd, folder) = W.setUp(t) else { return }
            let other = lampd.home + "/Development/clienti/acme/shop"
            put("acme's key", other + "/acme.txt")
            put("ours", folder + "/ours.md")
            _ = try? ProjectsStore(paths: Q.desk(lampd).paths).attach(other)
            t.expectEqual(deliver(lampd, from: other, "acme.txt").code, 1, "another client's shop")
            t.expectEqual(deliver(lampd, from: folder, "ours.md").code, 1, "which shop it is cannot be told")
            put("", Q.desk(lampd).paths.teamsFile)
            TeamSuite.teams(Q.desk(lampd).paths, #"{"shop":{"mode":"flat","folder":"\#(folder)","roles":["dev"]}}"#)
            let ours = deliver(lampd, from: folder, "ours.md")
            t.expectEqual(ours.code, 0, "the team says which: \(ours.err)")
            t.expectEqual(deliver(lampd, from: other, "acme.txt").code, 1)
        },

        // theirs: server/src/services/approvals.ts#resubmit at dadbc495
        TestCase("r06, r07 (A-D14): a version sent again has its own words and its own author, nothing the old item said beside them") { t in
            guard let lampd = RealLampD(t) else { return }
            let old = #"{"kind":"request_confirmation","payload":{"version":1,"prompt":"Approve the long plan?"}}"#
            let paths = Q.desk(lampd).paths
            guard let request = ItemRequest.read(Q.json(old)).request else { return t.fail("no request") }
            // An item as an older lampd wrote it, with words and an author beside the request's.
            let item = RegistroItem(id: "p", kind: .question, title: "Approve the long plan?", detail: "Old words beside it", owner: ItemOwner(project: "shop", chain: [Q.agent]),
                                    account: "default", author: "an old author", source: ItemSource(session: Q.agent, text: "t", via: "lampd item"), createdAt: Date(), options: [])
            let filed = try? Q.desk(lampd).file(request, item: item, events: [RegistroEvent(at: Date(), .created(item))], by: RequestAsker(session: Q.agent), now: Date())
            t.expectEqual(filed, .written(replaced: []))
            t.expectEqual(Q.respond(lampd, "p", #"{"decision":"revise","reason":"Shorter"}"#).code, 0)
            let again = lampd.run(["item", "resubmit", "--item", "p", "--request", #"{"kind":"request_confirmation","payload":{"version":1,"prompt":"Approve the short plan?"}}"#], session: Q.agent)
            t.expectEqual(again.out.trimmed, "p-v2", again.err)
            let made = RegistroStore(paths: paths).state()["p-v2"]?.item
            t.expectEqual(made?.author, "agent", "its own author")
            t.expectEqual(made?.title, "Approve the short plan?")
            t.expect(made?.detail?.contains("Old words") != true, "nothing the old item said beside: \(made?.detail ?? "-")")
        },
    ])
}
