import Foundation
@testable import LampBoardCore
import TestKit

/// Where an agent may be asked (E-P2). The cases are Paperclip's at dadbc495
/// (server/src/__tests__/http-adapter-remote-fetch.test.ts, remote-http-endpoint-guard.test.ts,
/// server/src/adapters/http/execute.test.ts, heartbeat-stop-metadata.test.ts:83), named in each.
enum AgentAddressSuite {

    static func approve(_ url: String, allowed: Set<String> = [], answers: [String] = []) -> String {
        guard case .success(let endpoint) = AgentAddress.endpoint(url) else { return "invalid" }
        switch AgentAddress.approved(endpoint, allowed: allowed, resolve: { _ in answers }) {
        case .success(let all): return all.joined(separator: ",")
        case .failure(let why): return "\(why)"
        }
    }

    static func spec(_ settings: [String: Engine.JSON]) -> TaskSpec {
        TaskSpec(id: "t1", adapter: .http, folder: "/w", instructions: "Do it.", settings: ["url": .string("https://agent.example/hook?k=1")].merging(settings) { $1 })
    }

    static func run(_ spec: TaskSpec, _ status: Int?, _ body: String = "", fault: HTTPTaskRun.Fault? = nil, interruption: ClaudeTaskRun.Interruption? = nil) -> TaskResult {
        HTTPTaskRun.result(spec: spec, answer: status.map { .init(status: $0, body: body) }, fault: fault, address: "https://agent.example/hook", startedAt: Date(), endedAt: Date(),
                           interruption: interruption)
    }

    static let contract = #"{"id":"t1","outcome":"pass","text":"Done.","tokens":{"input":1,"cacheWrite":0,"cacheRead":0,"output":2,"calls":1},"products":[]}"#

