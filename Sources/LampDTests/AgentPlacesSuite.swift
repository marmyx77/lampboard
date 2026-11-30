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
            process.environment = ["HOME": lampd.home, "LAMPBOARD_HOME": lampd.home, "PATH": "/usr/bin:/bin", "CLAUDECODE": "1"]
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
