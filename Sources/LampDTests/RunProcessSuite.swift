import Foundation
@testable import LampBoardCore
import LampDKit
import TestKit

/// A run's process for real: every signal, a hang, a child left behind, a group
/// that will not die, 500 MB of output (D216). The `claude` is a script.
enum RunProcessSuite {

    static func with(_ body: (String) -> Void) {
        let folder = FakeClaude.folder()
        defer { try? FileManager.default.removeItem(atPath: folder) }
        body(folder)
    }

    static let finished = FakeClaude.say(FakeClaude.opening()) + "\n" + FakeClaude.say(FakeClaude.assistant("Done.")) + "\n"
        + FakeClaude.say(FakeClaude.result("Done."))

    /// One answer, from another thread.
    final class Shared: @unchecked Sendable {
        private let lock = NSLock()
        private var value: Bool?
        func set(_ new: Bool) { lock.lock(); value = new; lock.unlock() }
        var get: Bool? { lock.lock(); defer { lock.unlock() }; return value }
    }

    static func rss() -> Int {
        let pages = (try? String(contentsOfFile: "/proc/self/statm", encoding: .utf8))?.split(separator: " ").dropFirst().first.flatMap { Int($0) } ?? 0
        return pages * 4096
    }

    static let suite = TestSuite("lampd: a run's process", [

        TestCase("E-E14: a deadline of 0 arms no timeout (server-utils.test.ts:746)") { t in
            // theirs: packages/adapter-utils/src/server-utils.test.ts › runChildProcess › does not arm a timeout when timeoutSec is 0
            with { folder in
                let r = FakeClaude.run(folder, "sleep 0.15\n" + finished, deadline: 0)
                t.expectEqual(r.outcome, .pass, r.failure?.detail ?? "")
            }
        },

        TestCase("E-E14: past the deadline the whole group is stopped, children and all, and the tokens so far are kept (server-utils.test.ts:841)") { t in
            // theirs: packages/adapter-utils/src/server-utils.test.ts › runChildProcess › kills descendant processes on timeout via the process group
            with { folder in
                let begin = Date()
                let r = FakeClaude.run(folder, FakeClaude.say(FakeClaude.opening()) + "\n" + FakeClaude.say(FakeClaude.assistant("Working."))
                                       + "\n(trap '' TERM; echo $$ > /dev/null; sleep 60) & echo $! > '\(folder)/child'\nsleep 60", deadline: 1)
                t.expectEqual(r.outcome, .cantTell)
                t.expectEqual(r.failure?.code, .timeout)
                t.expectEqual(r.failure?.detail, "no answer within 1 s: stopped, its work unknown")
                t.expectEqual(r.tokens.total, 130, "what it spent is kept, the cache read apart (row 37)")
                t.expectEqual(r.run?.usageComplete, false)
                t.expectEqual(r.session, FakeClaude.session)
                t.expect(Date().timeIntervalSince(begin) < 4, "gone at the grace and a second: \(Date().timeIntervalSince(begin))")
                guard let child = FakeClaude.pid(folder + "/child") else { return t.fail("no child") }
                t.expect(FakeClaude.gone(child, within: 1), "a background child that ignores SIGTERM is gone too")
            }
        },

        TestCase("E-E14: one that ignores SIGTERM is killed when the grace is over (server-utils.test.ts:876)") { t in
            // theirs: packages/adapter-utils/src/server-utils.test.ts › runChildProcess › force-kills a child that ignores SIGTERM once the grace window elapses
            with { folder in
                let out = try? LiveTaskProcess().run(
                    TaskInvocation(tool: "/bin/sh", arguments: ["-c", "trap '' TERM; echo $$ > '\(folder)/pid'; while :; do sleep 0.1; done"], directory: folder,
                                   environment: [:], input: Data(), limits: RunLimits(grace: 0.5)), deadline: 0.5) { _ in false }
                t.expectEqual(out?.timedOut, true)
                t.expectEqual(out?.signal, SIGKILL)
                t.expectEqual(out?.cleanup?.killed, true)
                t.expect(FakeClaude.pid(folder + "/pid").map { FakeClaude.gone($0, within: 1) } == true, "gone")
            }
        },

        TestCase("E-E14: the grace is a grace: one that needs a second to save has it, and is not killed; the last word said in time is not cut by the deadline") { t in
            t.expectEqual([RunLimits().grace, RunLimits().terminalGrace, RunLimits().inactivity ?? -1], [20, 5, 1800], "what holds when nothing is said")
            with { folder in
                let begin = Date()
                let r = FakeClaude.run(folder, "trap 'sleep 1; echo saved > \"\(folder)/saved\"; exit 0' TERM\n" + FakeClaude.say(FakeClaude.opening())
                                       + "\nwhile :; do sleep 0.1; done", deadline: 0.7, limits: RunLimits(grace: 4, terminalGrace: 0.3))
                t.expectEqual(r.failure?.code, .timeout)
                t.expect(FileManager.default.fileExists(atPath: folder + "/saved"), "it saved")
                t.expectEqual(r.run?.cleanup?.killed, false, "and was not killed")
                t.expect(Date().timeIntervalSince(begin) < 4, "nor waited for longer than it took")
                // Said at half a second, gone by itself after the deadline and within the cleanup's own time.
                let late = FakeClaude.run(folder, "sleep 0.4\n" + finished + "\nsleep 0.9", deadline: 0.8, limits: RunLimits(grace: 2, terminalGrace: 3))
                t.expectEqual(late.outcome, .pass, late.failure?.detail ?? "")
                t.expectNil(late.run?.cleanup, "nothing of it was stopped")
            }
        },

        TestCase("E-E14: a child that left the group, led a session of its own and ignores SIGTERM is stopped by the run's mark (server-utils.test.ts:914, adapted)") { t in
            // theirs: packages/adapter-utils/src/server-utils.test.ts › runChildProcess › signalRunningProcess escalates SIGKILL on the direct-child fallback after SIGTERM is sent
            // Theirs is the fallback for a child with no group; here there is
            // always one, and what escapes it is a tool's own session.
            with { folder in
                let r = FakeClaude.run(folder, "setsid sh -c 'trap \"\" TERM; echo $$ > \"\(folder)/escaped\"; while :; do sleep 0.1; done' > /dev/null 2>&1 < /dev/null &\n"
                                       + "sleep 0.3\nsleep 60", deadline: 1)
                t.expectEqual(r.failure?.code, .timeout)
                guard let escaped = FakeClaude.pid(folder + "/escaped") else { return t.fail("nothing escaped") }
                t.expect(FakeClaude.gone(escaped, within: 2), "gone")
            }
        },

        TestCase("E-E4: no variable of a Claude session or of systemd reaches a run, inherited or given (server-utils.test.ts:798)") { t in
            // theirs: packages/adapter-utils/src/server-utils.test.ts › runChildProcess › strips systemd service-manager vars (NOTIFY_SOCKET/LISTEN_FDS/LISTEN_PID/LISTEN_FDNAMES) from both inherited and caller-supplied env
            let names = ["NOTIFY_SOCKET", "LISTEN_FDS", "LISTEN_PID", "LISTEN_FDNAMES", "CLAUDECODE", "CLAUDE_CODE_ENTRYPOINT", "CLAUDE_CODE_SESSION",
                         "CLAUDE_CODE_PARENT_SESSION", "CLAUDE_CODE_CHILD_SESSION", "CLAUDE_CODE_MESSAGING_TOKEN", "CLAUDE_CODE_SESSION_ID",
                         "CLAUDE_CODE_SESSION_ATTENDED", "CLAUDE_CODE_MESSAGING_SOCKET", "CLAUDE_CODE_BRIDGE_SESSION_ID", "CLAUDE_CODE_CHILD_NOTES_DIR",
                         "CLAUDE_CODE_EXECPATH", "CLAUDE_PID"]
            for name in names { setenv(name, "inherited", 1) }
            defer { for name in names { unsetenv(name) } }
            with { folder in
                let out = try? LiveTaskProcess().run(
                    TaskInvocation(tool: "/usr/bin/env", arguments: [], directory: folder,
                                   environment: Dictionary(uniqueKeysWithValues: names.map { ($0, .some("given")) }).merging(["KEPT": "1", "HOME": nil]) { $1 },
                                   input: Data()), deadline: 10) { _ in false }
                let keys = Set((out?.stdout ?? "").split(separator: "\n").compactMap { $0.split(separator: "=").first.map(String.init) })
                for name in names { t.expect(!keys.contains(name), "\(name) leaked") }
                t.expect(keys.contains("KEPT") && keys.contains("PATH"), "the rest is there")
                t.expect(!keys.contains("HOME"), "nil takes one away")
                t.expect(keys.contains(RunEnvironment.mark), "its own mark")
                // The same from the runner.
                let r = FakeClaude.run(folder, "env > '\(folder)/env'\n" + finished)
                t.expectEqual(r.outcome, .pass)
                let env = (try? String(contentsOfFile: folder + "/env", encoding: .utf8)) ?? ""
                t.expect(!env.contains("inherited"), env.split(separator: "\n").filter { $0.contains("inherited") }.joined(separator: " "))
            }
        },

        TestCase("E-E15: what is left in the group after the last word and the exit is stopped, and said (server-utils.test.ts:969)") { t in
            // theirs: packages/adapter-utils/src/server-utils.test.ts › runChildProcess › cleans up a lingering process group after terminal output and child exit
            with { folder in
                let begin = Date()
                let r = FakeClaude.run(folder, "sleep 60 & echo $! > '\(folder)/child'\n" + finished)
                t.expectEqual(r.outcome, .pass, "the run is done: \(r.failure?.detail ?? "")")
                t.expectEqual(r.run?.cleanup?.afterResult, true)
                t.expectEqual(r.run?.cleanup?.stopped, ["sleep"], "the row says what was stopped")
                t.expect(Date().timeIntervalSince(begin) < 4, "not an hour: \(Date().timeIntervalSince(begin))")
                t.expect(FakeClaude.pid(folder + "/child").map { FakeClaude.gone($0, within: 1) } == true, "gone")
            }
        },

        TestCase("E-E15: one that stays after its last word is stopped, and its answer stands (server-utils.test.ts:1017)") { t in
            // theirs: packages/adapter-utils/src/server-utils.test.ts › runChildProcess › cleans up a still-running child after terminal output
            with { folder in
                let r = FakeClaude.run(folder, finished + "\nsleep 60")
                t.expectEqual(r.outcome, .pass, r.failure?.detail ?? "")
                t.expectEqual(r.run?.signal, "SIGTERM")
                t.expectEqual(r.run?.cleanup?.afterResult, true)
                let stubborn = FakeClaude.run(folder, "trap '' TERM\n" + finished + "\nwhile :; do sleep 0.1; done")
                t.expectEqual(stubborn.outcome, .pass)
                t.expectEqual(stubborn.run?.cleanup?.killed, true)
            }
        },

        TestCase("E-E15: noise is no last word, and a turn after one takes it back (server-utils.test.ts:1058, adapted)") { t in
            // theirs: packages/adapter-utils/src/server-utils.test.ts › runChildProcess › does not clean up noisy runs that have no terminal output
            // Theirs waits for the pipes of a child whose parent has gone, with
            // no end. Here a run with no process of its own is over: it can say
            // nothing more. While its process lives, noise stops nothing.
            with { folder in
                let begin = Date()
                let alive = FakeClaude.run(folder, "(for i in 1 2 3 4 5 6 7 8 9 10 11 12; do echo noise; sleep 0.1; done) &\nsleep 1.2\n" + finished)
                t.expectEqual(alive.outcome, .pass)
                t.expect(Date().timeIntervalSince(begin) >= 1.2, "waited for")
                t.expectNil(alive.run?.cleanup, "nothing was stopped")
                let orphan = FakeClaude.run(folder, "(while :; do echo noise; sleep 0.05; done) & echo $! > '\(folder)/noise'\nsleep 0.05")
                t.expectEqual(orphan.failure?.code, .noResult)
                t.expectEqual(orphan.run?.cleanup?.afterResult, false)
                t.expect(FakeClaude.pid(folder + "/noise").map { FakeClaude.gone($0, within: 1) } == true, "gone")
                let twice = FakeClaude.run(folder, finished + "\n" + FakeClaude.say(FakeClaude.assistant("Back.", id: "m2")) + "\nsleep 0.8\n"
                                           + FakeClaude.say(FakeClaude.result("Done twice.")))
                t.expectEqual(twice.text, "Done twice.", "a turn after the result is not cut")
                t.expectNil(twice.run?.cleanup)
            }
        },

        TestCase("E-E27, E-F9: dead by each signal, before its last word and after") { t in
            with { folder in
                for (name, code) in [("HUP", "SIGHUP"), ("INT", "SIGINT"), ("QUIT", "SIGQUIT"), ("ABRT", "SIGABRT"), ("KILL", "SIGKILL"),
                                     ("SEGV", "SIGSEGV"), ("TERM", "SIGTERM"), ("PIPE", "SIGPIPE")] {
                    let r = FakeClaude.run(folder, "ulimit -c 0\n" + FakeClaude.say(FakeClaude.opening()) + "\nkill -\(name) $$\nsleep 5")
                    t.expectEqual(r.outcome, .fail, name)
                    t.expectEqual(r.failure?.code, .killed, name)
                    t.expectEqual(r.failure?.cause, "signal_\(code)", name)
                    t.expectEqual(r.run?.signal, code, name)
                    t.expect(r.failure?.detail.contains(code) == true, r.failure?.detail ?? "")
                }
                let after = FakeClaude.run(folder, finished + "\nkill -KILL $$")
                t.expectEqual(after.outcome, .pass, "killed after its last word")
                let exit = FakeClaude.run(folder, FakeClaude.say(FakeClaude.opening()) + "\nexit 137")
                t.expectEqual(exit.failure?.cause, "exit_code_137", "a shell's 137 is an exit")
                let success = FakeClaude.run(folder, finished + "\necho 'hook: 401 Unauthorized' >&2\nexit 1")
                t.expectEqual(success.outcome, .pass, "a success with a non-zero exit")
            }
        },

        TestCase("E-E16: 500 MB of output are read in little memory, the last bytes kept, the answer found") { t in
            with { folder in
                let before = rss()
                final class Peak: @unchecked Sendable { var bytes = 0 }
                let peak = Peak()
                let done = DispatchSemaphore(value: 0)
                let watch = Thread {
                    while done.wait(timeout: .now() + 0.05) == .timedOut { peak.bytes = max(peak.bytes, rss()) }
                }
                watch.start()
                let r = FakeClaude.run(folder, "head -c 500000000 /dev/zero | tr '\\0' 'a' | fold -w 1000000\necho\n" + finished, deadline: 180)
                done.signal()
                t.expectEqual(r.outcome, .pass, r.failure?.detail ?? "")
                t.expect(peak.bytes - before < 100 << 20, "\((peak.bytes - before) >> 20) MB more at the peak")
                let one = FakeClaude.run(folder, "head -c 60000000 /dev/zero | tr '\\0' 'b'\necho\n" + finished, deadline: 60)
                t.expectEqual(one.outcome, .pass, "a line of 60 MB is dropped whole, and the stream goes on")
            }
        },

        TestCase("E-M7: neither output nor work for the limit and it is stopped; silent work is not") { t in
            with { folder in
                let limits = RunLimits(grace: 1, terminalGrace: 0.3, inactivity: 1.2, sampleEvery: 0.3)
                let begin = Date()
                let stuck = FakeClaude.run(folder, FakeClaude.say(FakeClaude.opening()) + "\nsleep 60", limits: limits)
                t.expectEqual(stuck.failure?.code, .inactivity)
                t.expectEqual(stuck.outcome, .cantTell)
                t.expect(Date().timeIntervalSince(begin) < 6, "\(Date().timeIntervalSince(begin))")
                let busy = FakeClaude.run(folder, FakeClaude.say(FakeClaude.opening()) + "\nend=$(( $(date +%s) + 4 )); while [ $(date +%s) -lt $end ]; do :; done\n" + finished,
                                          limits: limits)
                t.expectEqual(busy.outcome, .pass, "it computed, silent, for longer than the limit: \(busy.failure?.detail ?? "")")
                // A task that waits on something elsewhere says so.
                let claude = FakeClaude.write(in: folder, "sleep 2\n" + finished)
                var waits = TaskSpec(id: "t1", adapter: .claude, folder: folder + "/work", instructions: "x", inactivitySeconds: 0)
                t.expectEqual(TaskRunner.run(waits, process: LiveTaskProcess(), claude: claude, home: "/home/dev", limits: limits).outcome, .pass, "0 is never")
                waits.inactivitySeconds = 60
                t.expectEqual(TaskRunner.run(waits, process: LiveTaskProcess(), claude: claude, home: "/home/dev", limits: limits).outcome, .pass, "its own, over the executor's")
                let off = FakeClaude.run(folder, "sleep 2\n" + finished, limits: RunLimits(grace: 1, terminalGrace: 0.3, inactivity: nil))
                t.expectEqual(off.outcome, .pass, "nil is off")
            }
        },

        TestCase("A budget passed stops it whole; a tool that cannot be started says why") { t in
            with { folder in
                let r = FakeClaude.run(folder, FakeClaude.say(FakeClaude.assistant("a")) + "\n" + FakeClaude.say(FakeClaude.assistant("b", id: "m2"))
                                       + "\n(trap '' TERM; sleep 60) & echo $! > '\(folder)/child'\nsleep 60", budget: 150)
                t.expectEqual(r.failure?.code, .overBudget)
                t.expect(FakeClaude.pid(folder + "/child").map { FakeClaude.gone($0, within: 2) } == true, "its child too")
                let spec = TaskSpec(id: "t1", adapter: .claude, folder: folder + "/work", instructions: "x")
                let none = TaskRunner.run(spec, process: LiveTaskProcess(), claude: folder + "/not-there", home: "/home/dev")
                t.expectEqual(none.failure?.code, .couldNotStart)
                t.expect(none.failure?.detail.contains("No such file") == true, none.failure?.detail ?? "")
                t.expectEqual(none.failure?.cause, "ENOENT", "the code of the error, not its words")
                _ = FileManager.default.createFile(atPath: folder + "/plain", contents: Data("x".utf8), attributes: [.posixPermissions: 0o644])
                t.expectEqual(TaskRunner.run(spec, process: LiveTaskProcess(), claude: folder + "/plain", home: "/home/dev").failure?.cause, "EACCES")
                let command = TaskSpec(id: "t1", adapter: .command, folder: folder + "/work", instructions: "x", command: TaskRunnerSuite.script(in: folder, "bad", "exit 0"))
                _ = FileManager.default.createFile(atPath: folder + "/bad", contents: Data([0x7F, 0x45, 0x4C, 0x46, 0]), attributes: [.posixPermissions: 0o755])
                t.expectEqual(TaskRunner.run(command, process: LiveTaskProcess(), claude: nil, home: "/home/dev").failure?.cause, "ENOEXEC", "a command's too")
                // Instructions nobody reads hold nobody.
                var long = spec
                long.instructions = String(repeating: "word ", count: 200_000)
                let deaf = TaskRunnerSuite.script(in: folder, "deaf", finished)
                t.expectEqual(TaskRunner.run(long, process: LiveTaskProcess(), claude: deaf, home: "/home/dev", deadline: 10,
                                             limits: RunLimits(grace: 1, terminalGrace: 0.3)).outcome, .pass)
            }
        },

        TestCase("E-E14: its leader is reaped last: until nothing of it is left, its number is nobody else's") { t in
            with { folder in
                let seen = Shared()
                let watcher = Thread {
                    guard let leader = FakeClaude.pid(folder + "/leader") else { return }
                    let until = Date().addingTimeInterval(8)
                    while Date() < until, FakeClaude.alive(leader) { usleep(10_000) }
                    usleep(300_000)
                    seen.set(((try? String(contentsOfFile: "/proc/\(leader)/stat", encoding: .utf8)) ?? "gone").contains(") Z "))
                }
                watcher.start()
                let r = FakeClaude.run(folder, "echo $$ > '\(folder)/leader'\nsetsid sh -c 'trap \"\" TERM; echo $$ > \"\(folder)/left\"; while :; do sleep 0.1; done' > /dev/null 2>&1 < /dev/null &\n"
                                       + "sleep 0.3\n" + finished, limits: RunLimits(grace: 1.5, terminalGrace: 1))
                t.expectEqual(r.outcome, .pass)
                t.expectEqual(seen.get, true, "ended and not reaped, while its child is stopped")
                guard let leader = FakeClaude.pid(folder + "/leader"), let left = FakeClaude.pid(folder + "/left") else { return t.fail("not running") }
                t.expect(FakeClaude.gone(left, within: 1), "the child is gone")
                t.expect(!FileManager.default.fileExists(atPath: "/proc/\(leader)"), "and then it was reaped")
            }
        },

        TestCase("E-E14: a stop asked before there is a process starts none; one that reaches the process first is still a stop") { t in
            with { folder in
                let asked = RunSignals()
                asked.ask(SIGTERM)
                let claude = FakeClaude.write(in: folder, finished)
                let spec = TaskSpec(id: "t1", adapter: .claude, folder: folder + "/work", instructions: "x")
                let r = TaskRunner.run(spec, process: LiveTaskProcess(signals: asked), claude: claude, home: "/home/dev")
                t.expectEqual(r.outcome, .cantTell)
                t.expectEqual(r.failure?.cause, "signal_SIGTERM")
                t.expectEqual(FakeClaude.calls(folder), [], "nothing was started")
                // Both are signalled, and the run's own dies before this process hears.
                for (late, outcome) in [(0.2, TaskOutcome.cantTell), (3.0, .fail)] {
                    let signals = RunSignals()
                    let script = FakeClaude.write(in: folder, FakeClaude.say(FakeClaude.opening()) + "\nkill -TERM $$\nsleep 5")
                    Thread { usleep(300_000); Thread.sleep(forTimeInterval: late); signals.ask(SIGTERM) }.start()
                    t.expectEqual(TaskRunner.run(spec, process: LiveTaskProcess(signals: signals), claude: script, home: "/home/dev").outcome, outcome, "\(late) s after")
                }
            }
        },

        TestCase("E-E15: a last word with no newline after it is a last word; half of one is not") { t in
            with { folder in
                let begin = Date()
                let last = FakeClaude.say(FakeClaude.opening()) + "\nprintf '%s' '" + FakeClaude.result("Done.") + "'\nsleep 60"
                let r = FakeClaude.run(folder, last)
                t.expectEqual(r.outcome, .pass, r.failure?.detail ?? "")
                t.expectEqual(r.run?.cleanup?.afterResult, true)
                t.expect(Date().timeIntervalSince(begin) < 5, "\(Date().timeIntervalSince(begin))")
                let half = FakeClaude.run(folder, FakeClaude.say(FakeClaude.opening()) + "\nprintf '%s' '" + FakeClaude.result("Done.").dropLast(30) + "'\nsleep 60", deadline: 1.5)
                t.expectEqual(half.failure?.code, .timeout)
            }
        },

        TestCase("E-M7: printing is life, though no process of it changes; so are writing to disk and starting others") { t in
            with { folder in
                // A sample that counts no processor time: sixty ticks are asked.
                let limits = RunLimits(grace: 1, terminalGrace: 0.3, inactivity: 1.2, sampleEvery: 60)
                func still(_ body: String) -> String {
                    "mkfifo '\(folder)/wait' 2> /dev/null\nexec bash -c 'exec 3<> \"\(folder)/wait\"; for i in 1 2 3 4 5 6 7 8; do read -t 0.4 -u 3; \(body); done; echo \"$0\"' '\(FakeClaude.result("Done."))'"
                }
                t.expectEqual(FakeClaude.run(folder, still(":"), limits: limits).failure?.code, .inactivity, "the same, saying and writing nothing")
                t.expectEqual(FakeClaude.run(folder, still("echo noise"), limits: limits).outcome, .pass, "it printed")
                let others = FakeClaude.run(folder, "for i in 1 2 3 4 5 6; do sleep 0.5; done\n" + finished, limits: limits)
                t.expectEqual(others.outcome, .pass, others.failure?.detail ?? "")
                let disk = FakeClaude.run(folder, still("printf \"%65536s\" x >> \"\(folder)/work/big\""), limits: limits)
                t.expectEqual(disk.outcome, .pass, "it wrote: \(disk.failure?.detail ?? "")")
            }
        },

        TestCase("E-E16: what is kept of the output when nothing is said is its last 4 MB") { t in
            with { folder in
                let out = try? LiveTaskProcess().run(
                    TaskInvocation(tool: "/bin/sh", arguments: ["-c", "head -c 6000000 /dev/zero | tr '\\0' 'a'; printf end"], directory: folder,
                                   environment: [:], input: Data(), limits: RunLimits()), deadline: 30) { _ in false }
                t.expectEqual(out?.stdout.utf8.count, 4 << 20)
                t.expect(out?.stdout.hasSuffix("aend") == true, "its end")
            }
        },

        TestCase("E-E14: a guard dismissed stops nobody; one whose word never comes stops what carries the mark, and not a group that is another's; one that cannot start is said") { t in
            with { folder in
                func sleeper(_ name: String, mark: String?) -> pid_t? {
                    let p = Process()
                    p.executableURL = URL(fileURLWithPath: "/usr/bin/setsid")
                    p.arguments = ["sh", "-c", "echo $$ > '\(folder)/\(name)'; exec sleep 60"]
                    p.environment = ["PATH": "/usr/bin:/bin"].merging(mark.map { ["LAMPBOARD_RUN_MARK": $0] } ?? [:]) { $1 }
                    try? p.run()
                    return FakeClaude.pid(folder + "/" + name)
                }
                func guarded(_ group: pid_t, _ mark: String, word: String?) {
                    let pipe = Pipe()
                    if let word { pipe.fileHandleForWriting.write(Data(word.utf8)) }
                    try? pipe.fileHandleForWriting.close()
                    let fd = dup(pipe.fileHandleForReading.fileDescriptor)
                    defer { close(fd) }
                    RunGuard.watch(group: group, mark: mark, grace: 0.5, input: fd)
                }
                guard let mine = sleeper("mine", mark: "m-1"), let other = sleeper("other", mark: "m-2"), let bare = sleeper("bare", mark: nil) else { return t.fail("not running") }
                guarded(mine, "m-1", word: ".")
                t.expect(FakeClaude.alive(mine), "dismissed")
                guarded(other, "m-1", word: nil)
                t.expect(FakeClaude.alive(other), "a group whose number is another's now is left alone")
                t.expect(FakeClaude.gone(mine, within: 1), "what carries the mark is stopped, wherever it is")
                guarded(bare, "m-1", word: nil)
                t.expect(FakeClaude.alive(bare), "so is one with no mark")
                guarded(other, "m-2", word: "x")
                t.expect(FakeClaude.gone(other, within: 1), "another word is no dismissal")
                kill(bare, SIGKILL)
                let claude = FakeClaude.write(in: folder, finished)
                let spec = TaskSpec(id: "t1", adapter: .claude, folder: folder + "/work", instructions: "x")
                let r = TaskRunner.run(spec, process: LiveTaskProcess(guardian: "/no/such/lampd"), claude: claude, home: "/home/dev", limits: RunLimits(grace: 1, terminalGrace: 0.3))
                t.expectEqual(r.outcome, .pass)
                t.expect(r.run?.notes?.contains { $0.contains("guard could not start (No such file") } == true, "\(r.run?.notes ?? [])")
            }
        },

        // theirs: packages/adapter-utils/src/server-utils.test.ts › runChildProcess › does not crash when the child closes stdin before a delayed write
        TestCase("E-E2: a child that closes its input at once is judged by what it says") { t in
            with { folder in
                let script = TaskRunnerSuite.script(in: folder, "closes", "exec 0<&-\nsleep 0.5\n" + finished)
                var spec = TaskSpec(id: "t1", adapter: .claude, folder: folder + "/work", instructions: String(repeating: "word ", count: 400_000))
                t.expectEqual(TaskRunner.run(spec, process: LiveTaskProcess(), claude: script, home: "/home/dev", limits: RunLimits(grace: 1, terminalGrace: 0.3)).outcome, .pass)
                let dies = TaskRunnerSuite.script(in: folder, "dies", "exec 0<&-\nexit 23")
                spec.id = "t2"
                t.expectEqual(TaskRunner.run(spec, process: LiveTaskProcess(), claude: dies, home: "/home/dev", limits: RunLimits(grace: 1, terminalGrace: 0.3)).failure?.cause, "exit_code_23")
            }
        },

        // theirs: packages/adapter-utils/src/server-utils.test.ts › runChildProcess › waits for onSpawn before sending stdin to the child
        TestCase("E-E2: who it is is written before it reads a word") { t in
            final class Slow: RunOutputTap, @unchecked Sendable {
                let folder: String
                var before: Bool?
                init(_ folder: String) { self.folder = folder }
                func attached() {}
                func began(_ invocation: TaskInvocation, pid: pid_t) {
                    usleep(400_000)
                    before = !FileManager.default.fileExists(atPath: folder + "/stdin.read")
                    t0 = pid
                }
                var t0: pid_t = 0
                func took(_ stream: RunStream, _ bytes: ArraySlice<UInt8>) {}
                func ended(_ stream: RunStream) {}
            }
            with { folder in
                let slow = Slow(folder)
                var live = LiveTaskProcess()
                live.tap = slow
                let claude = TaskRunnerSuite.script(in: folder, "claude", "IFS= read -r first\necho \"$first\" > '\(folder)/stdin.read'\necho $$ > '\(folder)/me'\ncat > /dev/null\n" + finished)
                let spec = TaskSpec(id: "t1", adapter: .claude, folder: folder + "/work", instructions: "Tidy.")
                let r = TaskRunner.run(spec, process: live, claude: claude, home: "/home/dev", limits: RunLimits(grace: 1, terminalGrace: 0.3))
                t.expectEqual(r.outcome, .pass)
                t.expectEqual(slow.before, true, "nothing had been read")
                t.expectEqual(FakeClaude.pid(folder + "/me"), slow.t0)
            }
        },
    ])
}
