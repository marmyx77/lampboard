import Foundation
import LampBoardCore
@testable import LampDKit
import TestKit
#if canImport(Glibc)
import Glibc
#elseif canImport(Musl)
import Musl
#elseif canImport(Darwin)
import Darwin
#endif

/// Stop, with the real `lampd`, a systemd made of two scripts and an agent that is a
/// real process with children. And its rules, with a machine made of lists.
enum StopSuite {

    static let t0 = WorkF.t0

    /// `systemd-run` and `systemctl` as two scripts: a unit is a session with a file;
    /// stopping it is SIGTERM to all of it, as to a control group, then, after `grace`, SIGKILL.
    struct Systemd {
        let home: String
        let grace: Double
        var run: String { home + "/bin/systemd-run" }
        var ctl: String { home + "/bin/systemctl" }

        init(_ p: LampDPaths, grace: Double = 3) {
            home = p.home
            self.grace = grace
            try? FileManager.default.createDirectory(atPath: home + "/bin", withIntermediateDirectories: true)
            try? FileManager.default.createDirectory(atPath: home + "/units", withIntermediateDirectories: true)
            write("systemd-run", """
            while [ $# -gt 0 ] && [ "$1" != "--" ]; do [ "$1" = --unit ] && u="$2"; shift; done; shift
            echo "$u" >> "\(home)/started"
            # What is inherited past the three would keep the caller from seeing this script end.
            for fd in /proc/$$/fd/*; do n="${fd##*/}"; [ "$n" -gt 2 ] 2>/dev/null && [ "$n" -ne 255 ] && eval "exec $n>&-"; done
            setsid bash -c 'echo $$ > "$0"; exec "$@"' "\(home)/units/$u" "$@" > "\(home)/units/$u.log" 2>&1 < /dev/null &
            for i in $(seq 1 200); do [ -s "\(home)/units/$u" ] && exit 0; sleep 0.01; done; exit 1
            """)
            write("systemctl", """
            verb="$2"; u="${@: -1}"; pid="$(cat "\(home)/units/$u" 2>/dev/null)"
            alive() { [ -n "$pid" ] && for s in $(ps -o stat= --sid "$pid" 2>/dev/null); do case "$s" in Z*) ;; *) return 0;; esac; done; return 1; }
            case "$verb" in
            show) if alive; then echo ActiveState=active; else echo ActiveState=inactive; fi;;
            stop) echo "$u" >> "\(home)/stopped"; [ -e "\(home)/refuse-stop" ] && exit 1
              alive || exit 0; for q in $(ps -o pid= --sid "$pid"); do kill -TERM "$q"; done; for i in $(seq 1 \(Int(grace * 20))); do alive || exit 0; sleep 0.05; done
              for q in $(ps -o pid= --sid "$pid"); do kill -KILL "$q"; done; sleep 0.1;;
            esac
            """)
        }

        private func write(_ name: String, _ body: String) {
            let path = home + "/bin/" + name
            try? Data(("#!/bin/bash\n" + body + "\n").utf8).write(to: URL(fileURLWithPath: path))
            chmod(path, 0o755)
        }

        var environment: [String: String] {
            ["LAMPBOARD_HOME": home, "HOME": home, "PATH": home + "/bin:/usr/bin:/bin", "LAMPD_CLAUDE_ENGINE": "cli", "LAMPD_SYSTEMD_RUN": run, "LAMPD_SYSTEMCTL": ctl, "XDG_RUNTIME_DIR": home + "/run"]
        }

        /// The real `lampd`.
        @discardableResult
        func lampd(_ args: String...) -> (code: Int32, out: String, process: Process)? {
            guard let binary = ProcessInfo.processInfo.environment["LAMPD_BIN"], FileManager.default.isExecutableFile(atPath: binary) else { return nil }
            let process = Process()
            process.executableURL = URL(fileURLWithPath: binary)
            process.arguments = args
            process.environment = environment
            // A file, not a pipe: one that two starts at once share an end of is never read to its end.
            let path = home + "/out-\(UUID().uuidString)"
            _ = FileManager.default.createFile(atPath: path, contents: nil)
            guard let out = FileHandle(forWritingAtPath: path) else { return nil }
            process.standardOutput = out
            process.standardError = FileHandle.nullDevice
            guard (try? process.run()) != nil else { return nil }
            process.waitUntilExit()
            return (process.terminationStatus, (try? String(contentsOfFile: path, encoding: .utf8)) ?? "", process)
        }

