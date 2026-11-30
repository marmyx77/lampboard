import Foundation
@testable import LampBoardCore
@testable import LampDKit
import TestKit

/// The two JSONL of before the store, read in and kept current, and what an
/// older `lampd` finds when it is put back.
enum StoreImportSuite {

    static let t0 = StoreChild.t0

    static func line<T: Encodable>(_ record: T) throws -> String { String(decoding: try TaskLedger.encoder.encode(record), as: UTF8.self) }

    static func append(_ text: String, to file: StoreFile, _ p: LampDPaths) throws {
        let path = file.path(p)
        if !FileManager.default.fileExists(atPath: path) { _ = FileManager.default.createFile(atPath: path, contents: nil) }
        guard let handle = FileHandle(forWritingAtPath: path) else { throw StoreError.invalid(path) }
        defer { try? handle.close() }
        _ = try handle.seekToEnd()
        try handle.write(contentsOf: Data(text.utf8))
    }

    /// What an older `lampd` reads: the files alone, its own way.
    static func older(_ p: LampDPaths) -> TaskLedger.Snapshot { TaskLedger(paths: p).files() }

    static func same(_ t: Assertions, _ a: TaskLedger.Snapshot, _ b: TaskLedger.Snapshot, _ what: String) {
        t.expectEqual(a.all, b.all, what + ": the tasks, in their order")
        t.expectEqual(a.runs, b.runs, what + ": the runs")
    }

