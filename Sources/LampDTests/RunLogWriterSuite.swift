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

/// A run's log as a file (E-E19): Paperclip's cases of
/// server/src/services/run-log-store.test.ts and
/// server/src/services/heartbeat/run-output.test.ts at dadbc495, and what a disk
/// does to it. The object storage of theirs has no counterpart here.
enum RunLogWriterSuite {

    static let name = RunName(execution: "t1", n: 1)

    /// A home of its own, removed after; `in` a folder of the caller's.
    static func with(in folder: String? = nil, _ body: (LampDPaths, RunLogFiles) -> Void) {
        let home = (folder ?? NSTemporaryDirectory()) + "/run-log-\(UUID().uuidString)"
        try? FileManager.default.createDirectory(atPath: home, withIntermediateDirectories: true)
        defer { try? FileManager.default.removeItem(atPath: home) }
        let paths = StoreChild.paths(home)
        body(paths, RunLogFiles(paths: paths))
    }

    static func quick(patience: TimeInterval = 0.5) -> RunLogWriter.Pace {
        var pace = RunLogWriter.Pace()
        pace.patience = patience
        pace.retry = 0.1
        pace.still = 0.1
        pace.again = 0.1
        pace.sync = 0.1
        pace.tell = 0.05
        pace.drain = 1
        return pace
    }

    static func bytes(_ text: String) -> ArraySlice<UInt8> { Array(text.utf8)[...] }

    static func file(_ path: String?) -> [UInt8] { path.flatMap { FileManager.default.contents(atPath: $0) }.map { [UInt8]($0) } ?? [] }

    /// Every line of the file as a record; a line that is none is a failure.
    static func records(_ path: String?, _ t: Assertions, line: UInt = #line) -> [RunLogRecord] {
        let data = file(path)
        t.expect(data.isEmpty || data.last == 0x0A, "the file ends with a whole record", line: line)
        return data.split(separator: 0x0A, omittingEmptySubsequences: false).dropLast().compactMap { piece in
            let read = RunLogRecord.read(piece)
            if read == nil { t.fail("not a record: \(String(decoding: piece.prefix(80), as: UTF8.self))", line: line) }
            return read
        }
    }

    static func until(_ seconds: TimeInterval, _ done: () -> Bool) -> Bool {
        let end = Date().addingTimeInterval(seconds)
        repeat {
            if done() { return true }
            usleep(10_000)
        } while Date() < end
        return done()
    }

    static func page(_ paths: LampDPaths, _ query: RunLogQuery = RunLogQuery(run: "t1#1"), now: Date = Date()) -> RunLogPage? {
        try? RunLogReader(paths: paths).page(query, now: now).get()
    }

