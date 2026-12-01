import Foundation
import LampBoardCore
@testable import LampDKit
import TestKit

/// Every write of work's, killed -9 at each of its points and at random, and asked for by
/// fifty processes at once: whole or not at all, and by one of them.
enum WorkKillSuite {

    static let t0 = WorkF.t0

    static func op(_ p: LampDPaths, _ what: String, _ args: [String], at: Date, fault: String = "-", nth: Int = 1) -> Process {
        WorkChild.spawn(["op", p.home, "\(at.timeIntervalSince1970)", what, fault, "\(nth)"] + args)
    }

    /// What holds whatever was killed.
    static func check(_ t: Assertions, _ p: LampDPaths, _ said: String) {
        do {
            let store = try Store.open(p)
            try store.check()
            try store.read { tx in
                for row in try tx.all(Engine.Work.self) {
                    let n = try tx.fact(row.item)["assignment"]?.int ?? 0
                    if let role = row.role, row.state != .backlog, n > 0, row.item.hasPrefix("i") {
                        let wake = try tx.all(Engine.Wake.self, where: "idempotencyKey = ?", [.text("assigned:\(row.item):\(n)")]).first
                        t.expect(wake?.role == role, "\(said): \(row.item) is \(role)'s and its wake is \(wake?.role ?? "none")'s")
                    }
                    let open = try tx.all(Engine.Wake.self, where: "item = ? AND reason = 'issue_assigned' AND state IN ('requested', 'held', 'queued')", [.text(row.item)])
                    t.expect(open.count <= 1, "\(said): \(row.item) has \(open.count) open assignments")
                    if let role = row.role { t.expect(open.allSatisfy { $0.role == role }, "\(said): a wake of one it is not given to") }
                    t.expect((row.run == nil) == (row.lockedAt == nil), "\(said): a hold with no moment")
                }
                for timer in try tx.roleTimers() {
                    let wakes = try tx.all(Engine.Wake.self, where: "reason = 'heartbeat_timer'")
                    t.expect(timer.last == nil ? wakes.isEmpty : wakes.contains { EngineRowCodec.stamp($0.requestedAt) == timer.last }, "\(said): an interval with no wake, or a wake of no interval")
                    t.expectEqual(Set(wakes.map(\.requestedAt)).count, wakes.count, "\(said): twice in one interval")
                }
                for run in try tx.all(Engine.Run.self, where: "state = 'queued'") {
                    t.expect(try !WakeDesk.wakes(tx, of: run.id, [.queued]).isEmpty || run.execution.hasPrefix("keep"), "\(said): a run in line for nothing")
                }
                let twice = try tx.query("SELECT idempotencyKey FROM wakes WHERE idempotencyKey IS NOT NULL AND state NOT IN ('skipped', 'cancelled') GROUP BY idempotencyKey HAVING count(*) > 1")
                t.expectEqual(twice.count, 0, "\(said): one cause, two wakes")
            }
        } catch { t.fail("\(said): \(error)") }
    }

