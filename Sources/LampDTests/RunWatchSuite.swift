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

/// Whose a process is (E-E18), and a run that closed its work and then wrote
/// nothing (E-M3): Paperclip's cases of
/// server/src/services/controller-process-identity.test.ts,
/// controller-process-space-identity.test.ts and
/// server/src/modules/active-run-watchdog/adapters/process.test.ts and
/// application/use-cases.test.ts at dadbc495; and what a recorder leaves in the
/// store.
enum RunWatchSuite {

    static let t0 = Date(timeIntervalSince1970: 1_800_000_000)
    static let boot = "00000000-0000-4000-8000-000000000001"
    static let space = boot + "/pid:[42]"

    static func run(pid: Int? = 4242, pgid: Int? = nil, state: RunState = .running) -> Engine.Run {
        var run = Engine.Run(execution: "t1", n: 1, state: state, unit: "u", account: "a", at: t0)
        run.pid = pid
        run.pgid = pgid
        run.processStart = "77 pid:[42] \(boot)"
        return run
    }

    /// The machine as a list of answers, the calls written down.
    final class Fake {
        var alive: [Bool] = [], group: [Bool] = [], verdict = RunIdentity.Verdict.alive
        var fails = false
        var calls: [String] = []
        func next(_ answers: inout [Bool]) -> Bool { answers.count > 1 ? answers.removeFirst() : answers.first ?? false }
        var cleanup: RunProcessCleanup {
            RunProcessCleanup(alive: { self.calls.append("pid \($0)"); return self.next(&self.alive) },
                              groupAlive: { self.calls.append("group \($0)"); return self.next(&self.group) },
                              identify: { _ in self.verdict },
                              terminate: { pid, group in
                                  self.calls.append("end \(pid) \(group.map { "\($0)" } ?? "-")")
                                  if self.fails { throw LampDError.io("kill failed") }
                              })
        }
    }

