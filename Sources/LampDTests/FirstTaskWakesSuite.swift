import Foundation
import LampBoardCore
@testable import LampDKit
import TestKit

/// The person's first task, once what it said yes to is done (J2): a flat team, its chief the
/// primary, roles off, no config.json. The child the yes made is approved; its parent, the first
/// task, wakes its chief once for «all its parts have ended», and the chief may resolve it; the
/// person's «I already decided this» on it wakes the chief once. A role's own work of nobody's yes
/// is not served by any of it.
enum FirstTaskWakesSuite {

    typealias Y = PersonsYesRunSuite
    typealias R = InterviewRoundSuite
    static let t0 = R.t0

    static func desk(_ p: LampDPaths) -> ItemDesk {
        var desk = ItemDesk(paths: p)
        desk.caller = { .person }
        return desk
    }

    static func wakes(_ p: LampDPaths, item: String) -> [Engine.Wake] {
        ((try? Store.open(p).read { try $0.all(Engine.Wake.self, where: "item = ?", [.text(item)], order: "requestedAt") }) ?? nil) ?? []
    }

    static func said(_ wakes: [Engine.Wake]) -> [String] { wakes.map { "\($0.reason) \($0.state.rawValue) \($0.holdReason ?? "-") \($0.run ?? "-")" } }

    /// The yes, its child made, run, delivered, handed to the person, and approved by them.
    static func approved(_ t: Assertions, _ p: LampDPaths, _ env: [String: String]) -> String? {
        guard let (task, third) = Y.toTheYes(t, p, env) else { return nil }
        // Run #3 makes the work the yes names, gives it to itself, and waits for it.
        Y.exec(p, third, at: 16) {
            t.expectEqual(Y.made(p, "price-list", run: third.id, at: 16), task)
            for words in [["part", "--item", "price-list", "--of", task], ["assign", "--item", "price-list", "--to", "chief"], ["depends", "--item", task, "--on", "price-list"]] {
                let out = WorkCommand.run(words, paths: p, caller: Y.chief(third.id), now: t0.addingTimeInterval(17))
                t.expectEqual(out.code, 0, out.text)
            }
        }
        for s: Double in [20.0, 90, 200] { Y.due(p, at: s) }
        guard let run = Y.runsOf(p, item: "price-list").first else { t.fail("the child never ran: \(RetryChild.launched(p)) \(said(wakes(p, item: task))) \(said(wakes(p, item: "price-list")))"); return nil }
        // Its run makes the file and hands it to the person for their look.
        Y.exec(p, run, at: 401) {
            FromYourYesCircuitSuite.deliver(p, "price-list", run: run.id, at: t0.addingTimeInterval(401))
            let review = WorkCommand.run(["review", "--item", "price-list"], paths: p, caller: Y.chief(run.id), now: t0.addingTimeInterval(402))
            t.expectEqual(review.code, 0, review.text)
        }
        t.expectNil((try? desk(p).take(RegistroAction(item: "price-list", verb: .approve), device: "mac", now: t0.addingTimeInterval(410))) ?? nil, "approved")
        t.expectEqual(RetryChild.launched(p).count, 4, "#1, #2, the yes's #3 and the child's")
        return task
    }

    /// The first task's run that «all its parts have ended» woke: once, whatever the looks.
    static func partsEnded(_ t: Assertions, _ p: LampDPaths, _ task: String) -> Engine.Run? {
        for s: Double in [420.0, 500, 700, 1000, 1300] { Y.due(p, at: s) }
        let ended = wakes(p, item: task).filter { WakeDesk.reason($0) == .childrenCompleted }
        t.expectEqual(ended.count, 1, "«all its parts have ended», once: \(said(wakes(p, item: task)))")
        t.expectEqual(RetryChild.launched(p).count, 5, "the chief woken once: \(RetryChild.launched(p))")
        guard let id = ended.first?.run, let run = ((try? Store.open(p).read { try $0.get(Engine.Run.self, id) }) ?? nil) else {
            t.fail("no run took it: \(said(wakes(p, item: task)))"); return nil
        }
        return run
    }