    static let suite = TestSuite("lampd: work, killed and raced", [

        TestCase("each write killed at each point of its transaction, and a hundred more at random: whole or not at all; asked again, it is done") { t in
            WorkF.with(t) { p in
                CheckoutSuite.team(p, items: (0..<6).map { "i\($0)" })
                try Store.open(p).write { try $0.set(RetrySwitch.name, to: "on", by: "check"); try $0.set(RoleSwitch.name, to: "on", by: "check") }
                let run = CheckoutSuite.going(p, "keep", role: "qa")
                _ = WorkCommand.run(["timer", "--project", "shop", "--role", "qa", "--every", "15"], paths: p, caller: .person, now: t0)
                var now = t0 + 2000
                let points = ["begun", "firstStatement", "beforeCommit", "committed"]
                var plan: [(String, String, [String])] = []
                for what in 0..<8 { for point in points {
                    let item = "i\(what % 6)"
                    switch what {
                    case 0: plan.append((point, "person", ["assign", "--item", item, "--to", "qa"]))
                    case 1: plan.append((point, "person", ["assign", "--item", item, "--to", "cto"]))
                    case 2: plan.append((point, "run", [run.id, "take", "--item", "i0"]))
                    case 3: plan.append((point, "run", [run.id, "block", "--item", "i0", "--on", "i5"]))
                    case 4: plan.append((point, "person", ["depends", "--item", item, "--on", "i5"]))
                    case 5: plan.append((point, "timers", []))
                    case 6: plan.append((point, "causes", []))
                    default: plan.append((point, "person", ["session", "--project", "shop", "--role", "qa", "--fresh"]))
                    }
                } }
                var seeded = SystemRandomNumberGenerator(), killed = 0, reached = Set<String>()
                for round in 0..<(plan.count + 100) {
                    let (point, what, args) = round < plan.count ? plan[round] : plan.randomElement(using: &seeded)!
                    let nth = round < plan.count ? 1 : Int.random(in: 1...6, using: &seeded)
                    now += 1000
                    let one = op(p, what, args, at: now, fault: point, nth: nth)
                    one.waitUntilExit()
                    if one.terminationReason == .uncaughtSignal { killed += 1; reached.insert(point) }
                    check(t, p, "\(round): \(what) \(args.first ?? "") at \(point)")
                    // Asked again with nothing killing it.
                    let again = op(p, what, args, at: now + 10)
                    again.waitUntilExit()
                    t.expect(again.terminationReason == .exit, "\(what) \(args)")
                    check(t, p, "\(round) again: \(what)")
                }
                // Not every point is on every road: a write that finds nothing to do commits nothing.
                t.expect(killed >= 30, "killed \(killed) of \(plan.count + 100)")
                t.expectEqual(reached, Set(points))
            }
        },

        TestCase("fifty processes at each gate: one interval claimed, one message taken back, one change of it, and a piece of work given by fifty at once has one owner and one wake") { t in
            WorkF.with(t) { p in
                CheckoutSuite.team(p, items: ["i0"])
                try Store.open(p).write { try $0.set(RetrySwitch.name, to: "on", by: "check"); try $0.set(RoleSwitch.name, to: "on", by: "check") }
                _ = WorkCommand.run(["timer", "--project", "shop", "--role", "qa", "--every", "15"], paths: p, caller: .person, now: t0)
                func storm(_ what: String, at: Date, _ args: (Int) -> [String]) -> [String] {
                    try? FileManager.default.removeItem(atPath: p.home + "/op.log")
                    _ = FileManager.default.createFile(atPath: p.home + "/gate", contents: nil)
                    let all = (0..<50).map { op(p, what, args($0), at: at) }
                    usleep(200_000)
                    try? FileManager.default.removeItem(atPath: p.home + "/gate")
                    all.forEach { $0.waitUntilExit() }
                    return ((try? String(contentsOfFile: p.home + "/op.log", encoding: .utf8)) ?? "").split(separator: "\n").map(String.init)
                }
                for i in 0..<5 {
                    let at = t0 + 2000 + Double(i) * 1000
                    _ = storm("timers", at: at) { _ in [] }
                    t.expectEqual(try Store.open(p).read { try $0.query("SELECT count(*) AS n FROM wakes WHERE reason = 'heartbeat_timer'").first?["n"]?.int ?? -1 }, i + 1)
                }
                for i in 0..<5 {
                    let said = storm("person", at: t0 + 9000 + Double(i)) { ["assign", "--item", "i0", "--to", $0 % 2 == 0 ? "qa" : "cto"] }
                    t.expectEqual(said.count, 50)
                    t.expect(said.allSatisfy { $0 == "0" || $0 == "2" }, "\(Set(said))")
                    check(t, p, "given \(i)")
                }
                for i in 0..<5 {
                    _ = TeamCommand.queueWake(paths: p, project: "shop", role: "qa", text: "word \(i)", now: t0 + 9500 + Double(i))
                    let wake = try Store.open(p).read { try $0.all(Engine.Wake.self, order: "rowid DESC LIMIT 1") }[0]
                    let edits = storm("person", at: t0 + 9600) { ["edit", "--id", wake.id, "--text", "by \($0)", "--version", "\(wake.version)"] }
                    t.expectEqual([edits.filter { $0 == "0" }.count, edits.filter { $0 == "3" }.count], [1, 49])
                    let taken = storm("person", at: t0 + 9700) { _ in ["discard", "--id", wake.id] }
                    t.expectEqual([taken.filter { $0 == "0" }.count, taken.filter { $0 == "3" }.count], [1, 49])
                }
                check(t, p, "after")
            }
        },

        // theirs: server/src/__tests__/issue-queued-comments-dispatch-routes.test.ts › issue queued comments dispatch routes › serializes discard against queued-run claim (%s)
        TestCase("a message taken back while its run is claimed, sixty times: read, or taken back, never both and never neither") { t in
            WorkF.with(t) { p in
                CheckoutSuite.team(p, items: [])
                try LampDPaths.makeDirectory(WorkChild.units(p.home))
                var both = [0, 0]
                let m = WorkF.Machine(p)
                // The units are this binary's own processes: systemd is their files.
                m.control.other = .inactive
                for i in 0..<60 {
                    let now = t0 + Double(i) * 4000
                    _ = TeamCommand.queueWake(paths: p, project: "shop", role: nil, text: "word\(i)", now: now)
                    let wake = try Store.open(p).read { try $0.all(Engine.Wake.self, order: "rowid DESC LIMIT 1") }[0]
                    m.look(now + 1)
                    guard let run = m.runs().last, run.state == .launched else { t.fail("\(i): not launched \(m.said().suffix(2))"); continue }
                    _ = FileManager.default.createFile(atPath: p.home + "/gate", contents: nil)
                    let discard = op(p, "person", ["discard", "--id", wake.id], at: now + 2)
                    let exec = WorkChild.spawn(["exec", p.home, run.execution, "\(run.n)", "\((now + 2).timeIntervalSince1970)", "-", run.unit])
                    usleep(UInt32.random(in: 0...60_000))
                    try? FileManager.default.removeItem(atPath: p.home + "/gate")
                    discard.waitUntilExit(); exec.waitUntilExit()
                    let after = try Store.open(p).read { try $0.get(Engine.Wake.self, wake.id) }!
                    let ended = try Store.open(p).read { try $0.get(Engine.Run.self, run.id) }!
                    t.expect(discard.terminationStatus == 0 ? after.state == .cancelled && ended.state == .cancelled : after.state == .delivered && ended.state == .succeeded,
                             "\(i): \(discard.terminationStatus) \(after.state) \(ended.state) \(ended.errorCode ?? "-")")
                    both[discard.terminationStatus == 0 ? 0 : 1] += 1
                }
                t.expect(both[0] > 0 && both[1] > 0, "each won some: \(both)")
            }
        },
    ])
}
