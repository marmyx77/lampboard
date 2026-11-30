import Foundation
import LampBoardCore
@testable import LampDKit
import TestKit

/// A dead session and the run that goes on without it (D217), and what a failed
/// run leaves the person (D215), through the executor and a real process.
enum RunHealSuite {

    static let poison = "API Error: 400 diagnostics.previous_message_id: must be the `id` from a prior /v1/messages response (starts with `msg_`)"
    static let unknown = FakeClaude.result("", error: true, subtype: "error_during_execution", more: #","errors":["No conversation found with session ID: 11111111-1111-4111-8111-111111111111"]"#)

    /// Says `dead` when resumed, and works on a fresh session.
    static func resumes(_ dead: String, then body: String? = nil) -> String {
        let fresh = body ?? FakeClaude.say(FakeClaude.opening(FakeClaude.fresh)) + "\n" + FakeClaude.say(FakeClaude.result("Done afresh.", session: FakeClaude.fresh))
        return "case \"$*\" in *--resume*) \(dead); exit 1;; esac\n" + fresh
    }

    static func home() -> LampDPaths { ExecutorSuite.home() }

    static func executor(_ p: LampDPaths) -> TaskExecutor {
        var ex = TaskExecutor(paths: p, launcher: ExecutorSuite.FakeLauncher(paths: p), selfPath: "/opt/lampd", windows: { _ in .none })
        ex.limits = RunLimits(grace: 1, terminalGrace: 0.3)
        let bwrap = fakeBwrap(p)
        ex.mask = RunMask(bwrap: { bwrap })
        return ex
    }

    /// The container has no bubblewrap: one that says what it was asked to hide, and runs the rest.
    static func fakeBwrap(_ p: LampDPaths) -> String {
        try? FileManager.default.createDirectory(atPath: p.home + "/fake-bwrap", withIntermediateDirectories: true)
        return TaskRunnerSuite.script(in: p.home + "/fake-bwrap", "bwrap", "printf '%s\\n' \"$@\" > '\(p.home)/bwrap-args'\nwhile [ \"$1\" != -- ]; do shift; done; shift\nexec \"$@\"")
    }

    /// One task run by the executor with the script for `claude`.
    @discardableResult
    static func exec(_ p: LampDPaths, _ ex: TaskExecutor, id: String, _ body: String, session: String? = nil, configDir: String? = nil) -> TaskResult? {
        let spec = TaskSpec(id: id, adapter: .claude, folder: ExecutorSuite.folder(p), instructions: "Tidy the notes.", session: session, configDir: configDir)
        if let configDir { try? FileManager.default.createDirectory(atPath: configDir, withIntermediateDirectories: true) }
        _ = ex.start(spec, origin: .person, now: Date())
        return ex.exec(id: id, run: 1, process: LiveTaskProcess(), claude: FakeClaude.write(in: p.home, body), home: p.home)
    }

    static func open(_ p: LampDPaths, _ key: String) -> [RegistroState.Entry] {
        RegistroStore(paths: p).state().all.filter { $0.isOpen && $0.item.identityKey?.hasPrefix(key) == true }
    }

    static let suite = TestSuite("lampd: a run that failed", [

        TestCase("E-E24: a session that does not exist is replaced by a fresh one, once, with the whole task") { t in
            let p = home()
            let ex = executor(p)
            for (i, dead) in [FakeClaude.say(unknown), "echo 'No conversation found with session ID: x' >&2",
                              FakeClaude.say(FakeClaude.result(poison, error: true)),
                              FakeClaude.say(FakeClaude.result("API Error: 400 Could not process image", error: true))].enumerated() {
                try? FileManager.default.removeItem(atPath: p.home + "/calls")
                let r = exec(p, ex, id: "h\(i)", resumes(dead), session: FakeClaude.session)
                t.expectEqual(r?.outcome, .pass, "\(i): \(r?.failure?.detail ?? "")")
                t.expectEqual(r?.session, FakeClaude.fresh)
                t.expectEqual(r?.run?.replacedSession, FakeClaude.session)
                let calls = FakeClaude.calls(p.home)
                t.expectEqual(calls.count, 2, "one run, two starts")
                t.expect(calls.first?.contains("--resume \(FakeClaude.session)") == true && calls.last?.contains("--resume") == false, calls.joined(separator: "|"))
                t.expect(FakeClaude.stdin(p.home).contains("Tidy the notes.") && FakeClaude.stdin(p.home).contains("could not be gone on from"), FakeClaude.stdin(p.home))
                t.expect(ex.listLines().contains { $0.contains("session replaced (\(FakeClaude.session))") }, "the row says so")
                t.expectEqual(ex.ledger.snapshot().lastRun("h\(i)")?.session, FakeClaude.fresh, "the next one goes on from the fresh one")
            }
        },

        TestCase("E-E12, E-E24: a fresh one that takes a dead one's place is told once what is left of it, asked before its transcript is put by") { t in
            let p = home()
            var ex = executor(p)
            let config = p.home + "/account", asked = RunGrantedSuite.Collected()
            let project = config + "/projects/" + String(ExecutorSuite.folder(p).map { $0.isASCII && ($0.isLetter || $0.isNumber) || $0 == "-" ? $0 : "-" })
            try? FileManager.default.createDirectory(atPath: project, withIntermediateDirectories: true)
            let file = project + "/\(FakeClaude.session).jsonl"
            _ = FileManager.default.createFile(atPath: file, contents: Data("{}".utf8))
            ex.history = { session in
                asked.add(session + (FileManager.default.fileExists(atPath: file) ? " there" : " gone"))
                return "We agreed on blue."
            }
            let r = exec(p, ex, id: "h1", resumes(FakeClaude.say(FakeClaude.result(poison, error: true))), session: FakeClaude.session, configDir: config)
            t.expectEqual(r?.outcome, .pass)
            t.expectEqual(asked.all, [FakeClaude.session + " there"])
            let said = FakeClaude.stdin(p.home)
            t.expect(said.contains("could not be gone on from") && said.contains("What is left of the conversation before:\n\nWe agreed on blue.\n\nTidy the notes."), said)
            exec(p, ex, id: "h2", FakeClaude.say(FakeClaude.result("Done.")), session: FakeClaude.session)
            t.expectEqual(FakeClaude.stdin(p.home), "Tidy the notes.", "one that goes on remembers")
        },

        TestCase("E-E24, E-E26: a fresh one that fails the same way is not tried again, and no dead id is kept (claude-local-execute.test.ts:1942)") { t in
            // theirs: server/src/__tests__/claude-local-execute.test.ts › claude execute › forces clearSession when the recovery retry also reports a poisoned previous_message_id
            let p = home()
            let ex = executor(p)
            let always = FakeClaude.say(FakeClaude.result(poison, error: true, session: "fffff111-0000-4000-8000-000000000003")) + "\nexit 1"
            let r = exec(p, ex, id: "p1", always, session: "aaaaaaaa-0000-4000-8000-000000000004")
            t.expectEqual(FakeClaude.calls(p.home).count, 2)
            t.expect(FakeClaude.calls(p.home).first?.contains("--resume") == true && FakeClaude.calls(p.home).last?.contains("--resume") == false, "the second is fresh")
            t.expectNil(r?.session)
            t.expectEqual(r?.failure?.code, .poisonedSession)
            t.expectNil(TaskExecutor.continuity(ex.ledger.snapshot().runs["p1"] ?? [])?.resume)
            // The task started again by hand starts afresh: no --resume of any id.
            t.expectEqual(ex.resume(id: "p1", now: Date()), .launched(run: 2, unit: "lampboard-task-p1"))
            guard let task = ex.ledger.snapshot().tasks["p1"] else { return t.fail("no task") }
            t.expectNil(ex.nextSession(of: task, prompt: nil).session)
            t.expectNil(ex.claim(id: "p1", run: 2, now: Date())?.1.spec.session, "what it starts on")
        },

        TestCase("E-E24: a run that had done something is not started again; nor one with no session to blame, nor one its runner stopped") { t in
            let p = home()
            let ex = executor(p)
            let worked = FakeClaude.say(FakeClaude.assistant("I moved the files.")) + "; " + FakeClaude.say(FakeClaude.result("API Error: 400 Could not process image", error: true))
            t.expectEqual(exec(p, ex, id: "w1", resumes(worked), session: FakeClaude.session)?.failure?.code, .imageProcessing)
            t.expectEqual(FakeClaude.calls(p.home).count, 1)
            t.expectEqual(exec(p, ex, id: "w2", FakeClaude.say(unknown) + "\nexit 1")?.failure?.code, .unknownSession)
            t.expectEqual(FakeClaude.calls(p.home).count, 2)
        },

        TestCase("E-E24: the second start has the time that was left, not the whole again") { t in
            let p = home()
            let ex = executor(p)
            let slow = "case \"$*\" in *--resume*) sleep 1.2; " + FakeClaude.say(unknown) + "; exit 1;; esac\nsleep 60"
            let spec = TaskSpec(id: "d1", adapter: .claude, folder: ExecutorSuite.folder(p), instructions: "x", session: FakeClaude.session)
            let begin = Date()
            let r = TaskRunner.run(spec, process: LiveTaskProcess(), claude: FakeClaude.write(in: p.home, slow), home: p.home, deadline: 2.5, limits: ex.limits)
            let took = Date().timeIntervalSince(begin)
            t.expectEqual(r.failure?.code, .timeout)
            t.expectEqual(FakeClaude.calls(p.home).count, 2)
            t.expect(took >= 2.4 && took < 3.5, "2.5 s in all: \(took)")
            t.expectEqual(r.run?.replacedSession, FakeClaude.session)
        },

        TestCase("E-E26: after max turns the next start of the task is fresh") { t in
            let p = home()
            let ex = executor(p)
            let turns = FakeClaude.say(FakeClaude.opening()) + "\n" + FakeClaude.say(FakeClaude.assistant("Half."))
                + "\n" + FakeClaude.say(FakeClaude.result("", error: true, subtype: "error_max_turns")) + "\nexit 1"
            t.expectEqual(exec(p, ex, id: "m1", turns)?.failure?.code, .maxTurns)
            t.expectEqual(FakeClaude.calls(p.home).count, 1, "a turn limit heals nothing by itself")
            let next = TaskExecutor.continuity(ex.ledger.snapshot().runs["m1"] ?? [])
            t.expectEqual(next, SessionContinuity.Next(dropped: FakeClaude.session))
            _ = ex.resume(id: "m1", now: Date())
            t.expectNil(ex.ledger.snapshot().tasks["m1"]?.spec.session)
            // A lost connection goes on from where it was.
            let lost = FakeClaude.say(FakeClaude.opening()) + "\n" + FakeClaude.say(FakeClaude.result("API Error: Connection lost mid-response. The response above may be incomplete.", error: true)) + "\nexit 1"
            t.expectEqual(exec(p, ex, id: "m2", lost)?.failure?.code, .connection)
            t.expectEqual(TaskExecutor.continuity(ex.ledger.snapshot().runs["m2"] ?? [])?.resume, FakeClaude.session)
        },

        TestCase("E-S4: an id that is no Claude session never reaches --resume (adapter-session-codecs.test.ts; execute.ts:808)") { t in
            let p = home()
            let ex = executor(p)
            for (i, bad) in ["ses_123", "Tidy the notes", "--dangerously-skip-permissions", "11111111-1111-4111-8111-11111111111", "x\n11111111-1111-4111-8111-111111111111"].enumerated() {
                let r = exec(p, ex, id: "s\(i)", resumes(FakeClaude.say(unknown)), session: bad)
                t.expectEqual(r?.outcome, .pass, bad)
                t.expect(!FakeClaude.calls(p.home).contains { $0.contains("resume") }, bad)
                t.expect(r?.run?.notes?.contains { $0.contains("is no Claude session id") } == true, "the row says it was not resumed")
            }
            // Each was started once: healed is not the same as never resumed.
            t.expectEqual(FakeClaude.calls(p.home).count, 5)
            t.expectEqual(SessionId.resumable(" \(FakeClaude.session) ", adapter: .claude), FakeClaude.session)
            t.expectEqual(SessionId.resumable(FakeClaude.session.uppercased(), adapter: .claude), FakeClaude.session.uppercased())
            t.expectEqual(SessionId.resumable("ses_123", adapter: .command), "ses_123", "another adapter's id is its own")
            t.expectNil(SessionId.resumable("ses 123", adapter: .command))
            t.expectNil(SessionId.resumable("-x", adapter: .command))
            let long = String(repeating: "a", count: 300)
            t.expectEqual(SessionId.display(long)?.count, 128)
            t.expectEqual(SessionId.resumable(long, adapter: .command), long, "what is shown cut is not what is resumed")
        },

        TestCase("E-F8, E-E29: usage credits eleven times and a disabled organization twice are one item, with a link, and nothing starts again") { t in
            let p = home()
            let ex = executor(p)
            let credits = #"{"type":"assistant","error":"rate_limit","api_error":"model_requires_usage_credits","api_error_status":429,"api_error_code":"credits_required","message":{"id":"e","content":[{"type":"text","text":"Fable 5.2 requires usage credits. /model to switch models."}]}}"#
            let org = #"{"type":"assistant","error":"oauth_org_not_allowed","api_error_status":403,"message":{"id":"e","content":[{"type":"text","text":"Your organization has disabled Claude subscription access for Claude Code"}]}}"#
            for i in 0..<13 {
                let record = i < 11 ? credits : org
                let r = exec(p, ex, id: "c\(i)", FakeClaude.say(record) + "\n" + FakeClaude.say(FakeClaude.result("no", error: true)) + "\nexit 1")
                t.expectEqual(r?.failure?.code, i < 11 ? .quotaAction : .accountAction)
                t.expectEqual(ExecutorSuite.task(p, "c\(i)")?.status, .suspended)
            }
            t.expectEqual(FakeClaude.calls(p.home).count, 13, "zero retries")
            let items = open(p, "executor:account:")
            t.expectEqual(items.count, 1)
            t.expectEqual(items.first?.count, 13)
            t.expectEqual(items.first?.item.kind, .onlyYou)
            t.expectEqual(items.first?.item.gesture, true)
            t.expect(items.first?.item.title.contains("needs you") == true, "what it says now is the latest: \(items.first?.item.title ?? "")")
            t.expectEqual(open(p, "executor:quota:").count, 0, "nothing waits for a reset there is not")
        },

        TestCase("E-F8: a model's own limit holds the task, with an item that says another model goes; another adapter's quota with no reset is the person's too") { t in
            let p = home()
            let ex = executor(p)
            let r = exec(p, ex, id: "m1", FakeClaude.say(FakeClaude.result("You've reached your Fable limit. Switch to another model.", error: true)) + "\nexit 1")
            t.expectEqual(r?.failure?.code, .modelQuota)
            t.expectEqual(ExecutorSuite.task(p, "m1")?.status, .suspended)
            let item = open(p, "executor:account:").first?.item
            t.expectEqual(item?.title, "default reached a model's limit: another model, or credits")
            t.expectEqual(item?.kind, .onlyYou)
            t.expectEqual(item?.link?.url, "https://claude.ai/settings/usage")
            t.expectEqual(open(p, "executor:failed:").count, 0, "one item is enough")
            for (id, resets, key) in [("a1", "null", "executor:account:"), ("a2", "\"2027-01-16T02:00:00Z\"", "executor:quota:")] {
                _ = ex.start(ExecutorSuite.spec(p, id: id), origin: .person, now: ExecutorSuite.t0)
                let spent = #"{"category":"quotaExhausted","detail":"spent","resetsAt":\#(resets)}"#
                ex.exec(id: id, run: 1, process: TaskRunnerSuite.FakeProcess(lines: [ExecutorSuite.answer(id, outcome: "fail", failure: spent)]), claude: nil, home: p.home,
                        now: { ExecutorSuite.t0 + 30 })
                t.expectEqual(ExecutorSuite.task(p, id)?.status, .suspended, id)
                t.expectEqual(open(p, key + "command:").count, 1, "\(id): \(key)")
            }
            t.expectNil(open(p, "executor:account:command:").first?.item.link, "another provider's page is not Claude's")
        },

        TestCase("E-E29, E-F1: a signed-out account leaves one item, with the address to open or the command to run") { t in
            let p = home()
            let ex = executor(p)
            exec(p, ex, id: "l1", "echo 'Not logged in · Please run /login' >&2\necho 'Open https://claude.ai/oauth/authorize?code=true.' >&2\nexit 1")
            let item = open(p, "executor:signin:").first?.item
            t.expectEqual(item?.link?.url, "https://claude.ai/oauth/authorize?code=true")
            t.expectEqual(item?.step, "claude /login")
            t.expectEqual(ExecutorSuite.task(p, "l1")?.status, .suspended)
            exec(p, ex, id: "l2", FakeClaude.say(FakeClaude.result("Not logged in · Please run /login", error: true)) + "\nexit 1", configDir: p.home + "/it's")
            let other = open(p, "executor:signin:").last?.item
            t.expectEqual(open(p, "executor:signin:").count, 2, "one per account")
            t.expectEqual(other?.step, "CLAUDE_CONFIG_DIR='\(p.home)/it'\\''s' claude /login")
            t.expectNil(other?.link)
        },

        TestCase("E-F2: a spent window waits for its reset, with the provider's own date") { t in
            let p = home()
            let ex = executor(p)
            let resets = Int(Date().timeIntervalSince1970) + 7200
            let event = #"{"type":"rate_limit_event","rate_limit_info":{"status":"rejected","resetsAt":\#(resets),"rateLimitType":"five_hour"}}"#
            let error = #"{"type":"assistant","error":"rate_limit","api_error_status":429,"message":{"id":"e","content":[{"type":"text","text":"5-hour"}]}}"#
            let r = exec(p, ex, id: "q1", FakeClaude.say(event) + "\n" + FakeClaude.say(error) + "\n" + FakeClaude.say(FakeClaude.result("no", error: true)) + "\nexit 1")
            t.expectEqual(r?.failure?.code, .quota)
            t.expectEqual(r?.failure?.resetsAt, Date(timeIntervalSince1970: TimeInterval(resets)))
            t.expectEqual(open(p, "executor:quota:").count, 1)
            t.expectEqual(open(p, "executor:account:").count, 0)
            t.expectEqual(ex.ledger.snapshot().lastRun("q1")?.failure?.family, .providerQuota, "the family is on the row")
        },

        TestCase("D215: a failure nobody can name surfaces as one problem of its account, and a run that passes says it is back") { t in
            let p = home()
            let ex = executor(p)
            let odd = FakeClaude.say(FakeClaude.opening()) + "\n" + FakeClaude.say(FakeClaude.result("The moon is in the wrong house.", error: true)) + "\nexit 1"
            for id in ["u1", "u2"] { t.expectEqual(exec(p, ex, id: id, odd)?.failure?.code, .unclassified) }
            let items = open(p, "executor:unclassified:")
            t.expectEqual(items.count, 1)
            t.expectEqual(items.first?.count, 2)
            t.expectEqual(items.first?.item.kind, .problem)
            t.expect(items.first?.item.detail?.contains("The moon is in the wrong house.") == true, items.first?.item.detail ?? "")
            t.expectEqual(items.first?.probe.phase(now: Date().addingTimeInterval(20 * 60), every: nil, closed: false), .broken, "it shows when its quarter of an hour is over")
            exec(p, ex, id: "u3", FakeClaude.say(FakeClaude.result("Done.")))
            t.expectEqual(open(p, "executor:unclassified:").count, 0, "a pass on the account takes it back")
            // A failure with a name is no business of the account's.
            exec(p, ex, id: "u4", FakeClaude.say(FakeClaude.result("API Error: 529 overloaded_error", error: true)) + "\nexit 1")
            t.expectEqual(open(p, "executor:unclassified:").count, 0)
        },

        TestCase("D215: no failed task is silent: one problem of the task with its class, counted, taken back when it passes; a held one leaves only its own item") { t in
            let p = home()
            let ex = executor(p)
            let busy = FakeClaude.say(FakeClaude.result("API Error: 529 overloaded_error", error: true)) + "\nexit 1"
            t.expectEqual(exec(p, ex, id: "f1", busy)?.failure?.code, .busy)
            var items = open(p, "executor:failed:")
            t.expectEqual(items.map(\.item.identityKey), ["executor:failed:f1"])
            t.expectEqual(items.first?.item.title, "Task f1 failed: the provider is busy or limiting")
            t.expect(items.first?.item.detail?.contains("cause transient_upstream") == true && items.first?.item.detail?.contains("lampd task resume --id f1") == true,
                     items.first?.item.detail ?? "")
            t.expectEqual(items.first?.item.kind, .problem)
            exec(p, ex, id: "f2", "exit 3")
            t.expectEqual(open(p, "executor:failed:").count, 1, "a failure nobody can name is the account's")
            exec(p, ex, id: "f3", "echo hello")
            t.expectEqual(open(p, "executor:failed:").last?.item.title, "Task f3 failed: no result record in the output", "a can't tell is not silent either")
            exec(p, ex, id: "f4", "echo 'Not logged in · Please run /login' >&2; exit 1")
            t.expect(!open(p, "executor:failed:").contains { $0.item.identityKey == "executor:failed:f4" }, "the sign-in's item is enough")
            // Started again by the person, it passes.
            _ = ex.resume(id: "f1", now: Date())
            ex.exec(id: "f1", run: 2, process: LiveTaskProcess(), claude: FakeClaude.write(in: p.home, FakeClaude.say(FakeClaude.result("Done."))), home: p.home)
            items = open(p, "executor:failed:")
            t.expectEqual(items.map(\.item.identityKey), ["executor:failed:f3"], "taken back; the other's stays")
            t.expectEqual(FakeClaude.calls(p.home).count, 5, "nothing started by itself")
        },

        TestCase("E-E20: a run that says what it read in a .env, and the value it was given: nowhere in the result, the row, the items, the list, the handoff") { t in
            let p = home()
            let ex = executor(p)
            setenv("SHOP_API_TOKEN", "opaque-inherited-value", 1)
            defer { unsetenv("SHOP_API_TOKEN") }
            let secrets = ["opaque-inherited-value", "hunter2pass", "sk_" + "live_abcdefghijklmnop1234", "ghp_" + "1234567890abcdefghijklmnopqrstuvwxyz"]
            _ = FileManager.default.createFile(atPath: p.home + "/work/shop/.env", contents: Data("DB_PASSWORD=\(secrets[1])\nSTRIPE_SECRET_KEY=\(secrets[2])\nPORT=3000\n".utf8))
            // It asks, with everything it read in its words, and says it in its errors too.
            let body = """
                env=$(tr '\\n' ' ' < .env)
                printf '%s\\n' "{\\"type\\":\\"result\\",\\"subtype\\":\\"success\\",\\"is_error\\":false,\\"session_id\\":\\"\(FakeClaude.session)\\",\\"result\\":\\"I read $env and $SHOP_API_TOKEN and \(secrets[3]).\\\\nQUESTION FOR YOU: Is $SHOP_API_TOKEN the key with $env?\\\\nPROPOSAL: Yes\\\\nDEADLINE: 2027-01-01 10:00\\"}"
                """
            let r = exec(p, ex, id: "e1", body)
            t.expect(r?.text.contains("I read") == true && r?.text.contains("PORT=3000") == true, r?.text ?? r?.failure?.detail ?? "")
            t.expectEqual(r?.items.count, 1)
            let failing = exec(p, ex, id: "e2", FakeClaude.say(FakeClaude.result("Broke on \(secrets[2]) at once", error: true)) + "\necho \"token $SHOP_API_TOKEN\" >&2\nexit 1")
            t.expect(failing?.failure?.detail.contains(SecretRedaction.redacted) == true, failing?.failure?.detail ?? "")
            exec(p, ex, id: "e3", "echo \"no such user for $SHOP_API_TOKEN\" >&2\nexit 1")
            let everything = (FileManager.default.enumerator(atPath: p.stateDirectory)?.compactMap { $0 as? String } ?? [])
                .map { (path: $0, text: String(decoding: FileManager.default.contents(atPath: p.stateDirectory + "/" + $0) ?? Data(), as: UTF8.self)) }
            t.expect(everything.contains { $0.path.hasSuffix("engine.db") || $0.path.hasSuffix("engine.db-wal") } && everything.contains { $0.path.contains("registro") }, "the files were read")
            for secret in secrets {
                for file in everything { t.expect(!file.text.contains(secret), "\(file.path) holds \(secret)") }
                t.expect(!ex.listLines().joined().contains(secret), secret)
                // Nobody tells the handoff what the run was given: a name says it, or its shape.
                let said = secret == secrets[0] || secret == secrets[1] ? "SHOP_API_TOKEN=\(secret)" : secret
                let note = SessionHandoff.render(project: "shop", session: "s", entries: [.init(kind: "assistant", id: "a", body: "I ran it with \(said) and it stood.")])
                t.expect(!note.contains(secret) && note.contains("and it stood."), "the handoff holds \(secret)")
            }
        },

        TestCase("E-F5, E-E24: a tool's «Session not found» loses no conversation and starts nothing again") { t in
            let p = home()
            let r = exec(p, executor(p), id: "x1", FakeClaude.say(FakeClaude.opening()) + "\n"
                         + FakeClaude.say(FakeClaude.result("", error: true, subtype: "error_during_execution", more: #","errors":["[ede_diagnostic] x","Error: MCP server notes: Session s-9 not found"]"#)) + "\nexit 1",
                         session: FakeClaude.session)
            t.expectEqual(r?.failure?.code, .unclassified)
            t.expectEqual(FakeClaude.calls(p.home).count, 1, "one start")
            t.expectNil(r?.run?.replacedSession)
            t.expectEqual(r?.session, FakeClaude.session, "the conversation stays")
        },

        TestCase("E-E26, E-E23, E-E21: the newest run says where to go on; its row says who is owed; what cannot be kept while it goes is said, and stops nothing") { t in
            let p = home()
            let ex = executor(p)
            let runs = [FakeClaude.session, FakeClaude.fresh].enumerated().map {
                TaskRunRecord(task: "n", run: $0.offset + 1, unit: "u", phase: .finished, at: Date(), account: "x", outcome: .pass, session: $0.element)
            }
            t.expectEqual(TaskExecutor.continuity(runs)?.resume, FakeClaude.fresh)
            let keyed = #"{"type":"system","subtype":"init","session_id":"\#(FakeClaude.session)","model":"m","apiKeySource":"ANTHROPIC_API_KEY"}"#
            exec(p, ex, id: "b1", FakeClaude.say(keyed) + "\n" + FakeClaude.say(FakeClaude.result("Done.")))
            t.expectEqual(ex.ledger.snapshot().lastRun("b1")?.evidence?.billing?.kind, .api)
            exec(p, ex, id: "b2", FakeClaude.say(keyed.replacingOccurrences(of: "ANTHROPIC_API_KEY", with: "none")) + "\n" + FakeClaude.say(FakeClaude.result("Done.")))
            t.expectEqual(ex.ledger.snapshot().lastRun("b2")?.evidence?.billing?.kind, .subscription)
            let q = home()
            let other = executor(q)
            try? FileManager.default.createDirectory(atPath: q.stateDirectory, withIntermediateDirectories: true)
            try? FileManager.default.removeItem(atPath: q.stateDirectory + "/task-usage")
            _ = FileManager.default.createFile(atPath: q.stateDirectory + "/task-usage", contents: Data())
            let r = exec(q, other, id: "k1", FakeClaude.say(FakeClaude.opening()) + "\n" + FakeClaude.say(FakeClaude.assistant("Working.")) + "\n" + FakeClaude.say(FakeClaude.result("Done.")))
            t.expectEqual(r?.outcome, .pass, "it ran")
            t.expect(r?.run?.notes?.contains { $0.contains("could not be kept while it went") } == true, "\(r?.run?.notes ?? [])")
        },

        TestCase("Costs: a run its cap stopped says so on its row (`stopBy`); one that ended by itself, or that a person stopped first, does not; two models are two receipts") { t in
            let p = home()
            let ex = executor(p)
            func budgeted(_ id: String, _ body: String, budget: Int?, process: TaskProcess = LiveTaskProcess()) -> TaskResult? {
                let spec = TaskSpec(id: id, adapter: .claude, folder: ExecutorSuite.folder(p), instructions: "x", tokenBudget: budget)
                _ = ex.start(spec, origin: .person, now: Date())
                return ex.exec(id: id, run: 1, process: process, claude: FakeClaude.write(in: p.home, body), home: p.home)
            }
            func row(_ id: String) -> Engine.Run? { try? Store.open(p).read { try $0.get(Engine.Run.self, "\(id)#1") } }
            let spends = FakeClaude.say(FakeClaude.assistant("a")) + "\n" + FakeClaude.say(FakeClaude.assistant("b", id: "m2")) + "\n"
            let r = budgeted("s1", spends + "sleep 60", budget: 1500)
            t.expectEqual(r?.failure?.code, .overBudget)
            t.expectEqual([row("s1")?.stopBy, row("s1")?.stopSource, row("s1")?.stopReason], ["budget", "exec", "token budget of 1500 exceeded: 2260 spent"])
            t.expect(row("s1")?.stopRequestedAt != nil && row("s1")?.stopRequestedAt == row("s1")?.endedAt, "in the write of its end")
            // A cap over it, with no budget of its own: whoever watches its lines stops it.
            struct Capped: TaskProcess {
                func run(_ invocation: TaskInvocation, deadline: TimeInterval, line: @escaping (String) -> Bool) throws -> TaskProcessOutput {
                    try LiveTaskProcess().run(invocation, deadline: deadline) { line($0) || $0.contains("m2") }
                }
            }
            t.expectEqual(budgeted("s2", spends + "sleep 60", budget: nil, process: Capped())?.failure?.detail, "its cap stopped it: 2260 spent")
            t.expectEqual(row("s2")?.stopBy, "budget")
            let result = #"{"type":"result","subtype":"success","is_error":false,"result":"Done.","total_cost_usd":0.3,"modelUsage":{"a":{"inputTokens":10,"outputTokens":2,"costUSD":0.1},"b":{"inputTokens":5000,"outputTokens":3,"costUSD":0.2}}}"#
            t.expectEqual(budgeted("s3", FakeClaude.say(FakeClaude.opening()) + "\n" + FakeClaude.say(result), budget: 1500)?.failure?.code, .overBudget, "past it by itself")
            t.expect(row("s3")?.stopBy == nil && row("s3")?.stopRequestedAt == nil, "stopped by nobody")
            t.expectEqual(budgeted("s4", "kill -TERM $$", budget: 1500)?.failure?.code, .killed)
            t.expectNil(row("s4")?.stopBy)
            let receipts = ex.ledger.snapshot().lastRun("s3")?.evidence?.receipts
            t.expectEqual(receipts, [RunReceipt(model: "a", tokens: TaskTokens(input: 10, output: 2), costUsd: 0.1), RunReceipt(model: "b", tokens: TaskTokens(input: 5000, output: 3), costUsd: 0.2)])
            // A person asked first: theirs stays, and no raise starts it again.
            let spec = TaskSpec(id: "s5", adapter: .claude, folder: ExecutorSuite.folder(p), instructions: "x", tokenBudget: 1500)
            _ = ex.start(spec, origin: .person, now: Date())
            try? Store.open(p).write { tx in
                guard var run = try tx.get(Engine.Run.self, "s5#1") else { return }
                run.stopRequestedAt = Date(); run.stopBy = "person"; run.stopSource = "phone"
                try tx.save(run)
            }
            ex.exec(id: "s5", run: 1, process: LiveTaskProcess(), claude: FakeClaude.write(in: p.home, spends + "sleep 60"), home: p.home)
            t.expectEqual([row("s5")?.stopBy, row("s5")?.stopSource], ["person", "phone"])
            // A command's too.
            let command = TaskSpec(id: "s6", adapter: .command, folder: ExecutorSuite.folder(p), instructions: "x",
                                   command: TaskRunnerSuite.script(in: p.home, "cmd", "echo m2\nsleep 60"))
            _ = ex.start(command, origin: .person, now: Date())
            t.expectEqual(ex.exec(id: "s6", run: 1, process: Capped(), claude: nil, home: p.home)?.failure?.code, .overBudget)
            t.expectEqual(row("s6")?.stopBy, "budget")
        },
    ])
}