    static let suite = TestSuite("lampd: the first task wakes its chief when its parts end and when the person speaks, roles off", [

        TestCase("J2: flat team, roles off, no config.json: the child approved, the first task wakes its chief once for its parts ended, and the chief resolves it") { t in
            let (p, env) = Y.flat()
            guard let task = approved(t, p, env), let run = partsEnded(t, p, task) else { return }
            Y.exec(p, run, at: 1310) {
                // `lampd item resolve --item <first task>` from its run, as lampd's command takes it.
                let environment = RunScope(project: "bakery", role: "chief", run: run.id).variables.compactMapValues { $0 }
                let words = ["resolve", "--item", task, "--by", "chief"]
                t.expectNil(ProductCommand.files(["item"] + words, paths: p, environment: environment, now: t0.addingTimeInterval(1310))?.problem, "not refused")
                let verdict = WorkCloser.verdict(task, scope: RunScope.proved(environment: environment, paths: p), paths: p)
                guard case .holder(let hold) = verdict else { return t.fail("the chief's run does not hold the first task: \(verdict)") }
                guard case .wrote(let events, _) = RegistroCommand.voce(words, now: t0.addingTimeInterval(1310), state: RegistroStore(paths: p).state(), hold: hold) else { return t.fail("not resolved") }
                try? RegistroStore(paths: p).append(events)
                WorkCloser.follow(paths: p, now: t0.addingTimeInterval(1310))
            }
            t.expect(RegistroStore(paths: p).state()[task]?.isOpen == false, "the first task is closed")
            t.expectEqual(((try? Store.open(p).read { try $0.get(Engine.Work.self, task) }) ?? nil)?.state, .done, "and its work done")
            for s: Double in [1400.0, 1800, 2400] { Y.due(p, at: s) }
            t.expectEqual(RetryChild.launched(p).count, 5, "nothing more: \(RetryChild.launched(p))")
            t.expectEqual(TeamWaker.runsRoles(p, project: "bakery"), false, "the team's roles still do not start by themselves")
            t.expect(!FileManager.default.fileExists(atPath: p.configFile), "and nothing was switched on")
        },

        TestCase("J2: the person's «I already decided this» on the first task wakes its chief once, roles off, no config.json") { t in
            let (p, env) = Y.flat()
            guard let task = approved(t, p, env), let run = partsEnded(t, p, task) else { return }
            // Its run ends and leaves the first task open: the person tells it to close it.
            Y.exec(p, run, at: 1310)
            let words = "I already decided this. Find it and stop asking."
            t.expectNil((try? desk(p).take(RegistroAction(item: task, verb: .say, text: words), device: "mac", now: t0.addingTimeInterval(1400))) ?? nil, "said")
            for s: Double in [1405.0, 1500, 1700, 2000, 2400] { Y.due(p, at: s) }
            let heard = wakes(p, item: task).filter { WakeDesk.reason($0) == .commented && String(describing: $0.payload).contains("I already decided this") }
            t.expectEqual(heard.count, 1, "the person's words, once: \(said(wakes(p, item: task)))")
            t.expect(heard.first?.run != nil, "a run took them: \(said(heard))")
            t.expectEqual(RetryChild.launched(p).count, 6, "the chief woken once more, once: \(RetryChild.launched(p))")
            t.expectEqual(TeamWaker.runsRoles(p, project: "bakery"), false)
            t.expect(!FileManager.default.fileExists(atPath: p.configFile), "nothing was switched on")
        },

        TestCase("J2 control: a role's own work of nobody's yes, its part ended and the person's words on it, is not served with the executor off") { t in
            let (p, env) = Y.flat()
            guard let (_, third) = Y.toTheYes(t, p, env) else { return }
            Y.exec(p, third, at: 17)
            t.expectEqual(Y.made(p, "chores", run: nil, at: 16), "", "nobody's yes")
            t.expectEqual(Y.made(p, "sweep", run: nil, at: 16), "", "nobody's yes")
            _ = try? TaskLedger(paths: p).transact(now: t0.addingTimeInterval(16)) { tx in
                let state = RegistroStore(paths: p).state()
                _ = try? CheckoutDesk.assign(tx, "chores", to: "chief", by: .agent("given"), state: state)
                _ = try? CheckoutDesk.assign(tx, "sweep", to: "chief", by: .agent("given"), state: state)
            }
            let part = WorkCommand.run(["part", "--item", "sweep", "--of", "chores"], paths: p, caller: .person, now: t0.addingTimeInterval(17))
            t.expectEqual(part.code, 0, part.text)
            t.expectNil(PersonsYes.origin("chores", paths: p))
            try? RegistroStore(paths: p).append([RegistroEvent(at: t0.addingTimeInterval(18), .closed(item: "sweep", reason: .recovered, by: "lampd"))])
            WorkCloser.follow(paths: p, now: t0.addingTimeInterval(18))
            t.expectNil((try? desk(p).take(RegistroAction(item: "chores", verb: .say, text: "Do this one too."), device: "mac", now: t0.addingTimeInterval(19))) ?? nil, "said")
            for s: Double in [20.0, 90, 200, 400, 800] { Y.due(p, at: s) }
            t.expectEqual(said(wakes(p, item: "chores")), [], "nothing is even asked of its role: its round is the executor's")
            t.expectEqual(Y.runsOf(p, item: "chores").count, 0, "nothing runs it")
            t.expectEqual(RetryChild.launched(p).count, 3, "nothing more launched: \(RetryChild.launched(p))")
        },
    ])
}
