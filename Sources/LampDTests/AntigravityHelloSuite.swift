import Foundation
@testable import LampBoardCore
@testable import LampDKit
import TestKit

/// T-L10, the Antigravity hello: its pinned ACP server checked against its inventory, then
/// one turn over ACP. The server is a stand-in (python3, in the container) where lampd's
/// installer puts the real one; Paperclip's own pin refuses it, so a test pins it by its own
/// inventory. Cases of Paperclip's at dadbc495 named in each
/// (packages/paperclip-runner/src/drivers/acpx/native-distribution-integrity.test.ts).
enum AntigravityHelloSuite {

    /// What the stand-in does is the file `mode` beside it: AUTH refuses the session, ASK asks a
    /// permission first, SLOW never ends its turn, MUTE ends it with no words.
    static let server = """
        #!/usr/bin/env python3
        import sys, json, os, time
        HERE = os.path.dirname(os.path.abspath(__file__))
        MODE = open(HERE + "/mode").read()
        open(HERE + "/argv", "w").write(json.dumps(sys.argv[1:]))
        def send(o): sys.stdout.write(json.dumps(o) + "\\n"); sys.stdout.flush()
        def log(o): open(HERE + "/log", "a").write(json.dumps(o) + "\\n")
        for line in sys.stdin:
            m = json.loads(line); log(m)
            method = m.get("method"); i = m.get("id"); p = m.get("params", {})
            if method is None: continue
            if method == "initialize":
                send({"jsonrpc": "2.0", "id": i, "result": {"protocolVersion": 1, "agentCapabilities": {}}})
            elif method == "session/new":
                if "AUTH" in MODE:
                    send({"jsonrpc": "2.0", "id": i, "error": {"code": -32000, "message": "Authentication required"}}); continue
                open(HERE + "/cwd", "w").write(p.get("cwd", "") + "|" + os.getcwd())
                send({"jsonrpc": "2.0", "id": i, "result": {"sessionId": "agy-1", "models": {"currentModelId": "gemini-3-pro"}}})
            elif method == "session/prompt":
                if "ASK" in MODE:
                    send({"jsonrpc": "2.0", "id": 77, "method": "session/request_permission", "params": {"sessionId": "agy-1", "toolCall": {"toolCallId": "t", "title": "ls"},
                          "options": [{"optionId": "y", "name": "Allow", "kind": "allow_once"}, {"optionId": "n", "name": "Reject", "kind": "reject_once"}]}})
                    log(json.loads(sys.stdin.readline()))
                if "SLOW" in MODE: time.sleep(30)
                if "MUTE" not in MODE:
                    for part in ["Hel", "lo!"]:
                        send({"jsonrpc": "2.0", "method": "session/update", "params": {"sessionId": "agy-1", "update": {"sessionUpdate": "agent_message_chunk", "content": {"type": "text", "text": part}}}})
                send({"jsonrpc": "2.0", "id": i, "result": {"stopReason": "end_turn"}})
        """

    /// A home with the stand-in where the installer puts the server, and the pin of its inventory.
    final class Home {
        let root = NSTemporaryDirectory() + "agy-\(UUID().uuidString)"
        var home: String { root + "/home" }
        var folder: String { home + "/" + AntigravityClosure.folder + "/" + AntigravityClosure.platform }
        var work: String { root + "/work" }
        var pin = ""

        init(mode: String = "") {
            for path in [folder, work] { try? FileManager.default.createDirectory(atPath: path, withIntermediateDirectories: true) }
            _ = FileManager.default.createFile(atPath: folder + "/mode", contents: Data(mode.utf8))
            install(Data(AntigravityHelloSuite.server.utf8))
        }

        func install(_ body: Data, inventory: Data? = nil) {
            _ = FileManager.default.createFile(atPath: folder + "/" + AntigravityClosure.executable, contents: body, attributes: [.posixPermissions: 0o755])
            let entry = AntigravityClosure.Entry(path: AntigravityClosure.executable, sha256: CatalogInventory.sha256(body), size: body.count, executable: true)
            pin = CatalogInventory.sha256(Data(AntigravityClosure.canonical([entry]).utf8))
            let manifest = inventory ?? Data(#"{"entries":[{"path":"\#(entry.path)","sha256":"\#(entry.sha256)","size":\#(entry.size),"executable":true}]}"#.utf8)
            _ = FileManager.default.createFile(atPath: folder + "/" + AntigravityClosure.manifest, contents: manifest)
        }

        func read(_ name: String) -> String { (try? String(contentsOfFile: folder + "/" + name, encoding: .utf8)) ?? "" }
        var sent: [[String: Any]] {
            read("log").split(separator: "\n").compactMap { (try? JSONSerialization.jsonObject(with: Data($0.utf8))) as? [String: Any] }
        }
        func remove() { try? FileManager.default.removeItem(atPath: root) }

        func test(hello: Bool = true, pin: String? = nil, agy: Bool = true) -> EnvironmentTest {
            let bin = root + "/bin"
            try? FileManager.default.createDirectory(atPath: bin, withIntermediateDirectories: true)
            if agy { _ = FileManager.default.createFile(atPath: bin + "/agy", contents: Data("#!/bin/sh\ntouch \(root)/agy-ran\n".utf8), attributes: [.posixPermissions: 0o755]) }
            else { try? FileManager.default.removeItem(atPath: bin + "/agy") }
            var probe = RoleProbe(process: LiveTaskProcess(), trusted: ["PATH": bin + ":/usr/bin:/bin", "HOME": home])
            let pinned = pin ?? self.pin
            probe.antigravityServer = { AntigravityServer.find(home: $0["HOME"], pin: pinned) }
            return probe.test(ProbeConfig(agent: .antigravity, folder: work), hello: hello)
        }
    }

