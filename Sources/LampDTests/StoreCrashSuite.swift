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

/// The store with the process killed, the power gone, the disk full and a second
/// process beside it: real processes, real signals, real files.
enum StoreCrashSuite {

    static let t0 = StoreChild.t0
    /// `kill -9` in the middle of a write, this many times.
    static let kills = 200

    /// What must be so after anything at all: the file whole, each transaction
    /// all there or not at all, and — once its lines are written — each line once.
    static func whole(_ t: Assertions, _ p: LampDPaths, _ what: String, done: Set<String> = []) throws -> Set<String> {
        let store = try Store.open(p)
        try store.check()
        try store.flush()
        let ids: Set<String> = try store.read { tx in
            let tasks = Set(try tx.query("SELECT id FROM executions").compactMap { $0["id"]?.text })
            t.expectEqual(Set(try tx.query("SELECT execution AS id FROM runs").compactMap { $0["id"]?.text }), tasks, what + ": a run for each task")
            t.expectEqual(Set(try tx.query("SELECT id FROM wakes").compactMap { $0["id"]?.text }), tasks, what + ": a wake for each task")
            t.expectEqual(Set(try tx.query("SELECT run FROM runEvents").compactMap { $0["run"]?.text?.components(separatedBy: "#").first }), tasks, what + ": its event")
            return tasks
        }
        t.expect(done.isSubset(of: ids), what + ": told done and not there: \(done.subtracting(ids).sorted().prefix(3))")
        let wants = ids.sorted()
        let told = RegistroStore(paths: p).load().events.compactMap { event -> String? in
            if case .freeMessage(let session) = event.change { return session }
            return nil
        }
        t.expectEqual(told.sorted(), wants, what + ": the Registro told once each")
        for file in Store.imported {
            let said = StoreSuite.lines(p, file).compactMap { line in
                (try? JSONSerialization.jsonObject(with: Data(line.utf8)) as? [String: Any])?[file == .tasks ? "id" : "task"] as? String
            }
            t.expectEqual(said.sorted(), wants, what + ": \(file.rawValue), once each")
        }
        t.expectEqual(try store.waiting(), 0, what + ": nothing waits")
        return ids
    }

    static func done(_ said: [String]) -> Set<String> { Set(said.filter { $0.hasPrefix("done ") }.map { String($0.dropFirst(5)) }) }

