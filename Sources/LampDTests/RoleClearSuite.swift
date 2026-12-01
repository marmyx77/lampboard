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
