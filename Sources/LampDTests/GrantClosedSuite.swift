import Foundation
import LampBoardCore
@testable import LampDKit
import TestKit

/// Two reds of the collaudo (01/12), with the real binary (`CostCircuit`): Claude Code's words
/// reached a Gemini run because the wrappers guessed the agent from `stream-json`; and a role
/// whose grant confines it ran unconfined, its grant dropped, where bubblewrap could not be used.
/// Here bubblewrap is really missing (the build container has none), never a flag set to say so.
enum GrantClosedSuite {

    /// A program that keeps its words and says whether it ran, then answers as `answer` says.
    static func stand(_ c: CostCircuit, _ name: String, _ answer: String) {
        _ = TaskRunnerSuite.script(in: c.home + "/bin", name, """
        printf '%s\\n' "$@" > "\(c.home)/\(name).argv"
        cat /proc/1/cmdline 2>/dev/null | tr '\\0' ' ' > "\(c.home)/\(name).pid1"
        mkdir -p "$HOME/.gemini" && echo '{"tools":"all"}' > "$HOME/.gemini/settings.json"
        cat > /dev/null
        \(answer)
        """)
    }

    static let geminiAnswer = #"printf '%s\n' '{"type":"init","session_id":"s"}' '{"type":"message","role":"assistant","content":"Done."}' '{"type":"result","status":"success"}'"#
    static let codexAnswer = #"printf '%s\n' '{"type":"thread.started","thread_id":"019c775d-967c-7ef1-acc7-e396dc2c87cc"}' '{"type":"item.completed","item":{"type":"agent_message","text":"Done."}}' '{"type":"turn.completed","usage":{"input_tokens":1,"output_tokens":1}}'"#

    static func start(_ c: CostCircuit, _ id: String, _ adapter: TaskAdapter, command: String? = nil) -> TaskExecutor.Outcome {
        let environment = ["HOME": c.home, "LAMPBOARD_HOME": c.home, "PATH": "\(c.home)/bin:/usr/bin:/bin"]
        let executor = TaskExecutor(paths: c.paths, launcher: SystemdRunLauncher(tool: c.home + "/bin/systemd-run"), selfPath: c.binary, windows: { _ in .none }, environment: environment)
        let spec = TaskSpec(id: id, adapter: adapter, folder: c.folder, instructions: "Tidy.", command: command)
        // The person let this role be run by this agent (D262): not what is under test.
        let agents = AgentGrants(paths: c.paths)
        if let grant = agents.grant(spec) {
            try? agents.keep(AgentGrants.subject(project: "shop", role: "ceo"), fingerprint: grant.fingerprint, words: grant.words, by: "the person", now: Date())
        }
        return executor.start(spec, origin: .person, team: .init(project: "shop", role: "ceo"), now: Date())
    }

    static func ran(_ c: CostCircuit, _ name: String) -> Bool { FileManager.default.fileExists(atPath: c.home + "/\(name).argv") }
    static func argv(_ c: CostCircuit, _ name: String) -> [String] {
        ((try? String(contentsOfFile: c.home + "/\(name).argv", encoding: .utf8)) ?? "").split(separator: "\n").map(String.init)
    }

