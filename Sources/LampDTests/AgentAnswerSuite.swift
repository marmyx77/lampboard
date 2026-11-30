import Foundation
import LampBoardCore
@testable import LampDKit
import TestKit

/// An agent's answer to another agent's request, over the real `lampd` (A-I20, A-I21, A-I27):
/// who may answer is the request's rule, who answers is the run, across projects as in one
/// company. Cases of Paperclip's `issue-thread-interaction-routes` (routes),
/// `issue-thread-interactions-service` (svc) and `attention-service` (attention).
enum AgentAnswerSuite {

    typealias Q = RequestCircuitSuite

    static let teams = #"{"shop":{"mode":"flat","roles":["director","qa","engineer"]},"blog":{"mode":"flat","roles":["ed"]}}"#

    /// A home with two teams of this machine.
    static func home(_ t: Assertions) -> RealLampD? {
        guard let lampd = RealLampD(t) else { return nil }
        let file = Q.desk(lampd).paths.teamsFile
        try? FileManager.default.createDirectory(atPath: (file as NSString).deletingLastPathComponent, withIntermediateDirectories: true)
        _ = FileManager.default.createFile(atPath: file, contents: Data(teams.utf8))
        return lampd
    }

    /// `lampd` as a run of a role: what the executor tells it, and no more.
    static func asRun(_ lampd: RealLampD, project: String, role: String?, run: String?, _ words: [String], input: String = "") -> RealLampD.Out {
        var told = "LAMPBOARD_RUN_PROJECT=\(project) "
        if let role { told += "LAMPBOARD_RUN_ROLE=\(role) " }
        if let run { told += "LAMPBOARD_RUN_ID='\(run)' " }
        let quoted = words.map { "'" + $0.replacingOccurrences(of: "'", with: "'\\''") + "'" }.joined(separator: " ")
        let file = lampd.home + "/in-\(UUID().uuidString)"
        _ = FileManager.default.createFile(atPath: file, contents: Data(input.utf8))
        return RealLampD.run("/bin/bash", ["-c", told + "'\(lampd.binary)' " + quoted + " < '\(file)'"], home: lampd.home)
    }

    /// Asked by shop's director in its run `t1#1`.
    static func ask(_ lampd: RealLampD, _ id: String, _ fields: String = "", role: String = "director", run: String = "t1#1", project: String = "shop") -> RealLampD.Out {
        asRun(lampd, project: project, role: role, run: run, ["item", "new", "--project", project, "--id", id, "--request", "-"], input: question(fields))
    }

    static func question(_ fields: String) -> String {
        #"{"kind":"ask_user_questions","parallel":true\#(fields),"payload":{"version":1,"questionSet":{"schema":"lampboard.question_set.v1","questions":[{"id":"q","prompt":"Ship build 12?","required":true,"answerMode":"single_select","options":[{"id":"a","label":"Ship"},{"id":"b","label":"Hold"}]}]}}}"#
    }

    static let answer = #"{"answers":[{"questionId":"q","optionIds":["a"]}]}"#

    /// Paused as `lampd role pause` leaves it, where there is no systemd to stop its runs.
    static func pause(_ lampd: RealLampD, _ id: String) {
        _ = try? EngineRoleStore(Store.open(Q.desk(lampd).paths)).update(id) { _ in
            RoleStanding(id: id, state: .ready, updatedAt: Date()).changed(.pause, .init(hold: .manual, operationId: "o"), now: Date()).standing
        }
    }

    static func reply(_ lampd: RealLampD, _ id: String, project: String = "blog", role: String? = "ed", run: String? = "b7#1", _ response: String = answer) -> RealLampD.Out {
        asRun(lampd, project: project, role: role, run: run, ["item", "reply", "--item", id, "--response", "-"], input: response)
    }

    static func pending(_ lampd: RealLampD, _ id: String) -> Bool { Q.row(lampd, id)?.state == .pending }

    static let suite = TestSuite("lampd: an agent answers another's request", policy + addressed + reads)

