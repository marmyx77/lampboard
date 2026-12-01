import Foundation
@testable import LampBoardCore
@testable import LampDKit
import TestKit

/// The escalation path (T-C15): a role's blocked item goes up its reporting line, a manager after
/// the other, each for its window, and at the top to the person.
enum EscalationSuite {

    static let t0 = WorkF.t0
    static func at(_ minutes: Double) -> Date { t0.addingTimeInterval(minutes * 60) }

    /// `shop`: ceo directs; cto answers to ceo, cfo to cto, qa to cfo.
    static func shop(_ p: LampDPaths) {
        WorkF.shop(p)
        let folder = ExecutorSuite.folder(p)
        let draft = TeamDraft(name: "shop", description: "The shop.", mode: .org, director: "ceo", roles: [
            .init(slug: "ceo", name: "CEO", instructions: "Lead."), .init(slug: "cto", name: "CTO", instructions: "Build.", reportsTo: "ceo"),
            .init(slug: "cfo", name: "CFO", instructions: "Count.", reportsTo: "cto"), .init(slug: "qa", name: "QA", instructions: "Check.", reportsTo: "cfo")])
        for (path, text) in draft.files(slug: "shop") {
            let file = folder + "/" + path
            try? FileManager.default.createDirectory(atPath: (file as NSString).deletingLastPathComponent, withIntermediateDirectories: true)
            try? text.write(toFile: file, atomically: true, encoding: .utf8)
        }
        // The managers are run by lampd: the person let the team's roles start (D404).
        _ = TeamCommand.roles(paths: p, project: "shop", word: RoleSwitch.on, by: "person", now: t0)
    }

    /// A question of qa's, which the Org chart turns into a block.
    static func ask(_ p: LampDPaths, _ id: String, role: String = "qa", gesture: Bool = false) {
        TeamSuite.write(p, ["new", "--kind", gesture ? "only_you" : "question", "--project", "shop", "--role", role, "--title", "Which \(id)?", "--id", id], at: t0)
    }

    static func entries(_ p: LampDPaths, _ role: String, _ now: Date) -> [RegistroDigest.Entry] {
        WakeDesk(paths: p).entries(RegistroStore(paths: p).state(), .init(project: "shop", role: role), since: nil, now: now)
            .filter { $0.reason == .itemBlocked }
    }

    static func row(_ p: LampDPaths, _ id: String, _ now: Date) -> RegistroInbox.Row? {
        let state = RegistroStore(paths: p).state()
        return RegistroInbox(state: state, context: ItemReach.context(paths: p, state: state, now: now, heartbeat: now)).rows.first { $0.id == id }
    }

    static func pause(_ p: LampDPaths, _ role: String) {
        _ = try? EngineRoleStore(Store.open(p)).update("shop/\(role)") { _ in RoleStanding(id: "shop/\(role)", state: .paused, updatedAt: t0) }
    }

