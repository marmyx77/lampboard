import Foundation
@testable import LampBoardCore
import TestKit

/// T-H01, T-H04, T-H13, T-H16, T-C04 and the plan of T-H05: what a proposal may say,
/// when it is the same one, the words it starts from, the files it writes. Paperclip's
/// new-agent-hire-payload.test.ts, agent-hire-idempotency-routes.test.ts,
/// agent-skills-routes.test.ts and agent-permissions-routes.test.ts.
enum RoleProposalSuite {

    typealias P = RoleProposal
    static let t0 = Date(timeIntervalSince1970: 1_800_000_000)

    static func json(_ more: String = "", role: String = "growth") -> String {
        #"{"role":"\#(role)","name":"Growth","why":"Nobody follows up.","instructions":"Follow up.","tokens":300000\#(more.isEmpty ? "" : "," + more)}"#
    }
    static func read(_ text: String, project: String = "shop") -> P? {
        if case .success(let p) = P.read(Data(text.utf8), project: project) { return p }
        return nil
    }
    static func problems(_ text: String) -> [String] {
        if case .failure(let e) = P.read(Data(text.utf8), project: "shop") { return e.lines }
        return []
    }
    static func state(_ events: [RegistroEvent.Change]) -> RegistroState {
        var s = RegistroState()
        for (n, change) in events.enumerated() { s.apply(RegistroEvent(at: t0.addingTimeInterval(Double(n)), change)) }
        return s
    }
    static func item(_ id: String, _ p: P, project: String = "shop", by: String? = "ceo") -> RegistroItem {
        p.item(id: id, project: project, by: by, account: "default", now: t0)
    }

    static func role(_ slug: String, _ boss: String? = nil, skills: [String] = []) -> TeamRole {
        TeamRole(slug: slug, name: slug.uppercased(), reportsTo: boss, skills: skills, instructions: "Do \(slug).")
    }
    static func team(_ roles: [TeamRole] = [role("ceo"), role("cto", "ceo")], mode: RegistroRouting.Mode = .org) -> [String: String] {
        TeamWriter.files(TeamPackage(slug: "shop", name: "Shop", description: "d", summary: "", manager: roles[0].slug, roles: roles, mode: mode,
                                     director: mode == .org ? roles[0].slug : nil, account: "default"))
    }
    static func plan(_ p: P, _ files: [String: String] = team()) -> RoleHire.Plan { RoleHire.plan(p, files: files, folder: "shop") }
    static func refused(_ plan: RoleHire.Plan) -> String? { if case .refused(let why) = plan { return why.joined(separator: "; ") }; return nil }

    static let suite = TestSuite("RoleProposals", payload + again + words + plans)

