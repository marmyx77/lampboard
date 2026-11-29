import Foundation
import LampBoardCore
import TestKit

/// T-C07, T-C08, T-C09, T-C10: who may give work to whom, and what a role may do to
/// another's. Paperclip's server/src/__tests__/issue-assignee-invokability-routes.test.ts,
/// authorization-service.test.ts, agent-interaction-policy.test.ts and
/// agent-interaction-mutations.test.ts.
enum RoleAssignmentSuite {

    typealias A = RoleAssignment
    static func m(_ slug: String, _ status: RoleLifecycle.Status? = .idle, to boss: String? = nil) -> RoleChain.Member { .init(slug: slug, status: status, reportsTo: boss) }
    /// ceo ← cto ← (qa, dev); ceo ← cmo ← copy.
    static func team(_ changed: [RoleChain.Member] = []) -> [RoleChain.Member] {
        [m("ceo"), m("cto", to: "ceo"), m("qa", to: "cto"), m("dev", to: "cto"), m("cmo", to: "ceo"), m("copy", to: "cmo")].map { one in changed.first { $0.slug == one.slug } ?? one }
    }
    static func ask(_ actor: A.Actor, _ role: String, project: String = "shop", members: [RoleChain.Member] = team(), mode: RegistroRouting.Mode = .org,
                    above: [A.Ancestor] = [], scope: A.Scope = .team, kind: RoleEligibility.Kind = .work) -> String? {
        A.refusal(.init(actor: actor, project: project, role: role, kind: kind, members: members, mode: mode, ancestors: above, scope: scope))
    }
    static let cto = A.Actor.agent(role: "shop/cto"), someone = A.Actor.agent(role: nil)

    static let suite = TestSuite("RoleAssignment", given + loops + scopes + switches)

    static let given: [TestCase] = [
        // theirs: server/src/__tests__/issue-assignee-invokability-routes.test.ts › issue assignee invokability guard › refuses an agent assigning an issue to a paused agent
        // theirs: server/src/__tests__/issue-assignee-invokability-routes.test.ts › issue assignee invokability guard › refuses an agent creating a child issue assigned to a paused agent
        TestCase("issue-assignee-invokability-routes.test.ts :232, :245 an agent gives nothing to a role that is paused, whoever the agent is") { t in
            let still = team([m("qa", .paused, to: "cto")])
            for actor in [cto, someone] {
                t.expectEqual(ask(actor, "qa", members: still), "qa is paused: what an agent gives it nobody works on. Give it to a role that works, keep it, or tell the person.")
            }
            t.expectNil(ask(someone, "dev", members: still), "only of the one that is paused")
        },
        // theirs: server/src/__tests__/issue-assignee-invokability-routes.test.ts › issue assignee invokability guard › still allows an agent to assign to an invokable agent
        TestCase("issue-assignee-invokability-routes.test.ts :263 an agent gives work to one that stands") { t in
            t.expectNil(ask(cto, "qa"))
            t.expectNil(ask(cto, "qa", members: team([m("qa", .running, to: "cto")])))
        },
        // theirs: server/src/__tests__/issue-assignee-invokability-routes.test.ts › issue assignee invokability guard › allows a board user to assign to a paused agent deliberately
        TestCase("issue-assignee-invokability-routes.test.ts :277 the person leaves work with one that is paused; with one that is over, or under a broken chain, nobody does") { t in
            t.expectNil(ask(.person, "qa", members: team([m("qa", .paused, to: "cto")])))
            for actor in [A.Actor.person, cto] {
                t.expectEqual(ask(actor, "qa", members: team([m("qa", .terminated, to: "cto")])), "qa is no longer a role: it cannot be given work")
                t.expectEqual(ask(actor, "nobody"), "nobody is not a role of the team")
                t.expectEqual(ask(actor, "qa", members: team([m("cto", .terminated, to: "ceo")]), kind: .routine)?.hasPrefix("qa cannot be given a routine: qa answers to cto"), true)
            }
        },
    ]

    static func up(_ item: String, _ author: String?, open: Bool = true) -> A.Ancestor { .init(item: item, author: author, open: open) }