    static let suite = TestSuite("lampd: up the reporting line (T-C15)", [

        TestCase("T-C15 a role's block is its manager's, then the next one's, each for 30 minutes; at the top the person's") { t in
            WorkF.with(t) { p in
                shop(p)
                ask(p, "b1")
                t.expectEqual(RegistroStore(paths: p).state()["b1"]?.item.kind, .blocked, "the Org chart made it a block")
                let line = Escalations(paths: p)
                guard let entry = RegistroStore(paths: p).state()["b1"] else { return t.fail("no item") }
                t.expectEqual(line.place(entry, now: at(1))?.ladder, ["cfo", "cto", "ceo"])
                for (minutes, holder) in [(1.0, "cfo"), (31, "cto"), (61, "ceo")] {
                    t.expectEqual(line.place(entry, now: at(minutes))?.role, holder, "at \(minutes)")
                    for role in ["cfo", "cto", "ceo"] {
                        t.expectEqual(entries(p, role, at(minutes)).map(\.item), role == holder ? ["b1"] : [], "\(role)'s digest at \(minutes)")
                    }
                    t.expectNil(row(p, "b1", at(minutes)), "not the person's at \(minutes)")
                }
                // Each manager's wake is a wake of its own: the key says whose.
                t.expectEqual(entries(p, "cfo", at(1)).first?.key.hasSuffix("@cfo"), true)
                t.expect(entries(p, "cto", at(31)).first?.key != entries(p, "cfo", at(1)).first?.key, "another wake for the next manager")
                // Nobody said a word: the person's, in Needs you, with the line it went up.
                let top = row(p, "b1", at(91))
                t.expectEqual(top?.section, .needsYou)
                t.expectEqual(top?.facts?.passedUp, "Passed up: qa → cfo → cto → ceo → you. No manager said a word in time: it is yours.")
                t.expect(entries(p, "ceo", at(91)).isEmpty, "no manager reads it any more")
                let page = ItemPage(RegistroInboxJSON.row(top!), now: at(91))
                t.expect(page.notes.contains { $0.hasPrefix("Passed up: qa → cfo") }, "the item's page says it: \(page.notes)")
            }
        },

        TestCase("T-C15 the manager's word ends it: a NOTE in its run's answer, from the one it is with, and from nobody else") { t in
            WorkF.with(t) { p in
                shop(p)
                ask(p, "b1")
                let ex = ExecutorSuite.executor(p, ExecutorSuite.FakeLauncher(paths: p))
                func notes(_ role: String, _ now: Date) -> Int {
                    let record = TaskRecord(id: "r-\(role)", spec: ExecutorSuite.spec(p, id: "r-\(role)"), origin: .auto, team: .init(project: "shop", role: role), status: .ready, at: now)
                    let run = Engine.Run(execution: "r-\(role)", n: 1, state: .running, unit: "u", account: "default", at: now)
                    let result = TaskResult(id: "r-\(role)", adapter: .command, outcome: .pass, text: "NOTE b1: take the blue one.", session: nil, tokens: .init(),
                                            failure: nil, items: [], products: [], startedAt: now, endedAt: now)
                    return ex.effects(of: result, record: record, run: run, now: now).events.filter { if case .directorNote = $0.change { return true }; return false }.count
                }
                t.expectEqual(notes("cto", at(1)), 0, "cto is not who has it yet")
                t.expectEqual(notes("cfo", at(1)), 1, "cfo has it: its word is taken")
                t.expectEqual(notes("cto", at(31)), 1, "then cto's")
                t.expectEqual(notes("ceo", at(1)), 1, "the director's word stands, as ever (Q8)")
                try? RegistroStore(paths: p).append([RegistroEvent(at: at(2), .directorNote(item: "b1", text: "take the blue one"))])
                t.expectNil(Escalations(paths: p).place(RegistroStore(paths: p).state()["b1"]!, now: at(91)), "said: it goes no further")
                t.expectNil(row(p, "b1", at(91)), "and never reaches the person")
            }
        },

        // theirs: server/src/__tests__/issue-liveness.test.ts › issue graph liveness classifier › skips paused stalled review assignees when choosing recovery owner candidates
        TestCase("issue-liveness :430 a manager that is paused is passed; the next one up has it") { t in
            WorkF.with(t) { p in
                shop(p)
                pause(p, "cfo")
                ask(p, "b1")
                guard let entry = RegistroStore(paths: p).state()["b1"] else { return t.fail("no item") }
                t.expectEqual(Escalations(paths: p).place(entry, now: at(1))?.ladder, ["cto", "ceo"])
                t.expectEqual(entries(p, "cto", at(1)).map(\.item), ["b1"])
                t.expect(entries(p, "cfo", at(1)).isEmpty, "the paused one is not woken for it")
            }
        },

        TestCase("T-C15 a step only the person can take keeps the director's window (Q8), and its page says where it is") { t in
            WorkF.with(t) { p in
                shop(p)
                ask(p, "g1", gesture: true)
                t.expectNil(row(p, "g1", at(10)), "within the window")
                t.expectEqual(row(p, "g1", at(31))?.section, .needsYou)
            }
        },

        TestCase("T-C15 with the team's roles not run by lampd, nobody below the director is woken: the director alone, as Q8 has it") { t in
            WorkF.with(t) { p in
                shop(p)
                _ = TeamCommand.roles(paths: p, project: "shop", word: RoleSwitch.off, by: "person", now: t0)
                ask(p, "b1")
                t.expectNil(Escalations(paths: p).place(RegistroStore(paths: p).state()["b1"]!, now: at(1)))
                t.expectEqual(entries(p, "ceo", at(1)).map(\.item), ["b1"])
                t.expect(entries(p, "cfo", at(1)).isEmpty)
                t.expectNil(row(p, "b1", at(91)), "the person is told by the director's alarm, as before")
            }
        },

        TestCase("T-C15 the run of a manager is told how to answer what was passed up") { t in
            t.expect(WakeDesk.passedUpWords.contains("NOTE <item-id>") && WakeDesk.passedUpWords.contains("at the top to the person"), WakeDesk.passedUpWords)
        },
    ])
}
