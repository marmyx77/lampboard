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

/// `kill -9` of the unit, of the service, and of both, at any moment of a line,
/// with the binary itself (E-E19): what was written up to that second is read,
/// nothing half is served, and the numbers have no hole. `RUN_LOG_KILLS` says how
/// many times.
enum RunLogKillSuite {

    typealias Machine = RunCircuitSuite.Machine
    static let times = ProcessInfo.processInfo.environment["RUN_LOG_KILLS"].flatMap(Int.init) ?? 24

    /// Lines of four kinds, each numbered; `count` says how many are out.
    static func script(_ kind: Int, _ home: String, _ id: String, lines: Int) -> String {
        let size = [10, 900, 200_000, 900][kind]
        // The last kind ends in the middle of a line, and stays there.
        let last = kind == 3 ? "printf 'half of a line that goes on '; sleep 60" : ":"
        return """
            pad=$(printf '%*s' \(size) '' | tr ' ' x)
            i=0
            while [ $i -lt \(lines) ]; do i=$((i+1)); printf 'line %d %s\\n' $i "$pad"; echo $i > '\(home)/\(id).count'; done
            \(last)
            """
    }

    /// Started and reaped here: Foundation never learns of the end of a child
    /// whose own child lives.
    final class Child {
        let spawned: RunSpawn
        private(set) var end: RunSpawn.End?
        var pid: pid_t { spawned.pid }

        init?(_ m: Machine, _ words: [String]) {
            guard let spawned = try? RunSpawn.start(m.lampd, words, directory: m.home, environment: m.environment) else { return nil }
            self.spawned = spawned
        }

        deinit { for fd in [spawned.input, spawned.output, spawned.errors] { close(fd) } }

        func wait(_ seconds: TimeInterval = 60) { _ = RunLogWriterSuite.until(seconds) { end = end ?? spawned.reap(); return end != nil } }

        func reap() {
            kill(pid, SIGKILL)
            wait()
        }
    }

    static func spawn(_ m: Machine, _ words: [String]) -> Child { Child(m, words)! }

    static func exec(_ m: Machine, _ id: String, kind: Int, lines: Int) -> Child {
        let body = "#!/bin/bash\ncat > /dev/null\n" + script(kind, m.home, id, lines: lines) + "\n"
        let command = m.home + "/bin/adapter-\(id)"
        _ = FileManager.default.createFile(atPath: command, contents: Data(body.utf8), attributes: [.posixPermissions: 0o755])
        let spec = TaskSpec(id: id, adapter: .command, folder: m.home + "/work", instructions: "x", command: command)
        try? TaskLedger(paths: m.paths).write(tasks: [TaskRecord(id: id, spec: spec, origin: .person, team: nil, status: .ready, at: Date())],
                                              runs: [TaskRunRecord(task: id, run: 1, unit: "u", phase: .launched, at: Date(), account: "command:x")])
        return spawn(m, ["task", "exec", "--id", id, "--run", "1"])
    }

    static func count(_ m: Machine, _ id: String) -> Int {
        (try? String(contentsOfFile: "\(m.home)/\(id).count", encoding: .utf8)).flatMap { Int($0.trimmingCharacters(in: .whitespacesAndNewlines)) } ?? 0
    }

    /// All of a log, page by page, as its reader has it; what is wrong with it.
    static func whole(_ paths: LampDPaths, _ id: String) -> (lines: [Int], problems: [String], state: RunLogState?, unfinished: [String]) {
        var lines: [Int] = [], problems: [String] = [], from = 0, next = 1
        while true {
            guard let page = RunLogWriterSuite.page(paths, RunLogQuery(run: "\(id)#1", from: from, limit: 500)) else { return (lines, problems + ["no page"], nil, []) }
            for gap in page.gaps { problems.append("gap \(gap)") }
            for damage in page.damaged { problems.append("damage \(damage)") }
            for entry in page.entries {
                if entry.seq < next { problems.append("\(entry.seq) after \(next - 1)") }
                next = entry.seq + 1
                let words = entry.text.split(separator: " ")
                guard entry.kind == .out else { continue }
                if words.count == 3, words[0] == "line", let n = Int(words[1]), words[2].allSatisfy({ $0 == "x" }), entry.text.count + (entry.cut ?? 0) >= 10 {
                    lines.append(n)
                } else { problems.append("«\(entry.text.prefix(60))»") }
            }
            from = page.next
            if !page.more { return (lines, problems, page.state, page.unfinished.map(\.text)) }
        }
    }

    static func left(_ m: Machine, _ id: String) {
        guard let store = try? Store.open(m.paths), let run = try? store.read({ try $0.get(Engine.Run.self, "\(id)#1") }), let group = run.pgid else { return }
        kill(-pid_t(group), SIGKILL)
    }

