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

/// A process of this binary that makes a folder ready, reads what was left in one, or
/// takes one away, and is killed where it is told.
enum FolderChild {

    static func paths(_ home: String) -> LampDPaths { LampDPaths(home: home, stateDirectory: home + "/state", configDirectory: home + "/config", runtimeDirectory: home + "/run") }

    static func main(_ words: [String]) -> Int32 {
        guard words.count >= 4 else { return 64 }
        let p = paths(words[1]), id = words[2]
        if let point = FolderFault(rawValue: words[3]) { FolderFault.at = { if $0 == point { kill(getpid(), SIGKILL) } } }
        do {
            let store = try Store.open(p)
            if words[0] == "remove" {
                if case .stays(let why) = try WorktreeKeeper(paths: p, store: store).remove(id) { print(why.joined(separator: " | ")); return 3 }
                return 0
            }
            guard let run = try store.read({ try $0.get(Engine.Run.self, id) }), let record = try store.read({ try $0.record(run.execution) }) else { return 65 }
            let executor = ExecutorSuite.executor(p, ExecutorSuite.FakeLauncher(paths: p))
            if words[0] == "left" { FolderMemory.ran(id); executor.folderLeft(run, now: Date()); return 0 }
            print(try executor.place(run, record, now: Date()))
            return 0
        } catch { print("\(error)"); return 3 }
    }

    struct Ended { var status: Int32; var killed: Bool; var out: String }

    static func start(_ words: [String]) throws -> (Process, Pipe) {
        let process = Process(), out = Pipe()
        process.executableURL = URL(fileURLWithPath: (try? FileManager.default.destinationOfSymbolicLink(atPath: "/proc/self/exe")) ?? CommandLine.arguments[0])
        process.arguments = ["--folder-child"] + words
        process.standardOutput = out
        try process.run()
        return (process, out)
    }
    static func wait(_ one: (Process, Pipe)) -> Ended {
        let said = one.1.fileHandleForReading.readDataToEndOfFile()
        one.0.waitUntilExit()
        return Ended(status: one.0.terminationStatus, killed: one.0.terminationReason == .uncaughtSignal, out: String(decoding: said, as: UTF8.self).trimmingCharacters(in: .newlines))
    }
    static func run(_ words: [String]) throws -> Ended { wait(try start(words)) }
}

enum FolderCrashSuite {

    typealias F = FolderF

    /// Whatever was killed: one worktree a task, each line's folder is git's, nothing of the project's touched, the store whole.
    static func check(_ t: Assertions, _ p: LampDPaths, _ repo: String, _ what: String) throws {
        let rows = F.worktrees(p)
        let current = Dictionary(grouping: rows.filter { [.preparing, .ready, .removing].contains($0.state) }, by: \.task)
        t.expect(current.values.allSatisfy { $0.count == 1 }, "\(what): one a task")
        let listed = try WorktreeGit(repo).worktrees()
        for row in rows where row.state == .ready {
            let entry = listed.first { FolderPath.same($0.path, row.path) }
            t.expectEqual(entry?.branch, row.branch, "\(what): \(row.path)"); t.expectEqual(entry?.lock, row.mark, "\(what): \(row.path)")
        }
        t.expectEqual(listed.filter { one in !rows.contains { FolderPath.same($0.path, one.path) } }.map(\.path), [repo], "\(what): every worktree has its line")
        t.expectEqual(F.text(repo + "/mine.txt"), "the person's", what)
        try Store.open(p).check()
    }

    /// The middle of three timings: a spike of load in one of them is not the length of the work.
    static func median(_ lengths: [TimeInterval]) -> TimeInterval { lengths.sorted()[lengths.count / 2] }