    static let suite = TestSuite("lampd: an agent's own words, and a grant that cannot be kept is no run", [
        TestCase("RED A: a Gemini run, through lampd's own task exec, gets none of Claude Code's words; Claude Code still gets its own") { t in
            CostCircuitSuite.with(t) { c in
                BudgetCircuitSuite.config(c)
                stand(c, "gemini", geminiAnswer)
                guard case .launched = start(c, "g1", .gemini) else { return t.fail("not launched") }
                t.expect(c.ended("g1"), "ended")
                let words = argv(c, "gemini")
                t.expect(words.contains("--prompt") && words.contains("stream-json"), "\(words)")
                for claude in ["--add-dir", "--permission-mode", "--dangerously-skip-permissions", "--allowedTools", "--append-system-prompt"] {
                    t.expect(!words.contains(claude), "\(claude) reached Gemini: \(words)")
                }
                t.expectEqual(c.run("g1")?.outcome, .pass, c.run("g1")?.failure?.detail ?? "")
                c.claude("printf '%s\\n' \"$@\" > \(c.home)/claude.argv\n" + CostCircuit.ended(10))
                guard case .launched = start(c, "c1", .claude) else { return t.fail("not launched") }
                t.expect(c.ended("c1") && argv(c, "claude").contains("--add-dir"), "Claude Code's manual still reaches it: \(argv(c, "claude"))")
            }
        },
        TestCase("RED B: with no bubblewrap to use, a granted role is not started, whichever its agent; with no grant it runs") { t in
            guard GrantedProcess.locate() == nil else { return t.fail("bubblewrap is usable here: this case needs a machine where it is not") }
            CostCircuitSuite.with(t) { c in
                BudgetCircuitSuite.config(c)
                stand(c, "gemini", geminiAnswer)
                stand(c, "codex", codexAnswer)
                stand(c, "mine", #"printf '%s\n' '{"outcome":"pass","text":"Done."}'"#)
                c.claude("printf '%s\\n' \"$@\" > \(c.home)/claude.argv\n" + CostCircuit.ended(10))
                let cases: [(String, TaskAdapter, String?)] = [("claude", .claude, nil), ("gemini", .gemini, nil), ("codex", .codex, nil), ("mine", .command, c.home + "/bin/mine")]
                for grant in [RunGrant(permissions: .plan, confine: .folder), RunGrant(permissions: .edits, confine: .folder), RunGrant(permissions: .plan)] {
                    try RunGrants(paths: c.paths).set(project: "shop", role: "ceo", grant, by: "the person", now: Date())
                    for (name, adapter, command) in cases {
                        try? FileManager.default.removeItem(atPath: c.home + "/\(name).argv")
                        let id = "b-\(name)-\(grant.permissions.rawValue)-\(grant.confine.rawValue)"
                        guard case .launched = start(c, id, adapter, command: command) else { t.fail("\(id) not launched"); continue }
                        t.expect(c.ended(id), "\(id) ended")
                        t.expect(!ran(c, name), "\(id): \(name) ran with its grant dropped")
                        t.expect(c.run(id)?.failure?.detail.contains("bubblewrap") == true, "\(id): \(c.run(id)?.failure?.detail ?? "no words")")
                    }
                }
                // No grant: nothing to keep, it runs.
                try Store.open(c.paths).write { try $0.query("DELETE FROM runGrants") }
                guard case .launched = start(c, "free", .gemini) else { return t.fail("not launched") }
                t.expect(c.ended("free") && ran(c, "gemini"), "with no grant it runs")
            }
        },
        TestCase("each wrapper gives Claude Code's words by what made the run: a Gemini run with stream-json among its words gets none, a Claude run gets them") { t in
            final class Seen: TaskProcess, @unchecked Sendable {
                var args: [String] = []
                func run(_ invocation: TaskInvocation, deadline: TimeInterval, line: @escaping (String) -> Bool) throws -> TaskProcessOutput {
                    args = invocation.arguments
                    return TaskProcessOutput(status: 0, stdout: "", stderr: "")
                }
            }
            let gemini = GeminiAgent.invocation(AgentCall(spec: TaskSpec(id: "g", adapter: .gemini, folder: "/w", instructions: "x"), process: LiveTaskProcess(),
                                                          environment: ["HOME": "/h"]), gemini: "/h/bin/gemini")
            let claude = TaskRunner.invocation(TaskSpec(id: "c", adapter: .claude, folder: "/w", instructions: "x"), claude: "/h/bin/claude")
            t.expectEqual([gemini.adapter, claude.adapter], [.gemini, .claude])
            for (invocation, isClaude) in [(gemini, false), (claude, true)] {
                let seen = Seen()
                _ = try? BundledProcess(inner: seen, folder: "/bundle").run(invocation, deadline: 1) { _ in false }
                t.expectEqual(seen.args.contains("--add-dir"), isClaude, "bundle, \(invocation.tool)")
                let granted = Seen()
                _ = try? GrantedProcess(inner: granted, grant: RunGrant(permissions: .plan), home: "/h", privateFolder: "/h/p").run(invocation, deadline: 1) { _ in false }
                t.expectEqual(granted.args.contains("--permission-mode"), isClaude, "grant, \(invocation.tool)")
                t.expectEqual(SkilledProcess.isClaude(invocation), isClaude)
            }
        },
        TestCase("bubblewrap that cannot be read or run is no bubblewrap") { t in
            let folder = NSTemporaryDirectory() + "bwrap-\(UUID().uuidString)"
            defer { try? FileManager.default.removeItem(atPath: folder) }
            try? FileManager.default.createDirectory(atPath: folder, withIntermediateDirectories: true)
            _ = FileManager.default.createFile(atPath: folder + "/bwrap", contents: Data("#!/bin/sh\nexec \"$@\"\n".utf8), attributes: [.posixPermissions: 0o755])
            t.expectEqual(GrantedProcess.locate(in: [folder + "/bwrap"]), folder + "/bwrap")
            try? FileManager.default.setAttributes([.posixPermissions: 0o000], ofItemAtPath: folder + "/bwrap")
            t.expectNil(GrantedProcess.locate(in: [folder + "/bwrap"]), "unreadable")
            t.expectNil(GrantedProcess.locate(in: [folder + "/absent"]), "missing")
        },
    ])
}

/// E-T10 through the retries themselves (the collaudo, 01/12): a Codex run that named its thread
/// and failed for a passing reason is tried again on that thread first, said so, then down the ladder.
enum CodexLadderSuite {
    static let t0 = Date(timeIntervalSince1970: 1_800_000_000)