    static let loops: [TestCase] = [
        // theirs: server/src/__tests__/issue-assignee-invokability-routes.test.ts › agent delegation cycle guard › refuses an agent child assigned to the creator of an open ancestor
        TestCase("issue-assignee-invokability-routes.test.ts :301 work is not handed back to who handed it down, however far up") { t in
            t.expectEqual(ask(cto, "ceo", above: [up("i-2", "shop/cto"), up("i-1", "shop/ceo")]),
                          "i-1, above this one, was written by ceo: do not give its work back to it. Do what is left in your own item, or tell the person.")
            t.expect(ask(someone, "ceo", above: [up("i-1", "shop/ceo")]) != nil)
        },
        // theirs: server/src/__tests__/issue-assignee-invokability-routes.test.ts › agent delegation cycle guard › allows the same child when no open ancestor was created by the assignee
        TestCase("issue-assignee-invokability-routes.test.ts :327 a closed one above, another's, another project's, or the agent's own does not count") { t in
            t.expectNil(ask(cto, "ceo", above: [up("i-1", "shop/ceo", open: false), up("i-2", "shop/cto"), up("i-3", nil), up("i-4", "blog/ceo")]))
            t.expectNil(ask(cto, "cto", above: [up("i-1", "shop/cto")]), "what it takes apart for itself")
        },
        // theirs: server/src/__tests__/issue-assignee-invokability-routes.test.ts › agent delegation cycle guard › does not consult the guard for board actors
        TestCase("issue-assignee-invokability-routes.test.ts :347 the person hands work to whom they like") { t in
            t.expectNil(ask(.person, "ceo", above: [up("i-1", "shop/ceo")]))
        },
        // theirs: server/src/services/issues.ts#findOpenAncestorCreatedByAgent at dadbc495
        TestCase("the items above one: itself, what it was joined to, and so on; a ring ends; open, and answered but not settled, are open") { t in
            let t0 = Date(timeIntervalSince1970: 1_800_000_000)
            func item(_ id: String, _ role: String?) -> RegistroEvent {
                RegistroEvent(at: t0, .created(RegistroItem(id: id, kind: .question, title: id, owner: ItemOwner(project: "shop", role: role), account: "a", author: "x", source: ItemSource(text: "x", via: "t"), createdAt: t0)))
            }
            var state = RegistroState(events: [item("a", "ceo"), item("b", "cto"), item("c", nil),
                                               RegistroEvent(at: t0, .joined(item: "c", into: "b", by: "x")), RegistroEvent(at: t0, .joined(item: "b", into: "a", by: "x"))])
            t.expectEqual(A.ancestors(of: "c", in: state), [up("c", nil, open: false), up("b", "shop/cto", open: false), up("a", "shop/ceo")])
            t.expectEqual(A.ancestors(of: "nobody", in: state), [])
            state.apply(RegistroEvent(at: t0.addingTimeInterval(1), .answered(item: "a", option: nil, text: "yes", seq: nil, device: "mac")))
            t.expectEqual(A.ancestors(of: "a", in: state), [up("a", "shop/ceo", open: true)])
            state.apply(RegistroEvent(at: t0.addingTimeInterval(2), .resolved(item: "a", by: "x", result: nil)))
            t.expectEqual(A.ancestors(of: "a", in: state), [up("a", "shop/ceo", open: false)])
        },
    ]