    static func home(_ name: String, mode: String = "", _ body: @escaping (Assertions, Home) -> Void) -> TestCase {
        TestCase(name) { t in
            let h = Home(mode: mode)
            defer { h.remove() }
            body(t, h)
        }
    }

    static let suite = TestSuite("lampd: Antigravity's hello, over ACP", [
        home("its pinned server, started with its own words in the role's folder: one session, one prompt, its words said back; agy itself is never started") { t, h in
            let test = h.test()
            t.expectEqual(test.status, .pass, test.checks.map { "\($0.code) \($0.message)" }.joined(separator: "\n"))
            t.expect(test.has("antigravity_acp_server_ready") && test.has("antigravity_hello_probe_passed") && test.ran)
            let words = AntigravityClosure.pins[AntigravityClosure.platform]?.arguments ?? []
            t.expectEqual(h.read("argv"), "[" + words.map { "\"\($0)\"" }.joined(separator: ", ") + "]", "its fixed words, Paperclip's")
            t.expectEqual(h.sent.compactMap { $0["method"] as? String }, ["initialize", "session/new", "session/prompt"])
            t.expectEqual(h.read("cwd"), h.work + "|" + h.work)
            let prompt = ((h.sent.last?["params"] as? [String: Any])?["prompt"] as? [[String: Any]])?.first?["text"] as? String
            t.expectEqual(prompt, AntigravityEnvironmentTest.prompt)
            t.expect(!FileManager.default.fileExists(atPath: h.root + "/agy-ran"))
        },
        home("a permission it asks for is refused: nobody is there to say yes", mode: "ASK") { t, h in
            t.expect(h.test().has("antigravity_hello_probe_passed"))
            let answer = h.sent.first { $0["id"] as? Int == 77 }
            let outcome = ((answer?["result"] as? [String: Any])?["outcome"] as? [String: Any])
            t.expectEqual(outcome?["outcome"] as? String, "selected", "\(answer ?? [:])")
            t.expectEqual(outcome?["optionId"] as? String, "n", "its own option to refuse once")
        },
        home("not signed in is a warning that says what to do; a turn with no hello is said; --no-hello starts nothing", mode: "AUTH") { t, h in
            let out = h.test()
            t.expect(out.has("antigravity_hello_probe_auth_required"))
            t.expectEqual(out.status, .warn)
            _ = FileManager.default.createFile(atPath: h.folder + "/mode", contents: Data("MUTE".utf8))
            t.expect(h.test().has("antigravity_hello_probe_unexpected_output"))
            try? FileManager.default.removeItem(atPath: h.folder + "/log")
            t.expect(h.test(hello: false).has("antigravity_acp_server_ready"))
            t.expectEqual(h.read("log"), "", "nothing started")
        },
        home("no server where the installer puts it, a server that is not its inventory's, an inventory that is not the pinned one: nothing is started") { t, h in
            // theirs (adapted): packages/paperclip-runner/src/drivers/acpx/native-distribution-integrity.test.ts › native ACPX execution closure › checks every file digest and refuses links at admission
            let pinned = h.test(pin: AntigravityClosure.pins[AntigravityClosure.platform]?.sha256)
            t.expect(pinned.has("antigravity_acp_server_unavailable"), "Paperclip's own pin is not the stand-in's")
            t.expect(pinned.checks.contains { $0.message.contains("not the pinned \(AntigravityClosure.version)'s") })
            let pin = h.pin
            // One byte changed, its size the same: its digest says it.
            var bytes = [UInt8](server.utf8)
            bytes[bytes.count - 2] ^= 0x01
            _ = FileManager.default.createFile(atPath: h.folder + "/" + AntigravityClosure.executable, contents: Data(bytes), attributes: [.posixPermissions: 0o755])
            let changed = h.test(pin: pin)
            t.expect(changed.checks.contains { $0.message.contains("is not the file its inventory names") }, changed.checks.map(\.message).joined(separator: "|"))
            _ = FileManager.default.createFile(atPath: h.folder + "/" + AntigravityClosure.executable, contents: Data((server + "\n# changed").utf8))
            t.expect(h.test(pin: pin).checks.contains { $0.message.contains("is not the file its inventory names") }, "its size too")
            try? FileManager.default.removeItem(atPath: h.folder + "/" + AntigravityClosure.manifest)
            t.expect(h.test().checks.contains { $0.code == "antigravity_acp_server_unavailable" && $0.message.contains("is not installed") })
            t.expectEqual(h.read("log"), "", "never started")
            t.expect(h.test(agy: false).has("antigravity_command_unresolvable"), "the person's agy is where its sign-in is")
        },
        TestCase("a turn that does not end is stopped at its deadline and said") { t in
            let h = Home(mode: "SLOW")
            defer { h.remove() }
            guard case .success(let found) = AntigravityServer.find(home: h.home, pin: h.pin) else { return t.expect(false, "not found") }
            let started = Date()
            let answer = AntigravityHello.ask(found, folder: h.work, environment: ["PATH": "/usr/bin:/bin", "HOME": h.home], deadline: 2)
            t.expect(answer.timedOut && answer.step == "prompt", "\(answer)")
            t.expect(Date().timeIntervalSince(started) < 12, "stopped, not waited for")
            t.expectEqual(AntigravityEnvironmentTest.outcome(answer).check.code, "antigravity_hello_probe_timed_out")
        },
    ])