    static let suite = TestSuite("An agent's address", [
        // theirs: server/src/__tests__/http-adapter-remote-fetch.test.ts › HTTP adapter guarded fetch › parses only comma-separated exact HTTP(S) origins
        TestCase("http-adapter-remote-fetch.test.ts:8 exact origins only: no path, no user, no other scheme") { t in
            t.expectEqual(AgentAddress.origins(["http://127.0.0.1:3100", "HTTPS://INTERNAL.EXAMPLE:8443/", "https://internal.example/path", "https://user:pass@internal.example",
                                                "file:///tmp/socket", "not-a-url", "https://a.example/?x=1", "https://b.example/#f", "https://c.example:443"]),
                          ["http://127.0.0.1:3100", "https://internal.example:8443", "https://c.example"])
        },
        // theirs: server/src/__tests__/http-adapter-remote-fetch.test.ts › HTTP adapter guarded fetch › allows public HTTP(S) endpoints by default and forces manual redirects
        // theirs: server/src/__tests__/remote-http-endpoint-guard.test.ts › remote HTTP endpoint guard › blocks hostnames that resolve to private network addresses
        // theirs: server/src/__tests__/remote-http-endpoint-guard.test.ts › remote HTTP endpoint guard › allows hostnames when every resolved address is public
        // theirs: server/src/__tests__/http-adapter-remote-fetch.test.ts › HTTP adapter guarded fetch › rejects private DNS results before opening a socket
        TestCase("http-adapter-remote-fetch.test.ts:24 a public address needs no leave; :80 a name that answers with a private one is refused before anything is dialled") { t in
            t.expectEqual(approve("https://93.184.216.34/hook"), "93.184.216.34")
            t.expectEqual(approve("http://internal.example/hook", answers: ["10.0.0.8"]), "privateNetwork")
            t.expectEqual(approve("http://public.example/hook", answers: ["93.184.216.34", "2606:2800:220:1::1"]), "93.184.216.34,2606:2800:220:1::1")
            t.expectEqual(approve("http://half.example/hook", answers: ["93.184.216.34", "10.0.0.8"]), "privateNetwork", "one private answer is enough")
            t.expectEqual(approve("http://nowhere.example/hook"), "unresolved")
            t.expectEqual(approve("http://odd.example/hook", answers: ["not-an-address"]), "privateNetwork")
        },
        // theirs: server/src/__tests__/http-adapter-remote-fetch.test.ts › HTTP adapter guarded fetch › blocks private endpoint %s unless its exact origin is allowlisted
        // theirs: server/src/__tests__/http-adapter-remote-fetch.test.ts › HTTP adapter guarded fetch › allows an exact private origin without allowing a sibling port
        // theirs: server/src/__tests__/remote-http-endpoint-guard.test.ts › remote HTTP endpoint guard › allows intended private address %s when private networking is allowed
        TestCase("http-adapter-remote-fetch.test.ts:41, :54 a private origin only when that very one is allowed; its sibling port is not") { t in
            for url in ["http://127.0.0.1:3100/hook", "http://10.0.0.8/hook", "http://172.16.0.8/hook", "http://192.168.1.8/hook", "http://localhost/hook", "http://a.localhost/hook"] {
                t.expectEqual(approve(url, answers: ["127.0.0.1"]), "privateNetwork", url)
            }
            let allowed: Set<String> = ["http://127.0.0.1:3100"]
            t.expectEqual(approve("http://127.0.0.1:3100/hook", allowed: allowed), "127.0.0.1")
            t.expectEqual(approve("http://127.0.0.1:3101/hook", allowed: allowed), "privateNetwork")
            t.expectEqual(approve("https://127.0.0.1:3100/hook", allowed: allowed), "privateNetwork", "another scheme is another origin")
            t.expectEqual(approve("http://localhost:3100/hook", allowed: ["http://localhost:3100"], answers: ["127.0.0.1"]), "127.0.0.1")
            for address in ["127.0.0.1", "10.1.2.3", "[fd00::1]"] {
                t.expect(!approve("http://\(address)/mcp", allowed: ["http://\(address)"]).contains("private"), address)
            }
        },
        // theirs: server/src/__tests__/http-adapter-remote-fetch.test.ts › HTTP adapter guarded fetch › rejects metadata link-local addresses even when their origin is allowlisted
        // theirs: server/src/__tests__/remote-http-endpoint-guard.test.ts › remote HTTP endpoint guard › always rejects link-local literal %s when private networking is allowed
        // theirs: server/src/__tests__/remote-http-endpoint-guard.test.ts › remote HTTP endpoint guard › always rejects link-local DNS answer %s when private networking is allowed
        TestCase("http-adapter-remote-fetch.test.ts:70, remote-http-endpoint-guard.test.ts: a link-local address never, whoever allowed it and however it is written") { t in
            for host in ["169.254.169.254", "169.254.0.1", "[::ffff:169.254.169.254]", "[::ffff:a9fe:a9fe]", "[fe80::1]", "[febf::1]"] {
                t.expectEqual(approve("http://\(host)/latest/meta-data/", allowed: ["http://\(host)"]), "privateNetwork", host)
            }
            for address in ["[fd00:ec2::254]", "100.100." + "100.200", "192.0.0.192", "[::ffff:169.254.169.254]"] {
                t.expectEqual(approve("http://\(address)/latest", allowed: ["http://\(address)"]), "privateNetwork", "\(address): a cloud's own, on no link-local network")
            }
            for answer in ["169.254.42.1", "fe80::1234", "fe80::1%eth0"] {
                t.expectEqual(approve("https://operator.example/x", allowed: ["https://operator.example"], answers: [answer]), "privateNetwork", answer)
            }
        },
        // theirs: server/src/__tests__/remote-http-endpoint-guard.test.ts › remote HTTP endpoint guard › rejects reserved IPv6 endpoint %s
        TestCase("every reserved network, at its edges") { t in
            for address in ["0.0.0.0", "0.255.255.255", "10.0.0.0", "10.255.255.255", "100." + "64.0.0", "100." + "127.255.255", "127.0.0.1", "127.255.255.255", "169.254.0.0", "172.16.0.0",
                            "172.31.255.255", "192.0.0.1", "192.0.2.1", "192.88.99.1", "192.168.0.0", "192.168.255.255", "198.18.0.0", "198.19.255.255", "198.51.100.1", "203.0.113.1",
                            "224.0.0.1", "255.255.255.255", "::", "::1", "::7f00:1", "fc00::1", "fdff::1", "fe80::1", "febf::1", "fec0::1", "ff02::1", "100::", "100::1", "2001::1",
                            "2001:20::1", "2001:2f::1", "2001:1ff::1", "2001:db8::1", "2002:7f00:1::", "64:ff9b::7f00:1", "64:ff9b:1::1", "::ffff:10.0.0.1", "::ffff:7f00:1", "x", ""] {
                t.expect(AgentAddress.isPrivate(address), address)
            }
            for address in ["1.0.0.0", "9.255.255.255", "11.0.0.0", "100.63.255.255", "100.128.0.0", "126.255.255.255", "128.0.0.0", "169.253.255.255", "169.255.0.0", "172.15.255.255",
                            "172.32.0.0", "192.0.1.1", "192.0.3.1", "192.88.98.1", "192.167.255.255", "192.169.0.0", "198.17.255.255", "198.20.0.0", "198.51.99.1", "198.51.101.1",
                            "203.0.112.1", "203.0.114.1", "223.255.255.255", "2000::1", "2001:200::1", "2001:db7::1", "2001:db9::1", "2003::1", "2606:2800:220:1::1", "::ffff:8.8.8.8", "fbff::1"] {
                t.expect(!AgentAddress.isPrivate(address), address)
            }
        },
        TestCase("an address two readers would read two ways is not read; the one asked is made again from its parts") { t in
            for bad in ["", "  ", "ftp://a.example/", "//a.example", "a.example", "http://", "http://u@a.example/", "http://u:p@a.example/", "http://a.example\\@b.example/", "http://a b.example/",
                        "http://a.example/\u{7}", "http://exämple.com/", "http://a.example:0/", "http://a.example:70000/", "http://[::1/", "http://[zz]/", "http://%31%32%37.0.0.1/", "http://a.example/{x}"] {
                t.expectEqual(approve(bad, answers: ["93.184.216.34"]), "invalid", bad)
            }
            guard case .success(let e) = AgentAddress.endpoint("HTTPS://Agent.Example:8443/a/b%20c?k=1#frag") else { return t.fail("refused") }
            t.expectEqual([e.url, e.origin, "\(e.port)"], ["https://agent.example:8443/a/b%20c?k=1", "https://agent.example:8443", "8443"])
            guard case .success(let six) = AgentAddress.endpoint("http://[2606:2800:220:1::1]:80") else { return t.fail("refused") }
            t.expectEqual([six.url, six.host], ["http://[2606:2800:220:1::1]/", "2606:2800:220:1::1"])
            // A number that is an address to a resolver: it is resolved, and what it is is seen.
            t.expectEqual(approve("http://0x7f.1/", answers: ["127.0.0.1"]), "privateNetwork")
            t.expect(AgentAddress.same("::ffff:10.0.0.1", "10.0.0.1") && !AgentAddress.same("10.0.0.1", "10.0.0.2") && !AgentAddress.same("x", "x"))
        },
        // theirs: server/src/adapters/http/execute.test.ts › http adapter execute › delivers the complete runtime connection descriptor and shared guidance
        // theirs: server/src/adapters/http/execute.test.ts › http adapter execute › sends the server snapshot instead of a configured payload instruction block
        TestCase("execute.test.ts:16, :73 what is sent: the template's fields, and the run's own over them; nothing of its settings") { t in
            let one = spec(["payloadTemplate": .object(["greeting": .string("hi"), "task": .string("forged"), "context": .object(["text": .string("forged")]), "runId": .string("forged"),
                                                        "agentId": .string("forged")])])
            let sent = try! JSONSerialization.jsonObject(with: HTTPTaskRun.body(one, run: "t1#2", role: "shop/qa")) as? [String: Any] ?? [:]
            t.expectEqual(Set(sent.keys), ["greeting", "task", "agentId", "runId", "context"])
            t.expectEqual([sent["greeting"], sent["task"], sent["agentId"], sent["runId"]].map { $0 as? String ?? "-" }, ["hi", "t1", "shop/qa", "t1#2"])
            let context = sent["context"] as? [String: Any] ?? [:]
            t.expectEqual(context["instructions"] as? String, "Do it.")
            t.expect(context["settings"] is NSNull, "its address and its headers are the sender's")
            let bare = try! JSONSerialization.jsonObject(with: HTTPTaskRun.body(one, run: nil, role: nil)) as? [String: Any] ?? [:]
            t.expect(bare["runId"] is NSNull && bare["agentId"] is NSNull, "a forged one is not there either")
        },
        // theirs: server/src/adapters/http/execute.test.ts › http adapter execute › reports configured request timeout as timed_out
        // theirs: server/src/services/heartbeat-stop-metadata.test.ts › heartbeat stop metadata › keeps the HTTP millisecond policy internally consistent
        TestCase("execute.test.ts:85, heartbeat-stop-metadata.test.ts:83 a timeout in whole milliseconds, said as it was asked; 0 is the run's own time") { t in
            let late = run(spec(["timeoutMs": .number(1)]), nil, fault: .timedOut(milliseconds: 1))
            t.expectEqual([late.outcome.rawValue, late.failure?.code?.rawValue ?? ""], ["cantTell", "timeout"])
            t.expect(late.failure?.detail.contains("timed out after 1ms") == true)
            t.expectEqual([HTTPTaskRun.timeout(spec(["timeoutMs": .number(1)])), HTTPTaskRun.timeout(spec(["timeoutMs": .number(0)])), HTTPTaskRun.timeout(spec([:]))], [1, nil, nil])
            for (value, ok) in [(-1.0, false), (0, true), (1.5, false), (86_400_000, true), (86_400_001, false)] {
                t.expectEqual(spec(["timeoutMs": .number(value)]).problem == nil, ok, "\(value)")
            }
        },
        TestCase("a status outside 2xx is a failure with its class; an answer is the contract, or is only taken where the spec says so") { t in
            for (status, code) in [(302, RunErrorClass.unclassified), (199, .unclassified), (300, .unclassified), (400, .invalidRequest), (401, .accountAction), (403, .accountAction), (404, .unclassified),
                                   (408, .busy), (429, .busy), (500, .unclassified), (502, .busy), (503, .busy), (504, .busy)] {
                let r = run(spec([:]), status, contract)
                t.expectEqual([r.outcome.rawValue, r.failure?.code?.rawValue ?? "", r.failure?.detail ?? ""], ["fail", code.rawValue, "HTTP invoke failed with status \(status)"])
            }
            t.expectEqual(run(spec([:]), 429).failure?.cause, "provider_http_429")
            let passed = run(spec([:]), 200, contract)
            t.expectEqual([passed.outcome.rawValue, passed.text, "\(passed.tokens.total)", passed.adapter.rawValue], ["pass", "Done.", "3", "http"])
            t.expectEqual(run(spec([:]), 299, contract).outcome, .pass)
            t.expectEqual(run(spec([:]), 202).outcome, .cantTell, "taken, and nobody says it was done")
            let taken = run(spec(["answer": .string("accepted")]), 202)
            t.expectEqual([taken.outcome.rawValue, taken.text], ["pass", "HTTP POST https://agent.example/hook: 202"])
            t.expectEqual(run(spec(["answer": .string("accepted")]), 500).outcome, .fail)
            t.expectEqual(run(spec([:]), nil).failure?.code, .noResult)
        },
        TestCase("what did not come back: refused, not reached, cut; a run stopped says who stopped it") { t in
            let refused = run(spec([:]), nil, fault: .refused(.privateNetwork))
            t.expectEqual([refused.outcome.rawValue, refused.failure?.code?.rawValue ?? "", refused.failure?.cause ?? ""], ["fail", "configuration", "http_endpoint_refused"])
            let away = run(spec([:]), nil, fault: .unreachable("no route"))
            t.expectEqual([away.outcome.rawValue, away.failure?.code?.rawValue ?? "", away.failure?.detail ?? ""],
                          ["fail", "connection", "HTTP POST https://agent.example/hook was not reached: no route"])
            t.expectEqual(run(spec([:]), nil, fault: .broken("reset")).outcome, .cantTell, "it was sent: what it did nobody knows")
            let leaked = HTTPTaskRun.result(spec: spec([:]), answer: nil, fault: .broken("it said fake-very-secret"), address: "https://agent.example", startedAt: Date(), endedAt: Date(), known: ["fake-very-secret"])
            t.expect(leaked.failure?.detail.contains("very-secret") == false, leaked.failure?.detail ?? "none")
            t.expectEqual(run(spec([:]), 200, contract, interruption: .asked(signal: 15)).failure?.code, .killed)
        },
        TestCase("its settings: the address, the method, a header that carries a secret only from a file") { t in
            t.expectNil(spec(["method": .string("PUT"), "headers": .object(["X-Team": .string("a")]), "headerFiles": .object(["Authorization": .string("/k")])]).problem)
            t.expectEqual(spec(["url": .string("ftp://x")]).problem, "settings.url: the address is no http or https address")
            t.expectEqual(spec(["method": .string("GET")]).problem, "settings.method is one of POST, PUT, PATCH")
            for name in ["Authorization", "cookie", "X-Api-Key", "X-Auth-Token", "Proxy-Authorization"] {
                t.expectEqual(spec(["headers": .object([name: .string("v")])]).problem, "settings.headers: \(name) carries a secret, and a spec is kept in plain text: use headerFiles")
            }
            for name in ["Content-Length", "transfer-encoding", "Host", "connection", "Expect", "TE", "trailer", "upgrade", "content-type", "Content-Encoding"] {
                t.expectEqual(spec(["headers": .object([name: .string("0")])]).problem, "settings.headers: \(name) is the request's own")
                t.expectEqual(spec(["headerFiles": .object([name: .string("/k")])]).problem, "settings.headerFiles: \(name) is the request's own")
            }
            t.expectEqual(spec(["headers": .object(["a b": .string("v")])]).problem, "settings.headers: «a b» is no header")
            t.expectEqual(spec(["headers": .object(["a": .string("v\r\nx: y")])]).problem, "settings.headers: «a» is no header")
            t.expectEqual(spec(["headerFiles": .object(["Authorization": .string("k")])]).problem, "settings.headerFiles: Authorization needs a file's absolute path")
            t.expect(HTTPTaskRun.isValue(String(repeating: "a", count: 8192)) && !HTTPTaskRun.isValue(String(repeating: "a", count: 8193)))
            t.expectEqual(HTTPTaskRun.method(spec([:])), "POST")
        },
    ])