    static let scopes: [TestCase] = [
        // theirs: server/src/__tests__/authorization-service.test.ts › authorization service › allows scoped assignment inside a granted project and denies other projects
        TestCase("authorization-service.test.ts :2253 a role gives work in its own project alone, whatever its scope") { t in
            for scope in [A.Scope.team, .project, .roles(["qa"])] {
                t.expectEqual(ask(.agent(role: "blog/cto"), "qa", scope: scope), "cto gives work in blog alone, not in shop")
            }
            t.expectNil(ask(.agent(role: "blog/cto"), "qa", project: "blog"))
        },
        // theirs: server/src/__tests__/authorization-service.test.ts › authorization service › allows scoped assignment to agents inside a managed subtree only
        TestCase("authorization-service.test.ts :2314 in an org chart: to those below it, however far, to its own manager, to itself; to nobody beside or further up") { t in
            func no(_ actor: String, _ role: String) -> String? { ask(.agent(role: "shop/" + actor), role) }
            for (actor, role) in [("cto", "qa"), ("cto", "dev"), ("ceo", "copy"), ("ceo", "cto"), ("qa", "cto"), ("cto", "ceo"), ("qa", "qa")] { t.expectNil(no(actor, role), "\(actor) to \(role)") }
            for (actor, role) in [("cto", "cmo"), ("cto", "copy"), ("qa", "dev"), ("qa", "ceo"), ("copy", "ceo"), ("copy", "cto")] {
                t.expectEqual(no(actor, role), "\(actor) gives work to the roles below it and to its manager, and \(role) is neither. Only the person changes it (lampd role may --project shop --role \(actor) --assign project).")
            }
        },
        // theirs: server/src/__tests__/authorization-service.test.ts › authorization service › allows scoped assignment to an explicit target-agent allowlist only
        TestCase("authorization-service.test.ts :2350 to the roles the person named, and to no other, its manager included") { t in
            t.expectNil(ask(cto, "copy", scope: .roles(["copy", "qa"])))
            t.expectEqual(ask(cto, "dev", scope: .roles(["copy", "qa"])), "cto may give work to copy, qa alone. Only the person changes it (lampd role may --project shop --role cto --assign project).")
            t.expect(ask(cto, "ceo", scope: .roles(["copy"])) != nil)
        },
        // theirs: server/src/__tests__/authorization-service.test.ts › authorization service › preserves unscoped tasks:assign compatibility for assignment decisions
        TestCase("authorization-service.test.ts :2380 to anybody of its project when the person said so; in a flat team always; an agent that is no role, and the person, have no scope") { t in
            t.expectNil(ask(cto, "copy", scope: .project))
            t.expectNil(ask(cto, "copy", mode: .flat))
            t.expect(ask(cto, "copy", mode: .flat, scope: .roles(["qa"])) != nil, "named, it holds in a flat team too")
            t.expectNil(ask(someone, "copy"))
            t.expectNil(ask(.person, "copy", scope: .roles(["qa"])))
        },
        TestCase("a scope is kept as it is said: team, project, or the roles' names; what is none of them is not read") { t in
            for scope in [A.Scope.team, .project, .roles(["qa"]), .roles(["qa", "dev-ops"])] { t.expectEqual(A.Scope(scope.text), scope) }
            for text in ["", "QA", "qa,", ",qa", "qa dev", "a/b", "qa\n"] { t.expectNil(A.Scope(text), text) }
        },
    ]

    typealias I = RoleInteraction
    static func denial(_ ask: I.Ask, off: [(String, I)]) -> I.Denial? { I.denial(ask) { who, what in off.contains { $0 == (who, what) } } }