    static let suite = TestSuite("lampd: a run's log", [

        TestCase("What the process writes is in the file before anybody is told, numbered from 1, 0600 in a folder 0700") { t in
            with { paths, files in
                let box = Box()
                let writer = RunLogWriter(name, files: files, pace: quick(), told: { records in
                    let there = file(files.path(name, attempt: 1))
                    for record in records { box.add(there.firstRange(of: record.encoded()) != nil ? "there \(record.seq)" : "not there \(record.seq)") }
                })
                writer.start()
                writer.took(.out, bytes("one\ntwo\n"))
                writer.took(.err, bytes("warn\nhalf"))
                writer.took(.err, bytes(" done\n"))
                t.expectEqual(box.all, ["there 1", "there 2", "there 3", "there 4"])
                let summary = writer.finish()
                let read = records(files.path(name, attempt: 1), t)
                t.expectEqual(read.map(\.seq), [1, 2, 3, 4, 5])
                t.expectEqual(read.map(\.text), ["one", "two", "warn", "half done", ""])
                t.expectEqual(read.map(\.stream), [.out, .out, .err, .err, .sys])
                t.expectEqual(read.last?.end, true)
                t.expectEqual(summary.path, "task-logs/t1-1.ndjson", "relative to the state folder")
                t.expectEqual(summary.records, 5)
                var info = stat()
                stat(files.path(name, attempt: 1), &info)
                t.expectEqual(info.st_mode & 0o777, 0o600)
                stat(files.folder, &info)
                t.expectEqual(info.st_mode & 0o777, 0o700)
            }
        },

        TestCase("run-log-store.test.ts:315 — once it is closed nothing is added; its size and its hash are the file's") { t in
            with { paths, files in
                let writer = RunLogWriter(name, files: files, pace: quick())
                writer.start()
                writer.took(.out, bytes("accepted\nand a last word with no end"))
                let summary = writer.finish()
                writer.took(.err, bytes("too late\n"))
                writer.note("too late")
                writer.ended(.out)
                usleep(300_000)
                let path = files.path(name, attempt: 1)
                t.expectEqual(records(path, t).map(\.text), ["accepted", "and a last word with no end", ""])
                t.expectEqual(summary.bytes, file(path).count)
                t.expectEqual(summary.sha256, RunLogHash.file(path))
                t.expectEqual(summary.sha256?.count, 64)
                t.expectEqual(writer.finish(), summary, "closed twice is closed once")
                t.expectEqual(page(paths)?.state, .complete)
            }
        },

        TestCase("run-log-store.test.ts:149 — every attempt is kept: a second never opens, cuts or continues the first's file") { t in
            with { paths, files in
                var first: [UInt8] = []
                for attempt in 1...3 {
                    let writer = RunLogWriter(name, files: files, pace: quick())
                    writer.start()
                    writer.took(.err, bytes("attempt-\(attempt)\n"))
                    let summary = writer.finish()
                    t.expectEqual(writer.attempt, attempt)
                    t.expectEqual(records(files.path(name, attempt: attempt), t).map(\.text), ["attempt-\(attempt)", ""])
                    t.expectEqual(summary.sha256, RunLogHash.file(files.path(name, attempt: attempt)))
                    if attempt == 1 { first = file(files.path(name, attempt: 1)) }
                }
                t.expectEqual(file(files.path(name, attempt: 1)), first, "the first is as it was")
                t.expectEqual(files.attempts(name), [1, 2, 3])
                t.expectEqual(page(paths)?.attempt, 3, "the last is the one that is read")
                t.expectEqual(page(paths)?.entries.map(\.text), ["attempt-3"])
                t.expectEqual(page(paths, RunLogQuery(run: "t1#1", attempt: 1))?.entries.map(\.text), ["attempt-1"])
                t.expectEqual(page(paths)?.tries.map(\.attempt), [1, 2, 3])
                unlink(files.path(name, attempt: 1))
                t.expectEqual(files.attempts(name), [2, 3], "a first that is gone hides nothing")
            }
        },

        TestCase("A first attempt cut halfway through a record stays as it ended, and its second is whole") { t in
            with { paths, files in
                try? LampDPaths.makeDirectory(files.folder)
                let whole = RunLogRecord(seq: 1, at: Date(), stream: .out, text: "kept").encoded()
                _ = FileManager.default.createFile(atPath: files.path(name, attempt: 1), contents: Data(whole + whole.prefix(20)))
                let cut = page(paths)
                t.expectEqual(cut?.state, .cut)
                t.expectEqual(cut?.entries.map(\.text), ["kept"])
                t.expectEqual(cut?.torn, 20)
                let writer = RunLogWriter(name, files: files, pace: quick())
                writer.start()
                writer.took(.out, bytes("again\n"))
                _ = writer.finish()
                t.expectEqual(records(files.path(name, attempt: 2), t).first?.seq, 1)
                t.expectEqual(file(files.path(name, attempt: 1)).count, whole.count + 20, "not touched")
            }
        },

        TestCase("It is live while its writer holds it, cut when the writer is gone, and whoever looks disturbs nobody") { t in
            with { paths, files in
                t.expectNil(page(paths), "no such run")
                try? LampDPaths.makeDirectory(files.folder)
                _ = FileManager.default.createFile(atPath: files.path(RunName(execution: "t2", n: 1), attempt: 1), contents: Data())
                t.expectEqual(page(paths, RunLogQuery(run: "t2#1"))?.state, RunLogState.none, "nobody wrote in it")
                var writer: RunLogWriter? = RunLogWriter(name, files: files, pace: quick())
                writer?.start()
                t.expectEqual(page(paths)?.state, .live)
                t.expectEqual(page(paths)?.entries.count, 0, "nothing written yet")
                for n in 0..<200 {
                    writer?.took(.out, bytes("\(n)\n"))
                    t.expectEqual(page(paths, RunLogQuery(run: "t1#1", limit: 1))?.entries.first?.text, "\(n)")
                }
                writer = nil
                t.expect(until(2) { page(paths)?.state == .cut }, "\(String(describing: page(paths)?.state))")
            }
        },

        TestCase("A link in the place of a log is not followed, to write or to read") { t in
            with { paths, files in
                try? LampDPaths.makeDirectory(files.folder)
                let other = paths.home + "/other"
                _ = FileManager.default.createFile(atPath: other, contents: Data("mine\n".utf8))
                try? FileManager.default.createSymbolicLink(atPath: files.path(name, attempt: 1), withDestinationPath: other)
                t.expectEqual(files.attempts(name), [], "a link is no log")
                t.expectNil(page(paths, RunLogQuery(run: "t1#1", attempt: 1)))
                let writer = RunLogWriter(name, files: files, pace: quick())
                writer.start()
                writer.took(.out, bytes("x\n"))
                _ = writer.finish()
                t.expectEqual(String(decoding: file(other), as: UTF8.self), "mine\n")
                t.expectEqual(writer.attempt, 2)
                t.expect(!RunLogReader(paths: paths).raw(name, attempt: 1, from: 0) { _ in t.fail("read"); return true }, "not read")
            }
        },

        TestCase("An unended line can be read a moment after it was written, and its end takes its place") { t in
            with { paths, files in
                let writer = RunLogWriter(name, files: files, pace: quick())
                writer.start()
                writer.took(.out, bytes("before\ndownloading 40% "))
                t.expect(until(2) { page(paths)?.unfinished.map(\.text) == ["downloading 40% "] }, "\(String(describing: page(paths)?.unfinished))")
                t.expectEqual(page(paths)?.entries.map(\.text), ["before"])
                let count = records(files.path(name, attempt: 1), t).count
                usleep(500_000)
                t.expectEqual(records(files.path(name, attempt: 1), t).count, count, "said once, as it did not grow")
                writer.took(.out, bytes("done\n"))
                t.expectEqual(page(paths)?.entries.map(\.text), ["before", "downloading 40% done"])
                t.expectEqual(page(paths)?.unfinished.count, 0)
                t.expectEqual(page(paths)?.gaps, [])
                _ = writer.finish()
            }
        },

        TestCase("Nothing secret reaches the disk: not the value given, not its halves, not a shape, not a key on many lines") { t in
            with { paths, files in
                let secret = "example-Secret_value-0123456789"
                let writer = RunLogWriter(name, files: files, known: [secret], pace: quick())
                writer.start()
                for piece in ["a \(secret.prefix(9))", "\(secret.dropFirst(9)) b\n", "GITHUB_TOKEN=ghp_", "abcdefghijklmnopqrstuvwxyz0123456789", "\n"] {
                    writer.took(.out, bytes(piece))
                    usleep(250_000)
                }
                writer.took(.err, bytes("-----BEGIN OPENSSH PRIVATE KEY-----\nb3BlbnNzaC1rZXktdjEAAAAA\n"))
                usleep(250_000)
                writer.took(.err, bytes("AAAAc2VjcmV0LWtleQ\n-----END OPENSSH PRIVATE KEY-----\nafter\n"))
                writer.took(.out, bytes("the last word is ghp_abcdefghijklmnopqrstuvwxyz0123456789"))
                _ = writer.finish()
                let text = String(decoding: file(files.path(name, attempt: 1)), as: UTF8.self)
                for piece in [secret, "example-S", "Secret_value", "0123456789", "ghp_", "b3BlbnNzaC1r", "AAAAc2Vjcm"] { t.expect(!text.contains(piece), "\(piece) in \(text)") }
                t.expect(text.contains("***REDACTED***") && text.contains("after"), text)
            }
        },

        TestCase("A line of 20 MB is one record of at most 8 MiB that says what it lacks, and the next is whole") { t in
            with { paths, files in
                let writer = RunLogWriter(name, files: files, pace: quick(), clean: { text, _ in text })
                writer.start()
                let chunk = [UInt8](repeating: 0x61, count: 1 << 16)
                for _ in 0..<320 { writer.took(.out, chunk[...]) }
                writer.took(.out, bytes("\nnext\n"))
                _ = writer.finish()
                let data = file(files.path(name, attempt: 1))
                let first = data.split(separator: 0x0A)[0]
                t.expect(first.count + 1 <= RunLogRecord.maxBytes, "\(first.count)")
                let read = RunLogRecord.read(first)
                t.expectEqual((read?.omitted ?? 0) + (read?.text.utf8.count ?? 0) + 4096, 320 << 16, "and 4 KiB at the cut, in case it was a credential's")
                t.expectEqual(page(paths)?.entries.map(\.text), ["next"])
                t.expectEqual(page(paths)?.earlier, true, "more than a page is read of it")
                let before = page(paths, RunLogQuery(run: "t1#1", before: page(paths)?.start ?? 0))
                t.expectEqual(before?.entries.map(\.seq), [1, 1])
                t.expectEqual(before?.entries.last?.text, "\(read?.omitted ?? 0) bytes of this line were too many to keep")
            }
        },

        TestCase("Two who read while it is written have each every record, once and in order; so does one that came late") { t in
            with { paths, files in
                let writer = RunLogWriter(name, files: files, pace: quick())
                writer.start()
                let lines = 3000
                let readers = DispatchGroup()
                let seen = [Box(), Box(), Box()]
                for (index, box) in seen.enumerated() {
                    readers.enter()
                    Thread.detachNewThread {
                        if index == 2 { usleep(300_000) }
                        var from = 0
                        let end = Date().addingTimeInterval(60)
                        while Date() < end {
                            guard let page = page(paths, RunLogQuery(run: "t1#1", from: from, limit: [7, 200, 500][index])) else { usleep(1000); continue }
                            for entry in page.entries { box.add("\(entry.seq) \(entry.text)") }
                            if !page.gaps.isEmpty || !page.damaged.isEmpty || page.torn != 0 { box.add("bad \(page.gaps) \(page.damaged) \(page.torn)") }
                            from = page.next
                            if !page.more, page.state == .complete { break }
                            if !page.more { usleep(500) }
                        }
                        readers.leave()
                    }
                }
                for n in 1...lines { writer.took(.out, bytes("line \(n)\n")) }
                _ = writer.finish()
                t.expectEqual(readers.wait(timeout: .now() + 70), .success)
                let want = (1...lines).map { "\($0) line \($0)" }
                for (index, box) in seen.enumerated() { t.expect(box.all == want, "reader \(index): \(box.all.count), \(box.all.filter { $0.hasPrefix("bad") }.prefix(3))") }
            }
        },

        TestCase("Thirty days after its last word a log is gone, its tries still said; one that is written, and one a day younger, are not") { t in
            with { paths, files in
                let store = try! Store.open(paths)
                try! store.write { tx in
                    try tx.write(StoreChild.task("t1"))
                    for n in 1...3 { try tx.write(StoreChild.run("t1", .finished, n: n), by: "test") }
                }
                for n in 1...3 {
                    let writer = RunLogWriter(RunName(execution: "t1", n: n), files: files, pace: quick())
                    writer.start()
                    writer.took(.out, bytes("x\n"))
                    let summary = writer.finish()
                    try! store.write { try $0.save(Engine.RunLog(run: "t1#\(n)", path: summary.path!, bytes: summary.bytes!, startedAt: Date())) }
                }
                let live = RunLogWriter(RunName(execution: "t2", n: 1), files: files, pace: quick())
                live.start()
                _ = FileManager.default.createFile(atPath: files.folder + "/notes.txt", contents: Data())
                func age(_ path: String, _ days: Double) {
                    var times = [timeval(tv_sec: time(nil) - Int(days * 86_400), tv_usec: 0), timeval(tv_sec: time(nil) - Int(days * 86_400), tv_usec: 0)]
                    utimes(path, &times)
                }
                age(files.path(RunName(execution: "t1", n: 1), attempt: 1), 30.01)
                age(files.path(RunName(execution: "t1", n: 2), attempt: 1), 29.99)
                age(files.path(RunName(execution: "t2", n: 1), attempt: 1), 400)
                age(files.folder + "/notes.txt", 400)
                t.expectEqual(files.sweep(now: Date()), ["t1-1.ndjson"])
                t.expectEqual(page(paths, RunLogQuery(run: "t1#1"))?.state, .gone)
                t.expectEqual(page(paths, RunLogQuery(run: "t1#1"))?.keptDays, 30)
                t.expectEqual(page(paths, RunLogQuery(run: "t1#2"))?.tries.map(\.log), [.gone, .complete, .complete])
                t.expectEqual(page(paths, RunLogQuery(run: "t2#1"))?.state, .live)
                t.expect(RunLogFiles.exists(files.folder + "/notes.txt"), "what is not a log is not its own")
                t.expectEqual(files.sweep(now: Date()), [])
                _ = live.finish()
            }
        },
    ])

    final class Box: @unchecked Sendable {
        private let lock = NSLock()
        private var items: [String] = []
        func add(_ item: String) { lock.lock(); items.append(item); lock.unlock() }
        var all: [String] { lock.lock(); defer { lock.unlock() }; return items }
    }
}

extension Array where Element == UInt8 {
    func firstRange(of other: [UInt8]) -> Range<Int>? { Data(self).range(of: Data(other)) }
}