    static let closure = TestSuite("Antigravity's pinned closure read", [
        // theirs (adapted): packages/paperclip-runner/src/drivers/acpx/native-distribution-integrity.test.ts › native ACPX execution closure › rejects paths, ordering, oversized files and altered manifest pins
        TestCase("the inventory's digest is JavaScript's JSON.stringify of it (checked against node 24)") { t in
            let entries = [AntigravityClosure.Entry(path: "agy_acp_server.par", sha256: String(repeating: "a", count: 64), size: 12, executable: true),
                           AntigravityClosure.Entry(path: #"lib/x "q".so"#, sha256: String(repeating: "b", count: 64), size: 0, executable: false)]
            t.expectEqual(CatalogInventory.sha256(Data(AntigravityClosure.canonical(entries).utf8)), "2946be6839ced33d9e5ad75dee6478ad854e5d7545c37f12e342aa10b25dec7c")
            let data = Data(#"{"entries":[{"path":"agy_acp_server.par","sha256":"\#(String(repeating: "a", count: 64))","size":12,"executable":true},{"path":"lib/x \"q\".so","sha256":"\#(String(repeating: "b", count: 64))","size":0,"executable":false}]}"#.utf8)
            t.expectEqual(try? AntigravityClosure.entries(data, pin: "2946be6839ced33d9e5ad75dee6478ad854e5d7545c37f12e342aa10b25dec7c"), entries)
        },
        // theirs (adapted): packages/paperclip-runner/src/drivers/acpx/native-distribution-integrity.test.ts › native ACPX execution closure › rejects paths, ordering, oversized files and altered manifest pins
        TestCase("paths unsafe, repeated, unsorted, or the executable absent: refused before any file is opened") { t in
            func refused(_ entries: String, pin: String = String(repeating: "c", count: 64)) -> String {
                let data = Data(("{\"entries\":[" + entries + "]}").utf8)
                if case .failure(let error) = Result(catching: { try AntigravityClosure.entries(data, pin: pin) }) { return "\(error)" }
                return "taken"
            }
            let a = String(repeating: "a", count: 64)
            for bad in [#"{"path":"../x","sha256":"\#(a)","size":1,"executable":true}"#, #"{"path":"/x","sha256":"\#(a)","size":1,"executable":true}"#,
                        #"{"path":"b","sha256":"\#(a)","size":1,"executable":true},{"path":"a","sha256":"\#(a)","size":1,"executable":true}"#,
                        #"{"path":"x","sha256":"nope","size":1,"executable":true}"#, #"{"path":"x","sha256":"\#(a)","size":1,"executable":true,"more":1}"#] {
                t.expect(refused(bad).contains("must be safe, unique and sorted"), bad)
            }
            let other = #"{"path":"other","sha256":"\#(a)","size":1,"executable":true}"#
            let pin = CatalogInventory.sha256(Data(AntigravityClosure.canonical([.init(path: "other", sha256: a, size: 1, executable: true)]).utf8))
            t.expect(refused(other, pin: pin).contains("is not in its inventory"))
            t.expect(refused(other).contains("not the pinned"))
        },
    ])
}