    static let switches: [TestCase] = [
        // theirs: server/src/__tests__/agent-interaction-policy.test.ts › agent interaction authorization › %s independently restricts its operation and can be restored
        TestCase("agent-interaction-policy.test.ts :53 each setting alone stops its own operation, its own way, and no other; on again, nothing") { t in
            let a = "shop/a", b = "shop/b"
            let asks: [(I, I.Direction, I.Ask)] = [
                (.assignRoles, .outgoing, .init(actor: a, operation: .assign, target: b)), (.receiveAssignments, .incoming, .init(actor: a, operation: .assign, target: b)),
                (.assignPerson, .outgoing, .init(actor: a, operation: .assign, toPerson: true)),
                (.commentOnOthers, .outgoing, .init(actor: a, operation: .comment, owner: b, hasItem: true)), (.receiveComments, .incoming, .init(actor: a, operation: .comment, owner: b, hasItem: true)),
                (.editOthers, .outgoing, .init(actor: a, operation: .edit, owner: b, hasItem: true)), (.receiveEdits, .incoming, .init(actor: a, operation: .edit, owner: b, hasItem: true)),
            ]
            t.expectEqual(Set(asks.map(\.0)), Set(I.allCases))
            for (setting, direction, ask) in asks {
                t.expectNil(denial(ask, off: []))
                let who = direction == .incoming ? b : a
                let no = denial(ask, off: [(who, setting)])
                t.expectEqual(no, I.Denial(setting: setting, of: who, direction: direction, operation: ask.operation), setting.rawValue)
                t.expectEqual(no?.words, "\(setting.rawValue) of \(who.suffix(1)) is off, and that is final. Only the person changes it (lampd role may --project shop --role \(who.suffix(1)) --allow \(setting.rawValue)).")
                t.expectNil(denial(ask, off: [(who == a ? b : a, setting)]), "the other's same setting is another: \(setting)")
                for (other, _, another) in asks where other != setting && another.operation != ask.operation { t.expectNil(denial(another, off: [(who, setting)]), "\(setting) does not stop \(another.operation)") }
                var person = ask
                person.actor = nil
                t.expectNil(denial(person, off: [(a, setting), (b, setting)]), "the person is nobody's to stop")
            }
        },
        // theirs: server/src/__tests__/agent-interaction-policy.test.ts › agent interaction authorization › uses current ownership including conversations, never creator or manager relationships
        TestCase("agent-interaction-policy.test.ts :72 what is another's is who has it now: its own is never stopped; nobody's, and the person's, are not its own") { t in
            let a = "shop/a"
            for (operation, setting) in [(I.Operation.comment, I.commentOnOthers), (.edit, .editOthers)] {
                t.expectNil(denial(.init(actor: a, operation: operation, owner: a, hasItem: true), off: [(a, setting)]))
                for owner in ["shop/b", nil] { t.expectEqual(denial(.init(actor: a, operation: operation, owner: owner, hasItem: true), off: [(a, setting)])?.setting, setting) }
            }
            t.expectNil(denial(.init(actor: a, operation: .edit, owner: nil, hasItem: true), off: [("shop/b", .receiveEdits)]), "nobody's has nobody to refuse it")
        },
        // theirs: server/src/__tests__/agent-interaction-policy.test.ts › agent interaction authorization › protects a source owner from self-claim/unassignment and parent edits independently of destination
        // theirs: server/src/__tests__/agent-interaction-mutations.test.ts › agent interaction mutation boundaries › blocks peer edits and reassignment-to-self against the current owner
        // theirs: server/src/__tests__/agent-interaction-mutations.test.ts › agent interaction mutation boundaries › blocks parent influence when creating a child even if the child is self-assigned
        TestCase("agent-interaction-policy.test.ts :85, agent-interaction-mutations.test.ts :86, :217 taking an item from who has it is an edit of theirs, to whomever it goes; so is hanging one under theirs") { t in
            let a = "shop/a", b = "shop/b", off: [(String, I)] = [("shop/b", .receiveEdits)]
            for ask in [I.Ask(actor: a, operation: .assign, owner: b, hasItem: true), .init(actor: a, operation: .assign, owner: b, hasItem: true, target: a),
                        .init(actor: a, operation: .assign, owner: b, hasItem: true, toPerson: true)] {
                t.expectEqual(denial(ask, off: off), I.Denial(setting: .receiveEdits, of: b, direction: .incoming, operation: .edit))
            }
            t.expectEqual(denial(.init(actor: a, operation: .assign, parentOwner: b, hasParent: true, target: a), off: off)?.setting, .receiveEdits)
            t.expectEqual(denial(.init(actor: a, operation: .edit, owner: a, hasItem: true, parentOwner: b, hasParent: true), off: off)?.setting, .receiveEdits)
            t.expectNil(denial(.init(actor: a, operation: .assign, target: b), off: off), "work that is new is no edit of theirs")
            t.expectNil(denial(.init(actor: a, operation: .comment, owner: b, hasItem: true, parentOwner: b, hasParent: true), off: off))
        },
        // theirs: server/src/__tests__/agent-interaction-mutations.test.ts › agent interaction mutation boundaries › keeps comments independent from task-edit permission
        // theirs: server/src/__tests__/agent-interaction-mutations.test.ts › agent interaction mutation boundaries › keeps unrestricted peer comments and edits working without persisting defaults
        TestCase("agent-interaction-mutations.test.ts :40, :94 a word and an edit are two things; the sender's own setting is told before the other's") { t in
            let a = "shop/a", b = "shop/b"
            t.expectNil(denial(.init(actor: a, operation: .comment, owner: b, hasItem: true), off: [(b, .receiveEdits), (a, .editOthers)]))
            t.expectNil(denial(.init(actor: a, operation: .edit, owner: b, hasItem: true), off: [(b, .receiveComments), (a, .commentOnOthers)]))
            t.expectEqual(denial(.init(actor: a, operation: .comment, owner: b, hasItem: true), off: [(b, .receiveComments), (a, .commentOnOthers)])?.setting, .commentOnOthers)
            t.expectEqual(denial(.init(actor: a, operation: .assign, owner: b, hasItem: true, target: b), off: [(b, .receiveAssignments), (b, .receiveEdits)])?.setting, .receiveEdits, "the edit before the gift")
        },
    ]
}
