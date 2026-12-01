import Foundation
@testable import LampBoardCore
@testable import LampDKit
import TestKit

/// Recover by itself, where it meets the person's cards and verdicts: «Drop it» on a role's card of
/// failed runs (A-A16), and the person's verdict after a round of changes (A-I27, A-A18).
extension RecoverLaneSuite {

    // MARK: «Drop it» on a role's card of failed runs

    /// The real binary, in this home, as the person at a terminal.
    static func binary(_ p: LampDPaths, _ words: [String]) -> (out: String, code: Int32) {
        // The test home's folders, where the binary looks for them in a home.
        let fm = FileManager.default
        try? fm.createDirectory(atPath: p.home + "/.local/state", withIntermediateDirectories: true)
        try? fm.createSymbolicLink(atPath: p.home + "/.local/state/lampd", withDestinationPath: p.stateDirectory)
        try? fm.createSymbolicLink(atPath: p.home + "/.config", withDestinationPath: p.home)
        if !fm.fileExists(atPath: p.home + "/lampd") { try? fm.createSymbolicLink(atPath: p.home + "/lampd", withDestinationPath: p.configDirectory) }
        let here = URL(fileURLWithPath: CommandLine.arguments[0]).deletingLastPathComponent().appendingPathComponent("LampD").path
        let process = Process(), out = Pipe()
        process.executableURL = URL(fileURLWithPath: ProcessInfo.processInfo.environment["LAMPD_BIN"] ?? here)
        process.arguments = words
        process.environment = ["HOME": p.home, "LAMPBOARD_HOME": p.home, "PATH": "/usr/bin:/bin"]
        process.standardInput = FileHandle.nullDevice
        process.standardOutput = out
        process.standardError = out
        guard (try? process.run()) != nil else { return ("not started", -1) }
        let text = String(decoding: out.fileHandleForReading.readDataToEndOfFile(), as: UTF8.self)
        process.waitUntilExit()
        return (text, process.terminationStatus)
    }

    static let drop = TestSuite("lampd: recover by itself — «Drop it» on a role's card of failed runs", [

        TestCase("A-A16: a role's second failed run folds into the card it had: its step and lampd's seal go together, and «Drop it» from the real binary drops the latest task") { t in
            WorkF.with(t) { p in
                let m = RetrySuite.woken(p, false)
                _ = m.run(t0 + 70, failure: WorkF.busy)
                WorkF.item(p, "b2", at: t0 + 600)
                m.look(t0 + 601); m.look(t0 + 661)
                _ = m.run(t0 + 670, failure: WorkF.busy)
                let tasks = Set(m.runs().map(\.execution))
                t.expectEqual(tasks.count, 2, "two tasks of ceo's: \(m.runs().map(\.id))")
                let cards = m.registro().all.filter { $0.isOpen && $0.item.identityKey == "executor:failed:shop/ceo" }
                guard cards.count == 1, let card = cards.first else { return t.fail("one card of ceo's failures: \(cards.map(\.item.id))") }
                t.expect(CardProof(paths: p).holds(card.item), "the card's step is lampd's, as it is now: \(card.item.step ?? "-")")
                let latest = m.runs().last!.execution
                t.expectEqual(card.item.step, AttentionDesk.retryStep(latest))
                let dropped = binary(p, ["item", "drop", "--item", card.item.id])
                t.expectEqual(dropped.code, 0, dropped.out)
                t.expectEqual(((try? Store.open(p).read { try $0.record(latest) }) ?? nil)?.status, .dropped)
            }
        },
    ])

    // MARK: the person's verdict after a round of changes (A-I27)