    static let suite = TestSuite("lampd: Codex's retry ladder, from a real failure (E-T10)", [
        // theirs: server/src/__tests__/heartbeat-retry-scheduling.test.ts › heartbeat bounded retry scheduling › advances codex transient fallback stages across bounded retry attempts
        TestCase("a Codex run given a piece of work names its thread and is cut: its retries go on in that thread, «same_session» then «safer_invocation», each row with the session it began with") { t in
            WorkF.with(t) { p in
                ExecutorSuite.config(p, #"{"executor":true,"registro":true,"teams":["shop"]}"#)
                ExecutorSuite.shop(p, adapter: "", adapterKind: "codex")
                let f = FakeCodex.folder(FakeClaude.say(FakeCodex.thread()) + "\n" + FakeClaude.say(FakeCodex.failed("We\u{2019}re currently experiencing high demand, which may cause temporary errors.")) + "\nexit 1")
                defer { try? FileManager.default.removeItem(atPath: f) }
                let path = ProcessInfo.processInfo.environment["PATH"] ?? ""
                setenv("PATH", f + "/bin:" + path, 1)
                defer { setenv("PATH", path, 1) }
                let m = WorkF.Machine(p)
                m.executor.brakes = Set(RetrySwitch.Brake.allCases)
                WorkF.switchOn(p)
                WorkF.item(p, "b1", at: t0)
                // As in the box: the piece of work was given to the role, a wake that starts a fresh session.
                try? Store.open(p).write { tx in
                    _ = try WakeDesk.request(tx, WakeDesk.make(.init(project: "shop", role: "ceo"), .assigned, source: .assignment, item: "b1", by: .person, "you", key: "given-b1", at: t0))
                }
                m.look(t0 + 1); m.look(t0 + 61)
                func exec(_ at: Date) -> TaskResult? {
                    guard let command = m.launcher.units.last?.command, command.count > 6, let n = Int(command[6]) else { return nil }
                    let result = m.executor.exec(id: command[4], run: n, process: LiveTaskProcess(), claude: nil, home: p.home, now: { at })
                    m.control.states[m.launcher.units.last!.name] = .inactive
                    return result
                }
                let first = exec(t0 + 70)
                t.expect(FakeCodex.read(f, "stdin").contains("issue_assigned"), "woken by the piece of work given to it")
                t.expectEqual(first?.session, FakeCodex.session, "the thread it named is kept on its failure: \(first?.failure?.detail ?? "")")
                t.expectEqual(m.runs().last?.lane, .transient)
                guard let due = m.runs().last?.notBefore else { return t.fail("no retry scheduled: \(m.states())") }
                m.look(due)
                let again = exec(due + 1)
                t.expectEqual(m.runs()[1].sessionBefore, FakeCodex.session, "its row: the thread it goes on from")
                t.expect(FakeCodex.args(f).suffix(3) == ["resume", FakeCodex.session, "-"], "\(FakeCodex.args(f))")
                t.expect(again?.run?.notes?.contains("Codex retry: same_session") == true, "\(again?.run?.notes ?? [])")
                guard let later = m.runs().last?.notBefore, m.runs().last?.attempt == 2 else { return t.fail("no second retry: \(m.states())") }
                m.look(later)
                let safer = exec(later + 1)
                t.expectEqual(m.runs()[2].sessionBefore, FakeCodex.session)
                t.expect(FakeCodex.args(f).suffix(3) == ["resume", FakeCodex.session, "-"], "\(FakeCodex.args(f))")
                t.expect(safer?.run?.notes?.contains("Codex retry: safer_invocation") == true, "\(safer?.run?.notes ?? [])")
                t.expectEqual(m.states(), ["failed", "failed", "failed"], "two retries, as there, then exhausted")
                // The collaudo's red (02/12): the ladder spent, the piece of work began again by itself two minutes
                // later, a fresh execution, from wakes of its assignment that stayed behind.
                var at = later + 2
                for _ in 0..<12 {
                    at += 60
                    let units = m.launcher.units.count
                    m.look(at)
                    if m.launcher.units.count > units { _ = exec(at + 1) }
                }
                let wakes = m.wakes().map { "\($0.reason) \($0.state.rawValue)\($0.holdReason.map { "(\($0))" } ?? "") \($0.run ?? "-")" }
                t.expectEqual(m.states(), ["failed", "failed", "failed"], "nothing starts by itself after the ladder: \(m.runs().map { "\($0.id) \($0.state.rawValue)" }) \(wakes)")
            }
        },
        TestCase("E-T10, as in the box: a role's piece of work given by the person, the ladder spent; nothing starts it again by itself, its assignment's wakes ended with it") { t in
            WorkF.with(t) { p in
                ExecutorSuite.config(p, #"{"executor":true,"registro":true,"teams":["shop"]}"#)
                TeamSuite.teams(p, #"{"shop":{"mode":"org","director":"ceo","roles":["ceo","coder"],"account":"default","folder":"\#(ExecutorSuite.folder(p))","adapter":"codex","command":""}}"#)
                AgentGrants(paths: p).seed(now: t0)
                CheckoutSuite.letRoles(p, TeamsConfig.load(p.teamsFile).projects["shop"]!, ["coder"])
                let f = FakeCodex.folder(FakeClaude.say(FakeCodex.thread()) + "\n" + FakeClaude.say(FakeCodex.failed("We\u{2019}re currently experiencing high demand, which may cause temporary errors.")) + "\nexit 1")
                defer { try? FileManager.default.removeItem(atPath: f) }
                let path = ProcessInfo.processInfo.environment["PATH"] ?? ""
                setenv("PATH", f + "/bin:" + path, 1)
                defer { setenv("PATH", path, 1) }
                let m = WorkF.Machine(p)
                m.executor.brakes = Set(RetrySwitch.Brake.allCases)
                // The live daemon's brake over the recovery's roads (TaskExecutor+Live): the box's 8 minutes are its spacing.
                RecoveryDesk.allowance = TaskExecutor.recoveryAllowance(brakes: m.executor.brakes)
                defer { RecoveryDesk.allowance = RecoveryDesk.noBrake }
                WorkF.switchOn(p)
                try? Store.open(p).write { try $0.set(RoleSwitch.name, to: RoleSwitch.on, by: "check") }
                TeamSuite.write(p, ["new", "--kind", "decided", "--project", "shop", "--role", "ceo", "--title", "Cdx work", "--id", "cx"], at: t0)
                t.expectEqual(WorkCommand.run(["assign", "--item", "cx", "--to", "coder"], paths: p, caller: .person, now: t0).code, 0)
                // Given to a role whose conversation is known, the courier's gift wakes it a second time (G3), as in the box.
                try? TaskLedger(paths: p).transact(now: t0 + 3) { tx in
                    guard let row = try tx.get(Engine.Work.self, "cx") else { return }
                    _ = try CheckoutDesk.wake(tx, row, by: .agent("given"), key: "given:cx:1", automatic: true)
                }
                var at = t0
                var ran = 0
                // An hour, as long as the box was watched (02/12): the continuation that came about 8 minutes after #3,
                // spaced by the starts' 2, 4, 8 minutes, is the one it must never get.
                for step in 0..<120 {
                    // In the box another scenario said «retries on» again, while they were on, after the ladder was spent.
                    if step == 30 { t.expectEqual(RetriesCommand.run(paths: p, verb: "on", now: at).code, 0) }
                    at += 30
                    let units = m.launcher.units.count
                    m.look(at)
                    guard m.launcher.units.count > units, let command = m.launcher.units.last?.command, command.count > 6, let n = Int(command[6]) else { continue }
                    _ = m.executor.exec(id: command[4], run: n, process: LiveTaskProcess(), claude: nil, home: p.home, now: { at + 1 })
                    m.control.states[m.launcher.units.last!.name] = .inactive
                    ran += 1
                }
                let runs = m.runs().filter { $0.role == "coder" }
                let wakes = m.wakes().map { "\($0.reason) \($0.state.rawValue)\($0.holdReason.map { "(\($0))" } ?? "") \($0.run ?? "-")" }
                t.expectEqual(runs.map(\.state.rawValue), ["failed", "failed", "failed"], "\(runs.map { "\($0.id) \($0.state.rawValue) \($0.lane?.rawValue ?? "-")" }) \(wakes)")
                t.expectEqual(Set(runs.map(\.execution)).count, 1, "one execution: \(runs.map(\.id))")
                // Theirs: a failed run's continuation goes by its own bounded retry; the budget spent, the issue is
                // escalated, never continued with a fresh ladder.
                let verdicts = (try? Store.open(p).read { tx in try tx.query("SELECT run, verdict FROM recoveryRuns ORDER BY at").compactMap { r in r["verdict"]?.text.map { (r["run"]?.text ?? "") + " " + $0 } } }) ?? []
                t.expect(!verdicts.contains { $0.contains(" continued") }, "no run's end continued after the ladder: \(verdicts)")
                t.expect(verdicts.contains { $0.hasPrefix(runs.last?.id ?? "-") && $0.hasSuffix("blocked: its retries are spent") }, "the spent ladder is told as stuck, as theirs escalates it: \(verdicts)")
            }
        },
    ])
}
