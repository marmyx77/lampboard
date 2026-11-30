import Foundation
@testable import LampBoardCore
@testable import LampDKit
import TestKit

/// An account at its limit (E-L1, E-L2, E-L3): what it holds, until when, and for whom.
enum LimitSuite {

    static let t0 = WorkF.t0
    typealias Machine = WorkF.Machine

    /// A second team of the same account, so that another role meets the same limit.
    static func two(_ p: LampDPaths, others: [String] = ["yard"]) {
        ExecutorSuite.config(p, #"{"executor":true,"registro":true,"teams":["shop","yard","mill"]}"#)
        let adapter = ExecutorSuite.adapter(p)
        ExecutorSuite.shop(p, adapter: adapter)
        var teams = TeamsConfig.load(p.teamsFile)
        if let shop = teams.projects["shop"] { for other in others { teams.projects[other] = shop } }
        try? teams.encoded().write(to: URL(fileURLWithPath: p.teamsFile))
    }

    static func look(_ m: Machine, _ now: Date) {
        _ = m.waker.start(now: now, enabled: ["shop", "yard", "mill"], teams: TeamsConfig.load(m.p.teamsFile), stopped: RegistroSwitches(paths: m.p).stopped)
    }

    static func item(_ p: LampDPaths, _ id: String, project: String, at: Date) {
        TeamSuite.write(p, ["new", "--kind", "question", "--project", project, "--role", "qa", "--title", "Which \(id)?", "--id", id], at: at)
    }

    static func quota(_ reset: Date?) -> String {
        let said = reset.map { "\"\(ISO8601DateFormatter().string(from: $0))\"" } ?? "null"
        return #"{"category":"quotaExhausted","detail":"You've hit your session limit","resetsAt":\#(said)}"#
    }

    static let suite = TestSuite("lampd: an account at its limit", [

        TestCase("E-L1: met by one role, the other on the account starts nothing until the reset, and then goes by itself with its first run") { t in
            WorkF.with(t) { p in
                two(p)
                let m = Machine(p)
                item(p, "b1", project: "shop", at: t0)
                look(m, t0 + 1); look(m, t0 + 61)
                _ = m.run(t0 + 70, failure: quota(t0 + 1800))
                item(p, "y1", project: "yard", at: t0 + 80)
                for s in stride(from: 81.0, to: 1800, by: 45) { look(m, t0 + s) }
                t.expectEqual(m.launcher.units.count, 1, "zero runs of the other role")
                t.expectEqual(m.said(), ["item_blocked:b1 held(retry_off)", "item_blocked:y1 held(quota)"])
                t.expectEqual(m.wakes().last?.holdUntil, t0 + 1801, "a second after the reset")
                let next: Date? = try Store.open(p).read { try EngineClock.next($0, after: t0 + 1000) }
                t.expectEqual(next, t0 + 1801)
                look(m, t0 + 1802)
                t.expectEqual(m.launcher.units.count, 2)
                _ = m.run(t0 + 1803)
                t.expectEqual(m.said(), ["item_blocked:b1 held(retry_off)", "item_blocked:y1 delivered"], "the one that failed waits for the person: nothing is tried again by itself")
            }
        },

        TestCase("a cap that refuses a run is asked again every ten minutes, not at every look") { t in
            WorkF.with(t) { p in
                WorkF.shop(p)
                let m = Machine(p)
                m.executor.windows = { _ in .read(session: .init(percent: 91, resetsAt: t0 + 7200), week: nil) }
                WorkF.item(p, "b1", at: t0)
                for s in stride(from: 1.0, to: 1261, by: 20) { m.look(t0 + s) }
                t.expect(m.runs().count <= 3, "\(m.runs().count) runs written for nothing")
                t.expectEqual(m.launcher.units.count, 0)
                m.executor.windows = { _ in .read(session: .init(percent: 3, resetsAt: t0 + 9000), week: nil) }
                for s in stride(from: 1261.0, to: 2000, by: 20) { m.look(t0 + s) }
                t.expectEqual(m.launcher.units.count, 1, "and it goes when the cap does")
            }
        },

        TestCase("E-L1: what the person asks for after the limit was met starts; what they had asked for before waits; met again, theirs waits too") { t in
            WorkF.with(t) { p in
                WorkF.shop(p)
                let m = Machine(p)
                WorkF.item(p, "b1", at: t0)
                m.look(t0 + 1); m.look(t0 + 61)
                _ = m.run(t0 + 70, failure: quota(t0 + 1800))
                WorkF.item(p, "b2", at: t0 + 80)
                m.look(t0 + 200)
                t.expectEqual(m.launcher.units.count, 1)
                _ = TeamCommand.queueWake(paths: p, project: "shop", role: nil, now: t0 + 300)
                m.look(t0 + 301)
                t.expectEqual(m.launcher.units.count, 2, "a repair can always be tried")
                _ = m.run(t0 + 310, failure: quota(t0 + 1800))
                for s: TimeInterval in [400, 600, 1200] { m.look(t0 + s) }
                t.expectEqual(m.launcher.units.count, 2, "tried, and not again")
            }
        },

        TestCase("E-L2: another account, a window read that has room, work that goes well: each lets it go; the same account with none does not") { t in
            for (name, frees) in [("another account", true), ("a window with room", true), ("a window at its end", false), ("nobody reads it", false)] {
                WorkF.with(t) { p in
                    two(p)
                    let m = Machine(p)
                    item(p, "b1", project: "shop", at: t0)
                    look(m, t0 + 1); look(m, t0 + 61)
                    _ = m.run(t0 + 70, failure: quota(t0 + 7200))
                    item(p, "y1", project: "yard", at: t0 + 80)
                    look(m, t0 + 150); look(m, t0 + 250)
                    t.expectEqual(m.launcher.units.count, 1, name)
                    switch name {
                    case "another account":
                        let other = p.home + "/other/run"
                        try FileManager.default.createDirectory(atPath: p.home + "/other", withIntermediateDirectories: true)
                        try FileManager.default.copyItem(atPath: ExecutorSuite.adapter(p), toPath: other)
                        let data = try Data(contentsOf: URL(fileURLWithPath: p.teamsFile))
                        var json = try JSONSerialization.jsonObject(with: data) as? [String: Any] ?? [:]
                        var projects = json["projects"] as? [String: Any] ?? json
                        var yard = projects["yard"] as? [String: Any] ?? [:]
                        yard["command"] = other
                        projects["yard"] = yard
                        if json["projects"] != nil { json["projects"] = projects } else { json = projects }
                        try JSONSerialization.data(withJSONObject: json).write(to: URL(fileURLWithPath: p.teamsFile))
                    case "a window with room": m.executor.windows = { _ in .read(session: .init(percent: 12, resetsAt: nil), week: .init(percent: 40, resetsAt: nil)) }
                    case "a window at its end": m.executor.windows = { _ in .read(session: .init(percent: 12, resetsAt: nil), week: .init(percent: 99, resetsAt: nil)) }
                    default: m.executor.windows = { _ in .unknown }
                    }
                    // Not sooner than a reading can be later than the limit.
                    look(m, t0 + 800); look(m, t0 + 810)
                    t.expectEqual(m.launcher.units.count, frees ? 2 : 1, name)
                }
            }
        },

        TestCase("E-L3: a window with no reset said: an hour on, on the dot, and the card says it is an estimate") { t in
            WorkF.with(t) { p in
                two(p)
                let m = Machine(p)
                item(p, "b1", project: "shop", at: t0)
                look(m, t0 + 1); look(m, t0 + 61)
                _ = m.run(t0 + 70, failure: quota(nil))
                let card = m.registro().all.first { $0.item.kind == .quotaExhausted && $0.isOpen }
                t.expect(card?.item.detail?.contains("an estimate") == true, card?.item.detail ?? "no card")
                t.expect(card?.item.detail?.contains("by itself") == false, "nothing goes by itself: the retries are off")
                t.expectEqual(m.registro().all.filter { $0.isOpen && $0.item.kind == .onlyYou }.count, 0, "nobody is told to review a bill")
                item(p, "y1", project: "yard", at: t0 + 80)
                look(m, t0 + 150)
                t.expectEqual(m.wakes().last?.holdUntil, t0 + 70 + 3601)
                look(m, t0 + 3669); t.expectEqual(m.launcher.units.count, 1)
                look(m, t0 + 3672); t.expectEqual(m.launcher.units.count, 2)
            }
        },

        TestCase("E-L5: met by three, one card, of the account and the reset; another reset is another; it closes by itself when work goes well, and not before") { t in
            WorkF.with(t) { p in
                let m = Machine(p)
                func cards() -> [RegistroState.Entry] { m.registro().all.filter { $0.isOpen && $0.item.kind == .quotaExhausted } }
                for (n, id) in ["t1", "t2", "t3"].enumerated() {
                    _ = m.executor.start(RunSuite.spec(p, id), origin: .person, now: t0 + Double(n))
                    _ = m.run(t0 + 10 + Double(n), failure: quota(t0 + 1800))
                }
                t.expectEqual(cards().count, 1); t.expectEqual(cards().first?.count, 3)
                t.expect(cards().first?.item.detail?.contains("It resets at") == true, cards().first?.item.detail ?? "")
                m.executor.dueRetries(try Store.open(p), now: t0 + 1000)
                t.expectEqual(cards().count, 1, "before its reset, nothing gone well: it stays")
                _ = m.executor.start(RunSuite.spec(p, "t4"), origin: .person, now: t0 + 1010)
                _ = m.run(t0 + 1011, failure: quota(t0 + 9000))
                t.expectEqual(cards().count, 2, "another reset")
                m.executor.dueRetries(try Store.open(p), now: t0 + 1900)
                t.expectEqual(cards().count, 1, "the first's reset gone by and nothing waiting: gone (the third verifier); the other's stays")
                _ = m.executor.start(RunSuite.spec(p, "t5"), origin: .person, now: t0 + 9010)
                _ = m.run(t0 + 9011)
                m.executor.dueRetries(try Store.open(p), now: t0 + 9012)
                t.expectEqual(cards().count, 0)
                t.expectEqual(m.registro().all.filter { $0.item.kind == .quotaExhausted }.compactMap { $0.closed?.reason }, [.recovered, .recovered], "each closed: by its reset, by a run that went well")
            }
        },

        TestCase("E-L1: a run queued before the limit was met is not launched into it, and goes at the reset; the person's goes at once") { t in
            WorkF.with(t) { p in
                two(p)
                let m = Machine(p)
                try Store.open(p).write { try RetryDesk.set($0, "machine", .configured(1), by: "check") }
                item(p, "b1", project: "shop", at: t0); item(p, "y1", project: "yard", at: t0)
                look(m, t0 + 1); look(m, t0 + 61)
                t.expectEqual(m.launcher.units.count, 1, "one at a time")
                t.expectEqual(m.states().sorted(), ["launched", "queued"])
                _ = m.run(t0 + 70, failure: quota(t0 + 1800))
                look(m, t0 + 200); look(m, t0 + 400)
                t.expectEqual(m.launcher.units.count, 1, "it waits, queued as it was")
                let next: Date? = try Store.open(p).read { try EngineClock.next($0, after: t0 + 400) }
                t.expectEqual(next, t0 + 1801)
                _ = m.executor.start(RunSuite.spec(p, "t1"), origin: .person, now: t0 + 410)
                t.expectEqual(m.launcher.units.last?.name, "lampboard-task-t1")
                _ = m.run(t0 + 411, failure: quota(t0 + 1800))
                look(m, t0 + 1802)
                t.expectEqual(m.launcher.units.count, 3)
            }
        },

        TestCase("E-L5: a window read at its end and the provider's words for the same reset: one card, whichever comes first") { t in
            for windowFirst in [true, false] {
                WorkF.with(t) { p in
                    let m = Machine(p)
                    let reset = t0 + 1800
                    func cards() -> [RegistroState.Entry] { m.registro().all.filter { $0.isOpen && $0.item.kind == .quotaExhausted } }
                    func byWords(_ id: String, _ s: Double) {
                        m.executor.windows = { _ in .unknown }
                        _ = m.executor.start(RunSuite.spec(p, id), origin: .person, now: t0 + s)
                        _ = m.run(t0 + s + 1, failure: quota(reset))
                    }
                    func byWindow(_ id: String, _ s: Double) {
                        m.executor.windows = { _ in .read(session: .init(percent: 91, resetsAt: reset + 20), week: nil) }
                        _ = m.executor.start(RunSuite.spec(p, id), origin: .person, now: t0 + s)
                    }
                    if windowFirst { byWindow("w1", 0); byWords("t1", 10) } else { byWords("t1", 0); byWindow("w1", 10) }
                    t.expectEqual(cards().count, 1, windowFirst ? "the window first" : "the words first")
                    t.expectEqual(cards().first?.item.identityKey, LimitCard.key(m.runs().first?.account ?? "?", resetsAt: reset))
                }
            }
        },

        TestCase("D369: a window read with no reset, then the provider's words with one; and two readings either side of a boundary: one card each time") { t in
            WorkF.with(t) { p in
                let m = Machine(p)
                func cards() -> [RegistroState.Entry] { m.registro().all.filter { $0.isOpen && $0.item.kind == .quotaExhausted } }
                m.executor.windows = { _ in .read(session: .init(percent: 91, resetsAt: nil), week: nil) }
                _ = m.executor.start(RunSuite.spec(p, "w1"), origin: .person, now: t0)
                m.executor.windows = { _ in .unknown }
                _ = m.executor.start(RunSuite.spec(p, "t1"), origin: .person, now: t0 + 10)
                _ = m.run(t0 + 11, failure: quota(t0 + 140))
                t.expectEqual(cards().count, 1, "the reset takes the bare card over")
                m.executor.windows = { _ in .read(session: .init(percent: 95, resetsAt: t0 + 160), week: nil) }
                _ = m.executor.start(RunSuite.spec(p, "w2"), origin: .person, now: t0 + 20)
                t.expectEqual(cards().count, 1, "twenty seconds apart, either side of a boundary")
            }
        },

        TestCase("D369: fifty processes meet one limit at the same moment, either side of a boundary, each holding its key while the others choose: one card; when it closes, its key is free again") { t in
            WorkF.with(t) { p in
                try FileManager.default.createDirectory(atPath: p.home, withIntermediateDirectories: true)
                _ = try Store.open(p)
                let all = (0..<50).map { RetryChild.spawn(["park", p.home, "\(t0.timeIntervalSince1970)", "-", "1", "\($0)"]) }
                usleep(2_000_000)
                _ = FileManager.default.createFile(atPath: p.home + "/go", contents: nil)
                all.forEach { $0.waitUntilExit() }
                let written = RegistroStore(paths: p).load().events.compactMap { event -> String? in
                    if case .created(let item) = event.change, item.kind == .quotaExhausted { return item.identityKey }; return nil
                }
                t.expectEqual(written.count, 50, "each of the fifty wrote its card")
                let open = RegistroStore(paths: p).state().all.filter { $0.isOpen && $0.item.kind == .quotaExhausted }
                t.expectEqual(Set(written).count, 1, "one key: \(Set(written))")
                t.expectEqual(open.count, 1, "\(Set(open.compactMap(\.item.identityKey)))")
                t.expectEqual(try Store.open(p).read { try $0.query("SELECT count(*) AS n FROM quotaCards WHERE closedAt IS NULL") }.first?["n"]?.int, 1)
                try Store.open(p).write { try TaskExecutor.releaseQuotaCard($0, key: open.first?.item.identityKey ?? "") }
                let again: String = try Store.open(p).write { try TaskExecutor.claimQuotaCard($0, account: "a", resetsAt: t0) }
                t.expectEqual(again, LimitCard.key("a", resetsAt: t0))
            }
        },
    ])
}