    static let suite = TestSuite("lampd: the engine's store, and the files of before", [

        TestCase("the files are read in once, in order, the latest line winning; read twice, nothing changes; a torn line is counted") { t in
            StoreSuite.with(t) { p in
                var done = StoreChild.task("a")
                done.status = .done
                done.at = t0.addingTimeInterval(60)
                var finished = StoreChild.run("a", .finished)
                finished.outcome = .pass
                finished.session = "s1"
                finished.tokens = .init(input: 1, output: 2)
                finished.costUsd = 0.5
                finished.items = ["i"]
                for task in [StoreChild.task("b"), StoreChild.task("a"), done] { try append(line(task) + "\n", to: .tasks, p) }
                for run in [StoreChild.run("a", .launching), finished, StoreChild.run("b", .launchTimedOut), StoreChild.run("gone", .launchFailed)] {
                    try append(line(run) + "\n", to: .taskRuns, p)
                }
                try append(#"{"task":"b","run":2,"un"#, to: .taskRuns, p)
                let before = older(p)
                let ledger = TaskLedger(paths: p)
                try ledger.write()
                same(t, ledger.snapshot(), before, "as the files said")
                let store = try Store.open(p)
                t.expectEqual(try store.imports().map { "\($0.file) \($0.lines) \($0.skipped)" }, ["task-runs.jsonl 4 1", "tasks.jsonl 3 0"], "read and skipped")
                t.expect(!EngineHealth.doctor(p).filter { $0.verdict == .yellow && $0.text.contains("could not be read") }.isEmpty, "doctor says it")
                func versions() throws -> [Int] { try store.read { try $0.all(Engine.Run.self, order: "id").map(\.version) + $0.all(Engine.Execution.self, order: "id").map(\.version) } }
                let first = try versions()
                try ledger.write()
                _ = ledger.snapshot()
                // As if the point read had been lost: everything read again.
                try store.write { try $0.query("DELETE FROM imports") }
                try ledger.write()
                same(t, ledger.snapshot(), before, "read again")
                // «a» went launching → finished when read again: the latest line wins all the same.
                t.expectEqual(try store.read { try $0.all(Engine.Run.self, order: "id").map(\.state) }, [.succeeded, .launchUnsure, .failed], "the states")
                t.expectEqual(try versions().count, first.count, "no row more")
                t.expectEqual(try store.read { try $0.get(Engine.Execution.self, "gone")?.origin }, "lost", "a run whose task was lost keeps a place to belong to")
                t.expect(ledger.snapshot().tasks["gone"] == nil, "and is no task")
            }
        },

        TestCase("what is written now is in the older files too: put back, an older lampd reads the same, and what it then writes is read in") { t in
            StoreSuite.with(t) { p in
                let ledger = TaskLedger(paths: p)
                try ledger.write(tasks: [StoreChild.task("a")], runs: [StoreChild.run("a", .launching)])
                try ledger.write(runs: [StoreChild.run("a")])
                same(t, older(p), ledger.snapshot(), "the older reads")
                // The older one goes on: it knows nothing of the store.
                var ended = StoreChild.run("a", .finished)
                ended.outcome = .fail
                ended.at = t0.addingTimeInterval(5)
                var failed = StoreChild.task("a")
                failed.status = .failed
                try append(line(failed) + "\n", to: .tasks, p)
                try append(line(ended) + "\n", to: .taskRuns, p)
                same(t, ledger.snapshot(), older(p), "read in as soon as it is looked at")
                try ledger.write(tasks: [StoreChild.task("b")], runs: [])
                same(t, ledger.snapshot(), older(p), "and before anything is written")
                // The states an older one has no word for.
                let store = try Store.open(p)
                try store.write { tx in
                    for (id, state) in [("q", RunState.queued), ("s", .stopping), ("c", .cancelled), ("i", .interrupted), ("u", .unknown)] {
                        let execution = Engine.Execution(id: id, origin: "auto", status: "ready", spec: StoreChild.spec(id), createdAt: t0, updatedAt: t0)
                        try tx.insert(execution)
                        try tx.mirror(execution)
                        var run = StoreSuite.run(id, state)
                        run.launchedAt = state == .queued ? nil : t0
                        try tx.insert(run)
                        try tx.mirror(run)
                    }
                }
                // And one that went through two lines: read as another's, the first would undo the second.
                try store.write { tx in
                    let execution = Engine.Execution(id: "t", origin: "auto", status: "ready", spec: StoreChild.spec("t"), createdAt: t0, updatedAt: t0)
                    try tx.insert(execution)
                    try tx.mirror(execution)
                    try tx.insert(StoreSuite.run("t", .settling))
                    try tx.mirror(StoreSuite.run("t", .settling))
                }
                try store.flush()
                try store.end(RunEnd(run: "t#1", event: .timeOut, by: "exec"))
                try store.flush()
                t.expectEqual(["q", "s", "c", "i", "u"].map { older(p).runs[$0]?.last?.phase.rawValue ?? "-" }, ["-", "started", "finished", "finished", "lost"],
                              "what it reads for each")
                // Its own lines are never taken for another's: the finer states stay.
                _ = ledger.snapshot()
                try ledger.write(tasks: [StoreChild.task("d")])
                t.expectEqual(try store.read { try $0.all(Engine.Run.self, where: "execution IN ('q','s','c','i','u','t')", order: "id") }.map(\.state),
                              [.cancelled, .interrupted, .queued, .stopping, .timedOut, .unknown], "the finer states stay")
            }
        },

        TestCase("a line whose writer was killed before it was forgotten is not written twice, and not read in as another's") { t in
            StoreSuite.with(t) { p in
                let store = try Store.open(p)
                try store.write { tx in
                    try tx.write(StoreChild.task("a"))
                    try tx.post(line(StoreChild.task("a")), to: .tasks)
                    try tx.post(StoreChild.event("e"))
                    try tx.post(StoreChild.event("e"))
                }
                // Written, not forgotten.
                try append(line(StoreChild.task("a")) + "\n", to: .tasks, p)
                try append(line(RegistroStore.Line(v: 1, event: StoreChild.event("e"))) + "\n", to: .registro, p)
                t.expect(try store.hasForeignLines(), "more bytes than it knows")
                t.expectEqual(try FileLock.with(StoreFile.tasks.lockPath(p)) { try store.importLocked().lines }, 0, "its own, not another's")
                t.expectEqual(try store.flush(), 1, "only the second of the two that are the same")
                t.expectEqual(StoreSuite.lines(p, .tasks).count, 1, "once")
                t.expectEqual(RegistroStore(paths: p).load().events.count, 2, "posted twice, there twice")
                t.expectEqual(try store.waiting(), 0, "nothing waits")
                t.expect(try !store.hasForeignLines(), "and nothing is another's")
            }
        },

        TestCase("a line that cannot be written waits, and undoes nothing; the next write of its file takes it along, in order") { t in
            StoreSuite.with(t) { p in
                let ledger = TaskLedger(paths: p)
                try ledger.write(tasks: [StoreChild.task("a")])
                // A full disk where the file is: /dev/full says ENOSPC to every write.
                let path = StoreFile.tasks.path(p), kept = path + ".kept"
                guard FileManager.default.fileExists(atPath: "/dev/full") else { return }
                try FileManager.default.moveItem(atPath: path, toPath: kept)
                try FileManager.default.createSymbolicLink(atPath: path, withDestinationPath: "/dev/full")
                try ledger.write(tasks: [StoreChild.task("b")])
                t.expect(ledger.snapshot().tasks["b"] != nil, "written where it counts")
                let store = try Store.open(p)
                t.expectEqual(try store.waiting(.tasks), 1, "its line waits")
                t.expect(EngineHealth.doctor(p).contains { $0.verdict == .yellow && $0.text.contains("wait") }, "doctor says so")
                try FileManager.default.removeItem(atPath: path)
                try FileManager.default.moveItem(atPath: kept, toPath: path)
                try ledger.write(tasks: [StoreChild.task("c")])
                t.expectEqual(older(p).taskOrder, ["a", "b", "c"], "in order")
                t.expectEqual(try store.waiting(), 0, "nothing waits")
            }
        },

        TestCase("what an older lampd calls lost and the store has ended stays ended: the end could not be written to its file, and the line it wrote then is kept as a loss") { t in
            StoreSuite.with(t) { p in
                let ledger = TaskLedger(paths: p)
                try ledger.write(tasks: [StoreChild.task("a")], runs: [StoreChild.run("a")])
                let path = StoreFile.taskRuns.path(p), tasks = StoreFile.tasks.path(p)
                guard FileManager.default.fileExists(atPath: "/dev/full") else { return }
                for file in [path, tasks] {
                    try FileManager.default.moveItem(atPath: file, toPath: file + ".kept")
                    try FileManager.default.createSymbolicLink(atPath: file, withDestinationPath: "/dev/full")
                }
                // Ended well, in the store alone: its lines wait.
                let store = try Store.open(p)
                try store.write { _ = try $0.move(Engine.Run.self, "a#1", seen: .running, event: .exited, by: "t") }
                var end = RunEnd(run: "a#1", event: .succeed, by: "t")
                end.execution = try store.read { try $0.get(Engine.Execution.self, "a") }
                end.execution?.status = "done"
                t.expect(try store.end(end) { $0.outcome = .pass }.won != nil, "ended")
                for file in [path, tasks] {
                    try FileManager.default.removeItem(atPath: file)
                    try FileManager.default.moveItem(atPath: file + ".kept", toPath: file)
                }
                // The older one, put back: it sees it started, and reaps it.
                try StoreImportSuite.append(StoreImportSuite.line(StoreChild.run("a", .lost)) + "\n", to: .taskRuns, p)
                var lost = StoreChild.task("a")
                lost.status = .unknown
                try StoreImportSuite.append(StoreImportSuite.line(lost) + "\n", to: .tasks, p)
                let seen = ledger.snapshot()
                t.expectEqual(seen.runs["a"]?.last?.phase, .finished); t.expectEqual(seen.runs["a"]?.last?.outcome, .pass); t.expectEqual(seen.tasks["a"]?.status, .done)
                let after = try store.read { try $0.get(Engine.Run.self, "a#1") }
                t.expectEqual(after?.state, .succeeded)
                t.expectEqual(try store.read { try $0.query("SELECT tableName, wanted, found FROM casLosses ORDER BY tableName").map { $0.values.compactMap(\.text).sorted() } },
                              [["executions", "unknown", "done"].sorted(), ["runs", "unknown", "succeeded"].sorted()], "each kept")
                _ = ledger.snapshot()
                t.expectEqual(try store.read { try $0.query("SELECT 1 FROM casLosses").count }, 2, "once")
                try store.flush()
                t.expectEqual(older(p).runs["a"]?.last?.phase, .finished, "and the file ends by saying so")
            }
        },

        TestCase("no line and no check's write takes a run out of the end it has: each kept as a loss") { t in
            for (state, phase, outcome) in [(RunState.cancelled, TaskRunRecord.Phase.finished, TaskOutcome.pass), (.succeeded, .finished, .fail), (.failed, .started, nil), (.interrupted, .lost, nil)] {
                StoreSuite.with(t) { p in
                    let ledger = TaskLedger(paths: p)
                    try ledger.write(tasks: [StoreChild.task("a")], runs: [StoreChild.run("a")])
                    let store = try Store.open(p)
                    try store.write { try $0.query("UPDATE runs SET state = ?", [.text(state.rawValue)]) }
                    var said = StoreChild.run("a", phase)
                    said.outcome = outcome
                    try ledger.write(runs: [said])
                    let after = try store.read { try $0.get(Engine.Run.self, "a#1") }
                    t.expectEqual(after?.state, state, state.rawValue)
                    t.expectEqual(try store.read { try $0.query("SELECT 1 FROM casLosses").count }, 1, state.rawValue)
                }
            }
        },

        TestCase("a round writes what a killed process posted and did not write") { t in
            StoreSuite.with(t) { p in
                try Store.open(p).write { try $0.post(StoreChild.event("late")) }
                try RegistroRound(paths: p).run(now: t0)
                t.expect(RegistroStore(paths: p).load().events.contains(StoreChild.event("late")), "told in the round")
                t.expectEqual(try Store.open(p).waiting(), 0, "once")
            }
        },
    ])
}