    static let suite = TestSuite("lampd: a run's log and kill -9", [

        TestCase("The unit killed outright, at any moment: what was out a second before is read, nothing half, no hole") { t in
            RunLogCircuitSuite.machine(t) { m in
                var halves = 0, torn = 0
                for i in 0..<times {
                    let id = "u\(i)", kind = i % 4
                    let unit = exec(m, id, kind: kind, lines: kind == 3 ? 5 : 1_000_000)
                    let began = RunLogWriterSuite.until(20) { count(m, id) >= (kind == 2 ? 2 : 5) }
                    t.expect(began, "\(id) began")
                    usleep(UInt32.random(in: 0...400_000))
                    let before = count(m, id)
                    // What is out now must be read; what the pipe holds in the meantime need not.
                    usleep(1_000_000)
                    unit.reap()
                    let path = m.paths.stateDirectory + "/task-logs/\(id)-1.ndjson"
                    let data = RunLogWriterSuite.file(path)
                    if data.last != 0x0A { torn += 1 }
                    let read = whole(m.paths, id)
                    t.expectEqual(read.problems, [], "\(id), kind \(kind)")
                    t.expectEqual(read.lines, Array(1...max(1, read.lines.count)), "\(id): every line, once, in order")
                    t.expect(read.lines.count >= before, "\(id), kind \(kind): \(read.lines.count) read, \(before) were out a second before")
                    t.expectEqual(read.state, .cut, id)
                    if kind == 3 {
                        t.expectEqual(read.unfinished, ["half of a line that goes on "], id)
                        halves += 1
                    }
                    left(m, id)
                }
                print("    \(times) kills, \(halves) in the middle of the process's line, \(torn) in the middle of a record")
            }
        },

        TestCase("The service killed outright while it is read over v1: the run and its log go on, and who was reading goes on from where they were") { t in
            RunLogCircuitSuite.machine(t) { m in
                for i in 0..<max(2, times / 4) {
                    let id = "s\(i)"
                    let service = spawn(m, ["serve"])
                    t.expect(RunLogWriterSuite.until(20) { FileManager.default.fileExists(atPath: m.paths.socket) }, "serving")
                    let unit = exec(m, id, kind: 1, lines: 400)
                    _ = RunLogWriterSuite.until(20) { count(m, id) >= 5 }
                    var seqs: [Int] = [], from = 0, problems = 0
                    func take(_ channel: RunLogCircuitSuite.Channel, until end: () -> Bool) {
                        while !end() {
                            guard case .runLog(let page)? = channel.ask(.runLog(RunLogQuery(run: "\(id)#1", from: from, limit: 50)), within: 5) else { return }
                            seqs += page.entries.map(\.seq)
                            problems += page.gaps.count + page.damaged.count
                            from = page.next
                            if !page.more, page.state == .complete { return }
                        }
                    }
                    let channel = RunLogCircuitSuite.Channel(m)
                    let stop = Date().addingTimeInterval(Double.random(in: 0.05...0.4))
                    Thread.detachNewThread {
                        while Date() < stop { usleep(1000) }
                        kill(service.pid, SIGKILL)
                    }
                    take(channel) { false }
                    service.wait()
                    unlink(m.paths.socket)
                    let again = spawn(m, ["serve"])
                    t.expect(RunLogWriterSuite.until(20) { FileManager.default.fileExists(atPath: m.paths.socket) }, "serving again")
                    let end = Date().addingTimeInterval(60)
                    while Date() < end {
                        take(RunLogCircuitSuite.Channel(m)) { Date() >= end }
                        if RunLogWriterSuite.page(m.paths, RunLogQuery(run: "\(id)#1", from: from))?.state == .complete,
                           RunLogWriterSuite.page(m.paths, RunLogQuery(run: "\(id)#1", from: from))?.entries.isEmpty == true { break }
                        usleep(20_000)
                    }
                    unit.wait()
                    again.reap()
                    unlink(m.paths.socket)
                    t.expectEqual(problems, 0, id)
                    t.expectEqual(seqs, Array(1...401), "\(id): the note and 400 lines, once each")
                }
            }
        },

        TestCase("Both killed outright: a service that comes back serves what there is, the same, and says it ended without a last word") { t in
            RunLogCircuitSuite.machine(t) { m in
                for i in 0..<max(2, times / 4) {
                    let id = "b\(i)", kind = i % 3
                    let service = spawn(m, ["serve"])
                    t.expect(RunLogWriterSuite.until(20) { FileManager.default.fileExists(atPath: m.paths.socket) }, "serving")
                    let unit = exec(m, id, kind: kind, lines: 1_000_000)
                    _ = RunLogWriterSuite.until(20) { count(m, id) >= 2 }
                    usleep(UInt32.random(in: 0...300_000))
                    let before = count(m, id)
                    usleep(1_000_000)
                    let first = RunLogCircuitSuite.Channel(m)
                    guard case .runLog(let live)? = first.ask(.runLog(RunLogQuery(run: "\(id)#1", from: 0, limit: 50))) else { t.fail("\(id): no page"); continue }
                    kill(unit.pid, SIGKILL)
                    kill(service.pid, SIGKILL)
                    unit.wait()
                    service.wait()
                    unlink(m.paths.socket)
                    let again = spawn(m, ["serve"])
                    t.expect(RunLogWriterSuite.until(20) { FileManager.default.fileExists(atPath: m.paths.socket) }, "serving again")
                    guard case .runLog(let after)? = RunLogCircuitSuite.Channel(m).ask(.runLog(RunLogQuery(run: "\(id)#1", from: 0, limit: 50))) else { t.fail("\(id): no page after"); continue }
                    t.expectEqual(Array(after.entries.prefix(live.entries.count)), live.entries, "\(id): the same")
                    t.expectEqual(after.state, .cut)
                    let read = whole(m.paths, id)
                    t.expectEqual(read.problems, [], id)
                    t.expect(read.lines.count >= before, "\(id): \(read.lines.count) of \(before)")
                    t.expectEqual(read.state, .cut)
                    again.reap()
                    unlink(m.paths.socket)
                    left(m, id)
                }
            }
        },
    ])
}
