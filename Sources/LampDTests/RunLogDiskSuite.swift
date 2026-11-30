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

/// A run's log on a disk that fills, comes back, or is not there (E-E19): a
/// stalled store delays the run and never fails it. Paperclip's cases of
/// server/src/services/heartbeat/run-output.test.ts and run-log-store.test.ts at
/// dadbc495. The full disk is a real one: a small file system in memory.
enum RunLogDiskSuite {

    typealias W = RunLogWriterSuite

    /// A disk of its own that can be filled; nil where there is none.
    static func small(_ t: Assertions) -> String? {
        var info = statvfs()
        if statvfs("/dev/shm", &info) == 0, Int(info.f_blocks) * Int(info.f_frsize) <= 256 << 20, access("/dev/shm", W_OK) == 0 {
            // What a check that was killed left: it would be full from the start.
            for name in (try? FileManager.default.contentsOfDirectory(atPath: "/dev/shm")) ?? [] where name.hasPrefix("ballast-") { unlink("/dev/shm/\(name)") }
            return "/dev/shm"
        }
        #if os(Linux)
        t.fail("no small disk to fill: not verifiable here")
        #endif
        return nil
    }

    /// Fills the disk to the last byte; the file that did.
    static func fill(_ folder: String, leaving: Int = 0) -> String {
        let path = "\(folder)/ballast-\(UUID().uuidString)"
        let fd = open(path, O_WRONLY | O_CREAT, 0o600)
        let block = [UInt8](repeating: 0, count: 1 << 16)
        var size = block.count
        while size > 0 {
            let wrote = block.withUnsafeBytes { posixWrite(fd, $0.baseAddress!, size) }
            if wrote <= 0 { size /= 2 }
        }
        var info = stat()
        fstat(fd, &info)
        ftruncate(fd, max(0, info.st_size - off_t(leaving)))
        close(fd)
        return path
    }