    static let suite = TestSuite("lampd: the engine's store, killed, torn, full and shared", [

        TestCase("kill -9 at every point of a write, two hundred times on one store: whole every time, nothing told done is lost, no line twice") { t in
            StoreSuite.with(t) { p in
                let points: [StoreFault] = [.begun, .firstStatement, .beforeCommit, .committed, .outboxBeforeAppend, .outboxHalfLine, .outboxAppended, .outboxForgotten]
                var all = Set<String>(), killed = 0
                for i in 0..<kills {
                    let point = points[i % points.count]
                    let out = StoreChild.finish(StoreChild.spawn(["write", p.home, "k", "\(i * 10)", "3", point.rawValue, "\(i / points.count % 5 + 1)"]))
                    if out.signalled, out.status == SIGKILL { killed += 1 }
                    all.formUnion(done(out.said))
                    // Looked at whole now and then, so that it is also killed on top of what a kill left.
                    if i % 5 == 4 { all = try whole(t, p, "after kill \(i) at \(point.rawValue)", done: all) }
                }
                t.expectEqual(killed, kills, "every one was killed")
                let ids = try whole(t, p, "at the end", done: all)
                t.expect(ids.count > kills / 2, "and it wrote: \(ids.count)")
            }
        },

        TestCase("kill -9 at any moment, from outside: the same") { t in
            StoreSuite.with(t) { p in
                var all = Set<String>(), killed = 0
                for i in 0..<30 {
                    let child = StoreChild.spawn(["write", p.home, "o", "\(i * 100_000)", "100000"])
                    usleep(UInt32.random(in: 20_000...250_000))
                    kill(child.processIdentifier, SIGKILL)
                    let out = StoreChild.finish(child)
                    if out.signalled { killed += 1 }
                    all.formUnion(done(out.said))
                }
                t.expectEqual(killed, 30, "killed")
                t.expect(try whole(t, p, "at the end", done: all).count > 30, "and it wrote")
            }
        },

        TestCase("the power gone: a journal cut anywhere, or with rubbish where its end was, opens to the writes before it, never to half of one") { t in
            StoreSuite.with(t) { p in
                let store = try Store.open(p)
                for i in 0..<12 {
                    try store.write { tx in
                        try tx.write(StoreChild.task("w\(i)"))
                        try tx.write(StoreChild.run("w\(i)"), by: "t")
                        try tx.insert(Engine.Wake(id: "w\(i)", project: "shop", role: "ceo", source: .timer, reason: "r", actorKind: "lampd", actor: "t", at: t0))
                    }
                }
                let wal = try Data(contentsOf: URL(fileURLWithPath: Store.file(p) + "-wal"))
                let db = try Data(contentsOf: URL(fileURLWithPath: Store.file(p)))
                t.expect(wal.count > 100_000, "the writes are in the journal: \(wal.count)")
                var seen = Set<Int>()
                for i in 0..<120 {
                    let cut = 32 + (wal.count - 32) * i / 119
                    let q = StoreSuite.home()
                    defer { try? FileManager.default.removeItem(atPath: q.home) }
                    var torn = Data(wal.prefix(cut))
                    if i % 3 == 1 { torn.append(Data((0..<700).map { _ in UInt8.random(in: 0...255) })) }
                    if i % 3 == 2 { torn.append(Data(count: 5000)) }
                    try db.write(to: URL(fileURLWithPath: Store.file(q)))
                    try torn.write(to: URL(fileURLWithPath: Store.file(q) + "-wal"))
                    do {
                        let after = try Store.open(q)
                        try after.check()
                        let n = try after.read { tx -> Int in
                            let tasks = try tx.query("SELECT count(*) AS n FROM executions").first?["n"]?.int ?? -1
                            t.expectEqual(try tx.query("SELECT count(*) AS n FROM runs").first?["n"]?.int, tasks, "cut at \(cut): a run each")
                            t.expectEqual(try tx.query("SELECT count(*) AS n FROM wakes").first?["n"]?.int, tasks, "cut at \(cut): a wake each")
                            for j in 0..<max(0, tasks) where try tx.get(Engine.Run.self, "w\(j)#1") == nil { t.fail("cut at \(cut): w\(j) is missing of the first \(tasks)") }
                            return tasks
                        }
                        seen.insert(n)
                    } catch { t.fail("cut at \(cut): \(error)") }
                }
                t.expect(seen.contains(0) && seen.contains(12) && seen.count >= 8, "from none to all of them: \(seen.sorted())")
            }
        },

        TestCase("two processes move the same runs from the same state: exactly one wins each, and the other's loss is written down") { t in
            StoreSuite.with(t) { p in
                let store = try Store.open(p)
                let n = 150
                try StoreSuite.seed(store, (0..<n).map { "r\($0)" })
                let racers = ["stop", "exited"].map { StoreChild.spawn(["race", p.home, $0, "\(n)"]) }
                // Both at the line before the start.
                for _ in 0..<3000 where !["stop", "exited"].allSatisfy({ FileManager.default.fileExists(atPath: p.home + "/ready-" + $0) }) { usleep(10_000) }
                _ = FileManager.default.createFile(atPath: p.home + "/go", contents: nil)
                let ends = racers.map { StoreChild.finish($0) }, said = ends.map(\.said)
                let odd = said.flatMap { $0.filter { !$0.hasPrefix("won ") && !$0.hasPrefix("lost ") } }
                t.expect(odd.isEmpty && ends.allSatisfy { $0.status == 0 }, "\(ends.map(\.status)) \(odd.prefix(3))")
                for i in 0..<n {
                    let words = said.map { $0.first { $0.hasSuffix(" \(i)") } ?? "nothing \(i)" }
                    t.expectEqual(words.sorted(), ["lost \(i)", "won \(i)"], "run \(i)")
                }
                let won = said.map { $0.filter { $0.hasPrefix("won") }.count }
                // From the two ends, each wins its first by construction; where they met is raced.
                t.expect(won.allSatisfy { $0 > 0 }, "both won some, or nothing raced: \(won)")
                t.expectEqual(won.reduce(0, +), n, "a run won once, by one of them")
                try store.read { tx in
                    t.expectEqual(try tx.query("SELECT count(*) AS n FROM casLosses").first?["n"]?.int, n, "a loss each")
                    t.expectEqual(try tx.query("SELECT count(*) AS n FROM runs WHERE version = 2 AND state IN ('stopping', 'settling')").first?["n"]?.int, n, "moved once each")
                    t.expectEqual(try tx.query("SELECT count(*) AS n FROM runEvents WHERE kind = 'run.state'").first?["n"]?.int, n, "one event each")
                }
            }
        },

        TestCase("one process writing as fast as it can does not keep another from writing: each of its writes gets through in time (real processes)") { t in
            StoreSuite.with(t) { p in
                let store = try Store.open(p)
                try StoreSuite.seed(store, (0..<400).map { "r\($0)" })
                let hot = StoreChild.spawn(["race", p.home, "stop", "400", "hot"])
                for _ in 0..<3000 where !FileManager.default.fileExists(atPath: p.home + "/ready-stop") { usleep(10_000) }
                _ = FileManager.default.createFile(atPath: p.home + "/go", contents: nil)
                var waits: [TimeInterval] = []
                for i in 0..<40 {
                    usleep(20_000)
                    let asked = Date()
                    do { try store.write { tx in _ = try tx.query("UPDATE runs SET detail = ? WHERE id = 'r0#1'", [.text("\(i)")]) } } catch { t.fail("write \(i) refused: \(error)") }
                    waits.append(Date().timeIntervalSince(asked))
                }
                let said = StoreChild.finish(hot).said
                t.expectEqual(said.filter { $0.hasPrefix("won") }.count, 400, "\(said.filter { !$0.hasPrefix("won") }.prefix(2))")
                t.expect(waits.max() ?? 99 < Store.busyTimeout, "the longest wait: \(waits.max() ?? -1) s")
            }
        },
        TestCase("the store made and opened by four processes at once, and written by all of them: no write is lost, none is refused") { t in
            StoreSuite.with(t) { p in
                let writers = (0..<4).map { StoreChild.spawn(["write", p.home, "p\($0)", "0", "25"]) }
                let out = writers.map { StoreChild.finish($0) }
                t.expectEqual(out.map(\.status), [0, 0, 0, 0], "\(out.flatMap(\.said).filter { $0.hasPrefix("error") })")
                let ids = try whole(t, p, "after four", done: Set(out.flatMap { done($0.said) }))
                t.expectEqual(ids.count, 100, "all of them")
                t.expectEqual(try Store.open(p).appliedSteps(), StoreSuite.steps, "made once")
            }
        },

        TestCase("a disk that fills: the write says so, nothing of it stays, and with room again it goes on") { t in
            StoreSuite.with(t) { p in
                try StoreChild.write(try Store.open(p), "before-0")
                // The process may write no file past these bytes: the kernel refuses, as a full disk does.
                let out = StoreChild.finish(StoreChild.spawn(["full", p.home, "f", "900000"]))
                t.expect(out.said.last == "full" || out.said.last?.hasPrefix("lines") == true, "it said so: \(out.said.suffix(2))")
                let ids = try whole(t, p, "after it filled", done: done(out.said).union(["before-0"]))
                t.expect(ids.count > 5, "it wrote until then: \(ids.count)")
                try StoreChild.write(try Store.open(p), "after-0")
                _ = try whole(t, p, "with room again", done: ["after-0"])
            }
            // And a disk that is really full, where one this small is at hand (a container's /dev/shm).
            var fs = statvfs()
            guard statvfs("/dev/shm", &fs) == 0, UInt64(fs.f_blocks) * UInt64(fs.f_frsize) <= 128 << 20 else { return }
            let p = StoreChild.paths("/dev/shm/store-\(UUID().uuidString)")
            defer { try? FileManager.default.removeItem(atPath: p.home) }
            do {
                try StoreChild.write(try Store.open(p), "before-0")
                let free = UInt64(fs.f_bavail) * UInt64(fs.f_frsize)
                let ballast = p.home + "/ballast"
                t.expect(FileManager.default.createFile(atPath: ballast, contents: Data(count: Int(free) - 3 << 20)), "filled to three megabytes")
                let out = StoreChild.finish(StoreChild.spawn(["fill", p.home, "d"]))
                t.expect(out.said.last == "full" || out.said.last?.hasPrefix("lines") == true, "ENOSPC: \(out.said.suffix(2))")
                try FileManager.default.removeItem(atPath: ballast)
                let ids = try whole(t, p, "a full disk", done: done(out.said).union(["before-0"]))
                t.expect(ids.count > 5, "it wrote until then: \(ids.count)")
                try StoreChild.write(try Store.open(p), "after-0")
                _ = try whole(t, p, "a full disk with room again", done: ["after-0"])
            } catch { t.fail("threw: \(error)") }
        },

        TestCase("kill -9 in the middle of a migration: applied whole or not at all, the copy made before it opens, and the next start finishes it") { t in
            for point in [StoreFault.migrationBackedUp, .migrationApplied, .migrationBeforeCommit, .migrationCommitted] {
                StoreSuite.with(t) { p in
                    try StoreChild.write(try Store.open(p), "a")
                    let out = StoreChild.finish(StoreChild.spawn(["migrate", p.home, point.rawValue]))
                    t.expect(out.signalled && out.status == SIGKILL, "\(point.rawValue): killed, \(out)")
                    let raw = try SQLiteConnection(path: Store.file(p), create: false)
                    let applied = try raw.run("SELECT number FROM migrations ORDER BY number").compactMap { $0["number"]?.int }
                    let there = try !raw.run("SELECT 1 FROM sqlite_schema WHERE name = 'later'").isEmpty
                    t.expectEqual(there, applied.contains(90), "\(point.rawValue): the step and its name go together")
                    t.expectEqual(applied, StoreSuite.steps + (point == .migrationCommitted ? [90] : []), "\(point.rawValue)")
                    let copies = try FileManager.default.contentsOfDirectory(atPath: Store.backups(p)).filter { $0.hasSuffix(".db") }
                    t.expect(!copies.isEmpty, "\(point.rawValue): the copy was made first")
                    for copy in copies {
                        let opened = try SQLiteConnection(path: Store.backups(p) + "/" + copy, create: false)
                        t.expectEqual(try opened.run("PRAGMA integrity_check").first?.values.first, .text("ok"), "\(point.rawValue): the copy is whole")
                        t.expectEqual(try opened.run("SELECT id FROM executions").compactMap { $0["id"]?.text }, ["a"], "\(point.rawValue): with its rows")
                    }
                    t.expectEqual(StoreChild.finish(StoreChild.spawn(["migrate", p.home])).said, ["migrated"], "\(point.rawValue): finished by the next start")
                    let after = try Store.open(p, migrations: StoreMigrations.all + StoreSuite.later)
                    try after.check()
                    t.expectEqual(try after.appliedSteps(), StoreSuite.steps + [90, 91], "\(point.rawValue): all of it")
                    t.expectEqual(try after.read { try $0.query("SELECT id FROM executions") }.count, 1, "\(point.rawValue): with its rows")
                }
            }
            // And the very first, killed while the store is made.
            for point in [StoreFault.migrationApplied, .migrationBeforeCommit] {
                StoreSuite.with(t) { p in
                    _ = StoreChild.finish(StoreChild.spawn(["migrate", p.home, point.rawValue]))
                    try StoreChild.write(try Store.open(p), "a")
                    _ = try whole(t, p, "made after a kill at \(point.rawValue)", done: ["a"])
                }
            }
        },

        TestCase("kill -9 while the files of before are read in: read whole by the next") { t in
            StoreSuite.with(t) { p in
                for i in 0..<50 { try StoreImportSuite.append(StoreImportSuite.line(StoreChild.task("t\(i)")) + "\n", to: .tasks, p) }
                let store = try Store.open(p)
                let out = StoreChild.finish(StoreChild.spawn(["import", p.home, "25"]))
                t.expect(out.signalled && out.status == SIGKILL, "killed: \(out)")
                t.expectEqual(try store.read { try $0.query("SELECT count(*) AS n FROM executions") }.first?["n"]?.int, 0, "none of the half")
                t.expectEqual(TaskLedger(paths: p).snapshot().all.count, 50, "all of them")
            }
        },
    ])
}
