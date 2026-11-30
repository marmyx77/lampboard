import Foundation
import LampBoardCore
@testable import LampDKit
import TestKit

/// What the third verifier found left alive in the limits (E-L1, E-L2, E-L5): a case each.
extension LimitSuite {

    static func quotaCards(_ m: Machine) -> [RegistroState.Entry] { m.registro().all.filter { $0.isOpen && $0.item.kind == .quotaExhausted } }

    static let verified = TestSuite("lampd: an account at its limit, what the third verifier found", [

        TestCase("E-L5: nothing waits and nothing runs: the card goes at its reset, not before; something held for it keeps it") { t in
            WorkF.with(t) { p in
                let m = Machine(p)
                _ = m.executor.start(RunSuite.spec(p, "t1"), origin: .person, now: t0)
                _ = m.run(t0 + 5, failure: quota(t0 + 1800))
                m.executor.dispatchDue(now: t0 + 1000, enabled: [])
                t.expectEqual(quotaCards(m).count, 1, "before its reset")
                m.executor.dispatchDue(now: t0 + 1810, enabled: [])
                t.expectEqual(quotaCards(m).count, 0, "the person withdrew what waited: at its reset it is no longer true")
            }
            WorkF.with(t) { p in
                two(p)
                let m = Machine(p)
                item(p, "b1", project: "shop", at: t0)
                look(m, t0 + 1); look(m, t0 + 61)
                _ = m.run(t0 + 70, failure: quota(t0 + 1800))
                item(p, "y1", project: "yard", at: t0 + 80)
                look(m, t0 + 150)
                t.expectEqual(m.wakes().last?.holdReason, WakeAdmission.Hold.quota.rawValue)
                m.executor.dispatchDue(now: t0 + 1800.5, enabled: [])
                t.expectEqual(quotaCards(m).count, 1, "a wake still held by it: the card stays until it goes")
            }
        },

        TestCase("E-L5: a run that went well, and the limit met again after it: the card stays while the limit holds") { t in
            WorkF.with(t) { p in
                let m = Machine(p)
                _ = m.executor.start(RunSuite.spec(p, "t1"), origin: .person, now: t0)
                _ = m.run(t0 + 5, failure: quota(t0 + 3600))
                _ = m.executor.start(RunSuite.spec(p, "t2"), origin: .person, now: t0 + 10)
                _ = m.run(t0 + 11)
                _ = m.executor.start(RunSuite.spec(p, "t3"), origin: .person, now: t0 + 20)
                _ = m.run(t0 + 21, failure: quota(t0 + 3600))
                m.executor.dispatchDue(now: t0 + 30, enabled: [])
                t.expectEqual(quotaCards(m).count, 1)
            }
        },

        TestCase("E-L1: a run launched after a cap refused one: the account is looked at again at once, not ten minutes on") { t in
            WorkF.with(t) { p in
                WorkF.shop(p)
                let m = Machine(p)
                m.executor.windows = { _ in .read(session: .init(percent: 91, resetsAt: t0 + 7200), week: nil) }
                WorkF.item(p, "b1", at: t0)
                m.look(t0 + 1); m.look(t0 + 61)
                t.expectEqual(m.launcher.units.count, 0, "held by the cap")
                m.executor.windows = { _ in .read(session: .init(percent: 3, resetsAt: t0 + 9000), week: nil) }
                _ = TeamCommand.queueWake(paths: p, project: "shop", role: nil, now: t0 + 100)
                m.look(t0 + 101)
                t.expectEqual(m.launcher.units.count, 1, "the person's goes")
                _ = m.run(t0 + 102)
                WorkF.item(p, "b2", at: t0 + 110)
                for s in stride(from: 111.0, to: 300, by: 10) { m.look(t0 + s) }
                t.expectEqual(m.launcher.units.count, 2, "launched since the cap: nothing holds it now")
            }
        },

        TestCase("E-L2: windows read at their end let nothing go; read with room they do; asked of the provider once in ten minutes") { t in
            WorkF.with(t) { p in
                two(p)
                let m = Machine(p)
                item(p, "b1", project: "shop", at: t0)
                look(m, t0 + 1); look(m, t0 + 61)
                _ = m.run(t0 + 70, failure: quota(t0 + 7200))
                var asked = 0
                m.executor.windows = { _ in asked += 1; return .read(session: .init(percent: 99, resetsAt: nil), week: .init(percent: 99, resetsAt: nil)) }
                for s in stride(from: 700.0, to: 1300, by: 10) { m.executor.dispatchDue(now: t0 + s, enabled: []) }
                t.expectEqual(try Store.open(p).read { try $0.query("SELECT count(*) AS n FROM limitReleases") }.first?["n"]?.int, 0, "at their end: nothing let go")
                t.expectEqual(asked, 1, "once in ten minutes, however many looks")
                m.executor.dispatchDue(now: t0 + 1310, enabled: [])
                t.expectEqual(asked, 2, "and again after them")
            }
        },

        TestCase("E-L5: the reset its key names is rounded: while the limit itself still holds, the card stays; then it goes") { t in
            WorkF.with(t) { p in
                let m = Machine(p)
                _ = m.executor.start(RunSuite.spec(p, "t1"), origin: .person, now: t0 - 50)
                _ = m.run(t0 - 45, failure: quota(t0 + 140))
                t.expectEqual(quotaCards(m).first?.item.identityKey.flatMap(LimitCard.reset(of:)), t0, "rounded down to the five minutes")
                m.executor.dispatchDue(now: t0 + 100, enabled: [])
                t.expectEqual(quotaCards(m).count, 1, "its key's reset passed, its limit's has not")
                m.executor.dispatchDue(now: t0 + 200, enabled: [])
                t.expectEqual(quotaCards(m).count, 0)
            }
        },

        TestCase("E-L1: the other role does not start before a second after the reset; the person's word asked before the limit waits; lampd's own resume is not the person's") { t in
            WorkF.with(t) { p in
                two(p)
                let m = Machine(p)
                item(p, "b1", project: "shop", at: t0)
                look(m, t0 + 1); look(m, t0 + 61)
                _ = m.run(t0 + 70, failure: quota(t0 + 1800))
                item(p, "y1", project: "yard", at: t0 + 80)
                look(m, t0 + 150); look(m, t0 + 1800.5)
                t.expectEqual(m.launcher.units.count, 1, "half a second after the reset: still held")
            }
            WorkF.with(t) { p in
                two(p)
                let m = Machine(p)
                // The person's word to yard, held by STOP, before shop meets the limit.
                try RegistroSwitches(paths: p).setStopped(true)
                _ = TeamCommand.queueWake(paths: p, project: "yard", role: nil, now: t0 + 10)
                item(p, "b1", project: "shop", at: t0)
                try RegistroSwitches(paths: p).setStopped(false)
                look(m, t0 + 20); look(m, t0 + 80)
                let shopRun = m.launcher.units.count
                _ = m.run(t0 + 90, failure: quota(t0 + 1800))
                try RegistroSwitches(paths: p).setStopped(false)
                look(m, t0 + 200); look(m, t0 + 300)
                t.expect(m.launcher.units.count <= shopRun, "asked before the limit was met: it waits for the reset")
                // lampd resumes a task of yard's by itself: not the person's word.
                try Store.open(p).write { tx in
                    let wake = WakeDesk.make(.init(project: "yard", role: "ceo"), .taskResumed, source: .onDemand, by: .lampd, "task resume", at: t0 + 400)
                    try tx.insert(wake)
                }
                look(m, t0 + 401); look(m, t0 + 600)
                t.expect(m.launcher.units.count <= shopRun, "lampd's own resume waits too")
            }
        },

        TestCase("E-L1, at the desk: the person's word asked after the limit was met lifts it; asked before, or lampd's own, does not") { t in
            WorkF.with(t) { p in
                two(p)
                let m = Machine(p)
                item(p, "b1", project: "shop", at: t0)
                look(m, t0 + 1); look(m, t0 + 61)
                _ = m.run(t0 + 70, failure: quota(t0 + 1800))
                let scope = WakeDesk.Scope(project: "yard", role: "ceo")
                let spec = TeamWaker.spec("-", team: TeamsConfig.load(p.teamsFile).projects["yard"]!)
                func until(_ wake: Engine.Wake) -> Date? { LimitDesk(paths: p).until(spec, scope: scope, asked: [wake], now: t0 + 100) }
                let after = WakeDesk.make(scope, .personMessage, source: .onDemand, by: .person, "Run now", at: t0 + 90)
                let before = WakeDesk.make(scope, .personMessage, source: .onDemand, by: .person, "Run now", at: t0 + 30)
                let lampds = WakeDesk.make(scope, .taskResumed, source: .onDemand, by: .lampd, "task resume", at: t0 + 90)
                t.expectNil(until(after), "the person's, after: a repair can be tried")
                t.expectEqual(until(before), t0 + 1801, "asked before the limit was met: it waits")
                t.expectEqual(until(lampds), t0 + 1801, "lampd's own resume is not the person's")
            }
        },
    ])
}