    static let suite = TestSuite("lampd: whose a process is, and a run folded", [

        // MARK: E-E18

        TestCase("controller-process-space-identity.test.ts:25 — another boot is proof, another namespace is none, what cannot be read proves nothing") { t in
            func verdict(_ recorded: String?, _ here: String?, exists: Bool = true, start: String? = "77") -> RunIdentity.Verdict {
                RunIdentity(pid: 4242, start: "77", space: recorded).verdict(.init(space: here, exists: { _ in exists }, start: { _ in start }))
            }
            let otherBoot = "00000000-0000-4000-8000-000000000002/pid:[42]"
            t.expectEqual(verdict(space, space), .alive)
            t.expectEqual(verdict(space, otherBoot), .dead, "the machine restarted, though somebody has the number")
            t.expectEqual(verdict(space, boot + "/pid:[43]"), .unsure, "another namespace")
            t.expectEqual(verdict(space, boot + "/pid:[43]", exists: false), .unsure, "and a number nobody has here says nothing of there")
            for unknown in [nil, "", "unknown", boot, boot + "/", "/pid:[42]"] {
                t.expectEqual(verdict(unknown, space, exists: false), .unsure, ":57 — recorded \(unknown ?? "nil")")
                t.expectEqual(verdict(space, unknown, exists: false), .unsure, ":57 — here \(unknown ?? "nil")")
            }
            t.expectEqual(verdict(space, space, exists: false), .dead, "nobody has the number")
            t.expectEqual(verdict(space, space, start: "78"), .dead, "somebody else has it: a tick is enough, the kernel's own")
            t.expectEqual(verdict(space, space, start: nil), .unsure, "it lives, and when it began cannot be read")
            t.expectEqual(RunIdentity(pid: 4242, start: nil, space: space).verdict(.init(space: space, exists: { _ in true }, start: { _ in "77" })), .unsure,
                          "a number with no start, alive, is ambiguous")
            t.expectEqual(RunIdentity(pid: 0, start: "77", space: space).verdict(.init(space: space, exists: { _ in false }, start: { _ in nil })), .unsure)
        },

        TestCase("A run's row names its process, or nobody") { t in
            t.expectEqual(RunIdentity(run()), RunIdentity(pid: 4242, start: "77", space: space))
            t.expectEqual(RunIdentity(run(pid: nil, pgid: 9))?.pid, 9)
            t.expectNil(RunIdentity(run(pid: nil)))
            t.expectNil(RunIdentity(run(pid: 0)))
            t.expectNil(RunIdentity(run(pid: Int(Int32.max) + 1)))
            var bare = run()
            bare.processStart = "77"
            t.expectNil(RunIdentity(bare)?.space, "no namespace, no space: nothing is proved")
            bare.processStart = "77 pid:[42]"
            t.expectNil(RunIdentity(bare)?.space, "nor with no boot")
            t.expectEqual(RunIdentity(bare)?.verdict(.init(space: space, exists: { _ in false }, start: { _ in nil })), .unsure)
            bare.processStart = nil
            t.expectNil(RunIdentity(bare)?.start)
            t.expectNil(RunIdentity(pid: 1, start: nil, space: space).column)
        },

        TestCase("controller-process-space-identity.test.ts:38 — the kernel's own words make the space, or nothing does") { t in
            t.expectEqual(RunIdentity.space(boot: boot.uppercased() + "\n", namespace: "pid:[42]"), space)
            t.expectNil(RunIdentity.space(boot: "not-a-kernel-uuid", namespace: "pid:[42]"))
            t.expectNil(RunIdentity.space(boot: nil, namespace: "pid:[42]"))
            t.expectNil(RunIdentity.space(boot: boot, namespace: ""))
            t.expectNil(RunIdentity.space(boot: boot, namespace: nil))
            t.expectNotNil(RunIdentity.spaceNow(), "this machine's")
            t.expectEqual(RunIdentity.spaceNow(), RunIdentity.spaceNow())
        },

        TestCase("controller-process-identity.test.ts:33, :42, :50 — a live process is itself, another account's is there, one that ended is not") { t in
            t.expect(RunIdentity.exists(1), ":33 — number 1 is somebody's, though it may not be signalled")
            let child = try! RunSpawn.start("/bin/sleep", ["60"], directory: "/", environment: [:])
            let who = RunIdentity.of(child.pid)
            t.expectNotNil(who.start)
            t.expectEqual(who.verdict(), .alive)
            t.expectEqual(RunIdentity(pid: child.pid, start: "1", space: who.space).verdict(), .dead, ":50 — the number is another's")
            kill(child.pid, SIGKILL)
            t.expect(RunLogWriterSuite.until(5) { child.reap() != nil }, "reaped")
            t.expect(!RunIdentity.exists(child.pid), ":42")
            t.expectEqual(who.verdict(), .dead)
            for fd in [child.input, child.output, child.errors] { close(fd) }
            t.expectEqual(RunIdentity.start(stat: "1 (a) b) S 0 1 1 0 -1 4194560 1 2 3 4 5 6 7 8 20 0 1 0 987 1 2"), "987", "a name with a parenthesis")
            t.expectNil(RunIdentity.start(stat: "1 (a) S 0"))
        },

        // MARK: E-M3, the process

        TestCase("process.test.ts:39, :145 — no process that can be named: nothing is asked of the machine") { t in
            for (pid, group) in [(nil, nil), (0, nil), (-7, nil), (nil, 0), (nil, -7), (Int(Int32.max) + 1, nil)] as [(Int?, Int?)] {
                let fake = Fake()
                fake.alive = [true]
                t.expectEqual(fake.cleanup.clean(run(pid: pid, pgid: group)), .noProcess, "\(String(describing: pid)) \(String(describing: group))")
                t.expectEqual(fake.calls, [])
            }
        },

        TestCase("process.test.ts:52 — not running: nothing is signalled") { t in
            let fake = Fake()
            fake.alive = [false]
            fake.group = [false]
            t.expectEqual(fake.cleanup.clean(run()), .notRunning)
            t.expectEqual(fake.cleanup.clean(run(pgid: 4242)), .notRunning)
            t.expect(!fake.calls.contains { $0.hasPrefix("end") }, "\(fake.calls)")
        },

        TestCase("process.test.ts:74, :97, :120 — ended; still there; the signal failed; the group alone") { t in
            let ended = Fake()
            ended.alive = [true, false]
            t.expectEqual(ended.cleanup.clean(run()), .terminated)
            t.expectEqual(ended.calls.filter { $0.hasPrefix("end") }, ["end 4242 -"], "once")
            let stays = Fake()
            stays.alive = [true]
            t.expectEqual(stays.cleanup.clean(run()), .stillRunning)
            let child = Fake()
            child.alive = [true, false]
            child.group = [true]
            t.expectEqual(child.cleanup.clean(run(pgid: 4242)), .stillRunning, "its leader ended and its group did not")
            let failed = Fake()
            failed.alive = [true]
            failed.fails = true
            t.expectEqual(failed.cleanup.clean(run()), .failed("kill failed"))
            let group = Fake()
            group.group = [true, false]
            t.expectEqual(group.cleanup.clean(run(pid: nil, pgid: 4242)), .terminated)
            t.expectEqual(group.calls.filter { $0.hasPrefix("end") }, ["end 4242 4242"])
        },

        TestCase("A process that is not proved to be the run's is never signalled (ours)") { t in
            for verdict in [RunIdentity.Verdict.unsure, .dead] {
                let fake = Fake()
                fake.alive = [true]
                fake.group = [true]
                fake.verdict = verdict
                t.expectEqual(fake.cleanup.clean(run(pgid: 4242)), .notProved, verdict.rawValue)
                t.expect(!fake.calls.contains { $0.hasPrefix("end") }, verdict.rawValue)
            }
            let taken = Fake()
            taken.alive = [true]
            taken.verdict = .dead
            t.expectEqual(taken.cleanup.clean(run()), .notRunning, "the number is somebody else's: the run's process is gone")
            t.expect(!taken.calls.contains { $0.hasPrefix("end") }, "\(taken.calls)")
        },

        TestCase("The real thing: a group with a child that ignores SIGTERM is gone, and another's is not touched") { t in
            let folder = FakeClaude.folder()
            defer { try? FileManager.default.removeItem(atPath: folder) }
            let stubborn = TaskRunnerSuite.script(in: folder, "stubborn", "trap '' TERM\n(trap '' TERM; sleep 60) &\necho ready > '\(folder)/ready'\nwhile :; do sleep 0.1; done")
            let child = try! RunSpawn.start(stubborn, [], directory: folder, environment: ["PATH": "/usr/bin:/bin"])
            let other = try! RunSpawn.start("/bin/sleep", ["60"], directory: "/", environment: [:])
            defer {
                kill(other.pid, SIGKILL)
                _ = RunLogWriterSuite.until(5) { other.reap() != nil }
                for fd in [child.input, child.output, child.errors, other.input, other.output, other.errors] { close(fd) }
            }
            _ = RunLogWriterSuite.until(5) { FileManager.default.fileExists(atPath: folder + "/ready") }
            var row = run(pid: Int(child.pid), pgid: Int(child.pid))
            let who = RunIdentity.of(child.pid)
            row.processStart = who.column
            t.expectEqual(RunIdentity(row), who, "a row's columns are the process")
            // Its parent here reaps it, as systemd would.
            let reaper = Thread { while child.reap() == nil { usleep(10_000) } }
            reaper.start()
            t.expectEqual(RunProcessCleanup.live(grace: 0.5).clean(row), .terminated)
            t.expect(!RunIdentity.exists(-child.pid), "the whole group")
            t.expect(RunIdentity.exists(other.pid), "and nothing else")
        },

        // MARK: E-M3, the fold

        TestCase("use-cases.test.ts:177 — a run that is being settled is left alone, and so is its process") { t in
            let fake = Fake()
            fake.alive = [true, false]
            var settled = 0
            let fold = RunFold(cleanup: fake.cleanup, settling: { $0.id == "t1#1" }, settle: { _, _ in settled += 1; return true })
            t.expectEqual(fold.fold(run(), now: t0), .stale(retryAt: nil))
            t.expectEqual(fake.calls, [])
            t.expectEqual(settled, 0)
        },

        TestCase("use-cases.test.ts:198, :235 — the process first, then the end; an end somebody else wrote is theirs") { t in
            let fake = Fake()
            fake.alive = [true, false]
            let fold = RunFold(cleanup: fake.cleanup, settling: { _ in false }, settle: { _, cleanup in fake.calls.append("settle \(cleanup)"); return true })
            t.expectEqual(fold.fold(run(), now: t0), .folded)
            t.expectEqual(fake.calls.suffix(2), ["pid 4242", "settle terminated"])
            t.expectEqual(fake.calls.filter { $0.hasPrefix("end") }.count, 1)
            let lost = Fake()
            lost.alive = [true, false]
            t.expectEqual(RunFold(cleanup: lost.cleanup, settling: { _ in false }, settle: { _, _ in false }).fold(run(), now: t0), .stale(retryAt: nil), ":235")
        },

        TestCase("A process that does not end is looked at again in thirty seconds, and the run is not called ended") { t in
            for (outcome, retry) in [("still", t0 + 30), ("failed", nil), ("unproved", nil)] as [(String, Date?)] {
                let fake = Fake()
                fake.alive = [true]
                fake.fails = outcome == "failed"
                fake.verdict = outcome == "unproved" ? .unsure : .alive
                var settled = 0
                let fold = RunFold(cleanup: fake.cleanup, settling: { _ in false }, settle: { _, _ in settled += 1; return true })
                t.expectEqual(fold.fold(run(), now: t0), .stale(retryAt: retry), outcome)
                t.expectEqual(settled, 0, outcome)
            }
        },

        TestCase("use-cases.test.ts:464, :526 — of the silent runs, those waited for are left, those that closed their own work are folded, no other is") { t in
            let fake = Fake()
            fake.alive = [false]
            let fold = RunFold(cleanup: fake.cleanup, settling: { _ in false }, settle: { _, _ in true })
            func candidate(_ seconds: Int = 900, waits: Bool = false, work: WorkState? = .done, recovery: Bool = false, own: Bool = true) -> RunFold.Candidate {
                RunFold.Candidate(run: run(), quiet: .init(level: .critical, seconds: seconds), standing: .init(snoozedUntil: waits ? t0 + 60 : nil), work: work,
                                  recoveryOrigin: recovery, closedByThisRun: own)
            }
            t.expectEqual(fold.scan([candidate()], now: t0), .init(scanned: 1, folded: 1), ":526")
            t.expectEqual(fold.scan([candidate(waits: true)], now: t0), .init(scanned: 1, snoozed: 1), ":464")
            t.expectEqual(fold.scan([candidate(own: false)], now: t0), .init(scanned: 1, skipped: 1))
            t.expectEqual(fold.scan([candidate(work: .inProgress)], now: t0), .init(scanned: 1, skipped: 1))
            t.expectEqual(fold.scan([candidate(work: nil)], now: t0), .init(scanned: 1, skipped: 1))
            t.expectEqual(fold.scan([candidate(recovery: true)], now: t0), .init(scanned: 1, skipped: 1))
            t.expectEqual(fold.scan([candidate(299)], now: t0), .init(), "not silent yet")
            t.expectEqual(fold.scan([candidate(300)], now: t0).folded, 1)
            t.expectEqual(fold.scan([candidate(work: .cancelled)], now: t0).folded, 1)
        },

        TestCase("Its end in the store: succeeded, with its events, once; a run that moved meanwhile is not touched") { t in
            RunLogWriterSuite.with { paths, _ in
                let store = try! Store.open(paths)
                try! store.write { tx in
                    try tx.write(StoreChild.task("t1"))
                    try tx.write(StoreChild.run("t1"), by: "test")
                }
                func now() -> Engine.Run { try! store.read { try $0.get(Engine.Run.self, "t1#1")! } }
                let seen = now()
                t.expect(RunFold.settle(in: store, seen, closed: "item-1", cleanup: .terminated), "folded, not failed")
                t.expectEqual(now().state, .succeeded)
                t.expectEqual(now().cause, "source_resolved")
                t.expectEqual(now().outcome, .pass)
                t.expectNotNil(now().endedAt)
                let events = try! store.read { try $0.all(Engine.RunEvent.self, where: "run = 't1#1' AND by = 'fold'", order: "seq") }
                t.expectEqual(events.count, 2, "settling, and then its end")
                _ = try? store.flush()
                t.expectEqual(TaskLedger(paths: paths).files().lastRun("t1")?.phase, .finished, "an older lampd reads it")
                t.expect(!RunFold.settle(in: store, seen, closed: "item-1", cleanup: .terminated), "once")
                t.expectEqual(now().version, seen.version + 2)
                try! store.write { tx in try tx.write(StoreChild.task("t2")); try tx.write(StoreChild.run("t2"), by: "test") }
                let other = try! store.read { try $0.get(Engine.Run.self, "t2#1")! }
                _ = try! store.write { try $0.move(Engine.Run.self, "t2#1", seen: .running, event: .stop, by: "person") }
                t.expect(!RunFold.settle(in: store, other, closed: "item-1", cleanup: .terminated), "a Stop came first")
                t.expectEqual(try! store.read { try $0.get(Engine.Run.self, "t2#1")!.state }, .stopping)
            }
        },

        // MARK: what a recorder leaves

        TestCase("run-output.test.ts:348 — a burst moves the row's moment once, and its end brings it up to date") { t in
            RunLogWriterSuite.with { paths, _ in
                let store = try! Store.open(paths)
                try! store.write { tx in
                    try tx.write(StoreChild.task("t1"))
                    try tx.write(StoreChild.run("t1"), by: "test")
                }
                let before = try! store.read { try $0.get(Engine.Run.self, "t1#1")! }
                let recorder = RunRecorder(RunLogWriterSuite.name, paths: paths, environment: [:], pace: RunLogWriterSuite.quick(), progressEvery: 600)
                recorder.start()
                for n in 0..<100 { recorder.took(.out, RunLogWriterSuite.bytes("line \(n)\n")) }
                func row() -> Engine.Run { try! store.read { try $0.get(Engine.Run.self, "t1#1")! } }
                t.expect(RunLogWriterSuite.until(5) { row().lastOutputAt != nil }, "the first at once")
                let first = row().lastOutputAt
                usleep(300_000)
                recorder.took(.out, RunLogWriterSuite.bytes("more\n"))
                let last = Date()
                usleep(300_000)
                t.expectEqual(row().lastOutputAt, first, "and not again before its time")
                recorder.finish()
                t.expect(abs((row().lastOutputAt ?? .distantPast).timeIntervalSince(last)) < 0.2, "its end brings it up to date")
                t.expectEqual(row().version, before.version, "nothing of its state moved")
                t.expectEqual(row().updatedAt, before.updatedAt)
                t.expectNil(row().workStarted, "nothing was started by this recorder's process that is known, and something was read")
            }
        },

        TestCase("A store that cannot be opened costs the run nothing: its log is whole, and what it does is told") { t in
            RunLogWriterSuite.with { paths, files in
                try? LampDPaths.makeDirectory(paths.stateDirectory)
                _ = FileManager.default.createFile(atPath: Store.file(paths), contents: Data("not a store".utf8), attributes: [.posixPermissions: 0o600])
                let recorder = RunRecorder(RunLogWriterSuite.name, paths: paths, environment: [:], pace: RunLogWriterSuite.quick())
                recorder.start()
                recorder.took(.out, RunLogWriterSuite.bytes("x\n"))
                t.expect(RunLogWriterSuite.until(2) { RunLiveFiles(paths: paths).load(RunLogWriterSuite.name)?.seq == 1 }, "told")
                let summary = recorder.finish()
                t.expectEqual(summary.records, 2)
                t.expectEqual(RunLogWriterSuite.page(paths)?.entries.map(\.text), ["x"], "read with no store")
                t.expectNil(RunLiveFiles(paths: paths).load(RunLogWriterSuite.name), "nothing of it is kept")
                if case .failure(let failure) = RunBoard(paths: paths).payload(RunsQuery(), now: t0) { t.expectEqual(failure.code, .unavailable) } else { t.fail("not known is not none") }
                t.expectEqual(RunBoard(paths: paths).sweep(now: Date() + 1_000_000).live, 0, "not known which go: nothing is swept")
            }
        },

        TestCase("heartbeat-run-runtime-status.test.ts — what dead runs left is swept, what is fresh or goes is not, and what is old is not told") { t in
            RunLogWriterSuite.with { paths, _ in
                let live = RunLiveFiles(paths: paths)
                let names = ["dead", "fresh", "going"].map { RunName(execution: $0, n: 1) }
                for (name, at) in zip(names, [t0, t0 + 60, t0]) { try? live.save(RunLive(run: name.text, updatedAt: at), name) }
                let store = try! Store.open(paths)
                try! store.write { tx in
                    try tx.write(StoreChild.task("going"))
                    try tx.write(StoreChild.run("going"), by: "test")
                }
                t.expectEqual(RunBoard(paths: paths).sweep(now: t0 + 90).live, 0, "ninety seconds is not more than ninety")
                t.expectEqual(RunBoard(paths: paths).sweep(now: t0 + 90.5).live, 1)
                t.expectNil(live.load(names[0]))
                t.expectNotNil(live.load(names[1]))
                t.expectNotNil(live.load(names[2]), "a run that goes keeps its silence")
                let row = try! RunBoard(paths: paths).payload(RunsQuery(), now: t0 + 91).get().runs.first
                t.expectEqual(row?.run, "going#1")
                t.expectNil(row?.live, "old words say nothing of now")
                t.expectEqual(row?.quiet.level, .ok)
                t.expect(live.clear(names[1]), "cleared")
                t.expect(!live.clear(names[1]), "once")
                try? live.save(RunLive(run: "other#1", updatedAt: t0), names[0])
                t.expectNil(live.load(names[0]), "a file that is another run's is nobody's")
            }
        },

        TestCase("policy.test.ts:174 — a run whose item is blocked is not called silent, and why is told") { t in
            RunLogWriterSuite.with { paths, _ in
                let store = try! Store.open(paths)
                try! store.write { tx in
                    try tx.write(StoreChild.task("t1"))
                    try tx.write(StoreChild.run("t1"), by: "test")
                    var work = Engine.Work(item: "item-1", project: "shop", role: "ceo", state: .inProgress, at: t0)
                    work.run = "t1#1"
                    try tx.insert(work)
                    try tx.query("UPDATE executions SET item = 'item-1' WHERE id = 't1'")
                }
                func quiet() -> RunSilence.Summary? { (try? RunBoard(paths: paths).payload(RunsQuery(), now: t0 + 1000).get())?.runs.first?.quiet }
                t.expectEqual(quiet()?.level, .critical)
                _ = try! store.write { try $0.move(Engine.Work.self, "item-1", seen: .inProgress, event: .block, by: "test") }
                t.expectEqual(quiet()?.level, .notApplicable)
                t.expectEqual(quiet()?.held, "blocked_source")
            }
        },

        TestCase("What a terminal prints of a log: holes, damage, an end that never came, a log that is gone; and words it does not take") { t in
            RunLogWriterSuite.with { paths, files in
                let command = RunCommand(paths: paths, environment: [:])
                func log(_ words: String...) -> (text: String, code: Int32) {
                    var text = ""
                    let out = command.log(words, pause: 0.01) { text += $0; return true }
                    return (text + out.text, out.code)
                }
                t.expectEqual(log().code, 2)
                t.expectEqual(log("--id", "../x").code, 2)
                t.expectEqual(log("--id", "t1", "--run", "0").code, 2)
                t.expectEqual(log("--id", "t1", "--from", "x").code, 2)
                t.expectEqual(log("--id", "t1", "--from", "1", "--before", "2").code, 2)
                t.expectEqual(log("--id", "t1", "--show", "everything").code, 2)
                t.expectEqual(log("--id", "t1", "--limit", "501").code, 2)
                t.expectEqual(log("--id", "t1").code, 1, "no such run")
                t.expectEqual(log("--id", "t1", "--raw").code, 1)
                try? LampDPaths.makeDirectory(files.folder)
                func record(_ seq: Int, _ text: String, _ stream: RunStream = .out) -> [UInt8] { RunLogRecord(seq: seq, at: t0, stream: stream, text: text).encoded() }
                let bytes = record(1, "one") + Array("rubbish\n".utf8) + record(3, "a warning", .err) + record(9, "nine") + record(10, "half").dropLast(5)
                _ = FileManager.default.createFile(atPath: files.path(RunLogWriterSuite.name, attempt: 1), contents: Data(bytes))
                let said = log("--id", "t1").text.split(separator: "\n").map { $0.trimmingCharacters(in: .whitespaces) }
                t.expectEqual(said, ["08:00:00    one", "08:00:00  ! a warning", "08:00:00    nine", "the log has nothing between 3 and 9", "8 bytes after 1 cannot be read",
                                     "it ended without a last word: \(record(10, "half").count - 5) bytes of a record that was not finished"])
                t.expectEqual(log("--id", "t1", "--follow").text, log("--id", "t1").text, "what is over is not followed")
                t.expectEqual(log("--id", "t1", "--limit", "1").text.contains("nine"), true)
                t.expectEqual(log("--id", "t1", "--limit", "1").text.contains("one"), false)
                t.expectEqual(log("--id", "t1", "--try", "2").text, "", "nothing written")
                t.expectEqual(Array(log("--id", "t1", "--raw").text.utf8).count, bytes.count - (record(10, "half").count - 5), "whole records only, raw too")
                var asked = 0
                _ = command.log(["--id", "t1"], pause: 0.01) { _ in asked += 1; return false }
                t.expectEqual(asked, 1, "nobody reads any more")
            }
        },

        TestCase("heartbeat-run-status-payload.test.ts:27, :43 — the last words of a run that ended, cleaned, cut; of one that goes, none") { t in
            RunLogWriterSuite.with { paths, _ in
                let store = try! Store.open(paths)
                try! store.write { tx in
                    try tx.write(StoreChild.task("t1"))
                    try tx.write(StoreChild.run("t1", .started, n: 1), by: "test")
                }
                let folder = paths.stateDirectory + "/task-results"
                try? LampDPaths.makeDirectory(folder)
                let said = #"{"id":"t1","outcome":"pass","text":"Deployed with ghp_abcdefghijklmnopqrstuvwxyz0123456789. \#(String(repeating: "y", count: 5000))","tokens":{"input":1,"cacheWrite":0,"cacheRead":0,"output":1,"calls":1},"products":[]}"#
                let result = CommandTaskRun.result(spec: StoreChild.spec("t1"), stdout: said, stderr: "", exitCode: 0, startedAt: t0, endedAt: t0, interruption: nil, account: "a")
                // As a lampd of before kept it: not cleaned.
                var raw = result
                raw.text = result.text.replacingOccurrences(of: SecretRedaction.redacted, with: "ghp_abcdefghijklmnopqrstuvwxyz0123456789")
                try? AtomicFile.write(Data(TaskContract.json(raw).utf8), to: folder + "/t1-1.json")
                func final() -> String? { (try? RunBoard(paths: paths).payload(RunsQuery(run: "t1#1"), now: t0).get())?.runs.first?.finalText }
                t.expectNil(final(), ":43")
                try! store.write { try $0.write(StoreChild.run("t1", .finished, n: 1), by: "test") }
                t.expect(final()?.hasPrefix("Deployed with ***REDACTED***.") == true, final() ?? "nothing")
                t.expectEqual(final()?.count, 4000)
                try? FileManager.default.removeItem(atPath: folder + "/t1-1.json")
                t.expectNil(final(), "what is not kept is not said")
            }
        },

        TestCase("Followed to its end: every record once, whoever is slower") { t in
            RunLogWriterSuite.with { paths, files in
                let writer = RunLogWriter(RunLogWriterSuite.name, files: files, pace: RunLogWriterSuite.quick())
                writer.start()
                let box = RunLogWriterSuite.Box()
                let done = DispatchSemaphore(value: 0)
                Thread.detachNewThread {
                    _ = RunCommand(paths: paths, environment: [:]).log(["--id", "t1", "--from", "0", "--follow"], pause: 0.02) { box.add($0); return true }
                    done.signal()
                }
                for n in 1...300 {
                    writer.took(.out, RunLogWriterSuite.bytes("line \(n)\n"))
                    if n % 50 == 0 { usleep(60_000) }
                }
                _ = writer.finish()
                t.expectEqual(done.wait(timeout: .now() + 20), .success, "it ends when the run does")
                t.expectEqual(box.all.joined().split(separator: "\n").map { String($0.split(separator: " ").last ?? "") }, (1...300).map(String.init))
            }
        },

        TestCase("A run that is queued, launched or being settled is not silent; the second try is said to be the second") { t in
            RunLogWriterSuite.with { paths, _ in
                let store = try! Store.open(paths)
                try! store.write { tx in
                    try tx.write(StoreChild.task("t1"))
                    try tx.write(StoreChild.run("t1", .finished, n: 1), by: "test")
                    try tx.write(StoreChild.run("t1", .launched, n: 2), by: "test")
                }
                let row = try! RunBoard(paths: paths).payload(RunsQuery(), now: t0 + 100_000).get().runs
                t.expectEqual(row.map(\.run), ["t1#2"])
                t.expectEqual(row.first?.quiet.level, .notApplicable)
                t.expectNil(row.first?.quiet.seconds)
                t.expectEqual(row.first.map { [$0.attempt, $0.tries] }, [2, 2])
                t.expectEqual(RunBoard(paths: paths).decide(RunQuiet(run: "t1#2", decision: .goOn), by: "phone", now: t0)?.code, .badRequest)
                t.expectEqual(RunBoard(paths: paths).decide(RunQuiet(run: "t1#3", decision: .goOn), by: "phone", now: t0)?.code, .notFound)
                t.expectEqual(RunBoard(paths: paths).decide(RunQuiet(run: "t1#2", decision: .snooze, until: t0), by: "phone", now: t0)?.code, .badRequest)
            }
        },
    ])
}
