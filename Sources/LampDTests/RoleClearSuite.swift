import Foundation
@testable import LampBoardCore
@testable import LampDKit
import TestKit

/// `lampd role clear` (T-L20), from the Hub's page down the real link: a role in error back
/// to idle, its history kept; refused where Paperclip refuses it.
enum RoleClearSuite {

    static func cut(_ c: CostCircuit, role: String, state: RunState = .unknown) throws {
        try Store.open(c.paths).write { tx in
            try tx.insert(Engine.Execution(id: "cut-\(role)", project: "shop", role: role, origin: "auto", status: "running", spec: StoreChild.spec("cut-\(role)"),
                                           createdAt: Date(), updatedAt: Date()))
            var run = Engine.Run(execution: "cut-\(role)", n: 1, project: "shop", role: role, state: state, unit: "u", account: "a", at: Date())
            run.detail = "its unit went silent"
            try tx.insert(run)
        }
    }

    static func stand(_ c: CostCircuit, _ role: String, _ state: RoleState, error: String? = nil) throws {
        var standing = RoleStanding(id: "shop/\(role)", state: state, updatedAt: Date())
        standing.error = error
        var op = RoleOperation(id: "op")
        op.retryRequired = error != nil
        op.verificationFailures = error == nil ? 0 : 3
        standing.operation = op
        try EngineRoleStore(Store.open(c.paths)).update("shop/\(role)") { _ in standing }
    }

    static func clear(_ c: CostCircuit, _ role: String) -> CrewAnswer? { CrewSuite.ask(c, .init(.clear, project: "shop", role: role)) }

    /// A claude that fails as the provider does, with what it says.
    static func failing(_ c: CostCircuit, _ said: String) {
        c.claude(CostCircuit.say(["type": "result", "subtype": "error_during_execution", "is_error": true, "result": said,
                                  "session_id": "11111111-1111-4111-8111-111111111111"]) + "\nexit 1")
    }

    static func ran(_ c: CostCircuit, _ id: String, role: String = "ceo") -> Bool {
        guard case .launched = BudgetCircuitSuite.start(c, id, role: role) else { return false }
        // Its unit's process is gone: whatever it settled is written.
        let pid = { () -> Int32 in
            let file = ((try? FileManager.default.contentsOfDirectory(atPath: c.home + "/pids")) ?? []).first { $0.hasSuffix(id) && !$0.hasSuffix(".out") }
            return file.flatMap { Int32((try? String(contentsOfFile: c.home + "/pids/" + $0, encoding: .utf8))?.trimmingCharacters(in: .whitespacesAndNewlines) ?? "") } ?? 0
        }
        return c.ended(id) && c.until { pid() > 0 && kill(pid(), 0) != 0 }
    }