    static let suite = TestSuite("lampd folders: killed at any moment", [

        TestCase("killed -9 before and after each write of a worktree's making: the next makes it ready, once, and what was begun is never taken for whole") { t in
            for point in [FolderFault.written, .made, .ready] {
                FolderSuite.with(t) { p, repo in
                    F.write(repo + "/mine.txt", "the person's")
                    let record = F.record("a", repo), run = try F.run(p, record)
                    let dead = try FolderChild.run(["place", p.home, run.id, point.rawValue])
                    t.expect(dead.killed, "\(point): \(dead)")
                    let again = try FolderChild.run(["place", p.home, run.id, "-"])
                    t.expectEqual(again.status, 0, again.out)
                    t.expectEqual(again.out, repo + "/.claude/worktrees/a-a", "\(point)")
                    t.expectEqual(F.worktrees(p).filter { $0.state == .ready }.count, 1, "\(point)")
                    try check(t, p, repo, "\(point)")
                }
            }
        },

        TestCase("killed -9 around what a run left and around a removal: read again, or put right; a folder half taken away is never worked in") { t in
            FolderSuite.with(t) { p, repo in
                F.write(repo + "/mine.txt", "the person's")
                let record = F.record("a", repo), run = try F.run(p, record)
                _ = F.place(p, run, record)
                t.expect(try FolderChild.run(["left", p.home, run.id, "left"]).killed)
                t.expectEqual(F.row(p, run)?.leftBy, FolderRun.byExec)
                try F.end(p, run)
            }
            for point in [FolderFault.removing, .removed] {
                FolderRemovalSuite.with(t) { p, repo, row in
                    F.write(repo + "/mine.txt", "the person's")
                    t.expect(try FolderChild.run(["remove", p.home, row.id, point.rawValue]).killed, "\(point)")
                    let next = try F.whole(p, F.record("a", repo))
                    t.expectEqual(next.path, point == .removing ? row.path : repo + "/.claude/worktrees/a-a-2", next.reason)
                    try check(t, p, repo, "\(point)")
                }
            }
        },

        TestCase("a hundred kills -9 at any moment of it, git's own too: each time the next has one worktree, and nothing is lost or doubled") { t in
            FolderSuite.with(t) { p, repo in
                F.write(repo + "/mine.txt", "the person's")
                for n in 0..<40 { F.write(repo + "/many/f\(n).txt", String(repeating: "x", count: 20_000)) }
                F.git(repo, ["add", "many", ".gitignore"]); F.git(repo, ["commit", "-q", "-m", "many"])
                // How long one takes, to kill all along it: the median of three. One probe slowed by the
                // machine's load (a lane building beside it) stretched the span, most children ended before
                // their kill, and the case said «30 were killed» of a code that had not changed.
                var lengths: [TimeInterval] = []
                for k in 0..<3 {
                    let first = F.record("probe\(k)", repo), run = try F.run(p, first), from = Date()
                    _ = try FolderChild.run(["place", p.home, run.id, "-"])
                    lengths.append(Date().timeIntervalSince(from))
                    try F.end(p, run)
                }
                let length = Self.median(lengths)
                var killed = 0
                for n in 0..<100 {
                    let record = F.record("k\(n)", repo), run = try F.run(p, record)
                    let one = try FolderChild.start(["place", p.home, run.id, "-"])
                    usleep(UInt32(Double.random(in: 0...length) * 1_000_000))
                    kill(one.0.processIdentifier, SIGKILL)
                    if FolderChild.wait(one).killed { killed += 1 }
                    let again = try FolderChild.run(["place", p.home, run.id, "-"])
                    t.expectEqual(again.status, 0, "\(n): \(again.out)")
                    t.expectEqual(F.git(again.out, ["status", "--porcelain"]), "", "\(n): whole")
                    t.expectEqual(F.row(p, run)?.given?.path, again.out, "\(n)")
                    try F.end(p, run)
                }
                t.expect(killed > 60, "\(killed) were killed in the middle")
                try check(t, p, repo, "a hundred")
            }
        },

        TestCase("a hundred removals killed -9 at any moment: gone and said so, or there and whole; never half") { t in
            FolderRemovalSuite.with(t) { p, repo, row in
                F.write(repo + "/mine.txt", "the person's")
                // How long one takes: the median of three whole removals, the first and two more, so that
                // one slowed by the machine's load does not stretch the span (as above).
                var lengths: [TimeInterval] = []
                for k in 0..<3 {
                    let id: String
                    if k == 0 { id = row.id } else {
                        _ = try F.whole(p, F.record("probe\(k)", repo))
                        guard let made = F.worktrees(p).last else { return t.fail("no probe \(k)") }
                        id = made.id
                    }
                    let from = Date()
                    t.expectEqual(try FolderChild.run(["remove", p.home, id, "-"]).status, 0)
                    lengths.append(Date().timeIntervalSince(from))
                }
                let length = Self.median(lengths)
                var killed = 0
                for n in 0..<100 {
                    let got = try F.whole(p, F.record("r\(n)", repo))
                    guard let mine = F.worktrees(p).last, let path = got.path else { return t.fail("\(n): \(got.reason)") }
                    let one = try FolderChild.start(["remove", p.home, mine.id, "-"])
                    usleep(UInt32(Double.random(in: 0...length) * 1_000_000))
                    kill(one.0.processIdentifier, SIGKILL)
                    if FolderChild.wait(one).killed { killed += 1 }
                    usleep(30_000)
                    // Asked again: it ends, whichever way.
                    let again = try FolderChild.run(["remove", p.home, mine.id, "-"])
                    let there = FileManager.default.fileExists(atPath: path)
                    let state = F.worktrees(p).first { $0.id == mine.id }?.state
                    t.expect(there ? state != .removed : state == .removed, "\(n): \(there) \(state.map { "\($0)" } ?? "-") \(again.out)")
                    if there { t.fail("\(n): stays: \(again.out)") }
                }
                t.expect(killed > 30, "\(killed) were killed in the middle")
                                try check(t, p, repo, "a hundred")
            }
        },

        // theirs: server/src/services/heartbeat/workspaces.test.ts › heartbeat workspace module › shares one in-flight checkout across legacy and direct module callers
        // theirs: server/src/services/heartbeat/workspaces.test.ts › heartbeat workspace module › keeps concurrent repositories with the same basename in separate checkouts
        TestCase("fifty processes at once making one task's folder ready: one worktree, all told the same; fifty tasks: fifty; two repositories of one name are two") { t in
            FolderSuite.with(t) { p, repo in
                F.write(repo + "/mine.txt", "the person's")
                let run = try F.run(p, F.record("same", repo))
                let same = try (0..<50).map { _ in try FolderChild.start(["place", p.home, run.id, "-"]) }.map(FolderChild.wait)
                t.expectEqual(Set(same.map(\.out)), [repo + "/.claude/worktrees/same-same"])
                let runs = try (0..<50).map { try F.run(p, F.record("n\($0)", repo)).id }
                let many = try runs.map { try FolderChild.start(["place", p.home, $0, "-"]) }.map(FolderChild.wait)
                t.expectEqual(many.filter { $0.status != 0 }.map(\.out), [])
                t.expectEqual(Set(many.map(\.out)).count, 50)
                try check(t, p, repo, "fifty")
                let twin = F.repository(p.home + "/elsewhere/repo")
                try F.set(p, FolderPlan.scope(folder: twin), F.isolated)
                let there = try F.whole(p, F.record("twin", twin))
                t.expectEqual(there.path, twin + "/.claude/worktrees/twin-twin", there.reason)
            }
        },
    ])
}
