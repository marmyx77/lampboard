import Foundation
import LampBoardCore
import LampDKit
import TestKit
#if canImport(Glibc)
import Glibc
#elseif canImport(Musl)
import Musl
#elseif canImport(Darwin)
import Darwin
#endif

/// The whole circuit, with the binary itself: `lampd task start` by a person, a
/// `systemd-run` that is a script and runs the unit's command, `lampd task exec`,
/// a `claude` that is a script, and what the row, the Inbox and `lampd task list`
/// say at the end. No systemd, no network, no agent.
enum RunCircuitSuite {

    struct Machine {
        let home: String
        let lampd: String

        var environment: [String: String] {
            ["HOME": home, "LAMPBOARD_HOME": home, "PATH": home + "/bin:/usr/bin:/bin", "LAMPD_CLAUDE_ENGINE": "cli", "LAMPD_SYSTEMD_RUN": home + "/bin/systemd-run"]
        }

        /// `lampd` with these words; its output and its exit.
        func call(_ words: [String], timeout: TimeInterval = 60, environment more: [String: String] = [:]) -> (out: String, code: Int32) {
            let process = Process(), out = Pipe()
            process.executableURL = URL(fileURLWithPath: lampd)
            process.arguments = words
            process.environment = environment.merging(more) { $1 }
            process.standardInput = FileHandle.nullDevice
            process.standardOutput = out
            process.standardError = out
            guard (try? process.run()) != nil else { return ("not started", -1) }
            let text = String(decoding: out.fileHandleForReading.readDataToEndOfFile(), as: UTF8.self)
            process.waitUntilExit()
            return (text, process.terminationStatus)
        }

        var paths: LampDPaths { LampDPaths.current(environment: environment) }
        var state: RegistroState { RegistroStore(paths: paths).state() }

        func start(_ id: String, _ claude: String, timeout: Int? = nil, plan: String? = nil) -> (out: String, code: Int32) {
            let script = "#!/bin/sh\necho \"$@\" >> '\(home)/calls'\ncat > '\(home)/stdin'\n" + claude + "\n"
            _ = FileManager.default.createFile(atPath: home + "/bin/claude", contents: Data(script.utf8), attributes: [.posixPermissions: 0o755])
            let spec = TaskSpec(id: id, adapter: .claude, folder: home + "/work", instructions: "Tidy the notes.", timeoutSeconds: timeout, planFile: plan)
            let file = home + "/\(id).json"
            _ = FileManager.default.createFile(atPath: file, contents: try? TaskContract.encoder.encode(spec))
            return call(["task", "start", "--spec", file])
        }

        func run(_ id: String) -> TaskRunRecord? { TaskLedger(paths: paths).snapshot().lastRun(id) }

        func finished(_ id: String, within: TimeInterval = 30) -> TaskRunRecord? {
            let until = Date().addingTimeInterval(within)
            repeat {
                if let run = run(id), !run.phase.isLive { return run }
                usleep(50_000)
            } while Date() < until
            return run(id)
        }
    }

    /// The guards there are.
    /// The guards that were not there before, once those that are going have gone (a guard of an
    /// earlier case may still be ending its grace when the next begins).
    static func guards(since before: Set<pid_t>, settle: TimeInterval = 0) -> [pid_t] {
        let until = Date().addingTimeInterval(settle)
        var now = guards().filter { !before.contains($0) }
        while settle > 0, !now.isEmpty, Date() < until { usleep(50_000); now = guards().filter { !before.contains($0) } }
        return now
    }

    static func guards() -> [pid_t] {
        ((try? FileManager.default.contentsOfDirectory(atPath: "/proc")) ?? []).compactMap { pid_t($0) }.filter {
            FakeClaude.alive($0) && ((try? String(contentsOfFile: "/proc/\($0)/cmdline", encoding: .utf8)) ?? "").contains("\0task\0guard\0")
        }
    }