    static let settled = TestSuite("lampd: what puts a role in error, and takes it out (T-L20)", [
        // theirs: server/src/services/heartbeat/agent-status.ts#settledStatus at dadbc495 (failed or timed out: error; else idle)
        CrewSuite.with("a role's run that fails puts the role in error, in fixed words; its next run that ends well puts it back to idle") { t, c in
            failing(c, "Something broke inside sk-fake-LEAK")
            t.expect(ran(c, "e1"), "its run ended")
            let failed = CrewSuite.standing(c, "ceo")
            t.expectEqual(failed?.work, .error, "\(String(describing: failed))")
            t.expectEqual(failed?.status, .error)
            t.expect(failed?.error?.hasPrefix(RoleRunSettle.prefix) == true && failed?.error?.contains("LEAK") == false, failed?.error ?? "no words")
            t.expectEqual(c.lampd(["role", "list", "--project", "shop", "--json"]).out.contains(#""shown":"error""#), true)
            let listed = c.lampd(["role", "list", "--project", "shop"]).out
            t.expect(listed.contains("shop/ceo: error. " + RoleRunSettle.prefix), "the line says what the JSON shows, with its reason: \(listed)")
            c.claude(CostCircuit.ended(10))
            t.expect(ran(c, "e2"))
            t.expectEqual(CrewSuite.standing(c, "ceo")?.work ?? .idle, .idle)
            t.expectNil(CrewSuite.standing(c, "ceo")?.error, "its error goes with it")
        },
        // theirs: server/src/services/heartbeat/run-completion.ts (keepIdleOnFailure for provider_quota) at dadbc495
        CrewSuite.with("a spent quota is no error of the role's: it stays idle") { t, c in
            failing(c, "Claude usage limit reached. Please try again later.")
            t.expect(ran(c, "q1"))
            t.expectEqual(CrewSuite.standing(c, "ceo")?.work ?? .idle, .idle)
        },
        CrewSuite.with("in error, the person clears it from the Hub: idle, its runs kept, nothing started; an agent may not") { t, c in
            failing(c, "boom")
            t.expect(ran(c, "e1"))
            t.expectEqual(RoleClear.run(paths: c.paths, project: "shop", role: "ceo", caller: .agent("a run")).code, 2)
            let answer = clear(c, "ceo")
            t.expectEqual(answer?.ok, true, answer?.words ?? "no answer")
            t.expectEqual(CrewSuite.standing(c, "ceo")?.work ?? .idle, .idle)
            t.expectNil(CrewSuite.standing(c, "ceo")?.error)
            t.expectEqual(c.runs("e1"), 1, "nothing was started")
            t.expectEqual(RoleClear.run(paths: c.paths, project: "shop", role: "ceo", caller: .person).code, 3, "now in no error")
        },
        // theirs: server/src/routes/agents.ts (`POST /agents/:id/clear-error`) at dadbc495: the error card's own action
        CrewSuite.with("the card of a role in error says «Clear error» as its step, and pressed from the Mac it clears it as `role clear` does; another role's step is refused") { t, c in
            failing(c, "boom")
            t.expect(ran(c, "e1"))
            t.expectEqual(CardStep.of(AttentionDesk.roleErrorStep(project: "shop", role: "ceo")), .roleClear(project: "shop", role: "ceo"))
            let mine = CardStepSuite.filed(c.paths, "role-error-ceo", role: "ceo", step: AttentionDesk.roleErrorStep(project: "shop", role: "ceo"), sealed: true)
            _ = CardStepSuite.filed(c.paths, "role-error-other", role: "ceo", step: AttentionDesk.roleErrorStep(project: "shop", role: "cfo"), sealed: true)
            var desk = ItemDesk(paths: c.paths)
            desk.caller = { .person }
            t.expectEqual(desk.step(RegistroAction(item: "role-error-other", verb: .step), now: Date())?.why, "shop/cfo is not this card's role: ceo of shop")
            t.expectNil(desk.step(RegistroAction(item: mine.id, verb: .step), now: Date())?.why)
            t.expectEqual(CrewSuite.standing(c, "ceo")?.work ?? .idle, .idle)
            t.expectNil(CrewSuite.standing(c, "ceo")?.error)
            t.expectEqual(c.runs("e1"), 1, "nothing was started")
            t.expectEqual(desk.step(RegistroAction(item: mine.id, verb: .step), now: Date())?.why, "shop/ceo is in no error", "pressed again: lampd's own words")
        },
    ])

    static let suite = TestSuite("lampd: a role's error cleared (T-L20)", [
        CrewSuite.with("a role in error goes back to idle from the Hub; its runs, their detail and its conversation stay; nothing is started") { t, c in
            // theirs: server/src/__tests__/agents-service-clear-error.test.ts › agent service clearError › moves an error agent to idle without deleting run history or runtime diagnostics
            try cut(c, role: "ceo")
            t.expectEqual(try Store.open(c.paths).read { try $0.unproven(WakeDesk.Scope(project: "shop", role: "ceo")) }, true, "its last run blocks its wakes")
            let answer = clear(c, "ceo")
            t.expectEqual(answer?.ok, true, answer?.words ?? "no answer")
            let run = c.run("cut-ceo")
            t.expectEqual(run?.state, .cancelled)
            t.expectEqual(run?.detail, "the person cleared its role's error")
            t.expectEqual(try Store.open(c.paths).read { try $0.unproven(WakeDesk.Scope(project: "shop", role: "ceo")) }, false, "nothing blocks it now")
            t.expectEqual(try Store.open(c.paths).read { try $0.all(Engine.Run.self, where: "role = 'ceo'").count }, 1, "nothing was started, nothing taken away")
            // The life's own error: cleared, unparked, in the state it was.
            try stand(c, "cto", .verifying, error: "The test failed: the agent did not say hello")
            // In this process: the link's own round would tend a role being tested, and say nothing of the clear.
            let cleared = RoleClear.run(paths: c.paths, project: "shop", role: "cto", caller: .person)
            t.expectEqual(cleared.code, 0, cleared.text)
            t.expect(cleared.text.contains("is cleared"), cleared.text)
            let after = CrewSuite.standing(c, "cto")
            t.expectNil(after?.error)
            t.expectEqual(after?.operation?.retryRequired, false)
            t.expectEqual(after?.operation?.verificationFailures, 0)
            t.expectEqual(after?.state, .verifying)
        },
        CrewSuite.with("a role in no error, ended, or proposed is refused, and nothing moves") { t, c in
            // theirs: server/src/__tests__/agents-service-clear-error.test.ts › agent service clearError › rejects non-error agents with a 409 conflict
            let idle = RoleClear.run(paths: c.paths, project: "shop", role: "ceo", caller: .person)
            t.expectEqual(idle.code, 3)
            t.expect(idle.text.contains("in no error"), idle.text)
            t.expectEqual(clear(c, "ceo")?.ok, false)
            // theirs: server/src/__tests__/agents-service-clear-error.test.ts › agent service clearError › keeps resume-style terminal and pending-approval protections
            try stand(c, "cfo", .terminated)
            try cut(c, role: "cfo")
            let ended = RoleClear.run(paths: c.paths, project: "shop", role: "cfo", caller: .person)
            t.expectEqual(ended.code, 3)
            t.expect(ended.text.contains("has ended"), ended.text)
            t.expectEqual(c.run("cut-cfo")?.state, .unknown, "its run is left as it was")
        },
        CrewSuite.with("a broken chain is mended first; a run whose process is seen is not ended by a word; an agent is refused") { t, c in
            try cut(c, role: "cfo")
            let seen = RoleClear.run(paths: c.paths, project: "shop", role: "cfo", caller: .person, alive: { _ in true })
            t.expectEqual(seen.code, 3)
            t.expect(seen.text.contains("still seen"), seen.text)
            t.expectEqual(c.run("cut-cfo")?.state, .unknown)
            let agent = RoleClear.run(paths: c.paths, project: "shop", role: "cfo", caller: .agent("a run"))
            t.expectEqual(agent.code, 2)
            // theirs: server/src/routes/agents.ts (clear-error, invalid_org_chain -> 409) at dadbc495
            try stand(c, "ceo", .terminated)
            try cut(c, role: "cto")
            let chain = RoleClear.run(paths: c.paths, project: "shop", role: "cto", caller: .person)
            t.expectEqual(chain.code, 3)
            t.expect(chain.text.contains("mend its chain"), chain.text)
            t.expectEqual(c.run("cut-cto")?.state, .unknown)
            t.expectEqual(c.run("cut-cfo")?.state, .unknown)
        },
    ])
}