    static let policy: [TestCase] = [

        // theirs: server/src/__tests__/issue-thread-interaction-routes.test.ts › issue thread interaction routes › allows a different in-scope agent run to respond when policy permits
        TestCase("routes :2652: a run of another project answers a request that lets anyone; its role is written beside the answer, and the one that asked reads it") { t in
            guard let lampd = home(t) else { return }
            t.expectEqual(ask(lampd, "q1", #","resolverPolicy":"anyone""#).code, 0)
            let out = reply(lampd, "q1")
            t.expectEqual(out.code, 0, out.err)
            let row = Q.row(lampd, "q1")
            t.expectEqual(row?.state, .answered)
            t.expectEqual(row?.resolvedBy, "agent:blog/ed")
            t.expect(Q.state(lampd)["q1"]?.closed?.reason == .answered, "the item is answered")
            let shown = asRun(lampd, project: "shop", role: "director", run: "t1#1", ["item", "show", "--item", "q1"]).out
            t.expect(shown.contains("\"optionIds\""), "the director reads the answer: \(shown)")
        },

        // theirs: server/src/__tests__/issue-thread-interaction-routes.test.ts › issue thread interaction routes › keeps an unrelated pending confirmation human-only on an in-review issue
        TestCase("routes :2795, changed: a request that says nothing is the person's, not anyone's as theirs is, and no run answers it") { t in
            // Theirs is `anyone` by kind (DEFAULT_RESOLVER_POLICY_BY_KIND); one person on their own machines asked
            // that every kind be theirs until the request says otherwise (D400).
            guard let lampd = home(t) else { return }
            t.expectEqual(ask(lampd, "q1").code, 0)
            let out = reply(lampd, "q1")
            t.expectEqual(out.code, 1)
            t.expect(out.err.contains("interaction_human_only"), out.err)
            t.expect(pending(lampd, "q1"), "nothing was written")
            t.expectEqual(Q.respond(lampd, "q1", answer).code, 0, "the person answers it")
        },

        // theirs: server/src/__tests__/issue-thread-interaction-routes.test.ts › issue thread interaction routes › enforces same-run exclusion under not_creator and requires a resolver run id
        TestCase("routes :3291: under not_creator the role that asked, and its very run, are refused; a run with no id is no run; another role answers") { t in
            guard let lampd = home(t) else { return }
            t.expectEqual(ask(lampd, "q1", #","resolverPolicy":"not_creator""#).code, 0)
            for (who, out) in [("the director again", reply(lampd, "q1", project: "shop", role: "director", run: "t9#1")),
                               ("the run that asked", reply(lampd, "q1", project: "shop", role: "qa", run: "t1#1"))] {
                t.expect(out.code == 1 && out.err.contains("interaction_creator_excluded"), "\(who): \(out.err)")
            }
            let none = reply(lampd, "q1", project: "shop", role: "qa", run: nil)
            t.expect(none.code == 1 && none.err.contains("interaction_run_attribution_required"), none.err)
            t.expect(pending(lampd, "q1"), "nothing was written")
            t.expectEqual(reply(lampd, "q1", project: "shop", role: "qa", run: "t2#1").code, 0)
            t.expectEqual(Q.row(lampd, "q1")?.resolvedBy, "agent:shop/qa")
        },

        // theirs: server/src/__tests__/issue-thread-interaction-routes.test.ts › issue thread interaction routes › lets the creator and same run resolve $kind through anyone
        TestCase("routes :3254: through anyone the role that asked answers its own, in the run that asked it, for each kind an agent may answer") { t in
            guard let lampd = home(t) else { return }
            let kinds: [(String, String, String)] = [
                ("q", question(#","resolverPolicy":"anyone""#), answer),
                ("c", #"{"kind":"request_confirmation","resolverPolicy":"anyone","payload":{"version":1,"prompt":"Go?"}}"#, #"{"decision":"accept"}"#),
                ("b", #"{"kind":"request_checkbox_confirmation","resolverPolicy":"anyone","payload":{"version":1,"prompt":"Which?","options":[{"id":"w1","label":"one"}]}}"#, #"{"decision":"accept","selectedOptionIds":["w1"]}"#),
                ("v", #"{"kind":"request_item_verdicts","resolverPolicy":"anyone","payload":{"version":1,"prompt":"Judge","items":[{"id":"a","label":"A"}]}}"#, #"{"verdicts":[{"id":"a","verdict":"approve"}]}"#),
            ]
            for (id, request, response) in kinds {
                let filed = asRun(lampd, project: "shop", role: "director", run: "t1#1", ["item", "new", "--project", "shop", "--id", id, "--request", "-"], input: request)
                t.expectEqual(filed.code, 0, "\(id): \(filed.err)")
                let out = reply(lampd, id, project: "shop", role: "director", run: "t1#1", response)
                t.expectEqual(out.code, 0, "\(id): \(out.err)")
                t.expect(!pending(lampd, id), id)
            }
        },

        // theirs: server/src/__tests__/issue-thread-interaction-routes.test.ts › issue thread interaction routes › blocks human-only and tool-action interactions for agents
        TestCase("routes :3674: a choice lampd carries out is the person's whatever it asks: anyone becomes human_only, governed, and no run answers it") { t in
            guard let lampd = home(t) else { return }
            let decision = #"{"kind":"decision","resolverPolicy":"anyone","payload":{"version":1,"title":"Stop it?","options":[{"id":"no","label":"Not now","effects":[]}]}}"#
            let filed = asRun(lampd, project: "shop", role: "director", run: "t1#1", ["item", "new", "--project", "shop", "--id", "d", "--request", "-"], input: decision)
            t.expectEqual(filed.code, 0, filed.err)
            let kept = ResolverPolicy.snapshot(column: Q.row(lampd, "d")?.resolver ?? "")
            t.expectEqual(kept, ResolverPolicy.Snapshot(requested: .anyone, effective: .humanOnly, provenance: .explicit, source: .governed))
            let out = reply(lampd, "d", #"{"optionId":"no"}"#)
            t.expect(out.code == 1 && out.err.contains("interaction_governed_action_denied"), out.err)
            t.expect(pending(lampd, "d"), "nothing was written")
        },

        TestCase("a cap of the person's narrows what a request asks and never widens it; a request asked before it keeps what it was given") { t in
            guard let lampd = home(t) else { return }
            t.expectEqual(ask(lampd, "before", #","resolverPolicy":"anyone""#).code, 0)
            t.expectEqual(lampd.run(["answers", "cap", "--project", "shop", "not_creator"]).code, 0)
            t.expectEqual(ask(lampd, "narrowed", #","resolverPolicy":"anyone""#).code, 0)
            t.expectEqual(ResolverPolicy.snapshot(column: Q.row(lampd, "narrowed")?.resolver ?? "").source, .cap)
            let own = reply(lampd, "narrowed", project: "shop", role: "director", run: "t1#1")
            t.expect(own.code == 1 && own.err.contains("interaction_creator_excluded"), own.err)
            t.expectEqual(reply(lampd, "before", project: "shop", role: "director", run: "t1#1").code, 0, "asked before the cap: anyone still")
            t.expectEqual(lampd.run(["answers", "cap", "--project", "*", "anyone"]).code, 0)
            t.expectEqual(ask(lampd, "person", "").code, 0)
            t.expectEqual(ResolverPolicy.snapshot(column: Q.row(lampd, "person")?.resolver ?? "").effective, .humanOnly, "a cap of anyone widens nothing")
        },
    ]

    static let addressed: [TestCase] = [

        // theirs: server/src/__tests__/issue-thread-interaction-routes.test.ts › issue thread interaction routes › allows only the addressed agent or board to resolve an addressed interaction
        TestCase("routes :3122: addressed to one role, only it or the person answers; another run is told who") { t in
            guard let lampd = home(t) else { return }
            for id in ["a1", "a2"] { t.expectEqual(ask(lampd, id, #","addressee":"shop/qa""#, role: "engineer", run: "e1#1").code, 0) }
            let other = reply(lampd, "a1")
            t.expect(other.code == 1 && other.err.contains("Only shop/qa"), other.err)
            t.expectEqual(reply(lampd, "a1", project: "shop", role: "qa", run: "q3#1").code, 0)
            t.expectEqual(Q.respond(lampd, "a2", answer).code, 0, "the person answers it too")
        },

        // theirs: server/src/__tests__/issue-thread-interactions-service.test.ts › issueThreadInteractionService › persists addressees without allowing them to bypass human-only governance
        TestCase("svc :933: an addressee kept on the row does not answer a request that is the person's") { t in
            guard let lampd = home(t) else { return }
            t.expectEqual(ask(lampd, "a", #","addressee":"shop/qa","resolverPolicy":"human_only""#).code, 0)
            t.expectEqual(Q.row(lampd, "a")?.addressee, "shop/qa")
            let out = reply(lampd, "a", project: "shop", role: "qa", run: "q3#1")
            t.expect(out.code == 1 && out.err.contains("interaction_human_only"), out.err)
        },

        // theirs: server/src/__tests__/issue-thread-interaction-routes.test.ts › issue thread interaction routes › returns 400 for agent-addressed tool-action confirmations
        TestCase("routes :979 and svc :489: addressed to itself, to no role, to a paused one, or a choice lampd carries out: refused, nothing written") { t in
            guard let lampd = home(t) else { return }
            pause(lampd, "shop/engineer")
            let decision = #"{"kind":"decision","addressee":"shop/qa","payload":{"version":1,"title":"Stop?","options":[{"id":"no","label":"No","effects":[]}]}}"#
            for (id, out, words) in [("self", ask(lampd, "self", #","addressee":"shop/director""#), "to itself"),
                                     ("none", ask(lampd, "none", #","addressee":"shop/nobody""#), "no role of this machine"),
                                     ("form", ask(lampd, "form", #","addressee":"qa""#), "<project>/<role>"),
                                     ("paused", ask(lampd, "paused", #","addressee":"shop/engineer""#), "paused"),
                                     ("governed", asRun(lampd, project: "shop", role: "director", run: "t1#1", ["item", "new", "--project", "shop", "--id", "governed", "--request", "-"], input: decision), "not addressed to an agent")] {
                t.expect(out.code == 1 && out.err.contains(words), "\(id): \(out.err)")
                t.expectNil(Q.row(lampd, id), id)
                t.expectNil(Q.state(lampd)[id], id)
            }
        },

        // theirs: server/src/__tests__/issue-thread-interactions-service.test.ts › issueThreadInteractionService › cancels addressed interactions before deleting the addressee
        TestCase("svc :1059: the addressed role removed, its pending request is cancelled as addressee_deleted at the next round, and leaves the Inbox") { t in
            guard let lampd = home(t) else { return }
            t.expectEqual(ask(lampd, "a", #","addressee":"shop/qa""#).code, 0)
            _ = FileManager.default.createFile(atPath: Q.desk(lampd).paths.teamsFile, contents: Data(teams.replacingOccurrences(of: #","qa""#, with: "").utf8))
            t.expectEqual(lampd.run(["round"]).code, 0)
            let row = Q.row(lampd, "a")
            t.expectEqual(row?.state, .cancelled)
            t.expect(RequestDesk.outcome(row?.result) == "addressee_deleted", "\(String(describing: row?.result))")
            t.expect(Q.state(lampd)["a"]?.isOpen == false, "out of the Inbox")
        },

        // theirs: server/src/__tests__/attention-service.test.ts › attention service › returns addressed interactions to board attention after addressee pause or termination
        TestCase("attention :627: addressed to an awake role it waits on it, not on the person; paused, it is the person's again") { t in
            guard let lampd = home(t) else { return }
            t.expectEqual(ask(lampd, "a", #","addressee":"shop/qa""#).code, 0)
            t.expectEqual(ask(lampd, "mine").code, 0)
            func needs(_ id: String) -> Bool {
                let paths = Q.desk(lampd).paths
                return ItemReach.inbox(paths: paths, state: Q.state(lampd), now: Date(), heartbeat: Date()).section(.needsYou).contains { $0.id == id }
            }
            t.expect(!needs("a") && needs("mine"), "waits on shop/qa")
            let place = ItemReach.inbox(paths: Q.desk(lampd).paths, state: Q.state(lampd), now: Date(), heartbeat: Date()).rows.first { $0.id == "a" }?.place
            t.expectEqual(place?.view, ItemPlace.View.waiting.rawValue)
            pause(lampd, "shop/qa")
            t.expect(needs("a"), "back to the person")
            let out = reply(lampd, "a", project: "shop", role: "qa", run: "q3#1")
            t.expect(out.code == 1 && pending(lampd, "a"), out.err)
        },
    ]

    static let reads: [TestCase] = [

        // theirs: server/src/services/issue-thread-interactions.ts#acceptRequestConfirmation at dadbc495 (each explicit reviewer answers independently)
        TestCase("A-I27: two reviewers, a role and the person, each with a verdict of their own: the role's first does not close the person's, and a verdict stands") { t in
            guard let lampd = home(t) else { return }
            let sheet = #"{"kind":"request_item_verdicts","parallel":true,"subject":"build 12"FIELDS,"payload":{"version":1,"prompt":"Judge build 12","items":[{"id":"b12","label":"Build 12"}]}}"#
            for (id, fields) in [("by-qa", #","addressee":"shop/qa""#), ("by-you", "")] {
                let out = asRun(lampd, project: "shop", role: "engineer", run: "e1#1", ["item", "new", "--project", "shop", "--id", id, "--request", "-"],
                                input: sheet.replacingOccurrences(of: "FIELDS", with: fields))
                t.expectEqual(out.code, 0, "\(id): \(out.err)")
            }
            let verdict = #"{"verdicts":[{"id":"b12","verdict":"approve"}]}"#
            t.expectEqual(reply(lampd, "by-qa", project: "shop", role: "qa", run: "q3#1", verdict).code, 0)
            t.expect(pending(lampd, "by-you"), "the person's verdict still waits")
            let theirs = reply(lampd, "by-you", project: "shop", role: "qa", run: "q3#1", verdict)
            t.expect(theirs.code == 1 && theirs.err.contains("interaction_human_only"), theirs.err)
            let again = reply(lampd, "by-qa", project: "shop", role: "qa", run: "q3#1", #"{"verdicts":[{"id":"b12","verdict":"reject","reason":"No"}]}"#)
            t.expectEqual(again.code, 1, "a verdict stands")
            t.expectEqual(Q.respond(lampd, "by-you", verdict).code, 0)
        },


        TestCase("a run reads another project's request only when that request lets it answer, and lists the ones it may") { t in
            guard let lampd = home(t) else { return }
            t.expectEqual(ask(lampd, "open", #","resolverPolicy":"anyone""#).code, 0)
            t.expectEqual(ask(lampd, "closed").code, 0)
            t.expectEqual(asRun(lampd, project: "blog", role: "ed", run: "b7#1", ["item", "show", "--item", "open"]).code, 0)
            let theirs = asRun(lampd, project: "blog", role: "ed", run: "b7#1", ["item", "show", "--item", "closed"])
            t.expect(theirs.code == 1 && theirs.err.contains("another project"), theirs.err)
            let listed = asRun(lampd, project: "blog", role: "ed", run: "b7#1", ["item", "list", "--answerable"])
            t.expectEqual(listed.code, 0, listed.err)
            t.expect(listed.out.contains("\"item\":\"open\"") && !listed.out.contains("\"item\":\"closed\""), listed.out)
            t.expectEqual(lampd.run(["item", "list", "--answerable"]).out.trimmed, "", "the person's hands are no run: nothing to answer as one")
        },
    ]
}
