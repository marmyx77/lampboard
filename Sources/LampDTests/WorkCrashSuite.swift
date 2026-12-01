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

/// From a cause to its delivery with the processes killed: the one that looks, and
/// the unit that runs, each a real process of this binary, at each of its points.
enum WorkCrashSuite {

    static let t0 = WorkF.t0
    static let kills = 200

    /// Every unit's process gone, however it went.
    static func settle(_ home: String, seconds: Double = 20) {
        let control = WorkChild.Control(home: home)
        let until = Date().addingTimeInterval(seconds)
        while Date() < until {
            let names = (try? FileManager.default.contentsOfDirectory(atPath: WorkChild.units(home))) ?? []
            if names.allSatisfy({ control.state($0) == .inactive }) { return }
            usleep(20_000)
        }
    }

    static func look(_ p: LampDPaths, _ now: Date, item: String = "-", fault: String = "-", nth: Int = 1, unit: String = "-") -> Process {
        let process = WorkChild.spawn(["look", p.home, "\(now.timeIntervalSince1970)", item, fault, "\(nth)", unit])
        process.waitUntilExit()
        return process
    }

    static let suite = TestSuite("lampd: work and wakes, killed", [

        TestCase("kill -9 at every point between the cause, the receipt, the launch, the claim and the end, two hundred times: nothing lost, nothing delivered twice") { t in
            storm(t, kills: kills, retries: false)
        },

        TestCase("the same with the retries on, sixty times: a run that died is followed by one successor, and the person does nothing") { t in
            storm(t, kills: 60, retries: true)
        },

        // Verifier seven: with every one-run guard taken out the storms stayed green, each look and unit waited for.
        TestCase("a race for real: eight looks at once, three items a round, units that take their time and are not waited for: never two runs of the role, nor of an item, at once") { t in
            race(t)
        },
    ])

    static func race(_ t: Assertions, rounds: Int = 12) {
        WorkF.with(t) { p in
            WorkF.shop(p)
            try LampDPaths.makeDirectory(WorkChild.units(p.home))
            _ = FileManager.default.createFile(atPath: p.home + "/slow", contents: nil)
            var now = t0, written: [String] = []
            for round in 0..<rounds {
                for n in 0..<3 { let id = "r\(round)-\(n)"; WorkF.item(p, id, at: now); written.append(id) }
                // Its receipts written, then past the gathering all at once, each unit left to run while the next looks come.
                _ = look(p, now)
                now += 100
                let looks = (0..<8).map { _ in WorkChild.spawn(["look", p.home, "\(now)", "-", "-", "1", "-"]) }
                for look in looks { look.waitUntilExit() }
                now += 700
            }
            settle(p.home)
            for _ in 0..<12 { _ = look(p, now); settle(p.home); now += 700 }
            let overlaps = ((try? String(contentsOfFile: p.home + "/overlap.log", encoding: .utf8)) ?? "").split(separator: "\n")
            t.expectEqual(overlaps.count, 0, "two at once: \(overlaps.prefix(5))")
            let store = try Store.open(p)
            try store.read { tx in
                let delivered = try tx.all(Engine.Wake.self, where: "reason = 'item_blocked' AND state = 'delivered'")
                let byItem = Dictionary(grouping: delivered, by: { $0.item ?? "?" })
                t.expect(byItem.allSatisfy { $0.value.count == 1 }, "delivered twice: \(byItem.filter { $0.value.count > 1 }.keys.sorted())")
                t.expectEqual(Set(byItem.keys), Set(written), "lost: \(Set(written).subtracting(byItem.keys).sorted().prefix(5))")
                t.expectEqual(try tx.all(Engine.Run.self).filter { !$0.state.isEnded }.map(\.id), [], "no run left open")
                let runs = try tx.all(Engine.Run.self)
                // D329: a round that finds the role at work hands its items to the run that goes on.
                // How many rounds found it so is the machine's timing, not lampd's: what is asked is
                // that every item was taken by a run, one that ran and ended well, and that one ran.
                let well = Set(runs.filter { "\($0.state)" == "succeeded" }.map(\.id))
                t.expect(!well.isEmpty, "a run ran: \(runs.map { "\($0.id) \($0.state)" })")
                let astray = delivered.filter { $0.run.map(well.contains) != true }.map { "\($0.item ?? "?") \($0.run ?? "-")" }
                t.expectEqual(astray, [], "each item delivered by a run that took it and ended well")
            }
            let log = ((try? String(contentsOfFile: p.home + "/read.log", encoding: .utf8)) ?? "").split(separator: "\n").compactMap { $0.split(separator: " ").first.map(String.init) }
            t.expectEqual(Set(log).count, log.count, "a run answered twice")
        }
    }

