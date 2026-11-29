import Foundation
import LampBoardCore
@testable import LampDKit
import TestKit

/// `lampd item deliver` (A-W12) and how much a commit changed (A-W09). Cases of Paperclip's
/// `paperclip-skill-utils` (utils), `artifact-uploads` (e2e) and `work-products` (wp), by line.
enum ProductDeliverSuite {

    typealias T = RequestTargetSuite
    typealias P = ProductCircuitSuite

    static func deliver(_ lampd: RealLampD, _ words: [String], item: String = "d1", cwd: String) -> RealLampD.Out {
        lampd.run(["item", "deliver", "--item", item] + words, cwd: cwd)
    }
    static func setUp(_ t: Assertions) -> (RealLampD, String)? {
        guard let lampd = RealLampD(t) else { return nil }
        P.item(lampd, "d1")
        return (lampd, T.folder(lampd))
    }

    static let suite = TestSuite("lampd: a file delivered", [

        // theirs: tests/e2e/artifact-uploads.spec.ts › upload documents and files while a task remains paused (mobile=${mobile})
        // theirs: tests/e2e/artifact-uploads.spec.ts › reserved filenames create visible documents without replacing internal revisions
        TestCase("e2e :55 and :157: a file is a product of its item, with its sum, its size and a receipt read back; its bytes are kept, and the same name in another folder is another") { t in
            guard let (lampd, folder) = setUp(t) else { return }
            T.write("# Report", folder + "/report.md")
            T.write("a,b", folder + "/data.csv")
            let out = deliver(lampd, ["--file", "report.md", "--file", folder + "/data.csv"], cwd: folder)
            t.expectEqual(out.code, 0, out.err)
            let lines = out.out.split(separator: "\n").map(String.init)
            t.expect(lines.count == 2 && lines[0].contains("report.md  sha256:\(T.sha("# Report"))  8 bytes") && lines[1].contains("data.csv  sha256:\(T.sha("a,b"))  3 bytes"), out.out)
            let shown = P.list(lampd, "d1")
            t.expectEqual(Set(shown.map { "\($0["type"]!) \($0["title"]!) \($0["file"]!)" }), ["document report.md report.md", "artifact data.csv data.csv"])
            t.expectEqual(TargetCopies(paths: Q.desk(lampd).paths).read(T.sha("# Report")), Data("# Report".utf8))
            T.write("# Another", folder + "/sub-report.md")
            t.expectEqual(deliver(lampd, ["--file", "sub-report.md", "--title", "The report"], cwd: folder).code, 0)
            t.expectEqual(P.list(lampd, "d1").count, 3)
        },

        // theirs: server/src/__tests__/paperclip-skill-utils.test.ts › paperclip skill utils › recovers a committed upload after its response is lost without uploading the file twice
        // theirs: server/src/__tests__/paperclip-skill-utils.test.ts › paperclip skill utils › serializes concurrent matching uploads and reuses the first run-scoped attachment
        TestCase("utils :350, :436: an answer that was lost is asked again and is the same product; twelve at once are one") { t in
            guard let (lampd, folder) = setUp(t) else { return }
            T.write("bytes", folder + "/a.bin")
            let first = deliver(lampd, ["--file", "a.bin"], cwd: folder)
            t.expectEqual(deliver(lampd, ["--file", "a.bin"], cwd: folder).out, first.out, "the same receipt")
            T.write("at once", folder + "/b.bin")
            let said = Q.Said()
            DispatchQueue.concurrentPerform(iterations: 12) { _ in said.add(deliver(lampd, ["--file", "b.bin"], cwd: folder).out) }
            t.expectEqual(Set(said.all).count, 1, "\(Set(said.all))")
            t.expectEqual(P.list(lampd, "d1").count, 2)
            try? FileManager.default.moveItem(atPath: folder + "/a.bin", toPath: folder + "/moved.bin")
            t.expectEqual(deliver(lampd, ["--file", "moved.bin"], cwd: folder).code, 0)
            t.expectEqual(P.list(lampd, "d1").count, 2, "the same bytes, moved, are the same thing")
        },

        // theirs: server/src/__tests__/paperclip-skill-utils.test.ts › paperclip skill utils › keeps upload ambiguity after an HTTP %s until the immutable attachment is observed
        // theirs: server/src/__tests__/paperclip-skill-utils.test.ts › paperclip skill utils › waits for a disconnected upload to commit before deciding whether to retry
        // theirs: server/src/__tests__/paperclip-skill-utils.test.ts › paperclip skill utils › fails closed on an unresolved upload unless duplicate-risk retry is explicit
        // theirs: server/src/__tests__/paperclip-skill-utils.test.ts › paperclip skill utils › reclaims one dead-owner lock safely when matching helpers contend
        TestCase("utils :366, :405, :417, :473: killed at any moment, ten times: one product or none, never half of one, and the next one writes it") { t in
            guard let (lampd, folder) = setUp(t) else { return }
            T.write(String(repeating: "x", count: 1_500_000), folder + "/big.bin")
            for n in 0..<10 {
                let process = Process()
                process.executableURL = URL(fileURLWithPath: lampd.binary)
                process.arguments = ["item", "deliver", "--item", "d1", "--file", "big.bin"]
                process.currentDirectoryURL = URL(fileURLWithPath: folder)
                process.environment = ["HOME": lampd.home, "LAMPBOARD_HOME": lampd.home, "PATH": "/usr/bin:/bin"]
                process.standardOutput = FileHandle.nullDevice
                process.standardError = FileHandle.nullDevice
                guard (try? process.run()) != nil else { return t.fail("not started") }
                Thread.sleep(forTimeInterval: Double(n) * 0.012)
                kill(process.processIdentifier, SIGKILL)
                process.waitUntilExit()
                let shown = P.list(lampd, "d1")
                t.expect(shown.count <= 1, "\(shown.count) after the kill \(n)")
                for row in shown { t.expect(row["file"] as? String == "big.bin" && row["status"] as? String == "active", "whole: \(row)") }
            }
            t.expectEqual(deliver(lampd, ["--file", "big.bin"], cwd: folder).code, 0)
            t.expectEqual(P.list(lampd, "d1").count, 1)
        },

        // theirs: tests/e2e/artifact-uploads.spec.ts › a failed upload stays local and retry preserves the successful files
        // theirs: server/src/__tests__/paperclip-skill-utils.test.ts › paperclip skill utils › keeps the ambiguity marker when a successful upload response is malformed
        TestCase("e2e :138 and utils :388: one refused takes none of the others away; the exit code is the truth, and what is wrong is said of each") { t in
            guard let (lampd, folder) = setUp(t) else { return }
            T.write("good", folder + "/good.txt")
            T.write("outside", lampd.home + "/outside.txt")
            try? FileManager.default.createSymbolicLink(atPath: folder + "/link.txt", withDestinationPath: lampd.home + "/outside.txt")
            let out = deliver(lampd, ["--file", "missing.txt", "--file", "good.txt", "--file", "../outside.txt", "--file", lampd.home + "/outside.txt", "--file", "link.txt", "--file", "."], cwd: folder)
            t.expectEqual(out.code, 1)
            for words in ["missing.txt: is not a file", "../outside.txt: goes out of its folder", "/outside.txt: is relative", "link.txt: is not a file of this folder", ".: "] { t.expect(out.err.contains(words), "\(words): \(out.err)") }
            t.expectEqual(P.list(lampd, "d1").map { $0["title"] as? String }, ["good.txt"])
            t.expectEqual(deliver(lampd, ["--file", "good.txt"], item: "nope", cwd: folder).code, 1, "no such item")
            t.expectEqual(deliver(lampd, [], cwd: folder).code, 1)
            t.expectEqual(deliver(lampd, ["--file", "good.txt", "--file", "good.txt", "--title", "x"], cwd: folder).code, 1)
        },

        // theirs: server/src/__tests__/paperclip-skill-utils.test.ts › paperclip skill utils › does not recover an attachment whose immutable originating run differs
        TestCase("utils :459: another item's product of the same bytes is its own; another run's on the same item is the one there is") { t in
            guard let (lampd, folder) = setUp(t) else { return }
            P.item(lampd, "d2")
            T.write("bytes", folder + "/a.bin")
            t.expectEqual(deliver(lampd, ["--file", "a.bin"], cwd: folder).code, 0)
            t.expectEqual(deliver(lampd, ["--file", "a.bin"], item: "d2", cwd: folder).code, 0)
            t.expectEqual([P.list(lampd, "d1").count, P.list(lampd, "d2").count], [1, 1])
            // Theirs makes a second for another run. Of the same bytes on one item the person has
            // one thing to look at, so it is one here.
            T.run(lampd, "t9", .running)
            let call = "cd '\(folder)'; LAMPBOARD_RUN_PROJECT=shop LAMPBOARD_RUN_ID='t9#1' exec '\(lampd.binary)' item deliver --item d1 --file a.bin"
            t.expectEqual(RealLampD.run("/bin/bash", ["-c", call], home: lampd.home).code, 0)
            t.expectEqual(P.list(lampd, "d1").count, 1)
            T.write("more", folder + "/b.bin")
            t.expectEqual(RealLampD.run("/bin/bash", ["-c", call.replacingOccurrences(of: "a.bin", with: "b.bin")], home: lampd.home).code, 0)
            t.expectEqual(P.list(lampd, "d1").compactMap { $0["run"] as? String }, ["t9#1"], "of the run that delivered it")
            let theirs = RealLampD.run("/bin/bash", ["-c", call.replacingOccurrences(of: "PROJECT=shop", with: "PROJECT=blog")], home: lampd.home)
            t.expect(theirs.code == 1 && theirs.err.contains("another project"), theirs.err)
        },

        // theirs: server/src/__tests__/work-products.test.ts › workProductService › extracts runner totals and enriches work-product metadata
        TestCase("wp :52: git's count is read, a file with no lines is a file, and what the product had stays") { t in
            t.expectEqual(DiffTotals.read(numstat: "10\t2\ta.swift\07\t3\tb c.txt\0-\t-\tlogo.png\0"), DiffTotals(changedFiles: 3, additions: 17, deletions: 5))
            t.expectEqual(DiffTotals.read(numstat: "\n0\t0\t\0old\0new\0"), DiffTotals(changedFiles: 1, additions: 0, deletions: 0), "a renamed file, its names after it")
            t.expectEqual(DiffTotals.read(numstat: "-\t-\tlogo.png\0"), DiffTotals(changedFiles: 1), "no count is none, not zero")
            for none in ["", "fatal: bad object\n", "x\ty\tz\0"] { t.expectEqual(DiffTotals.read(numstat: none), nil, none) }
            let totals = DiffTotals(changedFiles: 3, additions: 17, deletions: 5)
            t.expectEqual(totals.enriched(.object(["repo": .string("o/r")])), .object(["repo": .string("o/r"), "changedFiles": .number(3), "additions": .number(17), "deletions": .number(5)]))
            t.expectEqual(DiffTotals(totals.enriched(nil)), totals)
            t.expectEqual([totals.words, DiffTotals(changedFiles: 1).words], ["3 files +17 −5", "1 file"])
        },

        // theirs: server/src/__tests__/work-products.test.ts › workProductService › resolves GitHub commit stats when runner diff events are unavailable
        TestCase("wp :149: a commit an agent made says how much it changed, as git counts it; one that is none says nothing") { t in
            guard let (lampd, folder) = setUp(t) else { return }
            _ = T.git(folder, ["init", "-q", "-b", "main"])
            T.write("one\ntwo\n", folder + "/a.txt")
            _ = T.git(folder, ["add", "-A"])
            _ = T.git(folder, ["commit", "-q", "-m", "one"])
            T.write("one\nTWO\nthree\n", folder + "/a.txt")
            T.write("x\n", folder + "/b.txt")
            try? Data([0, 1, 2, 0]).write(to: URL(fileURLWithPath: folder + "/c.bin"))
            _ = T.git(folder, ["add", "-A"])
            _ = T.git(folder, ["commit", "-q", "-m", "two"])
            let head = T.git(folder, ["rev-parse", "HEAD"])
            func add(_ external: String) -> String? {
                t.expectEqual(lampd.run(["item", "product", "add", "--item", "d1", "--type", "commit", "--title", "c", "--external", external, "--folder", folder]).code, 0)
                return P.list(lampd, "d1").first { $0["externalId"] as? String == external }?["diff"] as? String
            }
            t.expectEqual(add(head), "3 files +3 −1")
            t.expectEqual(add(String(head.prefix(10))), "3 files +3 −1")
            for bad in ["0000000000000000000000000000000000000000", "main", "abc"] { t.expectEqual(add(bad), nil, bad) }
        },
    ])

    typealias Q = RequestCircuitSuite
}