    /// Whoever held a run's lock is gone, threads and all: the leader of a process
    /// killed outright is dead before the rest of it has let its files go.
    static func free(_ m: Machine, _ id: String, within: TimeInterval = 5) -> Bool {
        let fd = open("\(m.paths.stateDirectory)/task-usage/\(id)-1.lock", O_RDWR)
        guard fd >= 0 else { return false }
        defer { close(fd) }
        let until = Date().addingTimeInterval(within)
        repeat {
            if flock(fd, LOCK_EX | LOCK_NB) == 0 { return true }
            usleep(20_000)
        } while Date() < until
        return false
    }

    static func machine(_ t: Assertions) -> Machine? {
        let here = URL(fileURLWithPath: CommandLine.arguments[0]).deletingLastPathComponent().appendingPathComponent("LampD").path
        let binary = ProcessInfo.processInfo.environment["LAMPD_BIN"] ?? here
        guard FileManager.default.isExecutableFile(atPath: binary) else {
            t.fail("no lampd to run at \(binary): build the LampD product")
            return nil
        }
        let home = NSTemporaryDirectory() + "lampd-circuit-\(UUID().uuidString)"
        for folder in ["/bin", "/work", "/.config/lampd"] { try? FileManager.default.createDirectory(atPath: home + folder, withIntermediateDirectories: true) }
        // systemd-run's part: it answers at once, and the unit's command runs on.
        _ = TaskRunnerSuite.script(in: home + "/bin", "systemd-run", #"""
            echo "$@" >> "$HOME/units"
            while [ "$1" != "--" ]; do
              case "$1" in --setenv=*) export "${1#--setenv=}";; --working-directory=*) cd "${1#--working-directory=}";; esac
              shift
            done
            shift
            # The unit is systemd's child, not the caller's: none of the caller's descriptors.
            setsid bash -c 'for f in /proc/$$/fd/*; do n=${f##*/}; [ "$n" -gt 2 ] && eval "exec $n>&-"; done 2> /dev/null; exec "$@"' unit "$@" > "$HOME/unit.log" 2>&1 < /dev/null &
            echo $! > "$HOME/unit.pid"
            """#)
        let machine = Machine(home: home, lampd: binary)
        // The work folder is a project the person registered: where an agent may ask for a run (D370).
        _ = try? ProjectsStore(paths: machine.paths).attach(home + "/work")
        return machine
    }

    static let suite = TestSuite("lampd: a run, the whole circuit", [

        TestCase("A person starts a task; it succeeds and exits 1, leaving a server behind: the row says pass, and what was stopped") { t in
            guard let m = machine(t) else { return }
            let before = Set(guards())
            defer { try? FileManager.default.removeItem(atPath: m.home) }
            let began = m.start("ok", "ls -l /proc/$$/fd > '\(m.home)/fds'\nsleep 300 & echo $! > '\(m.home)/server'\n" + RunProcessSuite.finished + "\nexit 1")
            t.expectEqual(began.code, 0, began.out)
            let run = m.finished("ok")
            t.expectEqual(run?.outcome, .pass, run?.failure?.detail ?? "no run")
            t.expectEqual(run?.evidence?.cleanup?.stopped, ["sleep"])
            t.expectNil(run?.evidence?.notes, "it had its guard")
            let fds = (try? String(contentsOfFile: m.home + "/fds", encoding: .utf8)) ?? ""
            t.expect(fds.contains("pipe:") && !fds.contains(m.paths.stateDirectory), "it holds no lock and no file of lampd's: \(fds)")
            t.expectEqual(guards(since: before, settle: 5).count, 0, "which went with it")
            t.expectEqual(run?.evidence?.model, "claude-opus-4-5")
            t.expect(FakeClaude.pid(m.home + "/server").map { FakeClaude.gone($0, within: 2) } == true, "the server is gone")
            // The task's words, and after them the manual's contract, which a fresh run has (D236).
            t.expect((try? String(contentsOfFile: m.home + "/stdin", encoding: .utf8))?.hasPrefix("Tidy the notes.\n\n---\n## The contract") == true, "its instructions first")
            func left() -> [String] { (try? FileManager.default.contentsOfDirectory(atPath: m.paths.stateDirectory + "/task-usage")) ?? [] }
            for _ in 0..<200 where !left().isEmpty { usleep(10_000) }
            let kept = left()
            t.expectEqual(kept, [], "what it spent so far is on its row now, and its file is gone")
            let list = m.call(["task", "list"]).out
            t.expect(list.contains("ok  done  run 1 finished") && list.contains("pass") && list.contains("stopped sleep"), list)
            let unit = (try? String(contentsOfFile: m.home + "/units", encoding: .utf8)) ?? ""
            t.expect(unit.contains("--property=KillMode=mixed") && unit.contains("--property=RuntimeMaxSec=3900") && unit.contains("--property=TimeoutStopSec=45") && unit.contains("--property=Restart=no"), unit)
        },

        TestCase("A signed-out account, a spent window and a failure with no name: each its item, in the Inbox the person reads") { t in
            guard let m = machine(t) else { return }
            defer { try? FileManager.default.removeItem(atPath: m.home) }
            _ = m.start("login", "echo 'Not logged in · Please run /login' >&2\nexit 1")
            t.expectEqual(m.finished("login")?.failure?.code, .loginRequired)
            let stream = RunErrorShapes.fiveHour(resetsAt: Int(Date().timeIntervalSince1970) + 7200)
            _ = m.start("quota", stream.map(FakeClaude.say).joined(separator: "\n") + "\nexit 1")
            t.expectEqual(m.finished("quota")?.failure?.code, .quota)
            _ = m.start("odd", FakeClaude.say(FakeClaude.result("The moon is in the wrong house.", error: true)) + "\nexit 1")
            t.expectEqual(m.finished("odd")?.failure?.code, .unclassified)
            let open = m.state.all.filter(\.isOpen)
            t.expectEqual(open.filter { $0.item.kind == .onlyYou }.map(\.item.step), ["claude /login"])
            t.expectEqual(open.filter { $0.item.kind == .quotaExhausted }.count, 1)
            t.expectEqual(open.filter { $0.item.kind == .problem }.map(\.item.title), ["A run on default failed and nothing says why"])
            let list = m.call(["task", "list"]).out
            for word in ["login  suspended", "(login_required)", "quota  suspended", "(quota)", "odd  failed", "(unclassified)"] { t.expect(list.contains(word), "\(word): \(list)") }
        },

        TestCase("The unit is stopped while the run goes: the group dies, and the row says it was stopped, not that it was lost") { t in
            guard let m = machine(t) else { return }
            defer { try? FileManager.default.removeItem(atPath: m.home) }
            _ = m.start("stop", FakeClaude.say(FakeClaude.opening()) + "\n" + FakeClaude.say(FakeClaude.assistant("Working."))
                        + "\necho $$ > '\(m.home)/claude.pid'\nsleep 300")
            guard let claude = FakeClaude.pid(m.home + "/claude.pid"), let unit = FakeClaude.pid(m.home + "/unit.pid") else { return t.fail("not running") }
            usleep(300_000)
            kill(unit, SIGTERM)
            let run = m.finished("stop")
            t.expectEqual(run?.phase, .finished)
            t.expectEqual(run?.outcome, .cantTell)
            t.expectEqual(run?.failure?.code, .killed)
            t.expectEqual(run?.failure?.cause, "signal_SIGTERM")
            t.expectEqual(run?.tokens?.total, 1130, "the tokens so far are kept")
            t.expect(FakeClaude.gone(claude, within: 2), "claude is gone")
        },

        TestCase("E-E14: stopped at any moment from its claim on, its row has an end") { t in
            guard let m = machine(t) else { return }
            defer { try? FileManager.default.removeItem(atPath: m.home) }
            for i in 1...10 {
                let id = "early\(i)"
                try? FileManager.default.removeItem(atPath: m.home + "/unit.pid")
                _ = m.start(id, FakeClaude.say(FakeClaude.opening()) + "\nsleep 300")
                guard let unit = FakeClaude.pid(m.home + "/unit.pid") else { return t.fail("not running") }
                let until = Date().addingTimeInterval(10)
                while m.run(id)?.phase != .started, Date() < until { usleep(1_000) }
                kill(unit, SIGTERM)
                let run = m.finished(id, within: 15)
                t.expectEqual(run?.phase, .finished, id)
                t.expectEqual(run?.outcome, .cantTell, id)
            }
        },

        TestCase("E-E14: stopped before its exec claims it, or never begun: lost within a start's own time, nothing done, and it can be gone on from") { t in
            guard let m = machine(t) else { return }
            defer { try? FileManager.default.removeItem(atPath: m.home) }
            // systemd-run answered, and its unit was stopped before its first instruction.
            _ = TaskRunnerSuite.script(in: m.home + "/bin", "systemd-run", "exit 0")
            _ = m.start("never", "exit 0")
            t.expectEqual(m.run("never")?.phase, .launched)
            let ex = TaskExecutor(paths: m.paths, launcher: SystemdRunLauncher(tool: "/bin/false"), selfPath: "", windows: { _ in .none })
            t.expectEqual(ex.reap(now: Date() + 80), [], "it may be about to")
            t.expectEqual(ex.reap(now: Date() + 95), ["never"])
            t.expectEqual(m.run("never")?.detail, "it was started and never began")
            t.expectEqual(m.run("never")?.evidence?.stopReason, .processLost)
            t.expectEqual(FakeClaude.calls(m.home), [], "nothing was done")
            t.expectNil(ex.exec(id: "never", run: 1, process: LiveTaskProcess(), claude: m.home + "/bin/claude", home: m.home), "one that comes late runs nothing")
            t.expectEqual(FakeClaude.calls(m.home), [])
            t.expect(!m.call(["task", "resume", "--id", "never"]).out.contains("running"), "and it can be gone on from")
        },

        TestCase("E-E14: exec killed outright with no unit: the run is stopped with it, what left its group too; its lock is held until then, and then it is lost") { t in
            guard let m = machine(t) else { return }
            let before = Set(guards())
            defer { try? FileManager.default.removeItem(atPath: m.home) }
            // Its streams are read by nobody once exec is dead: it says nothing on them.
            _ = m.start("orphan", "exec 2> /dev/null\nsetsid sh -c 'echo $$ > \"\(m.home)/left\"; exec sleep 300' > /dev/null 2>&1 < /dev/null &\ntrap 'sleep 2; echo saved > \"\(m.home)/saved\"; exit 0' TERM\n"
                        + FakeClaude.say(FakeClaude.opening()) + "\necho $$ > '\(m.home)/claude.pid'\nwhile :; do sleep 0.1; done")
            guard let claude = FakeClaude.pid(m.home + "/claude.pid"), let unit = FakeClaude.pid(m.home + "/unit.pid"), let left = FakeClaude.pid(m.home + "/left") else { return t.fail("not running") }
            t.expectEqual(guards(since: before).count, 1, "one guard beside it")
            let ex = TaskExecutor(paths: m.paths, launcher: SystemdRunLauncher(tool: "/bin/false"), selfPath: "", windows: { _ in .none })
            kill(unit, SIGKILL)
            t.expect(FakeClaude.gone(unit, within: 2), "exec is gone")
            t.expectEqual(ex.reap(now: Date()), [], "not yet lost: claude lives, and may be saving")
            t.expect(FakeClaude.gone(claude, within: 6) && FakeClaude.gone(left, within: 2), "and then nothing of it is left")
            t.expect(FileManager.default.fileExists(atPath: m.home + "/saved"), "it had its grace")
            t.expect(free(m, "orphan"), "the guard went too")
            t.expectEqual(ex.reap(now: Date()), ["orphan"])
            t.expectEqual(guards(since: before, settle: 5).count, 0)
        },

        TestCase("E-E21: nothing a run starts holds its lock: only its exec and its guard do, and with both gone it is seen gone") { t in
            // Lane work's case, with the guard of D219: the agent is stopped with its exec, so the lock is
            // free once it is gone, never while it lives (the other half is E-E14's "exec killed outright").
            guard let m = machine(t) else { return }
            defer { try? FileManager.default.removeItem(atPath: m.home) }
            _ = m.start("held", "ls -l /proc/self/fd > '\(m.home)/fds'; ls -l /proc/$$/fd >> '\(m.home)/fds'\n" + FakeClaude.say(FakeClaude.opening()) + "\necho $$ > '\(m.home)/claude.pid'\nsleep 300")
            guard let claude = FakeClaude.pid(m.home + "/claude.pid"), let unit = FakeClaude.pid(m.home + "/unit.pid") else { return t.fail("not running") }
            defer { kill(-claude, SIGKILL) }
            let fds = (try? String(contentsOfFile: m.home + "/fds", encoding: .utf8)) ?? ""
            t.expect(fds.contains("->") && !fds.contains(".lock"), fds)
            t.expect(!free(m, "held", within: 0.1), "its exec holds it")
            kill(unit, SIGKILL)
            t.expect(FakeClaude.gone(claude, within: 8), "its agent is stopped with it")
            t.expect(free(m, "held"), "and then nothing holds it")
        },

        TestCase("E-E21: everything killed outright at half: the row has the tokens so far, said incomplete, and the caps count them") { t in
            guard let m = machine(t) else { return }
            defer { try? FileManager.default.removeItem(atPath: m.home) }
            _ = m.start("half", FakeClaude.say(FakeClaude.opening()) + "\n" + FakeClaude.say(FakeClaude.assistant("Working."))
                        + "\necho $$ > '\(m.home)/claude.pid'\nsleep 300")
            guard let claude = FakeClaude.pid(m.home + "/claude.pid"), let unit = FakeClaude.pid(m.home + "/unit.pid") else { return t.fail("not running") }
            usleep(500_000)
            let ex = TaskExecutor(paths: m.paths, launcher: SystemdRunLauncher(tool: "/bin/false"), selfPath: "", windows: { _ in .none })
            t.expectEqual(ex.reap(now: Date()), [], "it goes: nobody gives it up")
            kill(unit, SIGKILL)
            kill(-claude, SIGKILL)
            t.expect(free(m, "half"), "exec is gone")
            t.expectEqual(m.run("half")?.phase, .started, "nobody wrote its end")
            t.expectNil(ex.exec(id: "half", run: 1, process: LiveTaskProcess(), claude: "/bin/false", home: m.home), "it is nobody else's to run")
            t.expectEqual(ex.reap(now: Date()), ["half"], "and at once, its process is proven gone")
            let run = m.run("half")
            t.expectEqual(run?.phase, .finished)
            t.expectEqual(run?.outcome, .cantTell)
            t.expectEqual(run?.tokens?.total, 1130)
            t.expectEqual(run?.evidence?.usageComplete, false)
            t.expectEqual(run?.evidence?.model, "claude-opus-4-5")
            t.expectEqual(run?.session, FakeClaude.session, "and its session, to go on from")
            t.expectEqual(run?.spend?.tokens, 1130, "a cap counts them")
            t.expect(m.call(["task", "list"]).out.contains("1130 tokens so far"), m.call(["task", "list"]).out)
            let item = m.state.all.filter(\.isOpen).first?.item
            t.expectEqual(item?.kind, .problem)
            t.expectEqual(item?.title, "Task half ended and said nothing")
            let detail = item?.detail ?? "no item"
            t.expect(detail.contains("1130 tokens") && detail.contains("«Go on from there» does"), detail)
            t.expectEqual(item?.step, "lampd task resume --id half", "«Go on from there» runs it")
            t.expectEqual((try? FileManager.default.contentsOfDirectory(atPath: m.paths.stateDirectory + "/task-usage")) ?? [], [], "nothing of it is left behind")
            t.expectEqual(ex.reap(now: Date()), [], "said once")
            t.expect(!m.call(["task", "resume", "--id", "half"]).out.contains("running"), "and it can be gone on from")
        },

        TestCase("E-E21: a run killed after its last word and before its row was written keeps its cost, and a whole count") { t in
            guard let m = machine(t) else { return }
            defer { try? FileManager.default.removeItem(atPath: m.home) }
            _ = m.start("cost", FakeClaude.say(FakeClaude.opening()) + "\n" + FakeClaude.say(FakeClaude.assistant("Done.")) + "\n"
                        + FakeClaude.say(FakeClaude.result("Done.", more: #","total_cost_usd":0.25,"usage":{"input_tokens":10,"cache_creation_input_tokens":100,"cache_read_input_tokens":1000,"output_tokens":20}"#))
                        + "\necho $$ > '\(m.home)/claude.pid'\nsleep 300")
            guard let claude = FakeClaude.pid(m.home + "/claude.pid"), let unit = FakeClaude.pid(m.home + "/unit.pid") else { return t.fail("not running") }
            usleep(300_000)
            kill(unit, SIGKILL)
            kill(-claude, SIGKILL)
            let ex = TaskExecutor(paths: m.paths, launcher: SystemdRunLauncher(tool: "/bin/false"), selfPath: "", windows: { _ in .none })
            t.expect(free(m, "cost"), "exec is gone")
            t.expectEqual(ex.reap(now: Date()), ["cost"])
            t.expectEqual(m.run("cost")?.costUsd, 0.25)
            t.expectEqual(m.run("cost")?.evidence?.usageComplete, true, "its result had come")
            t.expectEqual(m.run("cost")?.spend?.usd, 0.25)
            // A person resumes one whose process is gone: it is not «running».
            try? FileManager.default.removeItem(atPath: m.home + "/unit.pid")
            try? FileManager.default.removeItem(atPath: m.home + "/claude.pid")
            _ = m.start("again", "if [ -f '\(m.home)/second' ]; then\n" + RunProcessSuite.finished + "\nexit 0; fi\ntouch '\(m.home)/second'\necho $$ > '\(m.home)/claude.pid'\nsleep 300")
            guard let next = FakeClaude.pid(m.home + "/claude.pid"), let its = FakeClaude.pid(m.home + "/unit.pid") else { return t.fail("not running") }
            kill(its, SIGKILL)
            kill(-next, SIGKILL)
            t.expect(free(m, "again"), "exec is gone")
            let resumed = m.call(["task", "resume", "--id", "again"]).out
            t.expect(resumed.contains("launched run 2"), resumed)
            t.expectEqual(m.finished("again")?.outcome, .pass)
        },

        TestCase("A task's own timeout holds, whatever the executor's hour") { t in
            guard let m = machine(t) else { return }
            defer { try? FileManager.default.removeItem(atPath: m.home) }
            _ = m.start("slow", FakeClaude.say(FakeClaude.opening()) + "\nsleep 300", timeout: 10)
            let run = m.finished("slow", within: 40)
            t.expectEqual(run?.failure?.code, .timeout)
            t.expectEqual(run?.failure?.detail, "no answer within 10 s: stopped, its work unknown")
            let unit = (try? String(contentsOfFile: m.home + "/units", encoding: .utf8)) ?? ""
            t.expect(unit.contains("RuntimeMaxSec=310"), unit)
            _ = m.start("endless", RunProcessSuite.finished, timeout: 0)
            t.expectEqual(m.finished("endless")?.outcome, .pass)
            t.expect(((try? String(contentsOfFile: m.home + "/units", encoding: .utf8)) ?? "").contains("RuntimeMaxSec=infinity"), "no end asked for, none given")
        },
    ])
}

/// Streams other suites play.
enum RunErrorShapes {
    static func fiveHour(resetsAt: Int) -> [String] {
        [FakeClaude.opening(),
         #"{"type":"rate_limit_event","rate_limit_info":{"status":"rejected","resetsAt":\#(resetsAt),"rateLimitType":"five_hour"}}"#,
         #"{"type":"assistant","error":"rate_limit","api_error":"usage_limit_reached","api_error_status":429,"message":{"id":"e","content":[{"type":"text","text":"You've hit your 5-hour limit"}]}}"#,
         FakeClaude.result("You've hit your 5-hour limit", error: true)]
    }
}