    static func plain(_ settings: [String: Engine.JSON] = [:]) -> TaskSpec {
        TaskSpec(id: "t1", adapter: .process, folder: "/w", instructions: "x", command: "/bin/x", settings: settings)
    }
    static func ended(_ out: String, _ err: String = "", exit: Int32 = 0, signal: Int32? = nil, interruption: ClaudeTaskRun.Interruption? = nil, known: [String] = []) -> TaskResult {
        PlainTaskRun.result(spec: plain(), stdout: out, stderr: err, exitCode: exit, signal: signal, startedAt: Date(), endedAt: Date(), interruption: interruption, known: known)
    }

    static let program = TestSuite("A program's run (no case of theirs names it)", [
        TestCase("its exit is what it is judged by: 0 is a pass whatever it said, another is a failure with its last words and all it said kept") { t in
            t.expectEqual([ended("Done.\n").outcome.rawValue, ended("Done.\n").text], ["pass", "Done."])
            t.expectEqual(ended("").outcome, .pass, "a program may have nothing to say")
            t.expectEqual(ended("", "a warning").outcome, .pass)
            let bad = ended("half\n", "first\nboom\n\n", exit: 3)
            t.expectEqual([bad.outcome.rawValue, bad.failure?.detail ?? "", bad.text, bad.failure?.cause ?? "", bad.failure?.code?.rawValue ?? ""],
                          ["fail", "the program exited 3: boom", "half", "exit_code_3", "unclassified"])
            t.expectEqual(ended("last line", exit: 1).failure?.detail, "the program exited 1: last line", "its output, when it wrote no error")
            t.expectEqual(ended("", exit: 1).failure?.detail, "the program exited 1")
            t.expectEqual(ended("", exit: 137, signal: 9).failure.map { [$0.code?.rawValue ?? "", $0.detail, $0.cause ?? ""] }, ["killed", "killed by SIGKILL", "signal_SIGKILL"])
            t.expectEqual(ended("", exit: 0, signal: 15).outcome, .fail)
            t.expectEqual(ended("", String(repeating: "x", count: 400), exit: 1).failure?.detail.count, "the program exited 1: ".count + 300)
        },
        TestCase("stopped, or never started: nothing it did is taken for done; its words stay") { t in
            t.expectEqual(ended("half", interruption: .couldNotStart("no", cause: "ENOENT")).failure.map { [$0.code?.rawValue ?? "", $0.cause ?? ""] }, ["could_not_start", "ENOENT"])
            let late = ended("half", interruption: .timedOut(seconds: 9))
            t.expectEqual([late.outcome.rawValue, late.text, late.failure?.detail ?? ""], ["cantTell", "half", "no answer within 9 s: stopped, its work unknown"])
            t.expectEqual(ended("", interruption: .inactive(seconds: 9)).failure?.detail, "no output and no work for 9 s: stopped, its work unknown")
            t.expectEqual(ended("", interruption: .asked(signal: 2)).failure?.cause, "signal_SIGINT")
        },
        TestCase("its words are clean before they are kept, and raise items as any agent's") { t in
            let r = ended("QUESTION FOR YOU: go on?\nPROPOSAL: yes\nDEADLINE: 2026-12-01 10:00\nkey fake-very-secret", known: ["fake-very-secret"])
            t.expectEqual(r.items.count, 1)
            t.expect(!r.text.contains("very-secret"))
            t.expect(!(ended("", "fake-very-secret", exit: 1, known: ["fake-very-secret"]).failure?.detail ?? "very-secret").contains("very-secret"))
        },
        TestCase("execute.ts: its variables: lampd's own are never a setting's, a name that says secret is refused, a name that is none too") { t in
            t.expectEqual(PlainTaskRun.environment(plain(["env": .object(["A": .string("1"), "LAMPBOARD_RUN_TOKEN": .string("forged"), "LAMPD_X": .string("y"), "LAMPBOARDER": .string("z")])])),
                          ["A": "1", "LAMPBOARDER": "z"])
            t.expectEqual(plain(["env": .object(["API_KEY": .string("v")])]).problem, "settings.env: API_KEY names a secret, and a spec is kept in plain text: set it where the program runs")
            for bad in ["1A", "A-B", "", "A B"] { t.expectEqual(plain(["env": .object([bad: .string("v")])]).problem, "settings.env: «\(bad)» is no variable's name") }
            t.expectNil(plain(["env": .object(["_A1": .string("v")]), "args": .array([.string("-v")]), "graceSeconds": .number(600)]).problem)
            for bad in [-1.0, 601] { t.expectEqual(plain(["graceSeconds": .number(bad)]).problem, "settings.graceSeconds is from 0 to 600") }
        },
    ])
}