    static let suite = TestSuite("lampd: a run's log on a bad disk", [

        TestCase("A full disk holds the process up, and nothing is lost when there is room again in time") { t in
            guard let small = small(t) else { return }
            W.with(in: small) { paths, files in
                let said = W.Box()
                var pace = W.quick(patience: 20)
                pace.drain = 5
                let writer = RunLogWriter(W.name, files: files, pace: pace, stuck: { said.add($0 ?? "again") })
                writer.start()
                writer.took(.out, W.bytes("before\n"))
                let ballast = fill(small)
                defer { unlink(ballast) }
                let done = W.Box()
                Thread.detachNewThread {
                    for n in 1...200 { writer.took(.out, W.bytes("line \(n) " + String(repeating: "x", count: 900) + "\n")) }
                    done.add("done")
                }
                usleep(1_000_000)
                t.expectEqual(done.all, [], "the process waits")
                t.expectEqual(said.all.first, String(cString: strerror(ENOSPC)), "and why is said")
                t.expectEqual(said.all.count, 1, "once")
                let while_ = W.page(paths)
                t.expectEqual(while_?.state, .live)
                t.expectEqual(while_?.damaged, [], "nothing half is served")
                unlink(ballast)
                t.expect(W.until(5) { done.all == ["done"] }, "it goes on")
                t.expectEqual(said.all.last, "again")
                let summary = writer.finish()
                t.expectEqual(summary.lost, 0)
                let read = W.records(files.path(W.name, attempt: 1), t)
                t.expectEqual(read.map(\.seq), Array(1...202))
                t.expectEqual(read.filter { $0.lost > 0 }.count, 0)
                t.expectEqual(read.dropLast().last?.text.hasPrefix("line 200 "), true)
            }
        },

        TestCase("Past the patience the run goes on without its log: what was not written is counted, in the log, where it is missing; the numbers have no hole") { t in
            guard let small = small(t) else { return }
            W.with(in: small) { paths, files in
                let writer = RunLogWriter(W.name, files: files, pace: W.quick(patience: 0.3))
                writer.start()
                writer.took(.out, W.bytes("before\n"))
                let ballast = fill(small)
                let began = Date()
                for n in 1...50 { writer.took(.out, W.bytes("line \(n) " + String(repeating: "x", count: 9000) + "\n")) }
                let took = Date().timeIntervalSince(began)
                t.expect(took >= 0.3 && took < 3, "held up once, not once a line: \(took) s")
                unlink(ballast)
                t.expect(W.until(3) { W.records(files.path(W.name, attempt: 1), t).last?.lost ?? 0 > 0 }, "said as soon as it can be, with nothing new to write")
                usleep(500_000)
                let owed = W.records(files.path(W.name, attempt: 1), t)
                t.expectEqual(owed.reduce(0) { $0 + $1.lost } + owed.filter { $0.text.hasPrefix("line ") }.count, 50, "all of it, and nothing new came")
                writer.took(.out, W.bytes("after\n"))
                let summary = writer.finish()
                let read = W.records(files.path(W.name, attempt: 1), t)
                t.expectEqual(read.map(\.seq), Array(1..<(read.count + 1)), "no hole")
                // A few letters may fit where a line does not: the count may come in parts, each where its lines are missing.
                let lost = read.reduce(0) { $0 + $1.lost }, there = read.filter { $0.text.hasPrefix("line ") }.count
                t.expectEqual(lost + there, 50, "each is there or counted")
                t.expect(lost >= 40, "\(lost)")
                t.expectEqual(summary.lost, lost)
                for record in read where record.lost > 0 {
                    t.expectEqual(record.text, "\(record.lost) line\(record.lost == 1 ? "" : "s") could not be written here: \(String(cString: strerror(ENOSPC)))")
                    t.expectEqual(record.stream, .sys)
                }
                var next = 1
                for record in read {
                    if record.lost > 0 { next += record.lost } else if record.text.hasPrefix("line ") {
                        t.expect(record.text.hasPrefix("line \(next) "), "line \(next) is where it should be")
                        next += 1
                    }
                }
                t.expectEqual(read.dropLast().last?.text, "after")
                let page = W.page(paths)
                t.expect(page?.entries.contains { $0.kind == .error && $0.text.hasSuffix(String(cString: strerror(ENOSPC))) } == true, "the person reads it")
                t.expectEqual(page?.gaps, [])
                t.expectEqual(page?.state, .complete)
            }
        },

        TestCase("A disk that fills in the middle of a record leaves none of it, whatever room there was") { t in
            guard let small = small(t) else { return }
            for room in [0, 1, 4096, 8192, 20_000, 60_000] {
                W.with(in: small) { paths, files in
                    let writer = RunLogWriter(W.name, files: files, pace: W.quick(patience: 0.2))
                    writer.start()
                    writer.took(.out, W.bytes("before\n"))
                    let ballast = fill(small, leaving: room)
                    writer.took(.out, W.bytes((1...20).map { "line \($0) " + String(repeating: "x", count: 7000) }.joined(separator: "\n") + "\n"))
                    let page = W.page(paths, RunLogQuery(run: "t1#1", from: 0))
                    t.expectEqual(page?.damaged, [], "room \(room)")
                    t.expectEqual(page?.torn, 0)
                    t.expect(W.file(files.path(W.name, attempt: 1)).last == 0x0A, "room \(room): whole records only")
                    unlink(ballast)
                    usleep(300_000)
                    writer.took(.out, W.bytes("after\n"))
                    let place = W.page(paths, RunLogQuery(run: "t1#1", from: page?.next ?? 0))
                    t.expectEqual(place?.gaps, [], "who was reading goes on from where they were")
                    t.expectEqual(place?.entries.last?.text, "after")
                    _ = writer.finish()
                    let read = W.records(files.path(W.name, attempt: 1), t)
                    t.expectEqual(read.map(\.seq), Array(1..<(read.count + 1)), "room \(room)")
                    t.expectEqual(read.filter { $0.text.hasPrefix("line ") }.count + read.reduce(0) { $0 + $1.lost }, 20, "room \(room): each is there or counted")
                }
            }
        },

        TestCase("run-output.test.ts:88 — a log that cannot be begun is waited for, and begun when it can be") { t in
            W.with { paths, files in
                // Its folder's place is taken by a file.
                try? LampDPaths.makeDirectory(paths.stateDirectory)
                _ = FileManager.default.createFile(atPath: files.folder, contents: Data())
                let said = W.Box()
                let writer = RunLogWriter(W.name, files: files, pace: W.quick(patience: 10), stuck: { said.add($0 ?? "again") })
                Thread.detachNewThread {
                    usleep(600_000)
                    unlink(files.folder)
                }
                let began = Date()
                writer.start()
                t.expect(Date().timeIntervalSince(began) >= 0.5, "waited for")
                t.expectEqual(said.all.count, 1, ":95 — the wait is said, and nothing else: \(said.all)")
                writer.took(.out, W.bytes("x\n"))
                t.expectEqual(said.all.last, "again")
                t.expectEqual(writer.finish().lost, 0)
                t.expectEqual(W.page(paths)?.entries.map(\.text), ["x"])
            }
        },

        TestCase("A log that can never be written holds the run up once and fails nothing; its end is not waited for") { t in
            W.with { paths, files in
                try? LampDPaths.makeDirectory(paths.stateDirectory)
                _ = FileManager.default.createFile(atPath: files.folder, contents: Data())
                let writer = RunLogWriter(W.name, files: files, pace: W.quick(patience: 0.3))
                let began = Date()
                writer.start()
                for n in 1...5 { writer.took(.out, W.bytes("\(n)\n")) }
                let summary = writer.finish()
                t.expect(Date().timeIntervalSince(began) < 3, "\(Date().timeIntervalSince(began)) s")
                t.expectNil(summary.path)
                t.expectNil(summary.bytes)
                t.expectNil(summary.sha256)
                t.expectNil(W.page(paths))
            }
        },

        TestCase("run-output.test.ts:140, run-log-store.test.ts:331 — closed while a write waits: not waited for past the drain, size and hash not known, and what comes late is not written") { t in
            guard let small = small(t) else { return }
            W.with(in: small) { paths, files in
                let writer = RunLogWriter(W.name, files: files, pace: W.quick(patience: 60))
                writer.start()
                writer.took(.out, W.bytes("before\n"))
                let ballast = fill(small)
                defer { unlink(ballast) }
                let done = W.Box()
                Thread.detachNewThread {
                    writer.took(.out, W.bytes(String(repeating: "x", count: 100_000) + "\n"))
                    done.add("done")
                }
                usleep(300_000)
                let began = Date()
                let summary = writer.finish()
                let took = Date().timeIntervalSince(began)
                t.expect(took >= 0.9 && took < 2, "the drain: \(took) s")
                t.expectNil(summary.bytes)
                t.expectNil(summary.sha256)
                unlink(ballast)
                t.expect(W.until(2) { done.all == ["done"] }, "who waited is let go")
                let size = W.file(files.path(W.name, attempt: 1)).count
                writer.took(.out, W.bytes("late\n"))
                usleep(300_000)
                t.expectEqual(W.file(files.path(W.name, attempt: 1)).count, size)
                t.expectEqual(W.records(files.path(W.name, attempt: 1), t).map(\.text), ["before"])
            }
        },
    ])
}
