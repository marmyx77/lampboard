import Foundation
@testable import LampBoardCore
@testable import LampDKit
import TestKit

/// A task held because its run could not start (E-F13), gone on with from the Hub: its card's
/// step is `lampd task resume`, sealed, pressed by the person and refused to an agent; «Clear
/// error» on its role starts it again too, where it used to leave nothing started. The live box
/// of 4/12/2026: the first task's chief could not start, two cards, neither one went on.
enum HeldAtStartSuite {

    /// The executor a press uses: the circuit's own systemd-run and claude.
    static func executor(_ c: CostCircuit) -> ItemDesk.Executor {
        {
            let environment = ["HOME": c.home, ClaudeEngine.machineVariable: "cli", "LAMPBOARD_HOME": c.home, "PATH": "\(c.home)/bin:/usr/bin:/bin"]
            return TaskExecutor(paths: c.paths, launcher: SystemdRunLauncher(tool: c.home + "/bin/systemd-run"), selfPath: c.binary, windows: { _ in .none }, environment: environment)
        }
    }

    /// Its claude made something that cannot be run, or one that runs again.
    static func runnable(_ c: CostCircuit, _ yes: Bool) {
        try? FileManager.default.setAttributes([.posixPermissions: yes ? 0o755 : 0o644], ofItemAtPath: c.home + "/bin/claude")
    }

    /// A first run of `id` that could not start, ended and written.
    static func held(_ t: Assertions, _ c: CostCircuit, _ id: String) -> RegistroState.Entry? {
        c.claude(CostCircuit.ended(10))
        runnable(c, false)
        _ = BudgetCircuitSuite.start(c, id)
        t.expect(c.ended(id), "its run ended")
        t.expectEqual(c.run(id)?.errorCode, "could_not_start", "\(String(describing: c.run(id)))")
        t.expectEqual(ExecutorSuite.task(c.paths, id)?.status, .suspended)
        // Its role settled after its run, as the live chief was: in error.
        t.expect(c.until { CrewSuite.standing(c, "ceo")?.work == .error }, "the role is in error: \(String(describing: CrewSuite.standing(c, "ceo")))")
        return card(c)
    }

    static func card(_ c: CostCircuit) -> RegistroState.Entry? {
        RegistroStore(paths: c.paths).state().all.first { $0.isOpen && $0.item.identityKey == "executor:setup:shop/ceo" }
    }

    static func roleCards(_ c: CostCircuit) -> [RegistroState.Entry] {
        RegistroStore(paths: c.paths).state().all.filter { $0.isOpen && $0.item.identityKey == AttentionDesk.rolePrefix + "shop/ceo" }
    }

    static let suite = TestSuite("lampd: a task held because it could not start, gone on with from the Hub", [

        CrewSuite.with("its card's step is `task resume`, sealed, with no command in its words; an agent's press is refused, the person's starts it again") { t, c in
            guard let entry = held(t, c, "s1") else { return t.fail("no card of its setup") }
            t.expectEqual(entry.item.step, "lampd task resume --id s1")
            t.expectEqual(CardStep.of(entry.item), .resume(task: "s1"))
            t.expect(CardProof(paths: c.paths).holds(entry.item), "sealed by lampd")
            t.expect(!(entry.item.detail ?? "").contains("lampd "), "no command for the person to type: \(entry.item.detail ?? "")")
            t.expect((entry.item.detail ?? "").contains("«Try again»"), entry.item.detail ?? "")
            // The cause put right; an agent may not go on for them.
            runnable(c, true)
            var agent = ItemDesk(paths: c.paths)
            agent.caller = { .agent("a run") }
            let refused = agent.step(RegistroAction(item: entry.item.id, verb: .step), now: Date(), executor: executor(c))
            t.expect(refused?.why.contains("only the person") == true, refused?.why ?? "taken")
            t.expectEqual(c.runs("s1"), 1, "nothing was started by it")
            var person = ItemDesk(paths: c.paths)
            person.caller = { .person }
            t.expectNil(person.step(RegistroAction(item: entry.item.id, verb: .step), now: Date(), executor: executor(c))?.why)
            t.expect(c.until { c.run("s1", 2)?.state.isEnded == true }, "its second run ended: \(String(describing: c.run("s1", 2)))")
            t.expectEqual(c.run("s1", 2)?.state, .succeeded)
            t.expectEqual(ExecutorSuite.task(c.paths, "s1")?.status, .done)
            t.expect(c.until { card(c) == nil }, "its card goes once it ran")
        },

        CrewSuite.with("one card for one cause: while its setup card is open, its role in error has no card of its own") { t, c in
            guard held(t, c, "s2") != nil else { return t.fail("no card of its setup") }
            AttentionDesk(paths: c.paths).look(try Store.open(c.paths), now: Date())
            t.expectEqual(roleCards(c).count, 0, "\(roleCards(c).map(\.item.title))")
        },

        CrewSuite.with("«Clear error» on a role whose task is held at its start starts that task again, as `task resume`; an agent may not") { t, c in
            guard held(t, c, "s3") != nil else { return t.fail("no card of its setup") }
            runnable(c, true)
            t.expectEqual(RoleClear.run(paths: c.paths, project: "shop", role: "ceo", caller: .agent("a run"), executor: executor(c)).code, 2)
            t.expectEqual(c.runs("s3"), 1)
            let cleared = RoleClear.run(paths: c.paths, project: "shop", role: "ceo", caller: .person, executor: executor(c))
            t.expectEqual(cleared.code, 0, cleared.text)
            t.expect(cleared.text.contains(CrewWords.heldStarted), cleared.text)
            t.expect(c.until { c.run("s3", 2)?.state.isEnded == true }, "its second run ended: \(String(describing: c.run("s3", 2)))")
            t.expectEqual(c.run("s3", 2)?.state, .succeeded)
            t.expectEqual(CrewWords.cleared(cleared.text), "Idle again. Its task held at its start is started again.")
        },

        CrewSuite.with("«Clear error» on a role in error with nothing held at its start starts nothing, as before") { t, c in
            RoleClearSuite.failing(c, "boom")
            t.expect(RoleClearSuite.ran(c, "e1"))
            let cleared = RoleClear.run(paths: c.paths, project: "shop", role: "ceo", caller: .person, executor: executor(c))
            t.expectEqual(cleared.code, 0, cleared.text)
            t.expect(!cleared.text.contains(CrewWords.heldStarted), cleared.text)
            t.expectEqual(c.runs("e1"), 1, "nothing was started")
            t.expectEqual(CrewWords.cleared(cleared.text), "Idle again. Nothing was started.")
        },
    ])
}