    static let verdictRound = TestSuite("lampd: recover by itself — the person's verdict after a round of changes (A-I27)", [

        TestCase("A-I27: review required, delivered, changes asked, delivered again: the person's approve is taken, or refused saying what is missing, never «moved a moment ago»") { t in
            guard let task = RequiredReviewCircuitSuite.Task(t) else { return }
            let lampd = task.lampd
            func inReview() {
                try? RequestCircuitSuite.store(lampd)?.write { tx in
                    _ = try tx.query("UPDATE work SET state = 'in_review', version = version + 1 WHERE item = 'w'")
                    try WorkReviewDesk.handedOver(tx, "w", by: "shop/ceo")
                }
            }
            // Delivered: both deliverables approved by the person, on this revision.
            task.approve("copy", as: "c1"); task.approve("visual", as: "c2")
            inReview()
            try? RequestCircuitSuite.store(lampd)?.write { try WorkReviewDesk.set($0, "w", .notCreator, by: "you") }
            let changes = lampd.run(["work", "verdict", "--item", "w", "--changes", "--note", "Tighter copy, please."])
            t.expectEqual(changes.code, 0, changes.out + changes.err)
            // Delivered again by its role's run, which read the person's note: the copy changed, so its approval is of what was before.
            DecisionCircuitSuite.sql(lampd, "UPDATE wakes SET state = 'delivered' WHERE item = 'w' AND state IN ('requested', 'queued', 'held')")
            RequestTargetSuite.write("copy 2", task.folder + "/copy.md")
            inReview()
            let refused = lampd.run(["work", "verdict", "--item", "w", "--approve"])
            t.expect(!(refused.out + refused.err).contains("moved a moment ago"), refused.out + refused.err)
            t.expectEqual(refused.code == 0, task.missing().isEmpty, "\(refused.code) \(refused.out)\(refused.err) missing: \(task.missing())")
            // Approved again on what it is now: the verdict is taken.
            task.approve("copy", as: "c3")
            let approved = lampd.run(["work", "verdict", "--item", "w", "--approve"])
            t.expectEqual(approved.code, 0, approved.out + approved.err)
            t.expectEqual(DecisionCircuitSuite.work(lampd, "w")?.state, .done)
        },

        TestCase("A-A18: a stalled review is in front of the person: section «needs you», amber, To do in the decide group; covered, it is not") { t in
            guard let lampd = AgentAnswerSuite.home(t) else { return }
            // A decided item, as the live sweep had it: news by its kind.
            lampd.run(["item", "new", "--project", "shop", "--kind", "decided", "--title", "The w", "--id", "w"])
            let now = Date()
            try? RequestCircuitSuite.store(lampd)?.write { tx in
                try tx.insert(Engine.Work(item: "w", project: "shop", role: "engineer", state: .inReview, at: now))
                let spec = TaskSpec(id: "e1", adapter: .claude, folder: "/w/shop", instructions: "x")
                try tx.insert(Engine.Execution(id: "e1", item: "w", origin: "auto", status: "ready", spec: spec, createdAt: now, updatedAt: now))
                var run = Engine.Run(execution: "e1", n: 1, state: .succeeded, unit: "u", account: "a", at: now)
                run.endedAt = now
                try tx.insert(run)
                try WorkReviewDesk.handedOver(tx, "w", by: "shop/engineer")
            }
            let paths = RequestCircuitSuite.desk(lampd).paths
            func row() -> RegistroInbox.Row? {
                let state = RegistroStore(paths: paths).state(), now = Date()
                return RegistroInbox(state: state, context: ItemReach.context(paths: paths, state: state, now: now, heartbeat: now)).rows.first { $0.id == "w" }
            }
            t.expectEqual(row()?.section, .needsYou, "stalled")
            t.expectEqual(row()?.mark, .amber)
            t.expectEqual(row()?.place?.kind, ItemAsk.decide.rawValue)
            t.expectEqual(ReviewRuleSuite.card(lampd, "c1", to: "shop/qa").code, 0)
            t.expectEqual(row()?.section, .fyi, "a request looks after it: not the person's yet")
        },
    ])

    // MARK: T-R30: a routine run whose run the person dropped

    static let routineDrop = TestSuite("lampd: recover by itself — a routine's failed run, dropped by the person (T-R30)", [

        TestCase("T-R30: a routine fires, qa's run fails, the person drops its card with the real binary: the held wake is cancelled with why, and the routine run ends failed") { t in
            WorkF.with(t) { p in
                CheckoutSuite.team(p, items: [])
                _ = try? Store.open(p).write { try $0.set(RoleSwitch.name(project: "shop"), to: RoleSwitch.on, by: "check") }
                let clock = RoutineSuite.Clock()
                clock.now = t0
                guard let d = RoutineSuite.desk(t, p, clock), let r = try? RoutineSuite.make(d, role: "qa") else { return t.fail("no routine") }
                let fired = try? d.fire(r.id, key: nil, given: [:], by: "you")
                let round = RoutineRound.live(paths: p, config: LampDConfig.load(p.configFile).config, now: { clock.now })
                _ = try? round.run(now: { clock.now })
                let m = Machine(p)
                m.look(t0 + 1); m.look(t0 + 61)
                guard let qa = m.runs().last(where: { $0.role == "qa" }) else { return t.fail("qa never ran: \(m.said())") }
                _ = m.run(t0 + 70, failure: WorkF.busy)
                m.look(t0 + 100)
                t.expectEqual(try? d.runs(r.id).first?.state, .itemCreated, "it waits for its wake: held, \(m.said())")
                guard let card = m.registro().all.first(where: { $0.isOpen && $0.item.identityKey == "executor:failed:shop/qa" }) else { return t.fail("no card: \(m.registro().all.map(\.item.title))") }
                let dropped = binary(p, ["item", "drop", "--item", card.item.id])
                t.expectEqual(dropped.code, 0, dropped.out)
                t.expectEqual(((try? Store.open(p).read { try $0.record(qa.execution) }) ?? nil)?.status, .dropped)
                let wake = m.wakes().first { $0.reason == WakeReason.routine.rawValue }
                t.expectEqual(wake?.state, .cancelled, "\(m.said())")
                t.expect(wake?.error?.contains("dropped") == true, wake?.error ?? "no reason")
                clock.now = t0 + 200
                _ = try? round.run(now: { clock.now })
                let run = try? d.runs(r.id).first { $0.id == fired?.id }
                t.expectEqual(run?.state, .failed)
                t.expect(run?.error?.contains("cancelled") == true, run?.error ?? "-")
            }
        },
    ])
}

