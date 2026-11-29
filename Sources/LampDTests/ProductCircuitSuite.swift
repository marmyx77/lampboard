import Foundation
import LampBoardCore
@testable import LampDKit
import TestKit

/// The products' circuit (A-W01 to A-W04): the real `lampd`, the agent's verb and the end
/// of a real run. Cases of Paperclip's `work-products.test.ts` (wp) and
/// `work-product-workspace-validation.test.ts` (ws), by line.
enum ProductCircuitSuite {

    static func item(_ lampd: RealLampD, _ id: String) { lampd.run(["item", "new", "--project", "shop", "--kind", "delivered", "--title", "Done", "--id", id]) }

    static func add(_ lampd: RealLampD, _ item: String, _ more: [String]) -> RealLampD.Out {
        lampd.run(["item", "product", "add", "--item", item, "--type", "pull_request", "--provider", "github", "--title", "Test output"] + more)
    }

    static func list(_ lampd: RealLampD, _ item: String) -> [[String: Any]] {
        let shown = (try? JSONSerialization.jsonObject(with: Data(lampd.run(["item", "show", "--item", item]).out.utf8))) as? [String: Any]
        return shown?["products"] as? [[String: Any]] ?? []
    }

    static let suite = TestSuite("lampd: what the work made", [

        TestCase("the agent's verb: on its item, with its file and line, and shown where the item is read") { t in
            guard let lampd = RealLampD(t) else { return }
            item(lampd, "d1")
            let out = lampd.run(["item", "product", "add", "--item", "d1", "--type", "document", "--title", "The report", "--file", "report.md",
                                 "--folder", "/w/shop", "--line", "40", "--summary", "What changed"])
            t.expectEqual(out.code, 0, out.err)
            let shown = list(lampd, "d1").first
            t.expectEqual(shown?["id"] as? String, out.out.trimmed)
            t.expectEqual(shown?["file"] as? String, "report.md:40")
            t.expectEqual([shown?["status"], shown?["reviewState"], shown?["healthStatus"], shown?["provider"]].map { $0 as? String }, ["active", "none", "unknown", "agent"])
            t.expectEqual(lampd.run(["item", "product", "add", "--item", "nope", "--type", "branch", "--title", "x"]).code, 1)
            let bad = lampd.run(["item", "product", "add", "--item", "d1", "--type", "video", "--title", "x", "--url", "file:///x", "--file", "../x"])
            for sentence in ["type: is one of", "url: is an http(s) address", "goes out of its folder"] { t.expect(bad.err.contains(sentence), bad.err) }
            t.expectEqual(list(lampd, "d1").count, 1, "nothing malformed is written")
        },

        TestCase("the same provider and external id on an item is the one there is, brought up to date") { t in
            guard let lampd = RealLampD(t) else { return }
            item(lampd, "d1")
            item(lampd, "d2")
            let one = add(lampd, "d1", ["--external", "o/r#7", "--url", "https://example.com/7"]).out.trimmed
            t.expectEqual(lampd.run(["item", "product", "add", "--item", "d1", "--type", "pull_request", "--provider", "github", "--external", "o/r#7", "--title", "A better title"]).out.trimmed, one)
            let shown = list(lampd, "d1")
            t.expectEqual(shown.map { $0["title"] as? String }, ["A better title"])
            t.expectEqual(shown.first?["url"] as? String, "https://example.com/7", "what the second did not say is kept")
            func health(_ words: [String]) -> String? {
                _ = lampd.run(["item", "product", "add", "--item", "d1", "--type", "pull_request", "--provider", "github", "--external", "o/r#7", "--title", "A better title"] + words)
                return list(lampd, "d1").first?["healthStatus"] as? String
            }
            t.expectEqual(health(["--health", "healthy"]), "healthy")
            t.expectEqual(health([]), "healthy", "what is not known takes nothing from what is")
            t.expectEqual(health(["--health", "unhealthy"]), "unhealthy")
            t.expect(add(lampd, "d2", ["--external", "o/r#7"]).out.trimmed != one, "another item's is its own")
            t.expect(lampd.run(["item", "product", "add", "--item", "d1", "--type", "branch", "--provider", "github", "--external", "o/r#7", "--title", "x"]).err
                .contains("already, as a pull_request"), "another type under the same id")
        },

        // theirs: server/src/__tests__/work-products.test.ts › workProductService › uses a transaction when creating a new primary work product
        // theirs: server/src/__tests__/work-products.test.ts › workProductService › uses a transaction when promoting an existing work product to primary
        TestCase("wp :166, :232: a new primary takes the place of the last in the same write, and an old one promoted too") { t in
            guard let lampd = RealLampD(t) else { return }
            item(lampd, "d1")
            let a = add(lampd, "d1", ["--external", "1", "--primary"]).out.trimmed
            let b = add(lampd, "d1", ["--external", "2", "--primary"]).out.trimmed
            func primaries() -> [String] { list(lampd, "d1").filter { $0["isPrimary"] as? Bool == true }.compactMap { $0["id"] as? String } }
            t.expectEqual(primaries(), [b])
            t.expectEqual(lampd.run(["item", "product", "update", "--product", a, "--primary"]).code, 0)
            t.expectEqual(primaries(), [a])
            t.expectEqual(list(lampd, "d1").first?["id"] as? String, a, "the primary is first")
            t.expectEqual(lampd.run(["item", "product", "update", "--product", a, "--primary"]).code, 0, "one that is already")
            let page = lampd.run(["item", "product", "add", "--item", "d1", "--type", "preview_url", "--title", "Preview", "--url", "https://example.com", "--primary"])
            t.expectEqual(page.code, 0, page.err)
            t.expectEqual(Set(primaries()), [a, page.out.trimmed], "one a type")
            t.expectEqual(lampd.run(["item", "product", "update", "--product", page.out.trimmed, "--not-primary"]).code, 0)
            t.expectEqual(primaries(), [a])
        },

        // theirs: server/src/__tests__/work-product-workspace-validation.test.ts › work product execution workspace validation › rejects a %s workspace on create without replacing the primary
        // theirs: server/src/__tests__/work-product-workspace-validation.test.ts › work product execution workspace validation › rejects a %s workspace on update without modifying either product
        TestCase("ws :41, :52: what is refused demotes nothing and changes nothing") { t in
            guard let lampd = RealLampD(t) else { return }
            item(lampd, "d1")
            let a = add(lampd, "d1", ["--external", "1", "--primary"]).out.trimmed
            let b = add(lampd, "d1", ["--external", "2"]).out.trimmed
            t.expectEqual(add(lampd, "d1", ["--external", "3", "--primary", "--url", "ftp://example.com"]).code, 1)
            t.expectEqual(lampd.run(["item", "product", "add", "--item", "d1", "--type", "branch", "--provider", "github", "--external", "2", "--title", "x", "--primary"]).code, 1)
            t.expectEqual(lampd.run(["item", "product", "update", "--product", b, "--primary", "--url", "javascript:x"]).code, 1)
            t.expectEqual(list(lampd, "d1").filter { $0["isPrimary"] as? Bool == true }.map { $0["externalId"] as? String }, ["1"])
            t.expectEqual(list(lampd, "d1").count, 2)
            t.expect(list(lampd, "d1").contains { $0["id"] as? String == a }, "the primary stands")
        },

        // theirs: server/src/__tests__/work-product-workspace-validation.test.ts › work product execution workspace validation › accepts same-company execution workspaces and preserves omitted versus null updates
        TestCase("ws :65: a field left out is kept and one emptied is empty; patching the title keeps the review") { t in
            guard let lampd = RealLampD(t) else { return }
            item(lampd, "d1")
            let a = add(lampd, "d1", ["--external", "1", "--url", "https://example.com/1", "--summary", "S"]).out.trimmed
            t.expectEqual(lampd.run(["item", "product", "move", "--product", a, "--to", "ready_for_review"]).code, 0)
            t.expectEqual(lampd.run(["item", "product", "update", "--product", a, "--title", "Updated"]).code, 0)
            var shown = list(lampd, "d1").first
            t.expectEqual([shown?["title"], shown?["url"], shown?["summary"], shown?["reviewState"]].map { $0 as? String }, ["Updated", "https://example.com/1", "S", "needs_review"])
            t.expectEqual(lampd.run(["item", "product", "update", "--product", a, "--no-url"]).code, 0)
            shown = list(lampd, "d1").first
            t.expect(shown?["url"] == nil && shown?["summary"] as? String == "S", "\(shown ?? [:])")
        },

        TestCase("W02: an agent asks for a review and says it is merged; it does not approve its own work") { t in
            guard let lampd = RealLampD(t) else { return }
            item(lampd, "d1")
            let a = add(lampd, "d1", []).out.trimmed
            t.expectEqual(lampd.run(["item", "product", "move", "--product", a, "--to", "approved"]).code, 1)
            t.expectEqual(lampd.run(["item", "product", "move", "--product", a, "--to", "ready_for_review"]).code, 0)
            t.expectEqual(list(lampd, "d1").first?["status"] as? String, "ready_for_review")
            t.expectEqual(lampd.run(["item", "product", "move", "--product", a, "--to", "merged"]).code, 0)
            t.expect(lampd.run(["item", "product", "move", "--product", a, "--to", "closed"]).err.contains("does not take close"), "the table's")
        },

        TestCase("a run that carries out an item leaves what it made there, and not on what else it wrote; one with no item, nowhere") { t in
            guard let lampd = RealLampD(t) else { return }
            item(lampd, "work")
            item(lampd, "side")
            let paths = LampDPaths.current(environment: ["HOME": lampd.home, "LAMPBOARD_HOME": lampd.home]), now = Date()
            let spec = TaskSpec(id: "t", adapter: .claude, folder: "/w/shop", instructions: "x")
            guard let store = try? Store.open(paths) else { return t.fail("no store") }
            try? store.write { tx in
                try tx.insert(Engine.Execution(id: "carried", item: "work", origin: "auto", status: "ready", spec: spec, createdAt: now, updatedAt: now))
                try tx.insert(Engine.Execution(id: "free", origin: "auto", status: "ready", spec: spec, createdAt: now, updatedAt: now))
                var run = Engine.Run(execution: "carried", n: 1, state: .running, unit: "u", account: "a", at: now)
                run.items = ["side"]
                try tx.insert(run)
            }
            let result = TaskResult(id: "t", adapter: .claude, outcome: .pass, text: "Done", session: nil, tokens: .init(), failure: nil, items: [], products: ["/w/shop/a.md"], startedAt: now, endedAt: now)
            t.expectEqual(try? ProductDesk(paths: paths).adopt(execution: "carried", run: 1, result: result, folder: "/w/shop", now: now), 1)
            t.expectEqual(list(lampd, "work").map { $0["run"] as? String }, ["carried#1"])
            t.expectEqual(list(lampd, "side").count, 0)
            t.expectEqual(try? ProductDesk(paths: paths).adopt(execution: "free", run: 1, result: result, folder: "/w/shop", now: now), 0)
        },

        TestCase("the circuit: a run started as a unit writes a file and names a pull request; both are on its item, with its run") { t in
            guard let lampd = RealLampD(t) else { return }
            let bin = lampd.home + "/bin", project = lampd.home + "/shop"
            for folder in [bin, project] { try? FileManager.default.createDirectory(atPath: folder, withIntermediateDirectories: true) }
            func script(_ name: String, _ text: String) {
                _ = FileManager.default.createFile(atPath: "\(bin)/\(name)", contents: Data(text.utf8), attributes: [.posixPermissions: 0o755])
            }
            // The unit's command is the last seven words of systemd-run's.
            script("systemd-run", "#!/bin/bash\n( sleep 0.3; \"${@: -7}\" > \"$HOME/unit.log\" 2>&1 ) >/dev/null 2>&1 &\nexit 0\n")
            script("claude", """
            #!/bin/bash
            cat > /dev/null
            echo '{"type":"system","subtype":"init","session_id":"0f9a1b2c-3d4e-4f50-8a61-72839405a6b7"}'
            echo "{\\"type\\":\\"assistant\\",\\"message\\":{\\"id\\":\\"m1\\",\\"content\\":[{\\"type\\":\\"tool_use\\",\\"id\\":\\"t1\\",\\"name\\":\\"Write\\",\\"input\\":{\\"file_path\\":\\"$PWD/report.md\\"}}],\\"usage\\":{\\"input_tokens\\":1,\\"output_tokens\\":1}}}"
            echo '{"type":"user","message":{"content":[{"type":"tool_result","tool_use_id":"t1","content":"ok"}]}}'
            echo '{"type":"result","subtype":"success","is_error":false,"result":"Opened https://github.com/o/r/pull/12.\\n\\nQUESTION FOR YOU: Merge it?\\nPROPOSAL: merge\\nDEADLINE: 2030-01-01 10:00","session_id":"0f9a1b2c-3d4e-4f50-8a61-72839405a6b7","usage":{"input_tokens":1,"output_tokens":1}}'
            """)
            try? Data(#"{"id":"t1","adapter":"claude","folder":"\#(project)","instructions":"Report."}"#.utf8).write(to: URL(fileURLWithPath: lampd.home + "/spec.json"))
            let out = RealLampD.run(lampd.binary, ["task", "start", "--spec", lampd.home + "/spec.json"], home: lampd.home, path: bin + ":/usr/bin:/bin")
            t.expectEqual(out.code, 0, out.out + out.err)
            let paths = LampDPaths.current(environment: ["HOME": lampd.home, "LAMPBOARD_HOME": lampd.home])
            let end = Date().addingTimeInterval(15)
            var asked: RegistroState.Entry?
            while asked == nil, Date() < end { Thread.sleep(forTimeInterval: 0.1); asked = RegistroStore(paths: paths).state().all.first }
            func log() -> String { (try? String(contentsOfFile: lampd.home + "/unit.log", encoding: .utf8)) ?? "no unit" }
            guard let item = asked?.item.id else { return t.fail("the run wrote no item: \(log())") }
            var rows: [Engine.Product] = []
            while rows.isEmpty, Date() < end { Thread.sleep(forTimeInterval: 0.1); rows = (try? ProductDesk(paths: paths).list(item: item)) ?? [] }
            t.expectEqual(rows.map { "\($0.type.rawValue) \($0.externalId ?? "")" }.sorted(), ["artifact report.md", "pull_request o/r#12"], log())
            t.expectEqual(Set(rows.map(\.run)), ["t1#1"])
            t.expectEqual(list(lampd, item).first { $0["type"] as? String == "artifact" }?["file"] as? String, "report.md")
        },
    ])
}