    static let payload: [TestCase] = [
        // theirs: ui/src/lib/new-agent-hire-payload.test.ts › buildNewAgentHirePayload › keeps runner %s separate from Codex execution settings
        // theirs: ui/src/lib/new-agent-hire-payload.test.ts › buildNewAgentHirePayload › includes core trust preset permissions when provided
        TestCase("new-agent-hire-payload.test.ts :17, :90 every field read, kept apart from the others, and written back as it was") { t in
            let text = json(#""tools":["browser"],"reportsTo":"ceo","agent":"codex","estimatedTokens":100,"title":"Head of growth","skills":["seo","mail"],"wake":"timer","every":60,"runs":"tmux","permissions":"skip","host":"mac","from":["i1","i2"]"#)
            guard let p = read(text) else { return t.fail("refused: \(problems(text))") }
            t.expectEqual(p, P(role: "growth", name: "Growth", why: "Nobody follows up.", instructions: "Follow up.", tools: ["browser"], tokens: 300_000, reportsTo: "ceo",
                               agent: .codex, estimatedTokens: 100, title: "Head of growth", skills: ["seo", "mail"], wake: .timer, every: 60, runs: .tmux,
                               permissions: .skip, host: .mac, from: ["i1", "i2"]))
            var want = RoleSettings()
            want.agent = .codex; want.wake = .timer; want.every = 60; want.runs = .tmux; want.permissions = .skip; want.tokens = 300_000; want.host = .mac
            t.expectEqual(p.settings, want)
            t.expectEqual(p.teamRole, TeamRole(slug: "growth", name: "Growth", title: "Head of growth", reportsTo: "ceo", skills: ["seo", "mail"],
                                               instructions: "Follow up.\n\nWhat you need: browser.", settings: want))
            t.expectEqual(try? JSONDecoder().decode(P.self, from: JSONEncoder().encode(p)), p)
            t.expectEqual(p.words, "Why: Nobody follows up.\nBudget: 300000 tokens a week, expected 100\nReports to: ceo\nTitle: Head of growth\nNeeds: browser\nSkills: seo, mail\nRuns: Codex, every hour, kept in tmux, permissions skip, on the Mac\nFrom: i1, i2")
        },
        // theirs: server/src/__tests__/agent-permissions-routes.test.ts › agent permission routes › normalizes direct agent creation to disable timer heartbeats by default
        TestCase("agent-permissions-routes.test.ts :1469 a role somebody proposes wakes for a task, denied and not asking, unless it says otherwise") { t in
            let p = read(json())
            t.expectEqual(p?.settings.wake, .task)
            t.expectEqual(p?.settings.permissions, .deny)
            t.expectEqual(p?.settings.runs, .task)
            t.expectEqual(p?.settings.host, .node)
            t.expectEqual(p?.words, "Why: Nobody follows up.\nBudget: 300000 tokens a week\nRuns: Claude Code, wakes by task, per task, then ends, permissions deny")
            let old = #"{"agent":"claude","instructions":"i","name":"N","role":"r","tokens":1,"tools":[],"why":"w"}"#
            let encoder = JSONEncoder(); encoder.outputFormatting = [.sortedKeys]
            let before = try? JSONDecoder().decode(P.self, from: Data(old.utf8))
            t.expectEqual(before.flatMap { try? encoder.encode($0) }.map { String(decoding: $0, as: UTF8.self) }, old, "an older one is written as it always was")
        },
        // theirs: server/src/__tests__/agent-skills-routes.test.ts › agent skill routes › creates nothing for rejected Biff payloads and exactly one approval-gated hire after correction
        TestCase("agent-skills-routes.test.ts :1306 a payload that is wrong creates nothing, and says each thing wrong") { t in
            for (more, want) in [(#""title":3"#, "title is text"), (#""skills":"seo""#, "skills is a list of texts"), (#""skills":[1]"#, "skills is a list of texts"),
                                 (#""agent":"gpt""#, "agent is one of claude, codex, gemini, consult, antigravity, opencode, command, \(NousNames.word)"),
                                 (#""wake":"cron""#, "wake is one of task, timer"), (#""runs":"x""#, "runs is one of task, tmux, terminal"),
                                 (#""permissions":"all""#, "permissions is one of skip, deny, ask"), (#""host":"x""#, "host is one of node, mac"),
                                 (#""every":1.5"#, "every is a whole number"), (#""every":true"#, "every is a whole number"), (#""icon":"crown""#, "icon is not a field of a role"),
                                 (#""skills":["A B"]"#, "\"A B\" is not a skill's name"), (#""skills":["a","a"]"#, "a skill is named twice"),
                                 (#""wake":"timer""#, "a timer says every how many minutes"), (#""every":5"#, "every is for a role that wakes by a timer"),
                                 (#""wake":"timer","every":0"#, "every is minutes, at least 1"), (#""estimatedTokens":-1"#, "the estimate cannot be below zero"),
                                 (#""title":"a\nb""#, "the title is one line"), (#""tools":["a\tb"]"#, "a tool is one line"), (#""from":[""]"#, "from is the items it comes from, at most 20"),
                                 (#""template":"boss""#, "template is one of coder, qa, security, ux"), (#""template":"qa""#, "instructions or a template, not both")] {
                t.expectEqual(problems(json(more)), [want], more)
            }
            t.expectEqual(problems("{}"), ["role is missing", "name is missing", "why is missing", "tokens is missing"])
            t.expectEqual(problems("[]").count, 1)
            t.expectEqual(problems("nope").count, 1)
            for bad in [#"{"role":"growth","name":" ","why":"w","instructions":"i","tokens":1}"#, #"{"role":"Growth","name":"n","why":"w","instructions":"i","tokens":1}"#,
                        #"{"role":"growth\n","name":"n","why":"w","instructions":"i","tokens":1}"#, #"{"role":"growth","name":"n","why":"","instructions":"i","tokens":1}"#,
                        #"{"role":"growth","name":"n","why":"w","instructions":" ","tokens":1}"#, #"{"role":"growth","name":"n","why":"w","instructions":"i","tokens":0}"#,
                        #"{"role":"growth","name":"n","why":"w","instructions":"i","tokens":"1"}"#, #"{"role":"growth","name":"n","why":"w","instructions":"i","tokens":true}"#,
                        #"{"role":"growth","name":null,"why":"w","instructions":"i","tokens":1}"#] {
                t.expect(!problems(bad).isEmpty, bad)
            }
            t.expectEqual(problems(json().replacingOccurrences(of: "Growth", with: String(repeating: "n", count: 81))), ["the name is 80 characters at most"])
            t.expectNotNil(read(json().replacingOccurrences(of: "Growth", with: String(repeating: "n", count: 80))))
            t.expectNotNil(read(json(#""title":null,"skills":null,"every":null,"tools":null"#)), "a null is a field left out")
        },
    ]

    static let again: [TestCase] = [
        // theirs: server/src/__tests__/agent-hire-idempotency-routes.test.ts › agent hire idempotency within a run › returns the existing hire when the same run re-posts an identical payload
        // theirs: server/src/__tests__/agent-hire-idempotency-routes.test.ts › agent hire idempotency within a run › creates one agent when two identical retries overlap in the same run
        TestCase("agent-hire-idempotency-routes.test.ts :125, :152 the same words again, or at once, are the one proposal there is") { t in
            let p = read(json(#""title":"Store Builder""#))!
            t.expectEqual(p.admission(project: "shop", in: state([])), .new)
            let s = state([.created(item("i1", p))])
            t.expectEqual(read(json(#""title":"Store Builder""#))!.admission(project: "shop", in: s), .same("i1"))
            // Two writers that could not see each other: one item all the same.
            let both = state([.created(item("i1", p)), .created(item("i2", p))])
            t.expectEqual(both.all.filter { $0.item.kind == .roleProposal }.count, 1)
            t.expectEqual(both.all.first?.item.id, "i1")
        },
        // theirs: server/src/__tests__/agent-hire-idempotency-routes.test.ts › agent hire idempotency within a run › treats a changed payload in the same run as a new hire, not a retry
        TestCase(":177 other words for the same role (theirs: another hire; here it would be another role in the same folder) are refused, with what to do") { t in
            let s = state([.created(item("i1", read(json())!))])
            for more in [#""title":"Store Builder""#, #""reportsTo":"ceo""#, #""permissions":"skip""#, #""skills":["a"]"#, #""every":5,"wake":"timer""#] {
                guard case .refused(let why) = read(json(more))!.admission(project: "shop", in: s) else { t.fail(more); continue }
                t.expect(why.contains("i1 already proposes growth") && why.contains("lampd item withdraw --item i1"), why)
            }
            t.expectEqual(read(json(#""title":"x""#))!.admission(project: "shop", in: state([.created(item("i1", read(json())!)), .withdrawn(item: "i1", by: "ceo")])), .new, "withdrawn, it may be asked anew")
        },
        // theirs: server/src/__tests__/agent-hire-idempotency-routes.test.ts › agent hire idempotency within a run › still creates a distinct agent for a different hire in the same run
        TestCase(":196 another role is another proposal; the same role in another project too") { t in
            let s = state([.created(item("i1", read(json())!))])
            t.expectEqual(read(json(role: "design"))!.admission(project: "shop", in: s), .new)
            t.expectEqual(read(json())!.admission(project: "other", in: s), .new)
            let p = read(json())!
            t.expect(p.identity("shop").range(of: "^shop:role:growth:[0-9a-f]{16}$", options: .regularExpression) != nil, p.identity("shop"))
            t.expect(p.identity("shop") != read(json(#""title":"x""#))!.identity("shop") && p.identity("shop") != p.identity("other"))
        },
        // theirs: server/src/__tests__/agent-hire-idempotency-routes.test.ts › agent hire idempotency within a run › does not deduplicate identical hires across different runs
        TestCase(":218 the same words from another run (theirs: another hire; here one person reads both) are the same question") { t in
            let s = state([.created(item("i1", read(json())!, by: "ceo"))])
            t.expectEqual(read(json())!.admission(project: "shop", in: s), .same("i1"), "whoever says it")
        },
        TestCase("one that waits for the director is not the person's: the director brings the same words, and a role asks once") { t in
            let p = read(json())!, other = read(json(#""title":"x""#))!
            var waits = item("i1", p, by: "cto"); waits.kind = .blocked; waits.identityKey = p.identity("shop", routed: true)
            let s = state([.created(waits)])
            t.expectEqual(p.admission(project: "shop", in: s), .new, "the director's")
            t.expectEqual(other.admission(project: "shop", in: s), .new)
            t.expectEqual(p.admission(project: "shop", routed: true, in: s), .same("i1"), "the role's again")
            guard case .refused(let why) = other.admission(project: "shop", routed: true, in: s) else { return t.fail("admitted") }
            t.expect(why.contains("i1 already proposes growth"), why)
            let both = state([.created(waits), .created(item("i2", p))])
            t.expectEqual(both.all.filter(\.isOpen).map(\.item.id).sorted(), ["i1", "i2"], "two questions, to two readers")
            t.expectEqual(p.admission(project: "shop", routed: true, in: both), .same("i2"), "the person has it already")
        },
        TestCase("said yes to and being made, it is not asked again; made, or said no to, it may be") { t in
            let p = read(json())!, other = read(json(#""title":"x""#))!
            let yes = state([.created(item("i1", p)), .answered(item: "i1", option: P.add, text: nil, seq: nil, device: "d")])
            t.expectEqual(p.admission(project: "shop", in: yes), .same("i1"))
            t.expectEqual(other.admission(project: "shop", in: yes), .refused("growth is being made, from i1"))
            let made = state([.created(item("i1", p)), .answered(item: "i1", option: P.add, text: nil, seq: nil, device: "d"), .resolved(item: "i1", by: "lampd", result: "r")])
            t.expectEqual(other.admission(project: "shop", in: made), .new)
            let no = state([.created(item("i1", p)), .answered(item: "i1", option: P.notNow, text: nil, seq: nil, device: "d")])
            t.expectEqual(p.admission(project: "shop", in: no), .new)
            t.expectEqual(p.identity("shop", in: no), p.identity("shop"), "a Not now stands for the same words")
            t.expectEqual(p.identity("shop", in: made), p.identity("shop") + ":2", "made, it is another question")
            t.expectEqual(p.identity("shop", in: state([.created(item("i1", p)), .withdrawn(item: "i1", by: "a")])), p.identity("shop") + ":2")
            t.expectEqual(p.identity("shop", in: yes), p.identity("shop"), "being made, it is the same one")
        },
    ]

    static let words: [TestCase] = [
        TestCase("references/agents/*.md: each template's words, its title and what it is for") { t in
            t.expectEqual(RoleTemplate.allCases.map(\.rawValue), ["coder", "qa", "security", "ux"])
            t.expectEqual(RoleTemplate.allCases.map(\.title), ["Software Engineer", "QA Engineer", "Security Engineer", "Principal Product Designer (UX)"])
            let heads = ["You are Ada, a software engineer at shop. You own software implementation and maintenance for the project.",
                         "You are Ada, a QA engineer at shop. You verify product behavior, reproduce defects, and report actionable findings with evidence.",
                         "You are Ada, a security engineer at shop. You own security reviews, threat modeling, and security defect remediation. Handle private vulnerabilities through the project's confidential disclosure workflow.",
                         "You are Ada, a product designer at shop. You own product user experience, interaction design, accessibility, and design-system coherence."]
            for (template, head) in zip(RoleTemplate.allCases, heads) {
                let words = template.instructions(name: " Ada ", project: "shop")
                t.expect(words.hasPrefix(head + "\n\n"), words)
                t.expect(words.hasSuffix("through `lampd item new --project shop`."), words)
                t.expect(!words.contains("{{") && template.capabilities.count > 40, template.rawValue)
            }
            t.expect(RoleTemplate.allCases.map(\.capabilities).allSatisfy { $0.hasSuffix(".") })
        },
        // theirs: server/src/__tests__/agent-skills-routes.test.ts › agent skill routes › materializes a managed AGENTS.md for directly created local agents
        // theirs: server/src/__tests__/agent-skills-routes.test.ts › agent skill routes › materializes minimal default instructions for non-CEO agents with no prompt template
        // theirs: server/src/__tests__/agent-skills-routes.test.ts › agent skill routes › preserves an explicit CEO instruction bundle for $adapterType via $route
        TestCase("agent-skills-routes.test.ts :1033, :1155 a role nobody wrote words for gets the standard ones; :1118 its own are kept; a template's are its own from then on") { t in
            let bare = #"{"role":"qa2","name":"QA two","why":"w","tokens":1}"#
            t.expectEqual(read(bare)?.instructions, RoleTemplate.standard(name: "QA two", project: "shop"))
            t.expect(read(bare)?.instructions.hasPrefix("You are QA two, a role of shop.\n\n") == true)
            t.expectEqual(read(json())?.instructions, "Follow up.")
            let templated = #"{"role":"qa2","name":"QA two","why":"w","tokens":1,"template":"qa"}"#
            t.expectEqual(read(templated)?.instructions, RoleTemplate.qa.instructions(name: "QA two", project: "shop"))
            t.expectEqual(read(templated, project: "other")?.instructions, RoleTemplate.qa.instructions(name: "QA two", project: "other"))
            t.expectEqual(problems(#"{"role":"qa2","name":"n","why":"w","tokens":1,"promptTemplate":"x"}"#), ["promptTemplate is not a field of a role"], ":1070, :1543 the prompt of old is refused")
            var draft = TeamDraft(name: "Shop", description: "d", roles: [])
            draft.addRole(name: "Support")
            t.expectEqual(draft.roles.first?.instructions, RoleTemplate.standard(name: "Support", project: "Shop"))
        },
    ]

    static let plans: [TestCase] = [
        TestCase("the role as proposed, whole, in its file and the sidecar, and not a byte of the others'") { t in
            let p = read(json(#""reportsTo":"cto","title":"T","skills":[],"wake":"timer","every":60,"permissions":"skip""#))!
            guard case .files(let new) = plan(p) else { return t.fail(refused(plan(p)) ?? "there") }
            t.expectEqual(new.keys.sorted(), [".lampboard.yaml", "agents/growth/AGENTS.md"])
            let made = TeamFormat.check(files: team().merging(new) { $1 }, folder: "shop").team
            t.expectEqual(made?.role("growth"), p.teamRole)
            t.expectEqual(made?.roles.filter { $0.slug != "growth" }, TeamFormat.check(files: team(), folder: "shop").team?.roles)
        },
        TestCase("a sidecar a person wrote is added to: its comments, its keys and its order stay") { t in
            var files = team()
            let before = "# ours\nschema: lampboard/v1\nmode: org\ndirector: ceo\naccount: default\nroles:\n  # the boss\n  ceo:\n    tokens: 5\n\nbudget: 9\n"
            files[".lampboard.yaml"] = before
            guard case .files(let new) = plan(read(json(#""reportsTo":"ceo""#))!, files) else { return t.fail("refused") }
            t.expectEqual(new[".lampboard.yaml"], "# ours\nschema: lampboard/v1\nmode: org\ndirector: ceo\naccount: default\nroles:\n  # the boss\n  ceo:\n    tokens: 5\n  growth:\n    tokens: 300000\n\nbudget: 9\n")
        },
        TestCase("a sidecar that cannot be added to is written anew, with everything it said; one that would lose something is not written") { t in
            var files = team()
            files[".lampboard.yaml"] = "schema: lampboard/v1\nmode: org\ndirector: ceo\naccount: default\nroles:\n    ceo:\n        tokens: 5\n"
            guard case .files(let new) = plan(read(json(#""reportsTo":"ceo""#))!, files) else { return t.fail("refused") }
            let made = TeamFormat.check(files: files.merging(new) { $1 }, folder: "shop").team
            t.expectEqual(made?.role("ceo")?.settings.tokens, 5)
            t.expectEqual(made?.role("growth")?.settings.tokens, 300_000)
            files[".lampboard.yaml"] = "schema: lampboard/v1\nmode: org\ndirector: ceo\naccount: default\n"
            // Four spaces in, where two would be another key: not added to.
            guard case .files(let first) = plan(read(json(#""reportsTo":"ceo""#))!, files) else { return t.fail("refused") }
            t.expectNil(RoleHire.added(role("growth", "ceo"), to: "roles:\n    ceo:\n        tokens: 5\n").flatMap { $0.contains("growth") ? $0 : nil })
            t.expectNil(RoleHire.added(read(json())!.teamRole, to: "roles:\n    ceo:\n        tokens: 5\n"))
            t.expectNil(RoleHire.added(read(json())!.teamRole, to: "roles: {}\n"))
            t.expect(first[".lampboard.yaml"]?.hasSuffix("account: default\nroles:\n  growth:\n    tokens: 300000\n") == true, first[".lampboard.yaml"] ?? "")
        },
        TestCase("agent-records.ts assertNoCycle, ensureManager (T-C04): to itself, to nobody there, with no boss in a chart, with one in a flat team") { t in
            t.expect(refused(plan(read(json(#""reportsTo":"growth""#))!))?.contains("growth cannot report to itself") == true)
            t.expect(refused(plan(read(json(#""reportsTo":"gone""#))!))?.contains("\"gone\", which is not a role of shop") == true)
            t.expect(refused(plan(read(json())!))?.contains("reports to someone") == true)
            t.expect(refused(plan(read(json(#""reportsTo":"ceo""#))!, team([role("ceo"), role("cto")], mode: .flat)))?.contains("a flat team has no chart") == true)
            // A loop, and a manager from elsewhere, are refused on every way in: the format's own.
            for bad in [[role("ceo"), role("a", "b"), role("b", "a")], [role("ceo"), role("a", "a")], [role("ceo"), role("a", "elsewhere")]] {
                t.expect(!TeamFormat.check(files: team(bad), folder: "shop").isValid, "\(bad.map(\.slug))")
            }
        },
        TestCase("a role there already, a folder in its way, a team that is wrong: nothing is written over") { t in
            t.expect(refused(plan(read(json(#""reportsTo":"ceo""#, role: "cto"))!))?.contains("cto is already a role of shop") == true)
            var odd = team(); odd["agents/growth/notes.md"] = "x"
            t.expectEqual(refused(plan(read(json(#""reportsTo":"ceo""#))!, odd)) != nil, true)
            var broken = team(); broken["TEAM.md"] = "no header"
            t.expect(refused(plan(read(json(#""reportsTo":"ceo""#))!, broken)) != nil)
            let p = read(json(#""reportsTo":"ceo""#))!
            guard case .files(let new) = plan(p) else { return t.fail("refused") }
            t.expectEqual(plan(p, team().merging(new) { $1 }), .there, "as this one would make it, it is there")
            t.expect(refused(plan(read(json(#""reportsTo":"ceo","title":"x""#))!, team().merging(new) { $1 })) != nil, "in other words it is not")
            t.expect(refused(plan(read(json(#""reportsTo":"ceo","skills":["not-here"]"#))!)) == nil, "a skill of the machine's is a name")
        },
    ]
}