        func lines(_ name: String) -> [String] {
            ((try? String(contentsOfFile: home + "/" + name, encoding: .utf8)) ?? "").split(separator: "\n").map(String.init)
        }
    }

    /// The sources of a target, by file.
    static func sources(_ target: String) throws -> [String: String] {
        let root = URL(fileURLWithPath: #filePath).deletingLastPathComponent().deletingLastPathComponent().appendingPathComponent(target).path
        let names = FileManager.default.enumerator(atPath: root)?.compactMap { $0 as? String }.filter { $0.hasSuffix(".swift") } ?? []
        guard !names.isEmpty else { throw LampDError.io("no sources at \(root)") }
        return Dictionary(uniqueKeysWithValues: try names.map { ($0, try String(contentsOfFile: root + "/" + $0, encoding: .utf8)) })
    }

    static func alive(_ pid: String) -> Bool {
        guard let n = Int32(pid.trimmingCharacters(in: .whitespacesAndNewlines)), n > 0, kill(n, 0) == 0 else { return false }
        return !WorkChild.dead(Int(n))
    }

    static func wait(_ seconds: Double = 15, _ body: () -> Bool) -> Bool {
        let until = Date().addingTimeInterval(seconds)
        while Date() < until { if body() { return true }; usleep(50_000) }
        return body()
    }

    /// A task whose agent says it works, has a child of its own, and waits; `traps`: it ignores SIGTERM.
    static func task(_ p: LampDPaths, _ systemd: Systemd, _ id: String, traps: Bool = false) -> (file: String, answer: String) {
        let agent = TaskRunnerSuite.script(in: p.home, "agent-\(id)", """
        \(traps ? "trap '' TERM" : "")
        cat > /dev/null
        sleep 300 & echo $! > "\(p.home)/child-\(id)"; echo $$ > "\(p.home)/agent-\(id).pid"
        \(traps ? "for i in $(seq 1 600); do sleep 0.5; done" : "wait")
        """)
        let spec = TaskSpec(id: id, adapter: .command, folder: ExecutorSuite.folder(p), instructions: "Work.", command: agent)
        let file = p.home + "/\(id).json"
        try? TaskContract.encoder.encode(spec).write(to: URL(fileURLWithPath: file))
        return (file, p.home + "/agent-\(id).pid")
    }

    static let suite = TestSuite("lampd: Stop", [

        TestCase("a run stopped in the middle of a tool, by the real lampd: written first, no child left, cancelled by you") { t in
            WorkF.with(t) { p in
                let systemd = Systemd(p)
                let q = LampDPaths.current(environment: systemd.environment)
                let (file, pidFile) = task(p, systemd, "t1")
                guard let started = systemd.lampd("task", "start", "--spec", file) else { return }
                t.expectEqual(started.code, 0, started.out)
                t.expect(wait { FileManager.default.fileExists(atPath: pidFile) }, "the agent works")
                let child = (try? String(contentsOfFile: p.home + "/child-t1", encoding: .utf8)) ?? "", agent = (try? String(contentsOfFile: pidFile, encoding: .utf8)) ?? ""
                t.expect(alive(child) && alive(agent), "it and its child")
                let said = systemd.lampd("task", "stop", "--id", "t1", "--reason", "enough")
                t.expectEqual(said?.code, 0, said?.out ?? ""); t.expectEqual(said?.out, "t1#1 is stopped: nothing of it is alive\n")
                t.expect(!alive(child) && !alive(agent), "nothing of it is left")
                let run = RunSuite.get(q, "t1#1")
                t.expectEqual(run?.state, .cancelled); t.expectEqual(run?.stopSource, "operator"); t.expectEqual(run?.stopReason, "enough"); t.expectEqual(run?.stopBy, "lampd task stop")
                let trail = RunSuite.trail(q, "t1#1")
                t.expectEqual(Array(trail.suffix(3)), ["running>stopping stop", "stopping>settling exited", "settling>cancelled cancel"], "ended by its own exec: \(trail)")
                t.expectEqual(RunSuite.events(q, "t1#1").filter { $0.kind == "run.stop_asked" }.map { RunSuite.text($0.payload, "reason") }, ["enough"])
                // Stopped, and swept: nothing starts it again but the person.
                _ = systemd.lampd("round"); _ = systemd.lampd("round")
                t.expectEqual(systemd.lines("started").count, 1)
                t.expectEqual(systemd.lampd("task", "stop", "--id", "t1")?.out, "t1#1 had ended: cancelled\n")
                t.expectEqual(ExecutorSuite.task(q, "t1")?.status, .suspended)
            }
        },

        TestCase("two Stops at once, as from two phones: one request, both told when it is gone; an agent that ignores SIGTERM is killed, and only then done") { t in
            WorkF.with(t) { p in
                let systemd = Systemd(p, grace: 1.5)
                let q = LampDPaths.current(environment: systemd.environment)
                let (file, pidFile) = task(p, systemd, "t1", traps: true)
                guard systemd.lampd("task", "start", "--spec", file) != nil else { return }
                t.expect(wait { FileManager.default.fileExists(atPath: pidFile) }, "the agent works")
                var out = [String](repeating: "", count: 2)
                let lock = NSLock()
                DispatchQueue.concurrentPerform(iterations: 2) { i in
                    let said = systemd.lampd("task", "stop", "--id", "t1", "--reason", "phone \(i)")?.out ?? ""
                    lock.lock(); out[i] = said; lock.unlock()
                }
                t.expectEqual(out, Array(repeating: "t1#1 is stopped: nothing of it is alive\n", count: 2))
                t.expect(!alive((try? String(contentsOfFile: p.home + "/child-t1", encoding: .utf8)) ?? ""), "its child too")
                t.expectEqual(RunSuite.get(q, "t1#1")?.state, .cancelled)
                t.expectEqual(RunSuite.events(q, "t1#1").filter { $0.kind == "run.stop_asked" }.count, 1, "asked once")
                t.expectEqual(RunSuite.trail(q, "t1#1").filter { $0.hasSuffix("cancel") || $0.hasSuffix("proven_dead") }.count, 1, "one end: \(RunSuite.trail(q, "t1#1"))")
            }
        },

        TestCase("a Stop that fails keeps what was asked and the process, says «not proven», and a later one succeeds") { t in
            WorkF.with(t) { p in
                let m = RunSuite.launched(p)
                _ = m.executor.claim(id: "t1", run: 1, now: t0 + 5)
                m.control.stopping = { _ in false }
                var clock = t0 + 10
                let first = m.executor.stop(id: "t1", RunSuite.stop(), now: { clock }, patience: 3) { clock += 1 }
                t.expectEqual(first, .pending("t1#1")); t.expectEqual(first.exitCode, 3)
                t.expectEqual(RunSuite.get(p, "t1#1")?.state, .stopping, "never cancelled on a guess")
                t.expectEqual(RunSuite.get(p, "t1#1")?.stopRequestedAt, t0 + 10)
                t.expectEqual(m.executor.reap(now: clock), [], "and the sweep does not guess either")
                // No systemd to ask: still not a proof.
                m.control.other = .unknown
                t.expectEqual(m.executor.stop(id: "t1", RunSuite.stop(), now: { clock }, patience: 1) { clock += 1 }, .pending("t1#1"))
                m.control.other = .inactive
                t.expectEqual(m.executor.stop(id: "t1", RunSuite.stop(.user, "you", "another reason"), now: { clock }, patience: 0) { }, .done("t1#1"))
                let run = RunSuite.get(p, "t1#1")
                t.expectEqual(run?.state, .cancelled); t.expectEqual(run?.stopReason, "enough", "the first that was asked is the one kept"); t.expectEqual(run?.stopRequestedAt, t0 + 10)
                t.expectEqual(m.control.stops.count, 3)
                t.expectEqual(ExecutorSuite.task(p, "t1")?.reason, "stopped by you")
            }
        },

        TestCase("its own exec wrote the end and something of its unit is still there: not proven yet, and done when it is not") { t in
            WorkF.with(t) { p in
                guard let (m, run, record) = RunSuite.running(p, t) else { return }
                let result = RunSuite.result(p, ExecutorSuite.answer("t1", outcome: "fail", failure: WorkF.busy))
                var clock = t0 + 10
                let first = m.executor.stop(id: "t1", RunSuite.stop(), now: { clock }, patience: 3) {
                    clock += 1
                    if RunSuite.get(p, run.id)?.state == .stopping { m.executor.finish(run, record, result, now: clock) }
                }
                t.expectEqual(RunSuite.get(p, run.id)?.state, .cancelled, "its end is written"); t.expectEqual(first, .pending("t1#1"))
                clock = t0 + 100
                guard let (n, _, _) = { () -> (Machine, Engine.Run, TaskRecord)? in
                    _ = m.executor.start(RunSuite.spec(p, "t2"), origin: .person, now: t0)
                    return m.executor.claim(id: "t2", run: 1, now: t0 + 5).map { (m, $0.0, $0.1) }
                }() else { return t.fail("not claimed") }
                t.expectEqual(n.executor.stop(id: "t2", RunSuite.stop(), now: { clock }, patience: 5) { clock += 1; n.control.other = .inactive }, .done("t2#1"))
            }
        },

        TestCase("a run that had not started is stopped with nothing to kill, and its wakes wait for the person") { t in
            WorkF.with(t) { p in
                WorkF.shop(p)
                let m = Machine(p)
                WorkF.item(p, "b1", at: t0)
                m.look(t0 + 1)
                let team = TeamsConfig.load(p.teamsFile).projects["shop"]!
                let pass = try WakeDesk(paths: p).pass(TeamWaker.role(p, .init(project: "shop", role: "ceo"), team: team, now: t0 + 61), now: t0 + 61)
                guard let id = pass.run, let execution = m.executor.openExecution(project: "shop", role: "ceo") else { return t.fail("not queued") }
                t.expectEqual(m.executor.stop(id: execution, RunSuite.stop(), now: { t0 + 62 }), .never(id))
                t.expectEqual(RunSuite.get(p, id)?.state, .cancelled); t.expectEqual(RunSuite.get(p, id)?.endedAt, t0 + 62); t.expectEqual(RunSuite.get(p, id)?.workStarted, false)
                t.expectEqual(m.control.stops, [], "no unit")
                m.look(t0 + 1000)
                t.expectEqual(m.said(), ["item_blocked:b1 held(stopped_by_person)"])
                t.expectEqual(m.launcher.units.count, 0, "X3: what the person stopped is not taken up by itself")
                _ = TeamCommand.queueWake(paths: p, project: "shop", role: nil, now: t0 + 1100)
                m.look(t0 + 1101)
                t.expectEqual(m.launcher.units.count, 1, "until they say so")
                t.expect(m.run(t0 + 1110)?.contains("b1") == true, "with what it waited for")
                t.expectEqual(m.executor.stop(id: "nobody", RunSuite.stop(), now: { t0 }), .nothing("no run of nobody is open"))
            }
        },

        TestCase("X1: one role stopped while it works: the wake it had read waits for the person; the other roles go on") { t in
            WorkF.with(t) { p in
                let m = WorkSuite.woken(p, t)
                _ = m.run(t0 + 70) {
                    let execution = m.executor.openExecution(project: "shop", role: "ceo")!
                    m.control.stopping = { _ in true }
                    var clock = t0 + 75
                    t.expectEqual(m.executor.stop(id: execution, RunSuite.stop(), now: { clock }, patience: 1) { clock += 1 }, .pending(m.runs()[0].id), "its process is there until it is not")
                    t.expectEqual(m.states(), ["stopping"])
                }
                t.expectEqual(m.states(), ["cancelled"])
                m.look(t0 + 600)
                t.expectEqual(m.said(), ["item_blocked:b1 held(stopped_by_person)"]); t.expectEqual(m.launcher.units.count, 1)
                t.expectEqual(m.executor.start(RunSuite.spec(p, "other"), origin: .person, now: t0 + 601), .launched(run: 1, unit: "lampboard-task-other"))
            }
        },
    ])

    typealias Machine = WorkF.Machine
}
