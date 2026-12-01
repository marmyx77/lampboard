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
                process.environment = ["HOME": lampd.home, ClaudeEngine.machineVariable: "cli", "LAMPBOARD_HOME": lampd.home, "PATH": "/usr/bin:/bin"]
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
            T.run(lampd, "t9", .running, folder: folder)
            let call = "cd '\(folder)'; LAMPBOARD_RUN_PROJECT=shop LAMPBOARD_RUN_ID='t9#1' exec '\(lampd.binary)' item deliver --item d1 --file a.bin"
            t.expectEqual(RealLampD.run("/bin/bash", ["-c", call], home: lampd.home).code, 0)
            t.expectEqual(P.list(lampd, "d1").count, 1)
            T.write("more", folder + "/b.bin")
            t.expectEqual(RealLampD.run("/bin/bash", ["-c", call.replacingOccurrences(of: "a.bin", with: "b.bin")], home: lampd.home).code, 0)
            t.expectEqual(P.list(lampd, "d1").compactMap { $0["run"] as? String }, ["t9#1"], "of the run that delivered it")
            let theirs = RealLampD.run("/bin/bash", ["-c", call.replacingOccurrences(of: "PROJECT=shop", with: "PROJECT=blog")], home: lampd.home)
            t.expect(theirs.code == 1 && theirs.err.contains("another project"), theirs.err)
        },

        // theirs: ui/src/lib/issue-artifact-upload.test.ts › uploadedDocumentKey › keeps %s uploads visible and separate from internal documents
        // theirs: ui/src/lib/issue-artifact-upload.test.ts › uploadedDocumentKey › preserves existing filename-derived documents and bounds long keys
        TestCase("upload :6, :14: a file named as one of the machine's own is a product like the others, beside the one of that name; a long name too") { t in
            guard let (lampd, folder) = setUp(t) else { return }
            let long = "artifact-review-" + String(repeating: "notes-", count: 30) + ".md"
            for name in ["artifact-review-notes.md", "continuation-summary.md", "pipeline-case-body.md", "plan.md", "Core handoff.md", long] {
                T.write("of \(name)", folder + "/" + name)
                let first = deliver(lampd, ["--file", name], cwd: folder)
                t.expectEqual(first.code, 0, first.err)
                T.write("again \(name)", folder + "/" + name)
                t.expectEqual(deliver(lampd, ["--file", name], cwd: folder).code, 0)
                let shown = P.list(lampd, "d1").filter { $0["file"] as? String == name }
                t.expectEqual(shown.count, 2, name)
                t.expect(Set(shown.compactMap { $0["id"] as? String }).count == 2 && shown.allSatisfy { !MarkdownProduct.isKey($0["id"] as? String ?? "artifact-review-x") }, name)
            }
        },

        // theirs: ui/src/lib/artifact-card-data.test.ts › CSV artifact preview › never fetches remote or arbitrary local URLs
        // theirs: ui/src/lib/artifact-card-data.test.ts › CSV artifact preview › uses authenticated attachment content with no redirects
        // theirs: ui/src/lib/artifact-card-data.test.ts › CSV artifact preview › stops oversized streamed files even when the server sends no content length
        TestCase("card :89, :100, :113: a table is read of the bytes that were delivered, and of nothing else; past its bound it says to open the file; what the card is drawn from is in the list") { t in
            guard let (lampd, folder) = setUp(t) else { return }
            func preview(_ id: Any?) -> RealLampD.Out { lampd.run(["item", "product", "preview", "--product", id as? String ?? "-"]) }
            func id(_ name: String) -> Any? { P.list(lampd, "d1").first { $0["file"] as? String == name }?["id"] }
            T.write("A,B\n1,2", folder + "/data.csv")
            t.expectEqual(deliver(lampd, ["--file", "data.csv"], cwd: folder).code, 0)
            T.write("other,bytes\n9,9", folder + "/data.csv")
            t.expectEqual(preview(id("data.csv")).out, #"{"columns":["A","B"],"rows":[["1","2"]],"truncated":false}"# + "\n")
            let card = P.list(lampd, "d1").first?["card"] as? [String: Any]
            t.expectEqual(["kind", "label", "treatment", "media", "filename", "size"].map { card?[$0] as? String }, ["sheet", "CSV", "icon", "file", "data.csv", "7 B"])
            T.write(String(repeating: "x", count: CsvPreview.maxBytes + 1), folder + "/big.csv")
            t.expectEqual(deliver(lampd, ["--file", "big.csv"], cwd: folder).code, 0)
            t.expect(preview(id("big.csv")).err.contains("too large"), preview(id("big.csv")).err)
            T.write("# x", folder + "/a.md")
            t.expectEqual(deliver(lampd, ["--file", "a.md"], cwd: folder).code, 0)
            t.expectEqual(preview(id("a.md")).code, 1)
            // Pointed at, and not delivered: nothing of it is read.
            T.write("k,v\n1,2", lampd.home + "/secret.csv")
            t.expectEqual(lampd.run(["item", "product", "add", "--item", "d1", "--type", "artifact", "--title", "s.csv", "--folder", lampd.home, "--file", "secret.csv"]).code, 0)
            t.expectEqual([preview(id("secret.csv")).code, preview("none").code], [1, 1])
            t.expectEqual(lampd.run(["item", "product", "add", "--item", "d1", "--type", "artifact", "--title", "r.csv", "--url", "https://example.com/r.csv", "--external", "r"]).code, 0)
            t.expectEqual(preview(P.list(lampd, "d1").first { $0["title"] as? String == "r.csv" }?["id"]).code, 1)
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

        // theirs: server/src/__tests__/work-products.test.ts › workProductService › refreshes pull-request state without mutating the stored work product
        // theirs: server/src/__tests__/work-products.test.ts › workProductService › refreshes a PR whose identity is stored only in metadata: %j
        // theirs: server/src/__tests__/work-products.test.ts › workProductService › retains the saved PR when the provider cannot access it
        TestCase("wp :82, :128, :142: a pull request as its host has it, over what is kept, which stays; named by its metadata alone; kept as it is when its host says nothing") { t in
            func product(_ url: String?, _ metadata: Engine.JSON?) -> Engine.Product {
                var row = Engine.Product(id: "p", item: "d1", project: "shop", type: .pullRequest, provider: "github", title: "PR", at: Date())
                row.url = url
                row.metadata = metadata
                return row
            }
            let kept = Q.json(#"{"repo":"o/r","number":42,"additions":17,"deletions":5,"changedFiles":3,"state":"open","draft":false}"#)
            var asked: [LiveProduct.PullRequest] = []
            let details = LiveProduct.Details(state: "merged", base: "master", head: "feature/rich-cards", additions: 20, deletions: 7, changedFiles: 4)
            let row = product("https://github.com/o/r/pull/42/files?x=1#top", kept)
            let now = LiveProduct.refreshed(row) { asked.append($0); return details }
            t.expectEqual(asked, [.init(owner: "o", repo: "r", number: 42)])
            t.expectEqual(now.metadata, Q.json(#"{"repo":"o/r","number":42,"additions":20,"deletions":7,"changedFiles":4,"state":"merged","draft":false,"baseRef":"master","headRef":"feature/rich-cards"}"#))
            t.expectEqual(row.metadata, kept, "the kept one is as it was")
            for metadata in [#"{"url":"https://github.com/example/private-repo/pull/42"}"#, #"{"repository":"example/private-repo","number":42}"#] {
                asked = []
                let now = LiveProduct.refreshed(product(nil, Q.json(metadata))) { asked.append($0); return .init(state: "merged") }
                t.expectEqual(asked, [.init(owner: "example", repo: "private-repo", number: 42)])
                if case .object(let fields)? = now.metadata { t.expectEqual([fields["state"], fields["repo"], fields["number"]], [.string("merged"), .string("example/private-repo"), .number(42)]) }
                t.expectEqual(LiveProduct.refreshed(product(nil, Q.json(metadata))) { _ in nil }.metadata, Q.json(metadata), "its host says nothing")
            }
            if case .object(let fields)? = LiveProduct.refreshed(product("https://github.com/o/r/pull/4", Q.json(#"{"repo":"Kept/Name"}"#)), { _ in details }).metadata { t.expectEqual(fields["repo"], .string("Kept/Name"), "its own name for it stays") }
            for none in [nil, "https://github.com/o/r/issues/4", "https://github.com/o/r/pull/x", "o/r#0", "../..#1", "o/r", "https://github.com/o/../pull/4"] { t.expect(LiveProduct.PullRequest(none) == nil, none ?? "nil") }
        },

        TestCase("a pull request merged on its host: the list says so when it is asked, with a real gh's words, asked once for two products of it, and nothing is written") { t in
            guard let (lampd, folder) = setUp(t) else { return }
            let bin = lampd.home + "/bin"
            try? FileManager.default.createDirectory(atPath: bin, withIntermediateDirectories: true)
            let script = "#!/bin/bash\necho \"$@\" >> $HOME/asked\n[ -e $HOME/down ] && exit 1\necho '{\"state\":\"MERGED\",\"isDraft\":false,\"baseRefName\":\"main\",\"headRefName\":\"x\",\"additions\":3,\"deletions\":1,\"changedFiles\":2}'\n"
            _ = FileManager.default.createFile(atPath: bin + "/gh", contents: Data(script.utf8), attributes: [.posixPermissions: 0o755])
            for id in ["1", "2"] { t.expectEqual(lampd.run(["item", "product", "add", "--item", "d1", "--type", "pull_request", "--title", id, "--external", id, "--url", "https://github.com/o/r/pull/7"]).code, 0) }
            func live(_ flag: [String] = ["--live"]) -> [[String: Any]] {
                let out = RealLampD.run(lampd.binary, ["item", "product", "list", "--item", "d1"] + flag, home: lampd.home, path: bin + ":/usr/bin:/bin", cwd: folder)
                return ((try? JSONSerialization.jsonObject(with: Data(out.out.utf8))) as? [[String: Any]]) ?? []
            }
            t.expectEqual(live().map { $0["pullRequest"] as? String }, ["merged", "merged"])
            t.expectEqual(live().first?["diff"] as? String, "2 files +3 −1")
            t.expectEqual((try? String(contentsOfFile: lampd.home + "/asked", encoding: .utf8))?.split(separator: "\n").count, 2, "once a look")
            t.expectEqual(live([]).map { $0["pullRequest"] as? String }, [nil, nil], "nothing is written")
            t.expectEqual((try? String(contentsOfFile: lampd.home + "/asked", encoding: .utf8))?.split(separator: "\n").count, 2, "and nobody asks when it is not asked")
            _ = FileManager.default.createFile(atPath: lampd.home + "/down", contents: Data())
            t.expectEqual(live().map { $0["title"] as? String }.compactMap { $0 }.sorted(), ["1", "2"], "its host is away: the kept ones")
        },

        // theirs: server/src/services/work-products.ts#reconcileRuntimeServiceWorkProducts at dadbc495 (no case of theirs names it)
        TestCase("a service: what answers now wins; nothing there is closed and unhealthy with its address kept; another machine's is not looked at") { t in
            func service(_ url: String?, _ type: Engine.ProductType = .runtimeService) -> Engine.Product {
                var row = Engine.Product(id: "p", item: "d1", project: "shop", type: type, provider: "agent", title: "S", at: Date())
                row.url = url
                row.state = .active
                row.health = "healthy"
                return row
            }
            func read(_ row: Engine.Product, _ live: LiveProduct.Service??) -> [String?] {
                let now = LiveProduct.reconciled(row) { _ in live }
                return [now.state.rawValue, now.health, now.url]
            }
            let row = service("http://127.0.0.1:1")
            t.expectEqual(read(row, .some(nil)), ["closed", "unhealthy", "http://127.0.0.1:1"], "gone")
            t.expectEqual(read(row, LiveProduct.Service(isRunning: true, isHealthy: true, url: "http://127.0.0.1:2")), ["active", "healthy", "http://127.0.0.1:2"], "moved")
            t.expectEqual(read(row, LiveProduct.Service(isRunning: true, isHealthy: false)), ["active", "unhealthy", "http://127.0.0.1:1"], "there, and not well")
            t.expectEqual(read(row, LiveProduct.Service(isRunning: false, isHealthy: true)), ["closed", "unhealthy", "http://127.0.0.1:1"])
            t.expectEqual(read(row, nil), ["active", "healthy", "http://127.0.0.1:1"], "not looked at")
            t.expectEqual(read(service("http://127.0.0.1:1", .branch), .some(nil)), ["active", "healthy", "http://127.0.0.1:1"], "a branch is no service")
            for url in ["https://example.com", "http://192.0.2.1:80", nil] { t.expect(LiveProductReader.service(url) == nil, url ?? "none") }
            // A real one, started and stopped.
            guard let (lampd, folder) = setUp(t), let python = ["/usr/bin/python3"].first(where: FileManager.default.isExecutableFile) else { return t.fail("python3 is needed") }
            let process = Process(), out = Pipe()
            process.executableURL = URL(fileURLWithPath: python)
            process.arguments = ["-u", "-c", "import http.server,socketserver\nclass H(http.server.SimpleHTTPRequestHandler):\n    def log_message(self,*a): pass\ns=socketserver.TCPServer(('127.0.0.1',0),H)\nprint(s.server_address[1])\ns.serve_forever()"]
            process.currentDirectoryURL = URL(fileURLWithPath: folder)
            process.standardOutput = out
            guard (try? process.run()) != nil, let port = Int(String(decoding: out.fileHandleForReading.availableData, as: UTF8.self).trimmingCharacters(in: .whitespacesAndNewlines)) else { return t.fail("not started") }
            t.expectEqual(lampd.run(["item", "product", "add", "--item", "d1", "--type", "preview_url", "--title", "Preview", "--url", "http://127.0.0.1:\(port)/"]).code, 0)
            func shown() -> [String?] {
                let row = (try? JSONSerialization.jsonObject(with: Data(lampd.run(["item", "product", "list", "--item", "d1", "--live"]).out.utf8))) as? [[String: Any]]
                return [row?.first?["status"] as? String, row?.first?["healthStatus"] as? String]
            }
            t.expectEqual(shown(), ["active", "healthy"])
            process.terminate()
            process.waitUntilExit()
            t.expectEqual(shown(), ["closed", "unhealthy"], "stopped")
            t.expectEqual(P.list(lampd, "d1").first?["status"] as? String, "active", "and nothing is written")
        },
    ])

    typealias Q = RequestCircuitSuite
}
