import Foundation
import LampBoardCore
@testable import LampDKit
import TestKit

/// A run that writes 200 MB (E-E19, E-E16): kept whole, in little memory, and
/// read by pages while it is written and after. `RUN_LOG_MB` says how many.
enum RunLogBigSuite {

    static let megabytes = ProcessInfo.processInfo.environment["RUN_LOG_MB"].flatMap(Int.init) ?? 20

    /// The most a process held, from `/proc`.
    static func peak(_ pid: pid_t) -> Int {
        let text = (try? String(contentsOfFile: "/proc/\(pid)/status", encoding: .utf8)) ?? ""
        let line = text.split(separator: "\n").first { $0.hasPrefix("VmHWM:") }
        return line.flatMap { $0.split(whereSeparator: { !$0.isNumber }).first.flatMap { Int($0) } } ?? 0
    }

    static let suite = TestSuite("lampd: a run that writes a lot", [

        TestCase("Every line of it is in its log, the unit holds a little of it, and a page costs what a page costs") { t in
            RunLogCircuitSuite.machine(t) { m in
                let id = "big", lines = megabytes * 1024
                let unit = RunLogKillSuite.exec(m, id, kind: 1, lines: lines)
                var top = 0, longest = 0.0, pages = 0
                let end = Date().addingTimeInterval(900)
                var done = false
                while !done, Date() < end {
                    unit.wait(0.2)
                    done = unit.end != nil
                    top = max(top, peak(unit.pid))
                    let began = Date()
                    let page = RunLogWriterSuite.page(m.paths, RunLogQuery(run: "\(id)#1"))
                    longest = max(longest, Date().timeIntervalSince(began))
                    if page != nil { pages += 1 }
                    t.expectEqual(page?.damaged ?? [], [])
                }
                t.expectEqual(unit.end, .exited(3), "it ended by itself, with no answer a command gives")
                t.expect(top < 150_000, "\(top) KB at most")
                t.expect(longest < 3, "a page of its end took \(longest) s at most, \(pages) asked while it was written")
                let size = RunLogWriterSuite.file(m.paths.stateDirectory + "/task-logs/\(id)-1.ndjson").count
                t.expect(size > megabytes * 900_000, "\(size) bytes")
                let read = RunLogKillSuite.whole(m.paths, id)
                t.expectEqual(read.problems, [])
                t.expect(read.lines == Array(1...lines), "\(read.lines.count) of \(lines)")
                t.expectEqual(read.state, .complete)
                // A word that is on one line, looked for from the beginning.
                var from = 0, found: [String] = [], asked = 0
                while true {
                    guard let page = RunLogWriterSuite.page(m.paths, RunLogQuery(run: "\(id)#1", from: from, find: "line \(lines) ")) else { break }
                    asked += 1
                    found += page.entries.map { String($0.text.prefix(12)) }
                    from = page.next
                    if !page.more { break }
                }
                t.expectEqual(found.count, 1)
                t.expect(asked <= size / RunLogPager.scanLimit + 2, "\(asked) pages")
                print("    \(size) bytes, \(top) KB at most, longest page \(Int(longest * 1000)) ms, found in \(asked) pages")
            }
        },
    ])
}