    static func storm(_ t: Assertions, kills: Int, retries: Bool) {
            WorkF.with(t) { p in
                WorkF.shop(p)
                if retries {
                    WorkF.switchOn(p)
                    _ = FileManager.default.createFile(atPath: p.home + "/brakes", contents: nil)
                }
                try LampDPaths.makeDirectory(WorkChild.units(p.home))
                // The look's points, and the unit's: each in its turn, at its first time and at later ones.
                let inLook = ["cause", "receipt", "admitted", "launching", "launched", "begun", "firstStatement", "beforeCommit", "committed", "outboxBeforeAppend", "outboxAppended"]
                let inUnit = ["claimed", "answered", "kept", "exited", "ended", "begun", "beforeCommit", "committed", "outboxBeforeAppend", "outboxHalfLine", "outboxForgotten", "firstStatement"]
                let plan = inLook.map { ($0, "-") } + inUnit.map { ("-", $0) }
                var written: [String] = [], killed = 0, unitsBefore = 0
                var now = t0
                var reached = Set<String>(), i = 0
                while killed + unitsBefore < kills, i < kills * 2 {
                    defer { i += 1 }
                    let (point, unit) = plan[i % plan.count]
                    let nth = i / plan.count % 4 + 1
                    let id = "k\(i)"
                    written.append(id)
                    // The cause is killed before it is written: then there is none, and it is written by hand.
                    let one = look(p, now, item: id, fault: point, nth: nth, unit: unit)
                    if one.terminationReason == .uncaughtSignal { killed += 1; reached.insert(point) }
                    if RegistroStore(paths: p).state()[id] == nil { WorkF.item(p, id, at: now) }
                    settle(p.home)
                    // Past the gathering: the wake goes.
                    now += 100
                    let two = look(p, now, fault: point, nth: nth, unit: unit)
                    if two.terminationReason == .uncaughtSignal { killed += 1; reached.insert(point) }
                    settle(p.home)
                    // A unit that was killed left a run that did not end: counted as a kill of its own.
                    let dead = try Store.open(p).read { try $0.query("SELECT count(*) AS n FROM runs WHERE state IN ('launching', 'launched', 'running', 'settling')") }.first?["n"]?.int ?? 0
                    if unit != "-", dead > 0 { unitsBefore += 1; reached.insert("unit " + unit) }
                    now += 3000
                }
                t.expect(killed + unitsBefore >= kills, "killed \(killed) looks and \(unitsBefore) units")
                if !retries { for point in inLook + ["claimed", "answered", "kept", "exited", "ended"].map({ "unit " + $0 }) { t.expect(reached.contains(point), "never killed at \(point)") } }
                // Nothing is killed any more: what is left is finished, the last of it by the person's «Run now».
                for _ in 0..<6 { _ = look(p, now); settle(p.home); now += 1000 }
                if !retries { _ = TeamCommand.queueWake(paths: p, project: "shop", role: nil, now: now) }
                for _ in 0..<6 { _ = look(p, now); settle(p.home); now += 1000 }

                let store = try Store.open(p)
                try store.check()
                try store.read { tx in
                    let wakes = try tx.all(Engine.Wake.self, where: "reason = 'item_blocked'")
                    t.expectEqual(Set(wakes.compactMap(\.item)), Set(written), "a receipt for each cause")
                    let delivered = wakes.filter { $0.state == .delivered }
                    let byItem = Dictionary(grouping: delivered, by: { $0.item ?? "?" })
                    t.expect(byItem.allSatisfy { $0.value.count == 1 }, "delivered twice: \(byItem.filter { $0.value.count > 1 }.keys.sorted())")
                    t.expectEqual(Set(byItem.keys), Set(written), "lost: \(Set(written).subtracting(byItem.keys).sorted().prefix(5)) \(wakes.filter { $0.state != .delivered && $0.state != .cancelled }.map { "\($0.item ?? "?") \($0.state.rawValue) \($0.holdReason ?? "")" }.prefix(5))")
                    // Each delivered by the one run it names, and that run read it and ended well.
                    let log = ((try? String(contentsOfFile: p.home + "/read.log", encoding: .utf8)) ?? "").split(separator: "\n").map { $0.split(separator: " ", maxSplits: 1).map(String.init) }
                    for wake in delivered {
                        let run = try wake.run.flatMap { try tx.get(Engine.Run.self, $0) }
                        t.expectEqual(run?.state, .succeeded, "\(wake.item ?? "?")")
                        let read = log.filter { $0.first == run?.id }.compactMap { $0.count > 1 ? $0[1].split(separator: ",").map(String.init) : nil }.flatMap { $0 }
                        t.expect(read.contains(wake.item ?? "?"), "\(wake.item ?? "?") was read by \(run?.id ?? "?"): \(read.prefix(4))")
                    }
                    // A run is answered once, whatever was killed around it.
                    let answered = Dictionary(grouping: log.compactMap(\.first), by: { $0 })
                    t.expect(answered.allSatisfy { $0.value.count == 1 }, "run twice: \(answered.filter { $0.value.count > 1 }.keys)")
                    let open = try tx.all(Engine.Run.self).filter { !$0.state.isEnded }
                    t.expectEqual(open.map(\.id), [], "no run left open")
                    // Every state of every run follows the one before it, with no gap.
                    for run in try tx.all(Engine.Run.self) {
                        let events = try tx.all(Engine.RunEvent.self, where: "run = ?", [.text(run.id)], order: "seq")
                        t.expectEqual(events.map(\.seq), Array(1...max(1, events.count)), run.id)
                    }
                }
                // And the Registro was told each note once.
                let notes = RegistroStore(paths: p).load().events.compactMap { event -> String? in
                    if case .directorNote(let item, _) = event.change { return item }; return nil
                }
                if retries {
                    let after = try store.read { try $0.query("SELECT predecessor, count(*) AS n FROM runs WHERE predecessor IS NOT NULL GROUP BY predecessor HAVING count(*) > 1") }
                    t.expectEqual(after.count, 0, "one successor each")
                    // Killed on this same boot: a failure, followed in the transient lane (E-R12); another boot's is the restart's.
                    t.expect(try store.read { try !$0.query("SELECT 1 FROM runs WHERE lane IN ('restart', 'transient')").isEmpty }, "and some were followed")
                }
                let told = Dictionary(grouping: notes, by: { $0 })
                t.expect(told.allSatisfy { $0.value.count == 1 }, "told twice: \(told.filter { $0.value.count > 1 }.keys.sorted().prefix(5))")
                t.expectEqual(Set(told.keys), Set(written), "each item's note")
            }
    }
}
